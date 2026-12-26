// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math/rand"
import "core:testing"
import w "../world"
import "move"

// Asking only the objects near the path must give exactly what asking all of them gives.
@(test)
near_objects :: proc(t:^testing.T) {
    rand.reset(0x2612)
    between :: proc(a,b:f32)->f32 { return rand.float32_range(a,b) }
    COUNT :: 60
    planes:[dynamic]w.Plane
    sides:[dynamic]w.Side
    brushes:[dynamic]w.Brush
    models:[dynamic]w.Model
    defer { delete(planes); delete(sides); delete(brushes); delete(models) }
    reserve(&sides,(COUNT+1)*14)
    append(&planes,w.plane_of({1,0,0},0))
    append(&models,w.Model{})
    shaders:=[1]w.Shader{{contents=1}}
    for i in 0..<COUNT {
        // One or two boxes for each object, the first with a slope; every fifth is water.
        first:=i32(len(brushes))
        for k in 0..=i%2 {
            lo:=move.Vec{between(-90,0),between(-90,0),between(-90,0)}
            hi:=lo+move.Vec{between(1,120),between(1,120),between(1,120)}
            start:=len(sides)
            for axis in 0..<3 {
                n:move.Vec
                n[axis]= -1
                append(&sides,w.Side{plane=i32(len(planes))},w.Side{plane=i32(len(planes)+1)})
                append(&planes,w.plane_of(n,-lo[axis]),w.plane_of(-n,hi[axis]))
            }
            if k==0 {
                append(&sides,w.Side{plane=i32(len(planes))})
                append(&planes,w.plane_of({0.6,0,0.8},(lo.x+hi.x)*0.3+hi.z*0.8))
            }
            append(&brushes,w.Brush{bounds={lo,hi},sides=sides[start:],contents=i%5==0 ? 32 : 1})
        }
        append(&models,w.Model{first_brush=first,brushes=i32(len(brushes))-first})
    }
    nodes:=[1]w.Node{{plane=0,children={-1,-1}}}
    leaves:[1]w.Leaf
    world:=w.World{shaders=shaders[:],planes=planes[:],sides=sides[:],brushes=brushes[:],models=models[:],nodes=nodes[:],leaves=leaves[:]}

    for offset in ([2]f32{0,30000}) {
        objects:[COUNT]Brush
        for &b,i in objects {
            b.index=i+1
            b.entity.origin={offset+between(-600,600),between(-600,600),between(-200,200)}
            b.bounds=reach(&world,b.index,b.entity.origin)
        }
        space:=Space{world=&world,brushes=objects[:]}
        all:=objects
        for &b in all do b.bounds={min(f32),max(f32)}
        every:=Space{world=&world,brushes=all[:]}
        hits,wet:=0,0
        for i in 0..<20000 {
            start:=move.Vec{offset+between(-700,700),between(-700,700),between(-300,300)}
            end:=start
            // Standing still, one axis, a step, or far across everything.
            switch i%4 {
            case 1: end.z-=0.25
            case 2: end+={between(-20,20),between(-20,20),between(-20,20)}
            case 3: end+={between(-900,900),between(-900,900),between(-300,300)}
            }
            lo,hi:=move.Vec{-15,-15,-24},move.Vec{15,15,32}
            if i%7==0 do lo,hi={},{}
            a,b:=trace(&space,start,end,lo,hi),trace(&every,start,end,lo,hi)
            if !testing.expect_value(t,a,b) do return
            hits+=int(a.fraction<1 || a.solid)
            c,d:=contents(&space,start),contents(&every,start)
            if !testing.expect_value(t,c,d) do return
            wet+=int(c==32)
        }
        testing.expect(t,hits>1000 && wet>50)
    }
}

// The camera stays behind the player, and in front of a wall that is nearer.
@(test)
camera_behind :: proc(t:^testing.T) {
    planes:=[6]w.Plane{w.plane_of({-1,0,0},60),w.plane_of({1,0,0},-50),w.plane_of({0,-1,0},500),w.plane_of({0,1,0},500),
        w.plane_of({0,0,-1},500),w.plane_of({0,0,1},500)}
    sides:[6]w.Side
    for &s,i in sides do s.plane=i32(i)
    brushes:=[1]w.Brush{{bounds={{-60,-500,-500},{-50,500,500}},sides=sides[:],contents=1}}
    models:=[2]w.Model{{},{brushes=1}}
    shaders:=[1]w.Shader{{contents=1}}
    nodes:=[1]w.Node{{plane=0,children={-1,-1}}}
    leaves:[1]w.Leaf
    world:=w.World{shaders=shaders[:],planes=planes[:],sides=sides[:],brushes=brushes[:],models=models[:],nodes=nodes[:],leaves=leaves[:]}
    space:=Space{world=&world}
    testing.expect_value(t,behind(&space,{},move.axes(0,0)).x,-110)
    walls:=[1]Brush{{index=1,bounds={{-60,-500,-500},{-50,500,500}}}}
    space.brushes=walls[:]
    at:=behind(&space,{},move.axes(0,0)).x
    testing.expectf(t,at>= -45 && at< -40,"%v",at)
    testing.expect_value(t,behind(&space,{},move.axes(180,0)).x>100,true)
}
