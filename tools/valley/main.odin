// SPDX-License-Identifier: GPL-2.0-or-later
// Writes a mountain valley as a Quake III map, the same bytes for the same seed. See README.md.
package main

import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "../../src/lib/procedural"
import bsp "../../src/lib/bsp/q3bsp"

Vertex :: bsp.Vertex
Placed :: struct { at:Point, mesh:Mesh }

Size :: struct { name:string, cells,trees:int }
SIZES :: [3]Size{{"small",128,250},{"medium",256,2300},{"large",512,8500}}

// A map being filled. Slices of it become the file's lumps.
Map :: struct {
    shaders:[Material]bsp.Shader,
    planes:[dynamic]bsp.Disk_Plane,
    axial:map[[2]f32]i32, // {axis and direction, distance} to plane
    nodes:[dynamic]bsp.Node,
    leaves:[dynamic]bsp.Leaf,
    leaf_surfaces,leaf_brushes:[dynamic]i32,
    models:[dynamic]bsp.Model,
    brushes:[dynamic]bsp.Disk_Brush,
    sides:[dynamic]bsp.Side,
    vertices:[dynamic]Vertex,
    indices:[dynamic]i32,
    surfaces:[dynamic]bsp.Surface,
}

// What one drawing block holds until it is written.
Cell_Block :: struct {
    mesh:Mesh,
    surfaces,brushes:[dynamic]i32,
    lo,hi:Point,
    ground:[Material][2]i32, // corners and indices of each surface that are ground
}

plane :: proc(m:^Map,n:Point,d:f64)->i32 {
    for x,axis in n {
        if abs(x)!=1 do continue
        key:=[2]f32{f32(axis)+(x<0 ? 3 : 0),f32(d)}
        if id,ok:=m.axial[key];ok do return id
        m.axial[key]=i32(len(m.planes))
    }
    append(&m.planes,bsp.Disk_Plane{{f32(n.x),f32(n.y),f32(n.z)},f32(d)})
    return i32(len(m.planes)-1)
}

// The box first, because the engine takes a brush's bounds from its first six sides.
brush :: proc(m:^Map,lo,hi:Point,kind:Material,slopes:[]bsp.Side={})->i32 {
    first:=i32(len(m.sides))
    for axis in 0..<3 {
        n:Point
        n[axis]= -1
        append(&m.sides,bsp.Side{plane(m,n,-lo[axis]),i32(kind)})
        append(&m.sides,bsp.Side{plane(m,-n,hi[axis]),i32(kind)})
    }
    append(&m.sides,..slopes)
    append(&m.brushes,bsp.Disk_Brush{first,i32(len(m.sides))-first,i32(kind)})
    return i32(len(m.brushes)-1)
}

solid :: proc(m:^Map,b:Block)->(id:i32,lo,hi:Point) {
    for x,i in b.lo do lo[i]=rounded(x)
    for x,i in b.hi do hi[i]=rounded(x)
    if b.slope==0 do return brush(m,lo,hi,.Wall),lo,hi
    y:=(lo.y+hi.y)/2
    sides:[2]bsp.Side
    for s,i in ([2]f64{-1,1}) {
        n:=unit(Point{0,s*b.slope,1})
        sides[i]={plane(m,n,dot(n,{0,y,hi.z})),i32(Material.Metal)}
    }
    return brush(m,lo,hi,.Metal,sides[:]),lo,hi
}

// Moves a mesh into the file, one surface for each material.
flush :: proc(m:^Map,mesh:^Mesh)->(first,count:i32) {
    first=i32(len(m.surfaces))
    for &s,kind in mesh {
        if len(s.indices)==0 do continue
        append(&m.surfaces,bsp.Surface{shader=i32(kind),fog= -1,kind=3,first_vertex=i32(len(m.vertices)),
            vertices=i32(len(s.vertices)),first_index=i32(len(m.indices)),indices=i32(len(s.indices)),lightmap= -3})
        append(&m.vertices,..s.vertices[:])
        append(&m.indices,..s.indices[:])
        delete(s.vertices)
        delete(s.indices)
        s={}
    }
    return first,i32(len(m.surfaces))-first
}

merge :: proc(dst,src:^Mesh) {
    for &s,kind in src {
        d:=&dst[kind]
        base:=i32(len(d.vertices))
        append(&d.vertices,..s.vertices[:])
        for i in s.indices do append(&d.indices,base+i)
        delete(s.vertices)
        delete(s.indices)
    }
    src^={}
}

Valley :: struct {
    using m:Map,
    land:^Land,
    side:int, // blocks along one side
    blocks:[]Cell_Block,
    far:[]Mesh, // for each cell of 128 m what stands there, seen from afar
    walls:[]Mesh, // and what stops things that roll
    trees:[][dynamic]Thing, // the trunks stop them too, see things.ROOTED
}

block_at :: proc(v:^Valley,p:Point)->^Cell_Block {
    size:=f64(BLOCK*CELL)
    i,j:=clamp(int((p.x+v.land.half)/size),0,v.side-1),clamp(int((p.y+v.land.half)/size),0,v.side-1)
    return &v.blocks[j*v.side+i]
}

// A brush belongs to every block it touches.
insert :: proc(v:^Valley,id:i32,lo,hi:Point) {
    size:=f64(BLOCK*CELL)
    a,b:[2]int
    for k in 0..<2 {
        a[k]=clamp(int(math.floor((lo[k]+v.land.half-1)/size)),0,v.side-1)
        b[k]=clamp(int(math.floor((hi[k]+v.land.half+1)/size)),0,v.side-1)
    }
    for j in a.y..=b.y do for i in a.x..=b.x do append(&v.blocks[j*v.side+i].brushes,id)
}

cell_at :: proc(v:^Valley,p:Point)->int {
    size,side:=f64(SPAN*CELL),v.side/CUT
    return clamp(int((p.y+v.land.half)/size),0,side-1)*side+clamp(int((p.x+v.land.half)/size),0,side-1)
}

far_at :: proc(v:^Valley,p:Point)->^Mesh { return &v.far[cell_at(v,p)] }

place :: proc(v:^Valley,mesh:^Mesh,at:Point) { merge(&block_at(v,at).mesh,mesh) }

// Things roll against its sides too, whole in the cell its middle lies in. A tree isn't in this mesh.
obstacle :: proc(v:^Valley,b:Block,tree:=false) {
    id,lo,hi:=solid(v,b)
    insert(v,id,lo,hi)
    if tree do return
    mesh:=&v.walls[cell_at(v,(lo+hi)/2)]
    if b.slope==0 { box(mesh,.Wall,lo,hi,GREY,true,b.joined); return }
    // The same solid as the walk's, flat below: its two gables and the five sides between them.
    y:=(lo.y+hi.y)/2
    eave:=hi.z-b.slope*(hi.y-y)
    profile:=[5][2]f64{{lo.y,lo.z},{hi.y,lo.z},{hi.y,eave},{y,hi.z},{lo.y,eave}}
    near,far:[5]Point
    for p,i in profile do near[4-i],far[i]={lo.x,p.x,p.y},{hi.x,p.x,p.y}
    face(mesh,.Wall,near[:],GREY)
    face(mesh,.Wall,far[:],GREY)
    for p,i in profile {
        q:=profile[(i+1)%5]
        face(mesh,.Wall,{{lo.x,p.x,p.y},{lo.x,q.x,q.y},{hi.x,q.x,q.y},{hi.x,p.x,p.y}},GREY)
    }
}

GRASS :: Tint{0.42,0.55,0.26}
FIELD :: Tint{0.6,0.58,0.3}
PATH :: Tint{0.6,0.56,0.5}
STREET :: Tint{0.66,0.64,0.62}

// The wall where two neighbours don't meet. a and b are the heights of the two cells at both ends.
// The points run so that the wall faces the lower cell, whichever that is.
step :: proc(mesh:^Mesh,p,q:Point,a,b:[2]f64) {
    p0,p1,q0,q1:=p,p,q,q
    p0.z,p1.z,q0.z,q1.z=a[0],b[0],a[1],b[1]
    d:=b-a
    switch {
    case d[0]==0 && d[1]==0:
    case d[0]==0: face(mesh,.Wall,{p0,q0,q1},GREY)
    case d[1]==0: face(mesh,.Wall,{p0,q0,p1},GREY)
    case (d[0]>0)==(d[1]>0): face(mesh,.Wall,{p0,q0,q1,p1},GREY)
    case:
        c:=p0+(q0-p0)*(d[0]/(d[0]-d[1]))
        face(mesh,.Wall,{p0,c,p1},GREY)
        face(mesh,.Wall,{c,q0,q1},GREY)
    }
}

surface_of :: proc(l:^Land,i,j:int)->(kind:Material,tint:Tint) {
    road:=(l.road[corner(l,i,j)]+l.road[corner(l,i+1,j)]+l.road[corner(l,i,j+1)]+l.road[corner(l,i+1,j+1)])/4<144
    if road do return .Trim,PATH
    switch l.steps[j*l.n+i] {
    case 2: return .Ground,FIELD
    case BAND: return .Ground,STREET
    }
    return .Ground,GRASS
}

make_ground :: proc(v:^Valley) {
    l:=v.land
    n:=l.n
    shared:[Material][(BLOCK+1)*(BLOCK+1)]i32
    for bj in 0..<v.side do for bi in 0..<v.side {
        b:=&v.blocks[bj*v.side+bi]
        for &s in shared do for &k in s do k= -1
        bottom:=max(f64)
        for j in bj*BLOCK..<(bj+1)*BLOCK do for i in bi*BLOCK..<(bi+1)*BLOCK do for h in cell(l,i,j) do bottom=min(bottom,h)
        bottom=math.floor(bottom/64)*64-128
        for j in bj*BLOCK..<(bj+1)*BLOCK do for i in bi*BLOCK..<(bi+1)*BLOCK {
            h:=cell(l,i,j)
            planes,main:=tops(h)
            x,y:=f64(i)*CELL-l.half,f64(j)*CELL-l.half
            stepped:=l.steps[j*n+i]
            kind,tint:=surface_of(l,i,j)

            // Plain cells share corners; a stepped one has its own.
            s:=&b.mesh[kind]
            ids:[4]i32
            for &id,k in ids {
                ci,cj:=i+k&1,j+k>>1
                slot:=&shared[kind][(cj-bj*BLOCK)*(BLOCK+1)+ci-bi*BLOCK]
                if stepped==0 && slot^>=0 { id=slot^; continue }
                id=i32(len(s.vertices))
                normal:=Point{0,0,1}
                if stepped==0 {
                    slot^=id
                    at:=proc(l:^Land,i,j:int)->f64 { return l.height[corner(l,clamp(i,0,l.n),clamp(j,0,l.n))] }
                    normal=unit({at(l,ci-1,cj)-at(l,ci+1,cj),at(l,ci,cj-1)-at(l,ci,cj+1),2*CELL})
                }
                p:=Point{f64(ci)*CELL-l.half,f64(cj)*CELL-l.half,h[k]}
                // Vary patches and individual corners without repeating stripes across the slope.
                x0,y0:=f64(ci),f64(cj)
                patch:=procedural.noise2(x0/4,y0/4,l.seed+4)
                grain:=procedural.noise2(x0,y0,l.seed+5)
                shade:=0.9+0.125*patch+0.075*grain
                append(&s.vertices,vertex(p,normal,{p.x,-p.y}/CELL,tint*shade))
            }
            order:=main ? [6]int{0,3,1,0,2,3} : [6]int{0,2,1,1,2,3}
            for k in order do append(&s.indices,ids[k])

            // One block to walk on for each cell, its top the same two triangles.
            sides:[2]bsp.Side
            count:=0
            high:=max(h[0],h[1],h[2],h[3])
            for p,k in planes {
                if (p.x==0 && p.y==0) || (k==1 && p==planes[0]) do continue
                normal:=unit({-p.x,-p.y,1})
                sides[count]={plane(v,normal,dot(normal,{x,y,p.z})),i32(kind)}
                count+=1
            }
            append(&b.brushes,brush(v,{x,y,bottom},{x+CELL,y+CELL,high},kind,sides[:count]))

            // Walls towards the next cell in x and in y.
            if i+1<n {
                o:=cell(l,i+1,j)
                step(&b.mesh,{x+CELL,y+CELL,0},{x+CELL,y,0},{h[3],h[1]},{o[2],o[0]})
            }
            if j+1<n {
                o:=cell(l,i,j+1)
                step(&b.mesh,{x,y+CELL,0},{x+CELL,y+CELL,0},{h[2],h[3]},{o[0],o[1]})
            }
            if abs(y+CELL/2-middle(l,x+CELL/2))<256 {
                level:=water_level(x)
                low:=min(h[0],h[1],h[2],h[3])
                if low<level {
                    face(&b.mesh,.Water,{{x,y,level},{x+CELL,y,level},{x+CELL,y+CELL,level},{x,y+CELL,level}},{1,1,1})
                    append(&b.brushes,brush(v,{x,y,low},{x+CELL,y+CELL,level},.Water))
                }
            }
        }
        for &s,kind in b.mesh do b.ground[kind]={i32(len(s.vertices)),i32(len(s.indices))}
    }
}

make_village :: proc(v:^Valley,state:^u64)->(count:int) {
    l:=v.land
    walls:=[4]Tint{{0.9,0.86,0.76},{0.72,0.6,0.46},{0.82,0.8,0.78},{0.55,0.42,0.32}}
    roofs:=[3]Tint{{0.42,0.46,0.52},{0.5,0.34,0.28},{0.36,0.38,0.36}}
    for j:=l.village[2];j<l.village[3];j+=BAND do for i:=l.village[0];i<l.village[1];i+=HOUSE {
        kind,wall,roof,gone:=int(random(state)*KINDS),int(random(state)*4),int(random(state)*3),random(state)
        if gone<0.05 do continue
        at:=Point{(f64(i)+1.5)*CELL-l.half,(f64(j)+1)*CELL-l.half,0}
        at.z=max(ground(l,at.x-150,at.y),ground(l,at.x+150,at.y))
        mesh:Mesh
        for b in house(&mesh,kind,at,walls[wall],roofs[roof]) do obstacle(v,b)
        place(v,&mesh,at)
        far_house(far_at(v,at),kind,at,walls[wall],roofs[roof])
        count+=1
    }
    return
}

Thing :: struct { kind:int, at:Point }

// Posts and lamps along the road, then trees anywhere but on the road, in the village or in water.
choose_things :: proc(l:^Land,trees:int,state:^u64)->(things:[dynamic]Thing) {
    end:=l.path[len(l.path)-1].along
    for s,k:=256.0,0;s<end;s,k=s+512,k+1 {
        a,b:=along(l,s-8),along(l,s+8)
        d:=unit({b.x-a.x,b.y-a.y,0})
        side:f64=k%2==0 ? 176 : -176
        p:=along(l,s)+{-d.y*side,d.x*side,0}
        p.x,p.y=rounded(p.x),rounded(p.y)
        near,_:=nearest(l,p.x,p.y)
        if near<150 || abs(p.x)>l.half-64 || abs(p.y)>l.half-64 do continue
        append(&things,Thing{k%5==4 ? 4 : 3,{p.x,p.y,rounded(ground(l,p.x,p.y))}})
    }
    for count:=0;count<trees; {
        x,y:=rounded((random(state)*2-1)*(l.half-128)),rounded((random(state)*2-1)*(l.half-128))
        pick:=random(state)
        v:=l.village
        i,j:=int((x+l.half)/CELL),int((y+l.half)/CELL)
        if i>=v[0]-1 && i<v[1]+1 && j>=v[2]-1 && j<v[3]+1 do continue
        if abs(y-middle(l,x))<420 || abs(x+0.75*l.half)<128 do continue
        if x>=l.hill.x-60 && x<=l.hill.x+60 && y>=l.hill.y-60 && y<=l.hill.y+60 do continue
        if near,_:=nearest(l,x,y);near<260 do continue
        kind:=l.steps[j*l.n+i]==2 ? 2 : pick<0.65 ? 0 : 1
        append(&things,Thing{kind,{x,y,rounded(ground(l,x,y))}})
        count+=1
    }
    return
}

// Blocks in rows, for one map's tree.
Rows :: struct { blocks:[]Cell_Block, side:int, size:f64, from:[2]f64 }

tree_nodes :: proc(m:^Map,r:Rows,i,j,w,h:int)->(id:i32,bounds:[2][3]i32) {
    if w==1 && h==1 {
        b:=&r.blocks[j*r.side+i]
        leaf:=i32(len(m.leaves))
        l:=bsp.Leaf{bounds=bounds_of(b.lo,b.hi),first_surface=i32(len(m.leaf_surfaces)),surfaces=i32(len(b.surfaces)),
            first_brush=i32(len(m.leaf_brushes)),brushes=i32(len(b.brushes))}
        append(&m.leaf_surfaces,..b.surfaces[:])
        append(&m.leaf_brushes,..b.brushes[:])
        append(&m.leaves,l)
        return -1-leaf,l.bounds
    }
    id=i32(len(m.nodes))
    append(&m.nodes,bsp.Node{})
    node:bsp.Node
    a,b:[2][3]i32
    if w>=h {
        node.plane=plane(m,{1,0,0},r.from.x+f64(i+w/2)*r.size)
        node.children[1],a=tree_nodes(m,r,i,j,w/2,h)
        node.children[0],b=tree_nodes(m,r,i+w/2,j,w-w/2,h)
    } else {
        node.plane=plane(m,{0,1,0},r.from.y+f64(j+h/2)*r.size)
        node.children[1],a=tree_nodes(m,r,i,j,w,h/2)
        node.children[0],b=tree_nodes(m,r,i,j+h/2,w,h-h/2)
    }
    for k in 0..<3 do node.bounds[0][k],node.bounds[1][k]=min(a[0][k],b[0][k]),max(a[1][k],b[1][k])
    m.nodes[id]=node
    return id,node.bounds
}

bounds_of :: proc(lo,hi:Point)->(b:[2][3]i32) {
    for k in 0..<3 do b[0][k],b[1][k]=i32(math.floor(lo[k])),i32(math.ceil(hi[k]))
    return
}

extent :: proc(m:^Map,first,count:i32)->(lo,hi:Point) {
    lo,hi=max(f64),min(f64)
    for s in m.surfaces[first:first+count] {
        for p in m.vertices[s.first_vertex:s.first_vertex+s.vertices] {
            for x,k in p.xyz do lo[k],hi[k]=min(lo[k],f64(x)),max(hi[k],f64(x))
        }
    }
    return
}

save :: proc(m:^Map,entities,path:string)->int {
    bytes:=file_of(m,entities)
    defer delete(bytes)
    if err:=os.write_entire_file(path,bytes);err!=nil {
        fmt.eprintln("cannot write",path,err)
        os.exit(1)
    }
    return len(bytes)
}

file_of :: proc(m:^Map,entities:string)->[]byte {
    b:strings.Builder
    header:=bsp.Header{magic={'I','B','S','P'},version=46}
    none:[]byte
    lumps:=[17][]byte{transmute([]byte)entities,slice.to_bytes(slice.enumerated_array(&m.shaders)),slice.to_bytes(m.planes[:]),
        slice.to_bytes(m.nodes[:]),slice.to_bytes(m.leaves[:]),slice.to_bytes(m.leaf_surfaces[:]),
        slice.to_bytes(m.leaf_brushes[:]),slice.to_bytes(m.models[:]),slice.to_bytes(m.brushes[:]),
        slice.to_bytes(m.sides[:]),slice.to_bytes(m.vertices[:]),slice.to_bytes(m.indices[:]),none,
        slice.to_bytes(m.surfaces[:]),none,none,none}
    at:=size_of(header)
    for l,i in lumps {
        header.lumps[i]={i32(at),i32(len(l))}
        at+=mem.align_forward_int(len(l),4)
    }
    strings.write_bytes(&b,mem.ptr_to_bytes(&header))
    for l in lumps {
        strings.write_bytes(&b,l)
        for len(b.buf)%4!=0 do strings.write_byte(&b,0)
    }
    return b.buf[:]
}

look :: proc(b:^strings.Builder,name:string,from,to:Point) {
    d:=to-from
    DEGREES :: 180/math.PI
    fmt.sbprintf(b,"%s %.1f %.1f %.1f %.2f %.2f\n",name,from.x,from.y,from.z,
        -math.atan2(d.z,math.sqrt(d.x*d.x+d.y*d.y))*DEGREES,math.atan2(d.y,d.x)*DEGREES)
}

EYE :: Point{0,0,50}

cameras :: proc(l:^Land,b:^strings.Builder)->(start:Point) {
    row:=l.village[2]+BAND*5
    x0,x1:=f64(l.village[0]+1)*CELL-l.half,f64(l.village[1]-6)*CELL-l.half
    y:=(f64(row)+3)*CELL-l.half
    start={x0,y,ground(l,x0,y)}
    look(b,"village",start+EYE,Point{x1,y,ground(l,x1,y)}+EYE)
    count:=len(l.path)
    leg:=l.path[count-3].pos+(l.path[count-2].pos-l.path[count-3].pos)*0.5
    look(b,"road",leg+EYE,{x0+(x1-x0)/2,y,start.z})
    // Above the treetops.
    ridge:=Point{-l.half+256,l.half-256,0}
    ridge.z=ground(l,ridge.x,ridge.y)
    look(b,"ridge",ridge+EYE*9,{l.half*0.5,-l.half*0.5,0})
    for p in l.path do look(b,"path",p.pos,p.pos+{1,0,0})
    // Ten seconds at 60 pictures a second, over the last of the valley floor and into the climb.
    begin:=max(0,l.path[count-6].along-120*32)
    for speed in ([2]f64{15,30}) {
        name:=fmt.tprintf("drive%d",int(speed))
        for i in 0..<600 {
            s:=begin+f64(i)*speed*32/60
            look(b,name,along(l,s)+EYE,along(l,s+384)+EYE*0.8)
        }
    }
    return
}

// Names, flags and contents as Quake III's own compiler would write them.
name_shaders :: proc(shaders:^[Material]bsp.Shader) {
    names:=[Material]string{.Ground="textures/boxer/floor",.Wall="textures/boxer/wall",.Trim="textures/boxer/trim",
        .Metal="textures/boxer/metal",.Light="textures/boxer/light",.Water="textures/odinray_test_move/mat6_water",
        .Sky="textures/odinray_test_move/sky",.Clip="textures/odinray_test_move/clip"}
    for name,kind in names {
        copy(shaders[kind].name[:],name)
        shaders[kind].contents=1
    }
    shaders[.Water].flags,shaders[.Water].contents=0x2020,0x20000020
    shaders[.Sky].flags=0xc34
    shaders[.Clip].flags,shaders[.Clip].contents=0xcb0,0x10000
}

main :: proc() {
    if len(os.args)==3 && os.args[1]=="models" { write_models(os.args[2]); return }
    if len(os.args)==3 && os.args[1]=="yard" { write_yard(os.args[2]); return }
    if len(os.args)==4 && os.args[1]=="wide" {
        count,fine:=strconv.parse_int(os.args[2])
        if !fine || count<1 || count>1024 { fmt.eprintln("wide: 1 to 1024 cells"); os.exit(2) }
        shaders:[Material]bsp.Shader
        name_shaders(&shaders)
        write_wide(os.args[3],count,&shaders)
        return
    }
    usage :: "usage: valley yard FOLDER\n       valley wide CELLS FOLDER\n       valley small|medium|large SEED FOLDER [OBJECTS|cells|areas] [--dusk MIX]\nFOLDER must hold maps and scripts. OBJECTS, 0 to 1000, normally 600: how many trees and posts are\nobjects of their own; the rest becomes part of the ground's model. cells\nwrites the valley as cells of 128 m, all things built in; areas puts 8 x 8 of them into one package. MIX enables haze from day (0) to dusk (1)."
    args:=os.args
    lighting:=""
    if len(args)>=6 && args[len(args)-2]=="--dusk" {
        mix,valid:=strconv.parse_f32(args[len(args)-1])
        if !valid || !(mix>=0 && mix<=1) { fmt.eprintln(usage); os.exit(2) }
        lighting=fmt.tprintf("\"boxerDusk\" \"%.6f\"\n",mix)
        args=args[:len(args)-2]
    }
    size:Size
    seed,objects:=0,600
    cut:=len(args)==5 && (args[4]=="cells" || args[4]=="areas")
    ok:=len(args)==4 || len(args)==5
    if ok {
        for s in SIZES do if s.name==args[1] do size=s
        seed,ok=strconv.parse_int(args[2])
        if cut do objects=0
        if ok && len(args)==5 && !cut do objects,ok=strconv.parse_int(args[4])
    }
    if !ok || size.cells==0 || seed<0 || seed>1_000_000 || objects<0 || objects>1000 {
        fmt.eprintln(usage)
        os.exit(2)
    }
    v:=new(Valley)
    v.land=make_land(size.cells,f64(seed))
    l:=v.land
    v.side=size.cells/BLOCK
    v.blocks=make([]Cell_Block,v.side*v.side)
    v.far=make([]Mesh,v.side*v.side/(CUT*CUT))
    v.walls=make([]Mesh,len(v.far))
    v.trees=make([][dynamic]Thing,len(v.far))
    state:=u64(seed)
    name_shaders(&v.shaders)

    make_ground(v)
    houses:=make_village(v,&state)
    spans:[dynamic]Placed
    walls:[dynamic]Block
    aqueduct(l,&spans,&walls)
    for b in walls do obstacle(v,b)
    for &s in spans do place(v,&s.mesh,s.at)
    // From afar the piers go up to the deck, without arches.
    for b in walls {
        deck:=b.hi.z-b.lo.z==DECK
        box(far_at(v,(b.lo+b.hi)/2),.Wall,b.lo,b.hi+{0,0,deck ? 0 : ARCH_HEIGHT},GREY,true)
    }
    top:=l.hill
    top.z=ground(l,top.x,top.y)
    mesh:Mesh
    obstacle(v,mast(&mesh,top))
    place(v,&mesh,top)
    _=mast(far_at(v,top),top)

    things:=choose_things(l,size.trees,&state)
    // Half the objects are posts and lamps by the road as far as there are enough, then trees.
    posts:=0
    for t in things do if t.kind>=3 do posts+=1
    taken:=min(posts,objects/2)
    separate:[dynamic]Thing
    for t,i in things {
        if i<taken || (i>=posts && len(separate)<objects) { append(&separate,t); continue }
        half,height:=model(&mesh,t.kind,t.at)
        if t.kind<3 do append(&v.trees[cell_at(v,t.at)],t)
        obstacle(v,{lo=t.at+{-half,-half,-16},hi=t.at+{half,half,height}},t.kind<3)
        place(v,&mesh,t.at)
        far_tree(far_at(v,t.at),t.kind,t.at)
    }

    lowest,highest:=max(f64),min(f64)
    for &b in v.blocks {
        first,count:=flush(v,&b.mesh)
        for i in first..<first+count do append(&b.surfaces,i)
        b.lo,b.hi=extent(v,first,count)
        lowest,highest=min(lowest,b.lo.z),max(highest,b.hi.z)
    }
    lowest,highest=math.floor(lowest)-512,math.ceil(highest)+1024
    // The sky and the invisible walls around everything. The sky is in every block's list.
    e:=l.half
    a,c:=lowest,highest
    for f in ([5][4]Point{{{-e,-e,a},{-e,-e,c},{e,-e,c},{e,-e,a}},{{e,e,a},{e,e,c},{-e,e,c},{-e,e,a}},
        {{-e,e,a},{-e,e,c},{-e,-e,c},{-e,-e,a}},{{e,-e,a},{e,-e,c},{e,e,c},{e,e,a}},
        {{-e,-e,c},{-e,e,c},{e,e,c},{e,-e,c}}}) {
        corners:=f
        slice.reverse(corners[:])
        face(&mesh,.Sky,corners[:],{1,1,1})
    }
    sky,_:=flush(v,&mesh)
    for &b in v.blocks do append(&b.surfaces,sky)
    clip:=i32(len(v.brushes))
    for b in ([5][2]Point{{{-e-64,-e-64,a},{-e,e+64,c}},{{e,-e-64,a},{e+64,e+64,c}},{{-e,-e-64,a},{e,-e,c}},
        {{-e,e,a},{e,e+64,c}},{{-e-64,-e-64,c},{e+64,e+64,c+64}}}) {
        insert(v,brush(v,b[0],b[1],.Clip),b[0],b[1])
    }
    tree_nodes(v,{v.blocks,v.side,BLOCK*CELL,{-l.half,-l.half}},0,0,v.side,v.side)
    append(&v.models,bsp.Model{bounds={{f32(-e),f32(-e),f32(a)},{f32(e),f32(e),f32(c)}},
        surfaces=i32(len(v.surfaces)),brushes=i32(len(v.brushes))})
    blocks:=0
    ground_triangles:=len(v.indices)/3
    for s in v.surfaces do if s.shader!=i32(Material.Sky) do blocks+=1

    for kind in 0..<KINDS {
        half,height:=model(&mesh,kind,{})
        first:=i32(len(v.brushes))
        _,_,_=solid(v,{lo={-half,-half,-16},hi={half,half,height}})
        surface,count:=flush(v,&mesh)
        lo,hi:=extent(v,surface,count)
        append(&v.models,bsp.Model{{{f32(lo.x),f32(lo.y),f32(lo.z)},{f32(hi.x),f32(hi.y),f32(hi.z)}},surface,count,first,1})
    }

    views,entities:strings.Builder
    start:=cameras(l,&views)
    fmt.sbprintf(&entities,"{{\n\"classname\" \"worldspawn\"\n\"message\" \"Test valley, %s\"\n%s}}\n",size.name,lighting)
    fmt.sbprintf(&entities,"{{\n\"classname\" \"info_player_start\"\n\"origin\" \"%.1f %.1f %.1f\"\n\"angle\" \"0\"\n}}\n",
        start.x,start.y,start.z+40)
    for t in separate {
        fmt.sbprintf(&entities,"{{\n\"classname\" \"func_static\"\n\"model\" \"*%d\"\n\"origin\" \"%.3f %.3f %.3f\"\n}}\n",
            t.kind+1,t.at.x,t.at.y,t.at.z)
    }
    strings.write_byte(&entities,0)

    name:=fmt.tprintf("valley_%s",size.name)
    if cut {
        name=fmt.tprintf("%s_%s",name,args[4])
        write_cells(v,os.args[3],name,sky,clip,start,lighting,args[4]=="areas")
        path:=fmt.tprintf("%s/maps/%s.cameras",os.args[3],name)
        if err:=os.write_entire_file(path,views.buf[:]);err!=nil {
            fmt.eprintln("cannot write",path,err)
            os.exit(1)
        }
        return
    }
    bytes:=save(v,strings.to_string(entities),fmt.tprintf("%s/maps/%s.bsp",os.args[3],name))
    arena:=fmt.tprintf("{{\nmap \"%s\"\nlongname \"Test valley, %s\"\ntype \"ffa\"\n}}\n",name,size.name)
    for file in ([2][2]string{{fmt.tprintf("%s/scripts/%s.arena",os.args[3],name),arena},
        {fmt.tprintf("%s/maps/%s.cameras",os.args[3],name),strings.to_string(views)}}) {
        if err:=os.write_entire_file(file[0],transmute([]byte)file[1]);err!=nil {
            fmt.eprintln("cannot write",file[0],err)
            os.exit(1)
        }
    }
    fmt.printf("%s: %d bytes, %d triangles in the ground's model, %d vertices\n",name,bytes,ground_triangles,len(v.vertices))
    fmt.printf("%d blocks of 32 m, %d drawing surfaces, %d houses, %d things built in, %d objects\n",
        len(v.blocks),blocks,houses,len(things)-len(separate),len(separate))
    fmt.printf("%d collision blocks, %d sides, %d planes\n",len(v.brushes),len(v.sides),len(v.planes))
}
