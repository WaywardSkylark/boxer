// SPDX-License-Identifier: GPL-2.0-or-later
// A made-up world of any size for stress tests: flat ground, a road along and one across in every cell, four
// blocks between them, and in the middle one crossing of two decks. Every area of 8 x 8 cells is the same file
// but that one and those cut short at the edge, so 45 km take as much of the disk as 1 km. See README.md.
package main

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "../../src/files/pack"
import bsp "../../src/lib/bsp/q3bsp"

WIDE :: f64(SPAN*CELL) // of a cell
ROAD :: 192.0 // half its width, so 12 m
DECKS :: [2]f64{224,448} // how high the two lie: 7 and 14 m
TAR :: Tint{0.3,0.3,0.32}

// A name of its own for each way an area can look.
Kind :: struct { w,h:int, decks:bool }

// What stands in the cell, counted from its corner.
wide_cell :: proc(m:^Map,mesh:^Mesh,k:int,decks,far:bool) {
    from:=i32(len(m.brushes))
    defer if far { resize(&m.brushes,int(from)) }
    solid_box :: proc(m:^Map,mesh:^Mesh,kind:Material,lo,hi:Point,tint:Tint) {
        box(mesh,kind,lo,hi,tint,true)
        _=brush(m,lo,hi,kind)
    }
    _=brush(m,{0,0,-64},{WIDE,WIDE,0},.Ground)
    lines:=[6]f64{0,WIDE/4,WIDE/2-ROAD,WIDE/2+ROAD,WIDE*3/4,WIDE}
    for y0,j in lines[:5] do for x0,i in lines[:5] {
        x1,y1:=lines[i+1],lines[j+1]
        face(mesh,.Ground,{{x0,y0,0},{x1,y0,0},{x1,y1,0},{x0,y1,0}},i==2 || j==2 ? TAR : GRASS)
    }
    for c in 0..<4 {
        at:=Point{WIDE/4+f64(c&1)*WIDE/2,WIDE/4+f64(c>>1)*WIDE/2,0}
        half:=300+f64((k*7+c*3)%5)*60
        solid_box(m,mesh,.Wall,at-{half,half,0},at+{half,half,256+f64((k*5+c*11)%9)*160},GREY*(0.8+f64((k+c)%4)*0.1))
    }
    if !decks do return
    // One deck along each road, the second over the first, both open at their ends.
    for z,axis in DECKS {
        lo,hi:=Point{0,0,z-32},Point{WIDE,WIDE,z}
        lo[1-axis],hi[1-axis]=WIDE/2-ROAD,WIDE/2+ROAD
        solid_box(m,mesh,.Trim,lo,hi,STREET)
        for p in ([2]f64{WIDE/8,WIDE*7/8}) {
            at:=Point{WIDE/2,WIDE/2,0}
            at[axis]=p
            solid_box(m,mesh,.Wall,at-{48,48,0},at+{48,48,z-32},GREY)
        }
    }
}

// One block, one leaf.
wide_block :: proc(m:^Map,mesh:^Mesh)->(b:Cell_Block) {
    first,count:=flush(m,mesh)
    for i in first..<first+count do append(&b.surfaces,i)
    b.lo,b.hi=extent(m,first,count)
    return
}

wide_area :: proc(path:string,shaders:^[Material]bsp.Shader,kind:Kind)->(far_bytes,vertices,indices,surfaces,largest:int) {
    inside:=strings.builder_make()
    members:=make([dynamic]pack.Member)
    append(&members,pack.Member{},pack.Member{})
    far:=new(Map)
    far.shaders=shaders^
    leaves:=make([]Cell_Block,AREA*AREA)
    for k in 0..<AREA*AREA {
        x,y:=k%AREA,k/AREA
        if x>=kind.w || y>=kind.h do continue
        decks:=kind.decks && x==0 && y==0
        mesh:Mesh
        m:=new(Map)
        m.shaders=shaders^
        wide_cell(m,&mesh,k,decks,false)
        one:=[1]Cell_Block{wide_block(m,&mesh)}
        for i in 0..<len(m.brushes) do append(&one[0].brushes,i32(i))
        // The loader wants a tree, so both sides of one plane are this leaf's.
        both:=[2]Cell_Block{one[0],one[0]}
        tree_nodes(m,{both[:],2,WIDE/2,{}},0,0,2,1)
        model_of(m,0,i32(len(m.surfaces)),0,i32(len(m.brushes)))
        bytes:=file_of(m,"{}\x00")
        largest=max(largest,len(bytes))
        fmt.sbprintf(&inside,"%d %d file %d planes %d brushes %d vertices %d indices %d\n",x,y,len(bytes),len(m.planes),len(m.brushes),len(m.vertices),len(m.indices))
        append(&members,pack.Member{fmt.aprintf("%d_%d.bsp",x,y),bytes})

        wide_cell(far,&mesh,k,decks,true)
        for &s in mesh do for &v in s.vertices { v.xyz.x+=f32(f64(x)*WIDE); v.xyz.y+=f32(f64(y)*WIDE) }
        leaves[k]=wide_block(far,&mesh)
    }
    for &b in leaves do if len(b.surfaces)==0 do b.lo,b.hi={},{}
    tree_nodes(far,{leaves,AREA,WIDE,{}},0,0,AREA,AREA)
    model_of(far,0,i32(len(far.surfaces)),0,0)
    data:=file_of(far,"{}\x00")
    members[0],members[1]={"list",inside.buf[:]},{"far.bsp",data}
    if !pack.write(path,members[:]) { fmt.eprintln("cannot write",path); os.exit(1) }
    return len(data),len(far.vertices),len(far.indices),len(far.leaf_surfaces),largest
}

write_wide :: proc(folder:string,count:int,shaders:^[Material]bsp.Shader) {
    arena:virtual.Arena
    if virtual.arena_init_growing(&arena)!=nil do os.exit(1)
    context.allocator=virtual.arena_allocator(&arena)
    name:=fmt.aprintf("wide_%d",count)
    cells:=fmt.aprintf("%s/maps/%s",folder,name)
    if !os.is_directory(cells) && os.make_directory(cells)!=nil { fmt.eprintln("cannot make",cells); os.exit(1) }
    from:= -(count/2)/AREA*AREA // the cell with the world's middle in its corner is the first of an area
    wide:=(count+AREA-1)/AREA
    Written :: struct { path:string, n:[5]int, names:int }
    known:map[Kind]Written
    lines:=strings.builder_make()
    most,far_most,files,bytes:=0,0,0,i64(0)
    for b in 0..<wide do for a in 0..<wide {
        kind:=Kind{min(AREA,count-a*AREA),min(AREA,count-b*AREA),a== -from/AREA && b== -from/AREA}
        path:=fmt.aprintf("%s/%d_%d.pk3",cells,a,b)
        w,ok:=known[kind]
        if os.exists(path) && os.remove(path)!=nil { fmt.eprintln("cannot write",path); os.exit(1) }
        // Windows allows 1,023 names for one file.
        if !ok || w.names==1000 {
            w.path,w.names=path,0
            files+=1
            w.n[0],w.n[1],w.n[2],w.n[3],w.n[4]=wide_area(path,shaders,kind)
            info,_:=os.stat(path,context.allocator)
            bytes+=info.size
        } else if os.link(w.path,path)!=nil { fmt.eprintln("cannot link",path); os.exit(1) }
        w.names+=1
        known[kind]=w
        most,far_most=max(most,w.n[4]),max(far_most,w.n[0])
        fmt.sbprintf(&lines,"%d %d file %d vertices %d indices %d surfaces %d\n",a,b,w.n[0],w.n[1],w.n[2],w.n[3])
    }
    list:=fmt.aprintf("cells 2 size %d from %d count %d step 8 file %d ground 0 rim 0 things 0 all 0 far %d\n%s",
        int(WIDE),from,count,most,far_most,string(lines.buf[:]))

    // The base goes along with the centre: only the sky, over 4 km to each side of it.
    base:=new(Map)
    base.shaders=shaders^
    mesh:Mesh
    E,LOW,HIGH :: 131072.0,-1024.0,16384.0
    box(&mesh,.Sky,{-E,-E,LOW},{E,E,HIGH},{1,1,1})
    // Seen from inside.
    for s in mesh do for k:=0;k<len(s.indices);k+=3 do s.indices[k+1],s.indices[k+2]=s.indices[k+2],s.indices[k+1]
    half:=wide_block(base,&mesh)
    halves:=[2]Cell_Block{half,half}
    tree_nodes(base,{halves[:],2,E,{-E,-E}},0,0,2,1)
    model_of(base,0,i32(len(base.surfaces)),0,0)
    _=save(base,start_text("Wide test world",{WIDE/2,WIDE/2,0},"\"boxerMist\" \"3200 48000 6400\"\n"),fmt.aprintf("%s/maps/%s.bsp",folder,name))

    // Along the road from one edge through the middle to the other.
    views:=strings.builder_make()
    for x in ([2]f64{f64(from)+0.5,f64(from+count)-0.5}) do look(&views,"path",{x*WIDE,WIDE/2,0},{x*WIDE+1,WIDE/2,0})
    for file in ([2][2]string{{fmt.aprintf("%s/maps/%s.list",folder,name),list},{fmt.aprintf("%s/maps/%s.cameras",folder,name),string(views.buf[:])}}) {
        if os.write_entire_file(file[0],transmute([]byte)file[1])!=nil { fmt.eprintln("cannot write",file[0]); os.exit(1) }
    }
    fmt.printf("%s: %d x %d cells, %.1f km across; %d areas in %d files of %.1f MB together, and a list of %d bytes\n",
        name,count,count,f64(count)*WIDE/32000,wide*wide,files,f64(bytes)/(1<<20),len(list))
}
