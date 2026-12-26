// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:math"
import "core:math/linalg"
import "../../../src/lib/physics"
import "../../../src/walker"

HZ :: 60
DT :: 1.0/HZ
Outcome :: enum { Timeout, Pass, Fell, Outside, Unsteady }
Limit :: enum { None, Reach, Force, Grip, Balance }
Result :: struct {
    outcome:Outcome,
    first:Limit,
    tick,steps:int,
    way,lean,slip,watts,air:f64,
    release:int,
    approach,stop,tank_start,tank_end,spring_start:f64,
}
Ride :: struct {
    w:physics.World,
    m:walker.Machine,
    d:walker.Design,
    f:walker.Feel,
    feet:[2]physics.Handle,
    mu:f32,
    streak:[2][Limit]int,
    r:Result,
}

// Record the earliest sustained warning, including in runs that recover.
// At a foot, weight each contact's speed by the normal load.
observe :: proc(a:^Ride,watch:bool) {
    r:=&a.r
    lean:=math.to_degrees(math.acos(clamp(a.f.axes[2].z,-1,1)))
    r.lean=max(r.lean,lean)
    for foot,i in a.feet {
        contacts:[32]physics.Pressing
        n:=physics.pressing(&a.w,foot,contacts[:])
        check(n<=len(contacts),"foot contacts")
        weight,rub,velocity:=f32(0),f32(0),f32(0)
        for p in contacts[:n] {
            speed,_:=physics.speed_at(&a.w,foot,p.at)
            weight+=p.push
            rub+=linalg.length(p.rub)
            velocity+=p.push*linalg.length(speed.xy)
        }
        sliding:=weight>=300*M && velocity>0.15*M*weight && rub>=0.9*a.mu*weight
        if weight>=300*M do r.slip+=f64(velocity/weight/M)*DT
        if !watch || r.first!=.None do continue
        leg:=a.m.power.legs[i]
        slide,_:=physics.state_of(&a.w,walker.joint_number(&a.m,i,.Slide))
        signs:=[Limit]bool{.None=false,
            .Reach=leg.rod>=a.d.power.stroke-0.001 && weight<300*M,
            .Force=weight>=300*M && abs(slide.motor)>=0.95*M*f32(a.d.joints[.Slide].motor.torque),
            .Grip=sliding,
            .Balance=lean>15,
        }
        for on,k in signs {
            a.streak[i][k]=on ? a.streak[i][k]+1 : 0
            if a.streak[i][k]==3 {
                r.first,r.tick=k,r.steps
                break
            }
        }
    }
}

bend :: proc(a:^Ride)->(wish:walker.Wish,off:f64,done:bool) {
    delta:=a.f.at.xy-{80,72}
    along:=[2]f64{1,0}
    off=-6-delta.y
    curve:=0.0
    if delta.x>0 {
        radius:=linalg.length(delta)
        along,off,curve={-delta.y/radius,delta.x/radius},radius-6,1.0/6
    } else if delta.y>0 {
        along,off,done={-1,0},delta.y-6,delta.x< -5
    }
    nose:=along.x*a.f.forward.y-along.y*a.f.forward.x
    wish={move={0.75,0},look={clamp((0.75*a.d.gait.forward*curve+0.3*off-nose)/a.d.gait.turning,-1,1),0}}
    return
}

run :: proc(g:physics.Ground,c:Course,n:int,grip:f32,start:int)->Result {
    a:Ride
    a.d=walker.HARE
    a.mu=math.sqrt(grip*f32(a.d.grip))
    check(physics.init(&a.w,{gravity={0,0,-9.8*M},metre=M})==.None,"world")
    defer physics.destroy(&a.w)
    check(physics.lend_mesh(&a.w,1,g)==.None,"mesh")
    shapes:=[1]physics.Shape{{solid=physics.Mesh{1},place=physics.HERE,friction=grip}}
    _,err:=physics.create(&a.w,{number=1,kind=.Fixed,place=physics.HERE,shapes=shapes[:]})
    check(err==.None,"floor")
    x,y,z:=0.0,0.0,0.0
    goal,seconds:=12.0,16
    still:=c==.Standing || c==.Drop
    #partial switch c {
    case .Standing,.Drop:
        seconds=6
        if c==.Drop do z=f64(n)/100
    case .Walking: goal=14
    case .Across: z=(0.5+0.1*f64(start))*math.tan(math.to_radians(f64(n)))
    case .Turn: x,y,seconds=53,66,60
    case .Terrace:
        x,y,goal,seconds=5,62,45,50
        if n==4 do y=72
        if n==7 do y=82
    }
    angle:=math.to_radians(f64(start))
    at:=[3]f32{f32(x),f32(y+0.1*f64(start)),f32(z+walker.height_over_ground(&a.d,0.5))}
    q:=quaternion(x=f32(0),y=f32(0),z=f32(math.sin(angle)),w=f32(math.cos(angle)))
    check(walker.build(&a.m,&a.w,&a.d,1<<61,{at*M,q},M,0.5)==.None,"Hare")
    braking:=c==.Full || c==.Empty || c==.Preload
    if braking {
        a.d.power.compressor=0
        if c!=.Full do a.m.power.tank=walker.OUTSIDE*a.d.power.tank
        if c==.Preload {
            // Same pose, 5 cm compression on each locked spring.
            for &leg in a.m.power.legs {
                leg.rod+=0.05
                leg.air=walker.OUTSIDE*walker.room_behind(&a.d.power,leg.rod)
            }
        }
        seconds=22
    }
    for &foot,i in a.feet do foot,_=physics.find(&a.w,walker.body_number(&a.m,i,.Foot))
    a.f=walker.feel(&a.m,&a.w,&a.d,M)
    battery:=a.m.power.battery
    pushed:=false
    r:=&a.r
    r.tank_start=walker.in_tank(&a.m.power,&a.d.power)
    for leg in a.m.power.legs do r.spring_start+=walker.in_spring(&a.d.power,leg)
    release_at:[2]f64
    quiet:=0
    for t in 0..<seconds*HZ {
        wish:walker.Wish
        off:=y-a.f.at.y
        done:=a.f.at.x>=goal
        if c==.Turn {
            wish,off,done=bend(&a)
        } else if !still {
            wish={move={1,0},look={clamp(off-3*a.f.forward.y,-1,1),0}}
        }
        if abs(off)>2 { r.outcome=.Outside; break }
        if braking {
            if r.release==0 && a.f.at.x>=f64(n) {
                r.release,r.approach=t,linalg.length(a.f.speed.xy)
                release_at=a.f.at.xy
            }
            if r.release!=0 do wish={}
            done=false
        }
        if done && !still { r.outcome=.Pass; break }
        if !pushed && ((c==.Standing && t==2*HZ) || (c==.Walking && a.f.at.x>=6)) {
            body,_:=physics.find(&a.w,a.m.first)
            _,centre,_:=physics.mass_of(&a.w,body)
            physics.push(&a.w,body,{0,f32(n)*M,0},centre)
            pushed=true
        }
        prev:=a.f.at
        poses:=walker.steer(&a.m,&a.w,&a.d,wish,DT,M)
        check(walker.before(&a.m,&a.w,&a.d,&poses,DT,M)==.None,"drive")
        check(physics.step(&a.w,DT)==.None,"step")
        walker.after(&a.m,&a.w,&a.d,DT,M)
        a.f=walker.feel(&a.m,&a.w,&a.d,M)
        r.steps+=1
        r.way+=linalg.length((a.f.at-prev).xy)
        observe(&a,braking || c==.Drop || c==.Across || c==.Turn || pushed || (!still && c!=.Walking && a.f.at.x>=(c==.Terrace ? 11 : 5)))
        if r.release!=0 {
            r.stop=max(r.stop,linalg.length(a.f.at.xy-release_at))
            settled:=!a.m.gait.walks && a.f.axes[2].z>math.cos(math.to_radians(5.0)) && linalg.length(a.f.speed)<0.1
            quiet=settled ? quiet+1 : 0
            if quiet>=HZ { r.outcome=.Pass; break }
        }
        if r.lean>45 || a.f.at.z< -2 && c!=.Down && c!=.Across {
            r.outcome=.Fell
            break
        }
    }
    if still && r.outcome==.Timeout {
        steady:=a.f.axes[2].z>math.cos(math.to_radians(5.0)) && linalg.length(a.f.speed)<0.1
        r.outcome=steady ? .Pass : .Unsteady
    }
    r.tank_end=walker.in_tank(&a.m.power,&a.d.power)
    r.watts=(battery-a.m.power.battery)/(f64(r.steps)*DT)
    r.air=a.m.power.book.lost[.Valve]+a.m.power.book.lost[.Used_Air]
    return r^
}
