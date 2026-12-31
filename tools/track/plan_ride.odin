// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:math"
import "core:math/linalg"
import "core:os"
import "../../src/bodies"
import "../../src/lib/physics"

// A body from a file, on the course. The stick asks for the target speed.
Plan_Ride :: struct {
    b:bodies.Body,
    m:bodies.Mover,
    target:f64,
    wet:[2]f64, // metres along the line, from and to
    text:[]byte, // the body's text, when it is not to be read from the file
    habits:Maybe(bodies.Habits), // for practice: these, not the file's. A body that can't stand with them is `down`, the run goes on
    down:bool,
    believes:f64, // the grip it thinks the ground has. 0: it knows, as on the course
    warned:bool, // it expects the wet part: from `early` metres before it, it goes no faster than `slow` (0: as asked) and steps by `careful`
    slow,early:f64,
    careful:Maybe(bodies.Habits),
    balance:Maybe(bodies.Nature), // for practice, like `habits`
    // What its joints could not give: seconds times the part missing, of each joint of any leg, apart by why. Too weak: more was
    // wanted than it can hold at rest. Too slow: it could hold that, but not while turning so fast.
    too_weak,too_slow:[bodies.TURNS]f64,
    clock,missed:f64, // seconds it has lived, and the seconds of push the body missed in them: the part no sharing could give, times the time
    lately:[2048]f32, // the same for each of its last steps, round and round
    steps:int,
    slippery:f64, // the grip of the wet part. 0: SLIPPERY
    skid:f64, // what its feet asked of the wet part and did not get, newton seconds
}

ready_plan :: proc(k:^Plan_Ride,w:^physics.World,file:string,kind:Section,from,to,target:f64,start:int,dt:f64)->Judged {
    text:=k.text
    if text==nil {
        err:os.Error
        text,err=os.read_entire_file(file,context.temp_allocator)
        check(err==nil,"can't read",file,err)
    }
    problem:=bodies.read(&k.b,text)
    check(problem.text=="",file,problem.text)
    tried,practising:=k.habits.?
    if practising do k.b.plan.habits=tried
    if n,ok:=k.balance.?;ok do k.b.plan.balance=n
    problem=bodies.start(&k.m,w,&k.b,FIRST,{},M)
    check(problem.text=="",file,problem.text)
    k.target=target
    if kind==.Wet do k.wet={from,to}
    k.m.grip=DRY
    for _ in 0..<int(1/dt)+7*start do if !moves(k,w,{},dt) || (practising && k.m.fallen) {
        check(practising,"it can't stand")
        k.down=true
        break
    }
    return {
        data=k,
        front=bodies.seen(&k.m,w,M).front,
        step=proc(data:rawptr,w:^physics.World,line:Course,stick,dt:f64)->bool {
            k:=cast(^Plan_Ride)data
            s:=bodies.seen(&k.m,w,M)
            _,along:=where_on(line,s.at.xy)
            k.m.grip=(k.slippery if k.slippery>0 else SLIPPERY) if along>=k.wet[0] && along<k.wet[1] else DRY
            speed:=stick*k.target
            before:=k.m.skids
            defer if along>=k.wet[0] && along<k.wet[1] do k.skid+=k.m.skids-before
            k.m.trusts=k.believes
            k.m.habits=k.b.plan.habits
            if k.warned && along>=k.wet[0]-k.early && along<k.wet[1] {
                k.m.trusts=k.m.grip
                if k.slow>0 do speed=min(speed,k.slow)
                if h,ok:=k.careful.?;ok do k.m.habits=h
            }
            return moves(k,w,follows(line,s,along,speed),dt)
        },
        see=proc(data:rawptr,w:^physics.World)->Seen {
            k:=cast(^Plan_Ride)data
            s:=bodies.seen(&k.m,w,M)
            why:=""
            if s.fallen {
                drawn:=make([]bodies.Drawn,len(k.b.bones),context.temp_allocator)
                bodies.bones_now(&k.m,w,&k.b,drawn,M)
                why=how_it_fell(drawn[0],k.m.tall)
            }
            return {s.at,s.speed,s.stored,s.fallen || k.down,why}
        },
        shove=proc(data:rawptr,w:^physics.World,faster:[3]f64) {
            k:=cast(^Plan_Ride)data
            trunk,_:=physics.find(w,FIRST)
            mass,at,_:=physics.mass_of(w,trunk)
            physics.push(w,trunk,{f32(faster.x),f32(faster.y),f32(faster.z)}*M*mass,at)
        },
    }
}

// The part of its push the body missed in the second that ended one second ago: before a fall, that is before it was falling.
missed_before :: proc(k:^Plan_Ride,dt:f64)->f64 {
    second:=int(1/dt)
    if k.steps<2*second || 2*second>len(k.lately) do return 0
    sum:f64
    for n in k.steps-2*second..<k.steps-second do sum+=f64(k.lately[n%len(k.lately)])
    return sum
}

moves :: proc(k:^Plan_Ride,w:^physics.World,wish:bodies.Wish,dt:f64)->bool {
    bodies.step(&k.m,w,&k.b,wish,dt,M)
    k.clock+=dt
    for &foot,i in k.m.feet {
        l:=&k.m.legs[i]
        for j in 0..<l.count do if foot.lacks[j]>0 {
            strong:=l.strong[j][1 if foot.wants[j]>0 else 0]
            if abs(foot.wants[j])>strong do k.too_weak[j]+=dt*foot.lacks[j]
            else do k.too_slow[j]+=dt*foot.lacks[j]
        }
    }
    k.missed+=k.m.missed*dt
    k.lately[k.steps%len(k.lately)]=f32(k.m.missed*dt)
    k.steps+=1
    if physics.step(w,f32(dt))!=.None do return false
    bodies.after(&k.m,w,M)
    return true
}

// Towards a point of the way half a second on, along the circle that leads there.
follows :: proc(line:Course,s:bodies.Seen,along,speed:f64)->(wish:bodies.Wish) {
    if speed<=0 do return
    going:=linalg.length(s.speed.xy)
    to:=point_on(line,along+max(2.5,going*0.5))-s.at.xy
    nose:=linalg.normalize(s.ahead.xy)
    wish.speed.x=speed
    wish.turn=2*max(going,1)*(nose.x*to.y-nose.y*to.x)/max(linalg.dot(to,to),1)
    if linalg.dot(nose,to)<0 do wish.turn=math.copy_sign(1.0,wish.turn) // it faces the wrong way
    return
}
