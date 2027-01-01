// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:slice"
import "core:time"
import "../../../src/console"
import "../../../src/core"
import "../../../src/own/move"
import "../../../src/play"
import "../../../src/render"
import ms "../../../src/render/mapscene"

PLACES :: 200

// At 200 places along the road the eye turns round and looks up and down. Each picture is drawn with what lies outside
// the view left out and once more with everything, and both have to be the same in every dot.
cull :: proc(p:^play.Program,views:[]View)->core.Kind {
    path:[dynamic]move.Vec
    defer delete(path)
    for v in views do if v.name=="path" do append(&path,v.eye)
    s,scene,target:=&p.own.session,&p.display.scene.scene,&p.display.gpu.target
    first:=make([][4]byte,WIDTH*HEIGHT)
    defer delete(first)
    sums:[2][ms.Culled]ms.Tally
    different,places:=0,0
    for k in 0..<PLACES {
        at,_:=on_road(path[:],f32(k)*640) or_break
        places+=1
        s.player=move.State{pos=at+{0,0,30}}
        s.yaw,s.pitch=f32(k*77%360),f32(k*13%60-30)
        settle(p) or_return
        for all in 0..<2 {
            _=console.set(&p.shell.console,"r_nocull",all==1 ? "1" : "0",.Engine) or_return
            picture(p,{eye=s.player.pos+{0,0,26},yaw=s.yaw,pitch=s.pitch},false) or_return
            _=render.game_frame(&p.display.gpu,&p.display.scene) or_return
            for t,kind in scene.tally { sums[all][kind].tested+=t.tested; sums[all][kind].drawn+=t.drawn }
            now:=(cast([^][4]byte)target.readback.mapped)[:WIDTH*HEIGHT]
            if all==0 { copy(first,now); continue }
            if slice.equal(first,now) do continue
            different+=1
            dots:=0
            for d,i in now do dots+=int(d!=first[i])
            fmt.printf("place %d: %d dots differ\n",k,dots)
        }
        free_all(context.temp_allocator)
    }
    for sum,all in sums {
        fmt.printf("%s:",all==0 ? "left out" : "everything")
        for t,kind in sum do fmt.printf("  %v %d tested, %d drawn",kind,t.tested/max(places,1),t.drawn/max(places,1))
        fmt.println(" in a picture")
    }
    fmt.printf("%d places, %d pictures differ\n",places,different)
    // A check that saw nothing proves nothing.
    saved:=sums[0][.Cells].drawn<sums[1][.Cells].drawn && sums[0][.Cells].drawn>0
    if different>0 || places<PLACES || !saved do os.exit(1)
    return .None
}

COSTLY :: 40 // places
EACH :: 15 // pictures at each

// What a picture costs at places all along the road, with what lies outside the view left out or, with `all`, drawn too.
cost :: proc(p:^play.Program,views:[]View,all:bool)->core.Kind {
    path:[dynamic]move.Vec
    defer delete(path)
    for v in views do if v.name=="path" do append(&path,v.eye)
    _=console.set(&p.shell.console,"r_nocull",all ? "1" : "0",.Engine) or_return
    gpu:=&p.display.gpu
    times:[Phase][dynamic]f64
    defer for t in times do delete(t)
    cells:=0
    from:=time.tick_now()
    // The card raises its clock only once it has had work for a while.
    for k:=0;k<COSTLY || milliseconds(from)<3000;k+=1 {
        if k==COSTLY { k=0; for &t in times do clear(&t) }
        at,_:=on_road(path[:],f32(k)*3200) or_break
        v:=View{eye=at+{0,0,56},yaw=f32(k*77%360)}
        p.own.session.player=move.State{pos=at+{0,0,30}}
        settle(p) or_return
        for n in 0..<EACH+2 {
            t:=picture(p,v,true) or_return
            if n>=2 do for phase in Phase do append(&times[phase],t[phase])
        }
        held:=0
        for page in gpu.level.cells.pages do if page.buffer.handle!=0 do held+=page.size
        cells=max(cells,held)
        free_all(context.temp_allocator)
    }
    fmt.println(string(cstring(&gpu.properties.deviceName[0])),WIDTH,"x",HEIGHT,all ? "everything drawn" : "left out what is outside the view")
    for phase in Phase do percentiles(fmt.tprint(phase),times[phase][:])
    images,target:=0,0
    for b in gpu.images do images+=int(b.size)
    for b in gpu.target.arena do target+=int(b.size)
    fmt.printf("MB on the card: cells at most %.0f, pictures %.0f, the screen %.0f; without small buffers\n",megabytes(cells),megabytes(images),megabytes(target))
    return .None
}
