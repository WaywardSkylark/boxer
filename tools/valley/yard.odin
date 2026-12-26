// SPDX-License-Identifier: GPL-2.0-or-later
// A compact test course. All layout dimensions are in metres. A tile has
// a level or inclined top, rising along x. Later rectangles take priority.
package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"

METRE :: 32
YARD_SIDE :: 48
BED :: -10
Pad :: struct { x,y,w,d,left,right:f64, tint:Tint }
Station :: struct {
    name:string,
    start,eye,aim:Point,
    pads:[dynamic]Pad,
    beam:[2]Point,
}
Yard :: [9]Station

// Station table in local coordinates. Starts look east. The first three
// cells form one strip. The spare cell connects the two rows of obstacles.
layout :: proc()->(a:Yard) {
    colours:=[3]Tint{GREY,PATH,WOOD}
    heights:=[4]f64{0.125,0.5,0.25,0.375}
    paint:=Tint{0.94,0.55,0.09}
    blue:=Tint{0.25,0.55,0.71}
    for k in 0..<3 {
        s:=&a[k]
        append(&s.pads,Pad{0,18,48,12,0,0,colours[k]})
        for y in ([2]f64{18,29.75}) do append(&s.pads,Pad{0,y,48,0.25,0,0,paint})
        for i in 0..<6 do append(&s.pads,Pad{8*f64(i),18,0.25,1,0,0,paint})
    }
    a[0].name,a[0].start,a[0].eye,a[0].aim="strip",{4,24,0},{1,19,6},{65,24,0}

    t:=&a[3]
    t.name,t.start,t.eye,t.aim="terraces",{5,14,0},{2,4,12},{23,23,3}
    for h,i in ([3]f64{2,4,7}) {
        y:=11+10*f64(i)
        append(&t.pads,Pad{12,y,12,6,0,h,blue},Pad{24,y,5,6,h,h,paint})
        for j in 1..=14 {
            z:=h*(14-f64(j))/14
            append(&t.pads,Pad{28+f64(j),y,1,6,z,z,j%2==0 ? GREY : PATH})
        }
    }

    u:=&a[4]
    u.name,u.start,u.eye,u.aim="turn",{5,18,0},{2,6,19},{24,24,0}
    // Six metre lanes around a three metre nose, then a flight heading west.
    for y in ([2]f64{15,27}) do append(&u.pads,Pad{5,y,27,6,0,0,blue})
    for j in 0..<18 {
        y:=f64(j)-8.5
        outer:=math.sqrt(81-y*y)
        inner:=abs(y)<3 ? math.sqrt(9-y*y) : 0
        append(&u.pads,Pad{32+inner,15+f64(j),outer-inner,1,0,0,blue})
    }
    append(&u.pads,Pad{10,21,22,6,1,1,paint})
    for i in 0..<8 {
        z:=f64(i+1)*0.25
        append(&u.pads,Pad{22-f64(i),27,1,6,z,z,i%2==0 ? GREY : PATH})
    }
    append(&u.pads,Pad{9,27,6,6,2,2,paint},Pad{4,27,5,6,0,2,blue})

    r:=&a[5]
    r.name,r.start,r.eye,r.aim="rocks",{4,12,0},{1,4,14},{24,22,0}
    for i in 0..<10 {
        x,y:=10+3*f64(i),9+f64(i*5%6)
        z:=heights[i%4]
        append(&r.pads,Pad{x,y,1+f64(i%2),2,z,z,IRON})
    }
    for i in 0..<4 {
        y,w:=19+6*f64(i),f64(i+1)
        append(&r.pads,Pad{6,y,36,6,0,0,i%2==0 ? GREY : PATH},
            Pad{20,y,1,6,0,0,paint},Pad{21,y,w,6,-2,-2,IRON})
    }
    // The common narrow end leads out on foot.
    append(&r.pads,Pad{21,14,1,5,-2,-2,IRON})
    for i in 0..<5 {
        z:= -2+0.4*f64(i)
        append(&r.pads,Pad{22+f64(i),15,1,3,z,z,blue})
    }

    c:=&a[6]
    c.name,c.start,c.eye,c.aim="cargo",{6,24,0},{6,9,9},{23,24,1}
    append(&c.pads,Pad{12,18,12,12,0,0,GREY},Pad{14,19,8,2,0.5,0.5,paint},
        Pad{14,27,8,2,1.5,1.5,paint},Pad{26,22,13,1,0.25,0.25,blue},
        Pad{26,25,13,1,0,0,blue})

    b:=&a[7]
    b.name,b.start,b.eye,b.aim="bridge",{4,24,0},{13,8,9},{24,24,0}
    append(&b.pads,Pad{8,21,10,6,0,2,blue},Pad{18,21,4,6,2,2,paint},
        Pad{26,21,6,6,2,2,paint},Pad{32,21,10,6,2,0,blue},
        Pad{22,6,4,36,-6,-6,IRON},Pad{22,18.5,4,2.5,0,0,PATH})
    for i in 0..<12 {
        z:= -6+0.5*f64(i)
        append(&b.pads,Pad{26+f64(i),36,1,4,z,z,blue})
    }
    // Two piers carry the beam along the outer side of the deck.
    append(&b.pads,Pad{18,25,2,2,7,7,IRON},Pad{28,25,2,2,7,7,IRON})
    b.beam={{18.5,25.5,7},{29.5,26.5,7.5}}
    return
}

Cuts :: [dynamic]f64
Tile :: struct { z:[2]f64, tint:Tint }

insert_cut :: proc(a:^Cuts,v:f64) {
    for x in a do if x==v do return
    append(a,v)
    slice.sort(a[:])
}

// Split both ends of a vertical wall at all the heights which meet
// there. Zipping the two lists avoids T junctions even on a stair.
wall_strip :: proc(mesh:^Mesh,a,b:Point,lo,hi:[2]f64,ends:[2]Cuts) {
    if lo==hi do return
    assert(lo.x<=hi.x && lo.y<=hi.y)
    p,q:=a,b
    p.z,q.z=lo.x,lo.y
    for z in ends[0] {
        if z<=p.z || z>hi.x do continue
        next:=p
        next.z=z
        face(mesh,.Ground,{p,q,next},WOOD)
        p=next
    }
    for z in ends[1] {
        if z<=q.z || z>hi.y do continue
        next:=q
        next.z=z
        face(mesh,.Ground,{p,q,next},WOOD)
        q=next
    }
    assert(p.z==hi.x && q.z==hi.y)
}

yard_origin :: proc(k:int)->Point {
    return Point{f64(k%3),f64(k/3),0}*(YARD_SIDE*METRE)
}

// A common subdivision for neighbours, including the cells on the
// other side of the material transitions. Each rectangle is also a brush.
yard_cell :: proc(a:^Yard,k:int,m:^Map)->(mesh:Mesh) {
    ox:=yard_origin(k)
    xs,ys:Cuts
    append(&xs,0,YARD_SIDE)
    append(&ys,0,YARD_SIDE)
    for &s,i in a {
        for r in s.pads {
            if i%3==k%3 {insert_cut(&xs,r.x); insert_cut(&xs,r.x+r.w)}
            if i/3==k/3 {insert_cut(&ys,r.y); insert_cut(&ys,r.y+r.d)}
        }
    }
    nx,ny:=len(xs)-1,len(ys)-1
    tiles:=make([]Tile,nx*ny)
    ends:=make([]Cuts,(nx+1)*(ny+1))
    for &e in ends do append(&e,BED*METRE)
    for j in 0..<ny do for i in 0..<nx {
        t:=&tiles[j*nx+i]
        t.tint=FIELD
        x,y:=(xs[i]+xs[i+1])/2,(ys[j]+ys[j+1])/2
        for r in a[k].pads {
            if x<r.x || x>=r.x+r.w || y<r.y || y>=r.y+r.d do continue
            for &z,l in t.z do z=rounded((r.left+(r.right-r.left)*(xs[i+l]-r.x)/r.w)*METRE)
            t.tint=r.tint
        }
        for l in 0..=1 do for h in 0..=1 do insert_cut(&ends[(j+h)*(nx+1)+i+l],t.z[l])
    }
    for j in 0..<ny do for i in 0..<nx {
        id:=j*nx+i
        t:=tiles[id]
        p:=ox+Point{xs[i]*METRE,ys[j]*METRE,t.z.x}
        q:=ox+Point{xs[i+1]*METRE,ys[j+1]*METRE,t.z.y}
        b,c:=Point{q.x,p.y,q.z},Point{p.x,q.y,p.z}
        face(&mesh,.Ground,{p,b,q,c},t.tint)
        low,high:=p,q
        low.z=BED*METRE
        high.z=max(p.z,q.z)
        if p.z==q.z {
            brush(m,low,high,.Ground)
        } else {
            n:=unit(Point{p.z-q.z,0,q.x-p.x})
            brush(m,low,high,.Ground,{{plane(m,n,dot(n,p)),0}})
        }
        bottom:=high
        bottom.z=low.z
        face(&mesh,.Ground,{low,{low.x,bottom.y,low.z},bottom,{bottom.x,low.y,low.z}},IRON)
        v:=[4]Point{p,b,q,c}
        l:=j*(nx+1)+i
        corners:=[4]int{l,l+1,l+nx+2,l+nx+1}
        across:=[4][2]f64{}
        for &pair in across do pair={BED*METRE,BED*METRE}
        if j>0 {across[0]=tiles[id-nx].z} else if k>=3 {across[0]={}}
        if i+1<nx {across[1]=tiles[id+1].z.xx} else if k%3<2 {across[1]={}}
        if j+1<ny {across[2]=tiles[id+nx].z.yx} else if k<6 {across[2]={}}
        if i>0 {across[3]=tiles[id-1].z.yy} else if k%3>0 {across[3]={}}
        for side in 0..<4 {
            next:=(side+1)%4
            hi:=[2]f64{v[side].z,v[next].z}
            lo:=across[side]
            if hi.x>lo.x || hi.y>lo.y do wall_strip(&mesh,v[side],v[next],lo,hi,{ends[corners[side]],ends[corners[next]]})
        }
    }
    if a[k].beam[1].z!=0 {
        lo,hi:=ox+a[k].beam[0]*METRE,ox+a[k].beam[1]*METRE
        box(&mesh,.Ground,lo,hi,IRON,true)
        brush(m,lo,hi,.Ground)
    }
    return
}

// Every directed edge needs exactly one reverse. Visit in file order
// so the neighbouring triangles in the rim have a stable order too.
yard_rims :: proc(meshes:^[9]Mesh)->(rims:[9]Mesh) {
    owner:map[Edge]int
    for &mesh,id in meshes {
        s:=&mesh[.Ground]
        for i:=0;i<len(s.indices);i+=3 do for j in 0..<3 {
            e:=Edge{s.vertices[s.indices[i+j]].xyz,s.vertices[s.indices[i+(j+1)%3]].xyz}
            if e in owner || e[0]==e[1] {fmt.eprintln("duplicate edge",id,e);os.exit(1)}
            owner[e]=id
        }
    }
    for &mesh,id in meshes {
        s:=&mesh[.Ground]
        for i:=0;i<len(s.indices);i+=3 {
            corners:=[3]Vertex{s.vertices[s.indices[i]],s.vertices[s.indices[i+1]],s.vertices[s.indices[i+2]]}
            seen:[9]bool
            for v,j in corners {
                e:=Edge{corners[(j+1)%3].xyz,v.xyz}
                other,ok:=owner[e]
                if !ok {fmt.eprintln("open edge",id,e);os.exit(1)}
                if other!=id && !seen[other] {
                    seen[other]=true
                    take(&rims[other],.Ground,corners[:],{0,1,2},0)
                }
            }
        }
    }
    fmt.printf("%d triangles, no open edges\n",len(owner)/3)
    return
}

yard_tree :: proc(m:^Map) {
    blocks:[2]Cell_Block
    for &b in blocks {
        b.lo,b.hi=extent(m,0,1)
        append(&b.surfaces,0)
        for _,i in m.brushes do append(&b.brushes,i32(i))
    }
    tree_nodes(m,{blocks[:],2,1,{}},0,0,2,1)
}

write_yard :: proc(folder:string) {
    span :: YARD_SIDE*METRE
    maps:=fmt.tprintf("%s/maps",folder)
    dir:=fmt.tprintf("%s/yard",maps)
    if err:=os.make_directory_all(dir);err!=nil && !os.is_dir(dir) {fmt.eprintln(err);os.exit(1)}
    write_models(folder)
    a:=layout()
    list,views:=strings.builder_make(),strings.builder_make()
    fmt.sbprintf(&list,"cells 1 size %d from 0 count 3\n",span)
    base,far:Map
    names:=[Material]string{.Metal="",.Light="",.Water="",.Clip="",.Ground="textures/boxer/floor",.Wall="",
        .Trim="",.Sky="textures/odinray_test_move/sky"}
    for name,k in names {
        if name=="" do continue
        copy(base.shaders[k].name[:],name)
        base.shaders[k].contents=1
    }
    base.shaders[.Sky].flags=0xc34
    far.shaders=base.shaders
    cells:[9]Map
    mesh:[9]Mesh
    blocks:[9]Cell_Block
    for &m,k in cells {
        m.shaders=base.shaders
        copy(m.shaders[.Wall].name[:],"textures/ground/gravel")
        copy(m.shaders[.Trim].name[:],"textures/ground/wet_earth")
        mesh[k]=yard_cell(&a,k,&m)
    }
    rims:=yard_rims(&mesh)
    starts:=strings.builder_make()
    for &m,k in cells {
        at:=yard_origin(k)
        kind:Material=.Ground
        if k==1 do kind=.Wall
        if k==2 do kind=.Trim
        // The far mesh can use the same small model as the near piece.
        s:=&mesh[k][.Ground]
        take(&blocks[k].mesh,.Ground,s.vertices[:],s.indices[:],0)
        first,count:=flush(&far,&blocks[k].mesh)
        blocks[k].lo,blocks[k].hi=at+{0,0,BED*METRE},at+{span,span,span}
        append(&blocks[k].surfaces,first)
        assert(count==1)
        flush(&m,&mesh[k])
        // Same geometry, separate material for the physics model.
        contact:=m.surfaces[0]
        contact.shader=i32(kind)
        append(&m.surfaces,contact)
        rim,n:=flush(&m,&rims[k])
        yard_tree(&m)
        model_of(&m,0,1,0,i32(len(m.brushes)))
        model_of(&m,1,1,0,0)
        model_of(&m,rim,n,0,0)
        save_cell(&m,"{}\n\x00",dir,k%3,k/3,0,&list)
        station:=&a[k]
        if station.name!="" {
            p:=at+station.start*METRE
            fmt.sbprintf(&starts,"%s %.1f %.1f %.1f 0 0\n",station.name,p.x,p.y,p.z)
            look(&views,station.name,at+station.eye*METRE,at+station.aim*METRE)
            if station.name=="bridge" do look(&views,"ledge",at+Point{24,10,0}*METRE,at+Point{24,21,2}*METRE)
        }
    }
    tree_nodes(&far,{blocks[:],3,span,{}},0,0,3,3)
    model_of(&far,0,9,0,0)
    save(&far,"{}\n\x00",fmt.tprintf("%s/far.bsp",dir))
    e :: span*3
    sky:Mesh
    box(&sky,.Sky,{-128,-128,-512},{e+128,e+128,2048},{1,1,1},true)
    flush(&base,&sky)
    for axis in 0..<2 do for side in ([2]f64{-32,e}) {
        lo,hi:=Point{-32,-32,-512},Point{e+32,e+32,2048}
        lo[axis],hi[axis]=side,side+32
        brush(&base,lo,hi,.Ground)
    }
    yard_tree(&base)
    model_of(&base,0,1,0,4)
    save(&base,start_text("Proving ground",a[0].start*METRE),fmt.tprintf("%s/yard.bsp",maps))
    for file,i in ([3]string{"list","cameras","starts"}) {
        b:=([3]^strings.Builder{&list,&views,&starts})[i]
        if err:=os.write_entire_file(fmt.tprintf("%s/yard.%s",maps,file),b.buf[:]);err!=nil {fmt.eprintln(err);os.exit(1)}
    }
}
