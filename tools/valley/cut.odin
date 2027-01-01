// SPDX-License-Identifier: GPL-2.0-or-later
// Cuts the finished valley into cells of 128 m, each a small map file of its own, all in the valley's
// own positions. See README.md.
package main

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "../../src/files/pack"
import bsp "../../src/lib/bsp/q3bsp"

CUT :: 4 // blocks along one side of a cell
SPAN :: CUT*BLOCK // ground cells along one side of a cell
COARSE :: 4 // ground cells along one side of a square of the far ground, 16 m
AREA :: 8 // cells along one side of an area, as src/own/cells.odin has it
UNDER :: 8.0 // how much deeper than needed a skirt goes
LARGEST_FILE :: 1_500_000 // the program reads a cell into a fixed piece of memory

// The height of the ground where up to four ground cells meet: their mean and the lowest.
meeting :: proc(l:^Land,i,j:int)->(mean,low:f64) {
    count:=0.0
    low=max(f64)
    for k in 0..<4 {
        a,b:=i-k&1,j-k>>1
        if a<0 || b<0 || a>=l.n || b>=l.n do continue
        h:=cell(l,a,b)[k]
        mean+=h
        low=min(low,h)
        count+=1
    }
    return rounded(mean/count),low
}

// The far ground's height over a corner on one of its lines.
far_height :: proc(l:^Land,i,j:int)->f64 {
    a:=[2]int{i/COARSE*COARSE,j/COARSE*COARSE}
    rest:=max(i-a.x,j-a.y)
    from,_:=meeting(l,a.x,a.y)
    if rest==0 do return from
    to,_:=meeting(l,i==a.x ? i : a.x+COARSE,j==a.y ? j : a.y+COARSE)
    return from+(to-from)*f64(rest)/COARSE
}

// Hangs from the line between two corners, p to q with the outside on the right. Lit like level ground.
skirt :: proc(mesh:^Mesh,p,q:Point,low:[2]f64,tint:Tint) {
    s:=&mesh[.Ground]
    first:=i32(len(s.vertices))
    for c in ([4]Point{{p.x,p.y,low[0]},{q.x,q.y,low[1]},q,p}) do append(&s.vertices,vertex(c,{0,0,1},{c.x+c.y,-c.z}/CELL,tint))
    append(&s.indices,first,first+2,first+1,first,first+3,first+2)
}

// The four sides, each walked with the outside on the right: where it starts, where it goes, and
// which corners of a ground cell lie at its two ends.
Border :: struct { from,to:[2]int, a,b:int }
borders :: proc(i,j,side:int)->[4]Border {
    return {{{i+side,j},{0,1},1,3},{{i+side,j+side},{-1,0},3,2},{{i,j+side},{0,-1},2,0},{{i,j},{1,0},0,1}}
}

position :: proc(l:^Land,c:[2]int,z:f64)->Point { return {f64(c.x)*CELL-l.half,f64(c.y)*CELL-l.half,z} }

near_skirts :: proc(mesh:^Mesh,l:^Land,i,j:int) {
    for s in borders(i,j,SPAN) do for k in 0..<SPAN {
        p:=s.from+s.to*k
        q:=p+s.to
        // The ground cell on the inside of this piece of the border.
        own:=[2]int{s.a&1==1 ? p.x-1 : p.x,s.a>>1==1 ? p.y-1 : p.y}
        h:=cell(l,own.x,own.y)
        a,b:=h[s.a],h[s.b]
        low:=[2]f64{min(a,far_height(l,p.x,p.y))-UNDER,min(b,far_height(l,q.x,q.y))-UNDER}
        _,tint:=surface_of(l,own.x,own.y)
        skirt(mesh,position(l,p,a),position(l,q,b),low,tint)
    }
}

TERRACE :: Tint{0.51,0.54,0.48} // fields and their walls as one colour, compared in pictures

// The mean colour of the 16 ground cells around a corner, so that the road stays one line.
far_tint :: proc(l:^Land,i,j:int)->(tint:Tint) {
    for b in j-2..<j+2 do for a in i-2..<i+2 {
        _,one:=surface_of(l,clamp(a,0,l.n-1),clamp(b,0,l.n-1))
        tint+=(one==FIELD ? TERRACE : one)/16
    }
    return
}

far_ground :: proc(mesh:^Mesh,l:^Land,i,j:int) {
    SIDE :: SPAN/COARSE
    s:=&mesh[.Ground]
    first:=i32(len(s.vertices))
    for v in 0..=SIDE do for u in 0..=SIDE {
        a,b:=i+u*COARSE,j+v*COARSE
        z,_:=meeting(l,a,b)
        at:=proc(l:^Land,i,j:int)->f64 {
            mean,_:=meeting(l,clamp(i,0,l.n),clamp(j,0,l.n))
            return mean
        }
        n:=unit({at(l,a-COARSE,b)-at(l,a+COARSE,b),at(l,a,b-COARSE)-at(l,a,b+COARSE),2*COARSE*CELL})
        tint:=far_tint(l,a,b)
        p:=position(l,{a,b},z)
        append(&s.vertices,vertex(p,n,{p.x,-p.y}/CELL,tint))
    }
    for v in 0..<i32(SIDE) do for u in 0..<i32(SIDE) {
        a:=first+v*(SIDE+1)+u
        append(&s.indices,a,a+SIDE+2,a+1,a,a+SIDE+1,a+SIDE+2)
    }
    for side in borders(i,j,SPAN) do for k in 0..<SIDE {
        p:=side.from+side.to*k*COARSE
        q:=p+side.to*COARSE
        drop:=0.0
        for t in 0..=COARSE {
            c:=p+side.to*t
            _,low:=meeting(l,c.x,c.y)
            drop=max(drop,far_height(l,c.x,c.y)-low)
        }
        a,b:=far_height(l,p.x,p.y),far_height(l,q.x,q.y)
        tint:=far_tint(l,p.x,p.y)
        skirt(mesh,position(l,p,a),position(l,q,b),{a-drop-UNDER,b-drop-UNDER},tint)
    }
}

// Walls and two roof faces.
far_house :: proc(mesh:^Mesh,kind:int,at:Point,wall,roof:Tint) {
    scratch:Mesh
    b:=house(&scratch,kind,at,wall,roof)
    for &s in scratch {
        delete(s.vertices)
        delete(s.indices)
    }
    box(mesh,.Wall,b[0].lo,b[0].hi,wall)
    lo,hi:=b[1].lo,b[1].hi
    y:=(lo.y+hi.y)/2
    face(mesh,.Metal,{{lo.x,lo.y,lo.z},{hi.x,lo.y,lo.z},{hi.x,y,hi.z},{lo.x,y,hi.z}},roof)
    face(mesh,.Metal,{{hi.x,hi.y,lo.z},{lo.x,hi.y,lo.z},{lo.x,y,hi.z},{hi.x,y,hi.z}},roof)
    for s in ([2][4]f64{{lo.x,hi.y,lo.y,0},{hi.x,lo.y,hi.y,0}}) {
        face(mesh,.Wall,{{s[0],s[1],lo.z},{s[0],s[2],lo.z},{s[0],y,hi.z}},wall)
    }
}

far_tree :: proc(mesh:^Mesh,kind:int,at:Point) {
    if kind>2 do return
    // Where it begins, is widest and ends. A cedar is widest at its foot.
    radius:=[3]f64{75,95,52}
    heights:=[3][3]f64{{70,70,350},{70,170,300},{35,85,145}}
    tints:=[3]Tint{{0.15,0.32,0.15},{0.28,0.47,0.17},{0.38,0.48,0.18}}
    h:=heights[kind]
    if h[1]>h[0] do ring(mesh,.Ground,at,h[0],0,h[1],radius[kind],tints[kind]*0.75,2)
    ring(mesh,.Ground,at,h[1],radius[kind],h[2],0,tints[kind],2)
}

// Appends triangles with their corners. The indices count from the given first corner.
take :: proc(dst:^Mesh,kind:Material,vertices:[]Vertex,indices:[]i32,first:i32) {
    d:=&dst[kind]
    base:=i32(len(d.vertices))-first
    append(&d.vertices,..vertices)
    for i in indices do append(&d.indices,base+i)
}

Edge :: [2][3]f32
edge :: proc(a,b:[3]f32)->Edge {
    for x,k in a do if x!=b[k] do return x<b[k] ? {a,b} : {b,a}
    return {a,b}
}

// The neighbours' ground triangles that share an edge with this cell's ground.
make_rim :: proc(v:^Valley,ground:^Mesh,ci,cj:int)->(rim:Mesh) {
    lo:=[2]f32{f32(f64(ci*SPAN)*CELL-v.land.half),f32(f64(cj*SPAN)*CELL-v.land.half)}
    hi:=lo+f32(SPAN*CELL)
    edges:map[Edge]bool
    for &s in ground do for k:=0;k<len(s.indices);k+=3 do for t in 0..<3 {
        a,b:=s.vertices[s.indices[k+t]].xyz,s.vertices[s.indices[k+(t+1)%3]].xyz
        for axis in 0..<2 do if a[axis]==b[axis] && (a[axis]==lo[axis] || a[axis]==hi[axis]) do edges[edge(a,b)]=true
    }
    for bj in cj*CUT-1..=(cj+1)*CUT do for bi in ci*CUT-1..=(ci+1)*CUT {
        if bi<0 || bj<0 || bi>=v.side || bj>=v.side || (bi/CUT==ci && bj/CUT==cj) do continue
        b:=&v.blocks[bj*v.side+bi]
        for id in b.surfaces {
            s:=v.surfaces[id]
            kind:=Material(s.shader)
            points:=v.vertices[s.first_vertex:][:s.vertices]
            ids:=v.indices[s.first_index:][:b.ground[kind][1]]
            for k:=0;k<len(ids);k+=3 {
                p,q,r:=points[ids[k]],points[ids[k+1]],points[ids[k+2]]
                if edge(p.xyz,q.xyz) in edges || edge(q.xyz,r.xyz) in edges || edge(r.xyz,p.xyz) in edges {
                    take(&rim,kind,{p,q,r},{0,1,2},0)
                }
            }
        }
    }
    return
}

model_of :: proc(m:^Map,surface,surfaces,brush,brushes:i32) {
    lo,hi:=extent(m,surface,surfaces)
    append(&m.models,bsp.Model{{{f32(lo.x),f32(lo.y),f32(lo.z)},{f32(hi.x),f32(hi.y),f32(hi.z)}},surface,surfaces,brush,brushes})
}

// Copies a brush of the whole valley with its planes.
Copies :: struct { planes,brushes:map[i32]i32 }
copy_brush :: proc(m:^Map,v:^Valley,ids:^Copies,id:i32)->i32 {
    if known,ok:=ids.brushes[id];ok do return known
    b:=v.brushes[id]
    first:=i32(len(m.sides))
    for s in v.sides[b.first:][:b.count] {
        p,ok:=ids.planes[s.plane]
        if !ok {
            p=i32(len(m.planes))
            append(&m.planes,v.planes[s.plane])
            ids.planes[s.plane]=p
        }
        append(&m.sides,bsp.Side{p,s.shader})
    }
    ids.brushes[id]=i32(len(m.brushes))
    append(&m.brushes,bsp.Disk_Brush{first,b.count,b.shader})
    return ids.brushes[id]
}

cell_file :: proc(v:^Valley,ci,cj:int,clip:i32)->^Map {
    m:=new(Map)
    m.shaders=v.shaders
    // The ground of all blocks first, then what stands on it, then the skirts. So the ground alone is
    // the front part of each surface.
    mesh:Mesh
    parts:[CUT*CUT]Cell_Block
    ground:[Material][2]i32
    for things in 0..<2 {
        for _,k in parts {
            b:=&v.blocks[(cj*CUT+k/CUT)*v.side+ci*CUT+k%CUT]
            for id in b.surfaces {
                s:=v.surfaces[id]
                kind:=Material(s.shader)
                if kind==.Sky || kind==.Water do continue
                g:=b.ground[kind]
                points,ids:=v.vertices[s.first_vertex:][:s.vertices],v.indices[s.first_index:][:s.indices]
                if things==0 { take(&mesh,kind,points[:g[0]],ids[:g[1]],0) } else { take(&mesh,kind,points[g[0]:],ids[g[1]:],g[0]) }
            }
        }
        if things==0 do for &s,kind in mesh do ground[kind]={i32(len(s.vertices)),i32(len(s.indices))}
        if things==0 {
            rim:=make_rim(v,&mesh,ci,cj)
            _,_=flush(m,&rim)
        }
    }
    rims:=i32(len(m.surfaces))
    near_skirts(&mesh,v.land,ci*SPAN,cj*SPAN)
    first,count:=flush(m,&mesh)
    grounds:=i32(len(m.surfaces))
    for s in m.surfaces[first:][:count] {
        g:=ground[Material(s.shader)]
        if g[1]==0 do continue
        only:=s
        only.vertices,only.indices=g[0],g[1]
        append(&m.surfaces,only)
    }
    _,_=flush(m,&v.walls[cj*(v.side/CUT)+ci])

    ids:Copies
    lo,hi:=extent(m,first,count)
    for &part,k in parts {
        for id in v.blocks[(cj*CUT+k/CUT)*v.side+ci*CUT+k%CUT].brushes {
            if id<clip do append(&part.brushes,copy_brush(m,v,&ids,id))
        }
        for i in first..<first+count do append(&part.surfaces,i)
        part.lo,part.hi=lo,hi
    }
    size:=f64(BLOCK*CELL)
    tree_nodes(m,{parts[:],CUT,size,{f64(ci*CUT)*size-v.land.half,f64(cj*CUT)*size-v.land.half}},0,0,CUT,CUT)
    model_of(m,first,count,0,i32(len(m.brushes)))
    model_of(m,grounds,i32(len(m.surfaces))-grounds,0,0)
    model_of(m,0,rims,0,0)
    return m
}

// The sky, the water you see, the walls around everything and the start. Collision with water is in
// the cells.
base_file :: proc(v:^Valley,sky,clip:i32)->^Map {
    m:=new(Map)
    m.shaders=v.shaders
    mesh:Mesh
    for s,i in v.surfaces[:v.models[0].surfaces] {
        kind:=Material(s.shader)
        if i32(i)==sky || kind==.Water do take(&mesh,kind,v.vertices[s.first_vertex:][:s.vertices],v.indices[s.first_index:][:s.indices],0)
    }
    first,count:=flush(m,&mesh)
    halves:[2]Cell_Block
    ids:Copies
    for &b in halves {
        for i in first..<first+count do append(&b.surfaces,i)
        for id in clip..<v.models[0].brushes do append(&b.brushes,copy_brush(m,v,&ids,id))
        b.lo,b.hi=extent(m,first,count)
    }
    tree_nodes(m,{halves[:],2,v.land.half,{-v.land.half,-v.land.half}},0,0,2,1)
    model_of(m,first,count,0,i32(len(m.brushes)))
    return m
}

// One leaf for each cell, in the order of the list, for a square of cells.
far_file :: proc(v:^Valley,ci,cj,side:int)->^Map {
    m:=new(Map)
    m.shaders=v.shaders
    leaves:=make([]Cell_Block,side*side)
    for &b,k in leaves {
        i,j:=ci+k%side,cj+k/side
        mesh:=&v.far[j*v.side/CUT+i]
        far_ground(mesh,v.land,i*SPAN,j*SPAN)
        first,count:=flush(m,mesh)
        for id in first..<first+count do append(&b.surfaces,id)
        b.lo,b.hi=extent(m,first,count)
    }
    size:=f64(SPAN*CELL)
    tree_nodes(m,{leaves,side,size,{f64(ci)*size-v.land.half,f64(cj)*size-v.land.half}},0,0,side,side)
    model_of(m,0,i32(len(m.surfaces)),0,0)
    return m
}

triangles_of :: proc(m:^Map,model:int)->(count:int) {
    for s in m.surfaces[m.models[model].first_surface:][:m.models[model].surfaces] do count+=int(s.indices)/3
    return
}

start_text :: proc(name:string,at:Point,lighting:="")->string {
    return fmt.tprintf("{{\n\"classname\" \"worldspawn\"\n\"message\" \"%s\"\n%s}}\n{{\n\"classname\" \"info_player_start\"\n\"origin\" \"%.1f %.1f %.1f\"\n\"angle\" \"0\"\n}}\n\x00",
        name,lighting,at.x,at.y,at.z+40)
}

write_cells :: proc(v:^Valley,folder,name:string,sky,clip:i32,start:Point,lighting:string,areas:bool) {
    write_models(folder)
    // The list outlives the memory of the single cells.
    list:=strings.builder_make()
    arena:virtual.Arena
    if virtual.arena_init_growing(&arena)!=nil do os.exit(1)
    defer virtual.arena_destroy(&arena)
    context.allocator=virtual.arena_allocator(&arena)
    side:=v.side/CUT
    cells:=fmt.tprintf("%s/maps/%s",folder,name)
    if !os.is_directory(cells) && os.make_directory(cells)!=nil {
        fmt.eprintln("cannot make",cells)
        os.exit(1)
    }
    if areas && side%(2*AREA)!=0 { fmt.eprintln("areas: only for a side of 16 cells or a multiple, as in large"); os.exit(2) }
    if areas { write_areas(v,cells,&list,&arena,start,clip) } else { write_single(v,cells,&list,&arena,start,clip) }
    base:=save(base_file(v,sky,clip),start_text("Test valley in cells",start,lighting),fmt.tprintf("%s/maps/%s.bsp",folder,name))
    path:=fmt.tprintf("%s/maps/%s.list",folder,name)
    if err:=os.write_entire_file(path,list.buf[:]);err!=nil {
        fmt.eprintln("cannot write",path,err)
        os.exit(1)
    }
    fmt.printf("%s: %d cells of 128 m; base %d bytes\n",name,side*side,base)
}

// Counts everything from this corner instead. Cells are a power of two wide, so a position loses nothing.
count_from :: proc(m:^Map,x,y:f64) {
    shift :: proc(p:^[3]f32,x,y:f64) { p.x,p.y=f32(f64(p.x)-x),f32(f64(p.y)-y) }
    for &p in m.vertices do shift(cast(^[3]f32)&p,x,y)
    for &p in m.planes do p.dist=f32(f64(p.dist)-f64(p.normal.x)*x-f64(p.normal.y)*y)
    for &n in m.nodes do for &b in n.bounds do b.x,b.y=b.x-i32(x),b.y-i32(y)
    for &l in m.leaves do for &b in l.bounds do b.x,b.y=b.x-i32(x),b.y-i32(y)
    for &one in m.models do for &b in one.bounds do shift(&b,x,y)
}

// The file of one cell, and its line in a list.
cell_bytes :: proc(v:^Valley,i,j:int,clip:i32,apart:bool)->(bytes:[]byte,x,y:int,counts:[7]int) {
    side:=v.side/CUT
    m:=cell_file(v,i,j,clip)
    x,y=i-side/2,j-side/2
    middle:=Point{(f64(x)+0.5)*SPAN*CELL,(f64(y)+0.5)*SPAN*CELL,0}
    middle.z=ground(v.land,middle.x,middle.y)
    text:=start_text("A cell of the test valley",middle)
    more,loose:=loose_text(v.land,v.trees[j*side+i][:],x,y)
    if apart do count_from(m,f64(x)*SPAN*CELL,f64(y)*SPAN*CELL)
    bytes=file_of(m,fmt.tprintf("%s%s\x00",text[:len(text)-1],more))
    if len(bytes)>LARGEST_FILE {
        fmt.eprintf("cell %d %d takes %d bytes, more than %d\n",x,y,len(bytes),LARGEST_FILE)
        os.exit(1)
    }
    return bytes,x,y,counts_of(m,loose)
}

counts_of :: proc(m:^Map,loose:int)->[7]int {
    return {len(m.planes),len(m.brushes),len(m.vertices),len(m.indices),triangles_of(m,1),triangles_of(m,2),loose}
}

cell_line :: proc(list:^strings.Builder,x,y,bytes:int,n:[7]int) {
    fmt.sbprintf(list,"%d %d file %d planes %d brushes %d vertices %d indices %d ground %d rim %d things %d\n",x,y,bytes,n[0],n[1],n[2],n[3],n[4],n[5],n[6])
}

save_cell :: proc(m:^Map,text,cells:string,x,y,loose:int,list:^strings.Builder) {
    bytes:=save(m,text,fmt.tprintf("%s/%d_%d.bsp",cells,x,y))
    cell_line(list,x,y,bytes,counts_of(m,loose))
}

// Each cell a file, and one for the far ground of all. For up to 64 x 64 cells.
write_single :: proc(v:^Valley,cells:string,list:^strings.Builder,arena:^virtual.Arena,start:Point,clip:i32) {
    side:=v.side/CUT
    fmt.sbprintf(list,"cells 1 size %d from %d count %d\n",int(SPAN*CELL),-side/2,side)
    for j in 0..<side do for i in 0..<side {
        bytes,x,y,counts:=cell_bytes(v,i,j,clip,false)
        if os.write_entire_file(fmt.tprintf("%s/%d_%d.bsp",cells,x,y),bytes)!=nil { fmt.eprintln("cannot write a cell to",cells); os.exit(1) }
        cell_line(list,x,y,len(bytes),counts)
        virtual.arena_free_all(arena)
    }
    save(far_file(v,0,0,side),start_text("The test valley from afar",start),fmt.tprintf("%s/far.bsp",cells))
}

// 8 x 8 cells and their far ground in one package.
write_areas :: proc(v:^Valley,cells:string,list:^strings.Builder,arena:^virtual.Arena,start:Point,clip:i32) {
    side:=v.side/CUT
    most:[7]int
    largest,far_most,all:=0,0,0
    lines:=strings.builder_make(os.heap_allocator())
    for b in 0..<side/AREA do for a in 0..<side/AREA {
        inside:=strings.builder_make()
        members:=make([dynamic]pack.Member)
        append(&members,pack.Member{},pack.Member{})
        for k in 0..<AREA*AREA {
            bytes,_,_,counts:=cell_bytes(v,a*AREA+k%AREA,b*AREA+k/AREA,clip,true)
            cell_line(&inside,k%AREA,k/AREA,len(bytes),counts)
            append(&members,pack.Member{fmt.aprintf("%d_%d.bsp",k%AREA,k/AREA),bytes})
            for n,i in counts do most[i]=max(most[i],n)
            largest=max(largest,len(bytes))
            all+=counts[6]
        }
        m:=far_file(v,a*AREA,b*AREA,AREA)
        count_from(m,f64(a*AREA-side/2)*SPAN*CELL,f64(b*AREA-side/2)*SPAN*CELL)
        far:=file_of(m,start_text("An area of the test valley from afar",start))
        far_most=max(far_most,len(far))
        members[0],members[1]={"list",inside.buf[:]},{"far.bsp",far}
        if !pack.write(fmt.tprintf("%s/%d_%d.pk3",cells,a,b),members[:]) { fmt.eprintln("cannot write an area to",cells); os.exit(1) }
        fmt.sbprintf(&lines,"%d %d file %d vertices %d indices %d surfaces %d\n",a,b,len(far),len(m.vertices),len(m.indices),len(m.leaf_surfaces))
        virtual.arena_free_all(arena)
    }
    fmt.sbprintf(list,"cells 2 size %d from %d count %d step 0 file %d ground %d rim %d things %d all %d far %d\n%s",
        int(SPAN*CELL),-side/2,side,largest,most[4],most[5],most[6],all,far_most,string(lines.buf[:]))
}
