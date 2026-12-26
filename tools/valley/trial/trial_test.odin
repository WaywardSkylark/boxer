// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:testing"
import "../../../src/lib/physics"

@(test)
dimensions :: proc(t:^testing.T) {
    Case :: struct { c:Course, n:int, x,y,z:f32, gap:bool }
    for v in ([]Case{
        {.Up,45,7,0,1,false}, {.Down,45,7,0,-1,false}, {.Across,45,1,1,1,false},
        {.StepUp,5,7,0,0.05,false}, {.StepDown,5,7,0,-0.05,false},
        {.Gap,50,6.25,0,0,true}, {.Gap,50,6.6,0,0,false},
    }) {
        g:=track(v.c,v.n)
        defer check(physics.delete_ground(g)==.None,"free ground")
        w:physics.World
        check(physics.init(&w,{metre=M})==.None,"world")
        defer physics.destroy(&w)
        check(physics.lend_mesh(&w,1,g)==.None,"ground")
        shapes:=[1]physics.Shape{{solid=physics.Mesh{1},place=physics.HERE}}
        _,err:=physics.create(&w,{number=1,kind=.Fixed,place=physics.HERE,shapes=shapes[:]})
        testing.expect(t,err==.None)
        hit,ok:=physics.sweep(&w,physics.Sphere{0.01*M},{at={v.x*M,v.y*M,2*M},turn=1},{0,0,-4*M})
        testing.expectf(t,ok!=v.gap && (!ok || abs(hit.at.z/M-v.z)<0.02),"%v %v %v",v.c,ok,hit.at)
    }
}

@(test)
same_ride :: proc(t:^testing.T) {
    g:=track(.Standing,50)
    defer check(physics.delete_ground(g)==.None,"free ground")
    a:=run(g,.Standing,50,0.8,0)
    b:=run(g,.Standing,50,0.8,0)
    testing.expect(t,a==b && a.steps==6*HZ && a.watts>0 && a.lean>0)
}

@(test)
stores_and_stop :: proc(t:^testing.T) {
    g:=track(.Empty,10)
    defer check(physics.delete_ground(g)==.None,"free ground")
    for c in ([3]Course{.Full,.Empty,.Preload}) {
        r:=run(g,c,10,0.8,0)
        testing.expectf(t,r.release>0 && r.stop>0 && r.approach>0,"%v did not reach release",c)
        if c==.Full {
            testing.expect(t,r.tank_start>100000)
        } else {
            testing.expect(t,r.tank_start==0 && r.tank_end==0)
        }
        testing.expect(t,abs(r.spring_start-(c==.Preload ? 150 : 0))<0.001)
    }
}
