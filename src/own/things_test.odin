// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math"
import "core:math/rand"
import "core:testing"
import "../lib/physics"
import "../lib/ecs"
import "../things"
import "../things/flat"
import "move"

// Level ground at 0 with a wall and a step, asked like a map: a trace ends 1/8 unit before it.
@(private="file")
bare :: proc(start,end,mins,maxs:move.Vec)->move.Hit {
    t:=move.Hit{fraction=1,end=end}
    boxes:=[?][2]move.Vec{{{-9999,-9999,-99},{9999,9999,0}},{{900,-9999,0},{999,9999,400}},{{500,300,0},{800,700,16}}}
    for b in boxes {
        lo,hi:=b[0]-maxs,b[1]-mins
        enter,leave:=f32(-1),f32(1)
        normal:move.Vec
        out:=false
        for axis in 0..<3 do for side in 0..<2 {
            n:=side==0 ? f32(-1) : f32(1)
            d1:=side==0 ? lo[axis]-start[axis] : start[axis]-hi[axis]
            d2:=side==0 ? lo[axis]-end[axis] : end[axis]-hi[axis]
            if d1>0 do out=true
            if d1>0 && d2>=min(d1,0.125) { enter=2; continue }
            if d1<=0 && d2<=0 do continue
            if d1>d2 {
                f:=max((d1-0.125)/(d1-d2),0)
                if f>enter { enter=f; normal={}; normal[axis]=n }
            } else { leave=min(leave,(d1+0.125)/(d1-d2)) }
        }
        if !out do return {solid=true,end=start}
        if enter<leave && enter>-1 && enter<t.fraction do t={fraction=enter,end=start+(end-start)*enter,normal=normal}
    }
    return t
}
@(private="file")
bare_space :: proc()->move.Space {
    return {trace=proc(_:rawptr,a,b,lo,hi:move.Vec)->move.Hit { return bare(a,b,lo,hi) }}
}
@(private="file")
with_things :: proc(o:^Things)->move.Space {
    return {data=o,trace=proc(data:rawptr,a,b,lo,hi:move.Vec)->move.Hit { return trace_things(cast(^Things)data,a,b,lo,hi,bare(a,b,lo,hi)) }}
}

@(private="file")
Yard :: struct { w:things.World, ground:physics.Ground, o:Things, s:move.State }
@(private="file")
open :: proc(t:^testing.T,y:^Yard,text:string) {
    testing.expect_value(t,things.init(&y.w,{size=flat.SIZE,high={0,0},floor=-1000}),things.Error.None)
    y.ground=flat.ground({0,0},16)
    starts,_,err:=things.parse(text,{0,0},flat.SIZE,context.temp_allocator)
    testing.expect_value(t,err,things.Error.None)
    testing.expect_value(t,things.enter(&y.w,{0,0},y.ground,starts),things.Error.None)
    testing.expect_value(t,things.set_active(&y.w,{0,0},true),things.Error.None)
    y.o.world=&y.w
    y.s={pos={200,200,24.125}}
}
@(private="file")
close :: proc(y:^Yard) { things.destroy(&y.w); physics.delete_ground(y.ground) }
@(private="file")
tick :: proc(t:^testing.T,y:^Yard,input:move.Input) {
    carry(&y.o,&y.s,with_things(&y.o))
    y.s=move.advance(y.s,input,with_things(&y.o))
    testing.expect_value(t,after(&y.o,&y.s,input),things.Error.None)
}
@(private="file")
place :: proc(y:^Yard,number:u32)->move.Vec {
    h,_:=ecs.find(&y.w.objects,{0x80008000,number})
    p,_:=ecs.get(&y.w.objects,h,y.w.place)
    return p.at
}

// A walk through the yard with turns, jumps and crouching, once without things and once with some that are out of reach.
@(test)
walk_unchanged :: proc(t:^testing.T) {
    y:Yard
    open(t,&y,`
        { "classname" "thing" "what" "crate" "number" "1" "origin" "3000 3000 16" }
        { "classname" "thing" "what" "lift" "number" "2" "origin" "3500 3000 4" "to" "3500 3000 300" "travel" "4" "loops" "1" }`)
    defer close(&y)
    rand.reset(0x2612)
    other:=y.s
    input:=move.Input{}
    times:=[?]int{8,16,17,7,33}
    jumped,fast,walls:=0,f32(0),0
    for i in 0..<20000 {
        if i%16==0 {
            home:=rand.int_max(3)==0
            input.axes={rand.int_max(4)==0 ? 0 : 127,f32(rand.int_max(3)-1)*127,f32(rand.int_max(3)-1)*127}
            input.yaw=home ? 225 : input.yaw+rand.float32_range(-30,30)
            if y.s.pos.x<100 || y.s.pos.y<100 do input.yaw=45
        }
        input.yaw+=0.5
        input.ms=times[i%5]
        tick(t,&y,input)
        other=move.advance(other,input,bare_space())
        if y.s!=other {
            testing.expectf(t,false,"step %v: %v, not %v",i,y.s,other)
            return
        }
        jumped+=int(!y.s.grounded)
        walls+=int(y.s.pos.x>880)
        fast=max(fast,move.length({y.s.velocity.x,y.s.velocity.y,0}))
    }
    testing.expectf(t,jumped>2000 && fast>400 && walls>50 && y.s.pos.x<2500,"%v in the air, %v fast, %v at the wall",jumped,fast,walls)
}

@(test)
push_and_climb :: proc(t:^testing.T) {
    y:Yard
    open(t,&y,`
        { "classname" "thing" "what" "crate" "number" "1" "origin" "300 200 16" }
        { "classname" "thing" "what" "post" "number" "2" "origin" "200 400 32" }`)
    defer close(&y)
    // Walks into the crate and pushes it along, never into it.
    for _ in 0..<120 {
        tick(t,&y,{ms=16,axes={127,0,0}})
        gap:=place(&y,1).x-y.s.pos.x
        testing.expectf(t,gap>30,"%v",gap)
    }
    testing.expectf(t,place(&y,1).x>360 && abs(place(&y,1).z-16)<2,"%v",place(&y,1))
    // Dropped onto it, the player stands there, jumps, and it stays.
    for _ in 0..<60 do tick(t,&y,{ms=16})
    at:=place(&y,1)
    y.s={pos=at+{0,0,60}}
    for i in 0..<100 do tick(t,&y,{ms=16,axes={0,0,i==50 ? 127 : 0}})
    for _ in 0..<100 do tick(t,&y,{ms=16})
    testing.expectf(t,y.s.grounded && y.s.pos.z>55 && y.s.pos.z<58 && move.length(place(&y,1)-at)<1,"%v on %v",y.s,place(&y,1))
    // A post stops the player.
    y.s={pos={200,300,24.125}}
    y.o.under=0
    for _ in 0..<100 do tick(t,&y,{ms=16,yaw=90,axes={127,0,0}})
    testing.expectf(t,y.s.pos.y>375 && y.s.pos.y<382,"%v",y.s.pos)
    testing.expect_value(t,y.w.lost,0)
}

// Up and down on a lift at several picture rates, without leaving it.
@(test)
ride_a_lift :: proc(t:^testing.T) {
    for ms in ([?]int{4,7,16,33,50}) {
        y:Yard
        open(t,&y,`{ "classname" "thing" "what" "lift" "number" "1" "origin" "2000 1000 4" "to" "2300 1000 304" "travel" "5" "loops" "1" }`)
        y.s={pos={2000,1000,32.125}}
        high,late:=f32(0),0
        for i in 0..<20000/ms {
            tick(t,&y,{ms=ms})
            lift:=place(&y,1)
            high=max(high,y.s.pos.z)
            off:=y.s.pos-lift
            if i>10 && (abs(off.x)>8 || abs(off.y)>1 || off.z<20 || off.z>45) do late+=1
        }
        testing.expectf(t,late==0 && high>320,"%v ms: %v times off, highest %v, at the end %v on %v",ms,late,high,y.s.pos,place(&y,1))
        close(&y)
    }
}

// A crate that falls on the player lies beside them, and doesn't hold them.
@(test)
hit_by_a_crate :: proc(t:^testing.T) {
    y:Yard
    open(t,&y,`{ "classname" "thing" "what" "crate" "number" "1" "origin" "205 203 200" "settle" "1" }`)
    defer close(&y)
    for _ in 0..<300 do tick(t,&y,{ms=16})
    crate:=place(&y,1)
    testing.expectf(t,max(abs(crate.x-y.s.pos.x),abs(crate.y-y.s.pos.y))>20 || crate.z>60,"%v, player %v",crate,y.s.pos)
    from:=y.s.pos
    for _ in 0..<100 do tick(t,&y,{ms=16,yaw=200,axes={127,0,0}})
    testing.expectf(t,move.length(y.s.pos-from)>200,"%v from %v",y.s.pos,from)
    // Set down somewhere else, the player doesn't sweep along what lies between, also when it is awake.
    before:=place(&y,1)
    for side in ([?]f32{-31.5,70,31.5,-70}) {
        at:=place(&y,1)
        h,_:=ecs.find(&y.w.objects,{0x80008000,1})
        body,_:=ecs.get(&y.w.objects,h,y.w.body)
        physics.set_motion(&y.w.bodies,body.handle,{0,0,20},0)
        y.s={pos={at.x+side,at.y,24.125}}
        for _ in 0..<10 do tick(t,&y,{ms=16})
    }
    for _ in 0..<60 do tick(t,&y,{ms=16})
    testing.expectf(t,move.length(place(&y,1)-before)<20,"%v, before %v",place(&y,1),before)
    // Flying, the player touches nothing.
    before=place(&y,1)
    y.s.pos=before
    for _ in 0..<30 do tick(t,&y,{ms=16,noclip=true})
    testing.expect_value(t,place(&y,1),before)
}

// Grouped by model with nothing left out, and a moving thing between its steps.
@(test)
list_for_the_picture :: proc(t:^testing.T) {
    y:Yard
    open(t,&y,`{ "classname" "thing" "what" "crate" "number" "1" "origin" "300 200 500" "settle" "1" }
        { "classname" "thing" "what" "lift" "number" "2" "origin" "2000 1000 4" "to" "2000 1000 300" "travel" "7" "loops" "1" }
        { "classname" "thing" "what" "barrel" "number" "3" "origin" "600 200 16" }
        { "classname" "thing" "what" "crate" "number" "4" "origin" "900 200 16" }`)
    defer close(&y)
    l:Things_Look
    defer { delete(l.places); delete(l.groups) }
    for id,i in ([4]i32{5,0,7,9}) do l.models[i]=id // the barrel has none
    for ms in ([?]int{16,17,16,7}) do tick(t,&y,{ms=ms})
    list_things(&y.o,&l)
    testing.expect(t,len(l.groups)==3 && len(l.places)==3)
    testing.expectf(t,l.groups[0]=={5,0,2} && l.groups[1]=={7,2,0} && l.groups[2]=={9,2,1},"%v",l.groups)
    // 56 ms are three steps and 0.36 of one.
    falling:=l.places[0].at.z<l.places[1].at.z ? l.places[1] : l.places[0]
    crate:=place(&y,1)
    h,_:=ecs.find(&y.w.objects,{0x80008000,1})
    body,_:=ecs.get(&y.w.objects,h,y.w.body)
    speed,_,_:=physics.motion_of(&y.w.bodies,body.handle)
    testing.expect(t,speed.z< -10)
    testing.expectf(t,abs(falling.at.z-(crate.z+speed.z*0.36/60))<0.001,"%v, %v",falling,crate)
    // The lift under the player is drawn where it carries them.
    lift,_:=ecs.find(&y.w.objects,{0x80008000,2})
    under,_:=ecs.get(&y.w.objects,lift,y.w.body)
    testing.expect(t,l.places[2].at.z>place(&y,2).z)
    y.o.under=under.handle
    list_things(&y.o,&l)
    testing.expect_value(t,l.places[2].at,place(&y,2))
}

// Pushing from any side, the player stays on the ground and the crate keeps moving.
@(test)
push_evenly :: proc(t:^testing.T) {
    for angle in ([?]f32{0,10,20,30,45}) {
        y:Yard
        open(t,&y,`{ "classname" "thing" "what" "crate" "number" "1" "origin" "300 300 16" "settle" "1" }`)
        defer close(&y)
        begun:=place(&y,1)
        y.s={pos={begun.x-130*math.cos(angle*math.RAD_PER_DEG),begun.y-130*math.sin(angle*math.RAD_PER_DEG),24.125}}
        high:f32
        for _ in 0..<120 {
            way:=place(&y,1)-y.s.pos
            tick(t,&y,{ms=16,yaw=math.atan2(way.y,way.x)*math.DEG_PER_RAD,axes={127,0,0}})
            high=max(high,y.s.pos.z)
        }
        moved:=move.length(place(&y,1)-begun)
        testing.expectf(t,high<25 && moved>120,"%v degrees: height %v, moved %v",angle,high,moved)
    }
}

@(test)
ground_kinds :: proc(t:^testing.T) {
    testing.expect(t,things.friction_of("textures/ground/gravel")==0.25)
    testing.expect(t,things.friction_of("textures/ground/wet_earth")==0.17)
    testing.expect(t,things.friction_of("textures/ground/hard")==0.8)
    testing.expect(t,things.friction_of("other")==0.8)
}
