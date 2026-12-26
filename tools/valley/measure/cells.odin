// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "../../../src/core"
import "../../../src/play"
import "../../../src/own/move"
import "../../../src/render"
import "../../../src/render/api"
import ms "../../../src/render/mapscene"

// Isolate terrain from the loaded map. Draw both sides so a reverse slope
// and the two sides of the vertical skirts are visible from either camera.
patch :: proc(mat:api.Handle, points:[]ms.Vec, color:[4]byte)->render.Cell_Mesh {
    mesh:=render.Cell_Mesh{
        vertices=make([]ms.Draw_Vertex,len(points),context.temp_allocator),
        indices=make([]u32,12*(len(points)/2-1),context.temp_allocator),
        parts=make([]render.Cell_Part,1,context.temp_allocator),
    }
    for p,i in points do mesh.vertices[i]={pos=p,color=color}
    for i in 0..<len(mesh.indices)/12 {
        for n,j in ([12]u32{0,1,2,2,1,3,2,1,0,3,1,2}) do mesh.indices[i*12+j]=u32(2*i)+n
    }
    mesh.parts[0]={0,u32(len(mesh.indices)),mat}
    return mesh
}

cell_frame :: proc(p:^play.Program,eye:ms.Vec,pitch:f32)->core.Kind {
    d:=p.display
    ms.begin_frame(&d.scene,0)
    ref:=api.Refdef{view_origin=eye,view_axis=move.axes(0,pitch),fov_x=90,fov_y=59}
    c:=ms.view_camera(&ref,4,d.scene.scene.reverse_depth)
    append(&d.scene.scene.spans,ms.Span{camera=c,width=WIDTH,height=HEIGHT,clear_depth=true,world_view=true})
    _=render.game_frame(&d.gpu,&d.scene) or_return
    return .None
}

cell_check :: proc(p:^play.Program,folder:string)->core.Kind {
    d:=p.display
    gpu:=&d.gpu
    mat:=ms.register_material(&d.scene,"$whiteimage",-3,true) or_return
    start_gpu(p,false) or_return
    store:=&gpu.level.cells
    // At 65,000 units the farther plate is one eighth of a unit behind
    // the nearer one. Submit it last so equal-depth tests visibly fail.
    front:=patch(mat,[]ms.Vec{{65000,-8000,-8000},{65000,8000,-8000},{65000,-8000,8000},{65000,8000,8000}},{0,255,0,255})
    back:=patch(mat,[]ms.Vec{{65000.125,-8000,-8000},{65000.125,8000,-8000},{65000.125,-8000,8000},{65000.125,8000,8000}},{255,0,0,255})
    store.budget=72
    partial,err:=render.add_cell(gpu,front)
    assert(err==.Ok)
    cell_frame(p,{},0) or_return
    assert(store.last_bytes==72 && !render.cell_ready(gpu,partial))
    assert(render.remove_cell(gpu,partial))
    store.budget=0
    for i in 0..<50 {
        a,left:=render.add_cell(gpu,front)
        b,right:=render.add_cell(gpu,back)
        assert(left==.Ok && right==.Ok && !render.show_cell(gpu,a,true))
        cell_frame(p,{},0) or_return
        assert(render.show_cell(gpu,a,true) && render.show_cell(gpu,b,true))
        cell_frame(p,{f32(i)*0.125,0,0},0) or_return
        pixels:=cast([^][4]byte)gpu.target.readback.mapped
        assert(pixels[HEIGHT/2*WIDTH+WIDTH/2][1]>200)
        assert(render.remove_cell(gpu,a) && render.remove_cell(gpu,b))
        assert(len(store.pages)==1)
    }
    for _ in 0..<render.FRAME_COUNT do cell_frame(p,{},0) or_return
    assert(len(store.slots)==0)
    fmt.println("50 replacements, 1 page, 0 remaining slots, 50 depth passes at 65000, format",gpu.depth_format)

    // Border at x=256. The higher patch's skirt covers a 12-unit step.
    near:=patch(mat,[]ms.Vec{{32,-512,0},{32,512,0},{256,-512,0},{256,512,0},{256,-512,-36},{256,512,-36}},{120,150,90,255})
    far:=patch(mat,[]ms.Vec{{256,-512,-36},{256,512,-36},{256,-512,12},{256,512,12},{1024,-512,12},{1024,512,12}},{100,125,80,255})
    a,e1:=render.add_cell(gpu,near)
    b,e2:=render.add_cell(gpu,far)
    assert(e1==.Ok && e2==.Ok)
    cell_frame(p,{},0) or_return
    assert(render.show_cell(gpu,a,true) && render.show_cell(gpu,b,true))
    for name,i in ([2]string{"road","ridge"}) {
        height:=f32(i==0 ? 32 : 196)
        pitch:=f32(i==0 ? 6 : 37)
        cell_frame(p,{0,0,height},pitch) or_return
        pixels:=cast([^][4]byte)gpu.target.readback.mapped
        for y in 430..<475 do for x in 100..<1500 do assert(pixels[y*WIDTH+x][1]>50)
        render.save_png(gpu,fmt.tprintf("%s/seam-%s.png",folder,name)) or_return
    }
    assert(render.remove_cell(gpu,a) && render.remove_cell(gpu,b))
    return .None
}
