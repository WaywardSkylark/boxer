// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:math"
import "core:math/linalg"
import "../../src/lib/physics"
import "../../src/walker"

M :: 32 // units a metre, as in the game
FIRST :: 100
HALF :: 1050.0 // metres of ground to each side of the middle
HOLD :: 20.0 // seconds
WIDE :: 5.0 // metres beside the way: it didn't get round the bend
GIVES_UP :: 60.0 // seconds with the stick ahead, when it never gets that fast or to the bend, and at most in a bend
TO_STOP :: 30.0

// Straight ahead, or after a run-up half a circle to the left. The ground is a plane, tilted along the way.
Course :: struct { radius,slope,run_up:f64 }
// Enough to get that fast with 0.63 m/s², and a slow machine doesn't spend its time on the straight.
run_up :: proc(target:f64)->f64 { return max(0.8*target*target,10) }
How :: struct {
    machine:string,
    course:Course,
    target,stick:f64,
    grip:f32,
    hz,sub,gear:int,
    whole:bool, // the whole straight, however long it has held the speed
    trace:bool,
}
End :: enum { Held, Slow, Wide, Fell, Fell_Stopping, Broke }
Result :: struct {
    end:End,
    top:f64, // metres a second, the mean of its best second
    reached:f64, // seconds with the stick ahead until it was that fast, 0 is never
    held:f64, // the longest time it was
    pace:f64, // the mean over that time, or from half the time on when it never was
    watts,most_watts:f64, // out of its stores over the same time, and in the worst tenth of a second
    load:f64, // newton, the most along a leg
    beside:f64, // metres off its way at most
    stop,stop_time:f64, // metres and seconds from letting go of the stick
    metres,seconds:f64, // the stick ahead
    bent:bool, // it came to the bend. From there on all but the load, the power at most and the way beside counts
}

Rider :: struct { turns:bool }
Any :: struct { // one of the two kinds of machine
    d:walker.Design,
    m:walker.Machine,
    oily:bool,
    h:walker.Hydraulic,
    hd:walker.Hydraulic_Def,
}
body :: proc(a:^Any)->^walker.Machine { return a.oily ? &a.h.body : &a.m }
design :: proc(a:^Any)->^walker.Design { return a.oily ? &a.hd.frame : &a.d }
stores :: proc(a:^Any)->f64 {
    if a.oily {
        _,joules:=walker.oil_store(&a.hd.supply,a.h.oil.oil)
        return a.h.oil.shaft+joules
    }
    return walker.stored(&a.m.power,&a.d.power)+(a.d.shaft.watts>0 ? walker.stored_in_shaft(&a.m.shaft,&a.d.shaft) : 0)
}
step :: proc(a:^Any,w:^physics.World,wish:walker.Wish,dt:f64,primed:bool)->bool {
    if a.oily {
        d:=&a.hd
        if !primed { if walker.before_hydraulic(&a.h,w,d,d.frame.stands,0,dt,M)!=.None do return false }
        else if walker.walk_oil(&a.h,w,d,wish,0,dt,M)!=.None do return false
        return physics.step(w,f32(dt))==.None && walker.after_hydraulic(&a.h,w,d,dt,M)
    }
    poses:=walker.steer(&a.m,w,&a.d,wish,dt,M)
    if walker.before(&a.m,w,&a.d,&poses,dt,M)!=.None || physics.step(w,f32(dt))!=.None do return false
    walker.after(&a.m,w,&a.d,dt,M)
    return true
}

// From the nearest point of the way: how far to the left of it, and how far along.
where_on :: proc(c:Course,at:[2]f64)->(left,along:f64) {
    if c.radius<=0 || at.x<c.run_up && at.y<c.radius do return at.y,at.x // the bend ends beside where it began
    r:=at-[2]f64{c.run_up,c.radius}
    angle:=math.atan2(r.x,-r.y) // 0 where the bend begins
    if angle<0 do angle+=math.TAU
    return c.radius-linalg.length(r),c.run_up+angle*c.radius
}
point_on :: proc(c:Course,along:f64)->[2]f64 {
    if c.radius<=0 || along<c.run_up do return {along,0}
    y,x:=math.sincos((along-c.run_up)/c.radius)
    return {c.run_up+y*c.radius,c.radius*(1-x)}
}

run :: proc(how:How,start:int)->(r:Result) {
    dt:=1/f64(how.hz)
    seconds :: proc(how:How,s:f64)->int { return int(s*f64(how.hz)+0.5) }
    a:=new(Any)
    defer free(a)
    pick(a,how.machine)
    d:=design(a)
    w:physics.World
    check(physics.init(&w,{gravity={0,0,-9.8*M},metre=M,sub_steps=how.sub})==.None,"world")
    defer physics.destroy(&w)
    // The course begins 1 km before the middle, so that no number gets large.
    from:=how.course.radius>0 ? -how.course.run_up : -(HALF-20)
    angle:=math.to_radians(how.course.slope)
    sine,cosine:=math.sincos(angle)
    turn:=linalg.quaternion_angle_axis_f32(f32(-angle),{0,1,0})
    ground:=[?]physics.Shape{{solid=physics.Box{{HALF*M,HALF*M,M}},place={at=linalg.quaternion128_mul_vector3(turn,[3]f32{0,0,-M}),turn=turn},friction=how.grip}}
    _,err:=physics.create(&w,{number=1,kind=.Fixed,place=physics.HERE,shapes=ground[:]})
    check(err==.None,"ground",err)
    rod:=.Knee in d.has ? d.stands-d.ankle : 0.5
    place:=physics.Place{{f32(from*cosine)*M,0,f32(from*sine+walker.height_over_ground(d,rod)/cosine)*M},1}
    if a.oily do check(walker.build_loader(&a.h,&w,&a.hd,FIRST,place,M)==.None,"machine")
    else do check(walker.build(&a.m,&w,&a.d,FIRST,place,M,rod)==.None,"machine")
    k:=body(a)
    if how.gear>0 do k.order.gear=how.gear-1
    low:=(d.placed.high>0 ? min(0.7,d.placed.low) : 0.7)-0.12

    along_of :: proc(f:^walker.Feel,from,cosine:f64)->[2]f64 { return {f.at.x/cosine-from,f.at.y} }
    rider:Rider
    // It stands until it is ready, and each start a little longer: they lie over more than one step of the legs.
    settle:=seconds(how,2)+start*7*how.hz/60
    primed:=!a.oily
    for i:=0;i<settle;i+=1 {
        if !primed {
            primed=walker.flow_reading(&a.h,&a.hd).reserve>=1
            check(i<seconds(how,30),"it never gets its pressure")
            if !primed do settle+=1
        }
        if !step(a,&w,{},dt,primed) { r.end=.Broke; return }
    }

    window:=seconds(how,1)
    speeds:=make([]f64,window)
    defer delete(speeds)
    sum:=0.0
    f:=walker.feel(k,&w,d,M)
    begin:=stores(a)
    now_hold,hold_way,hold_stores:=0,0.0,begin
    half_way,half_stores,half_at:=0.0,begin,0
    tenth_stores:=begin
    way,last:=0.0,f.at
    entered:=0.0
    n:=0
    for ;;n+=1 {
        s:=f64(n)*dt
        done:=now_hold>=seconds(how,HOLD) && !how.whole && how.course.radius<=0
        q:=along_of(&f,from,cosine)
        left,along:=where_on(how.course,q)
        ends:=how.course.radius>0 ? how.course.run_up+math.PI*how.course.radius : 2*HALF-90
        if how.course.radius>0 && !r.bent && along>=how.course.run_up {
            r.bent,entered=true,s
            hold_way,hold_stores=way,stores(a)
        }
        if done || along>ends || s-entered>GIVES_UP && (now_hold==0 || r.bent) do break
        r.beside=max(r.beside,abs(left))
        if r.bent && r.beside>WIDE { r.end=.Wide; break }
        wish:=drives(k,d,how,&rider,&f,along,q)
        if !step(a,&w,wish,dt,true) { r.end=.Broke; break }
        f=walker.feel(k,&w,d,M)
        going:=linalg.length(f.speed.xy)/cosine // along the ground: the bounce isn't speed
        way+=linalg.length(f.at.xy-last.xy)/cosine
        last=f.at
        sum+=going-speeds[n%window]
        speeds[n%window]=going
        mean:=n>=window ? sum/f64(window) : 0
        if how.course.radius<=0 || r.bent && s-entered>=1 do r.top=max(r.top,mean)
        have:=stores(a)
        if n%(how.hz/10)==0 { r.most_watts=max(r.most_watts,(tenth_stores-have)*10); tenth_stores=have }
        for l in k.record.load do r.load=max(r.load,l)
        if how.course.radius>0 {
            // The whole bend is what counts.
            if h:=s+dt-entered;r.bent do r.held,r.pace,r.watts=h,(way-hold_way)/h,(hold_stores-have)/h
        } else if mean>=how.target {
            if r.reached==0 do r.reached=s
            if now_hold==0 do hold_way,hold_stores=way,have
            now_hold+=1
            if h:=f64(now_hold)*dt;h>r.held do r.held,r.pace,r.watts=h,(way-hold_way)/h,(hold_stores-have)/h
        } else do now_hold=0
        if how.course.radius>0 {}
        else if s<=GIVES_UP/2 do half_way,half_stores,half_at=way,have,n
        else if r.reached==0 {
            h:=f64(n-half_at)*dt
            r.pace,r.watts=(way-half_way)/h,(half_stores-have)/h
        }
        if how.trace && n%(how.hz/20)==0 do report(s,&f,k,going,left,along,have)
        if fallen(&f,low) { r.end=.Fell; break }
    }
    r.metres,r.seconds=way,f64(n)*dt
    if r.end==.Fell || r.end==.Broke do return
    if r.end!=.Wide do r.end=(how.course.radius>0 ? r.bent && r.pace>=how.target : r.held>=HOLD) ? .Held : .Slow

    // And back to a stand.
    let_go,still:=f.at,0
    for i in 0..<seconds(how,TO_STOP) {
        if !step(a,&w,{},dt,true) { r.end=.Broke; return }
        f=walker.feel(k,&w,d,M)
        if how.trace && i%(how.hz/20)==0 do report(r.seconds+f64(i)*dt,&f,k,linalg.length(f.speed.xy)/cosine,0,0,stores(a))
        if fallen(&f,low) { r.end=.Fell_Stopping; return }
        if linalg.length(f.speed.xy)>0.3 { still=0; r.stop,r.stop_time=linalg.length(f.at.xy-let_go.xy)/cosine,f64(i+1)*dt }
        else do still+=1
        if still>seconds(how,1) do break
    }
    return
}

fallen :: proc(f:^walker.Feel,low:f64)->bool {
    return f.axes[2].z<0.5 || f.middle.z-min(f.ankles[0].z,f.ankles[1].z)<low
}

// As the game turns it to where the player looks: here to a point of the way, half a second on.
drives :: proc(k:^walker.Machine,d:^walker.Design,how:How,rider:^Rider,f:^walker.Feel,along:f64,q:[2]f64)->(wish:walker.Wish) {
    WALKS :: 0.6 // the stick's first part walks, the rest runs
    going:=linalg.length(f.speed.xy)
    to:=point_on(how.course,along+max(2.5,going*0.5))-q
    nose:=k.gait.walks ? k.gait.heading : f.forward.xy
    off:=math.atan2(nose.x*to.y-nose.y*to.x,nose.x*to.x+nose.y*to.y)
    wish.move.x,wish.run=min(how.stick/WALKS,1),max(how.stick-WALKS,0)/(1-WALKS)
    if abs(off)>math.to_radians(1.0) do rider.turns=true
    if abs(off)<math.to_radians(0.25) do rider.turns=false
    most:=walker.turns_at_most(k,d)
    if most<=0 || !rider.turns do return
    allowed:=k.run.runs ? most : min(d.gait.turning,0.25/max(abs(k.gait.speed.x),0.1))
    wish.look.x=math.copy_sign(min(math.sqrt(2*0.7*d.gait.gaining*abs(off)),allowed)/most,off)
    return
}
