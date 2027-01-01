// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:slice"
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
