// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:testing"
import "../render/api"
import "move"

@(test)
figure_moves :: proc(t:^testing.T) {
    f:Figure
    go :: proc(t:^testing.T,f:^Figure,s:move.State,clip:Clip,yaw:f32=0,noclip:=false) {
        s:=s
        for _ in 0..<150 {
            animate(f,&s,yaw,noclip,10)
            for p in ([2]Pose{f.legs,f.torso}) do testing.expect(t,p.part>=0 && p.part<1 && p.index>=0 && p.index<p.clip.count && p.frame==p.clip.first+p.index)
        }
        testing.expectf(t,f.legs.clip==clip,"%v instead of %v",f.legs.clip,clip)
    }
    go(t,&f,{grounded=true},LEGS[.Idle])
    go(t,&f,{grounded=true,velocity={320,0,0}},LEGS[.Run])
    go(t,&f,{grounded=true,velocity={-160,0,0}},LEGS[.Walk])
    go(t,&f,{grounded=true,velocity={-320,0,0}},LEGS[.Back])
    testing.expect(t,abs(f.yaw)<0.1)
    go(t,&f,{grounded=true,velocity={0,320,0}},LEGS[.Run])
    testing.expect(t,abs(f.yaw-45)<0.1)
    go(t,&f,{velocity={300,0,200}},LEGS[.Jump])
    testing.expect(t,f.legs.old==f.legs.frame && f.legs.index==5) // stays in its last frame
    go(t,&f,{grounded=true,crouch=true},LEGS[.Crouch])
    go(t,&f,{},LEGS[.Swim],0,true)
    // Standing, the legs stay for a small turn and follow a large one, also across 180 degrees.
    f.yaw,f.turning=170,false
    go(t,&f,{grounded=true},LEGS[.Idle],-160)
    testing.expect(t,f.yaw==170)
    go(t,&f,{grounded=true},LEGS[.Idle],-100)
    testing.expect(t,abs(f.yaw-260)<2.1 && !f.turning)

    parent:=api.Entity{origin={10,0,0},axis=move.axes(90,0)}
    e:=api.Entity{axis=move.axes(0,0)}
    on_tag(&e,&parent,{origin={5,0,3},axis=move.axes(0,0)})
    testing.expect(t,move.length(e.origin-{10,5,3})<0.001 && move.length(e.axis[0]-{0,1,0})<0.001)
}
