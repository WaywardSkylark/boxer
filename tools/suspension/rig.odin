// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:math/linalg"
import "../../src/lib/physics"
import "../../src/walker"

M :: 32
HZ :: 60
DT :: 1.0/HZ
G :: 9.8
FIRST :: 100
Kind :: enum { Hare, Mule, Loader, Finch }

Rig :: struct {
    world:physics.World,
    floor:[2]physics.Handle,
    hip:physics.Handle,
    machine:walker.Machine,
    oil:walker.Hydraulic,
    hyd:walker.Hydraulic_Def,
    m:^walker.Machine,
    design:walker.Design,
    hydraulic,ready:bool,
    report:walker.Report,
    feel:walker.Feel,
}

start :: proc(a:^Rig,kind:Kind) {
    w:=&a.world
    ensure(physics.init(w,{metre=M,gravity={0,0,-G*M}})==.None)
    for &handle,i in a.floor {
        shapes:=[?]physics.Shape{{solid=physics.Box{{64*M,8*M,M}},place=physics.HERE,friction=0.8}}
        h,err:=physics.create(w,{number=u64(i+1),kind=.Fixed,place={{0,8*M if i==0 else -8*M,-M},1},shapes=shapes[:]})
        ensure(err==.None)
        handle=h
    }
    a.m=&a.machine
    switch kind {
    case .Hare: a.design=walker.HARE
    case .Mule: a.design=walker.MULE
    case .Finch: a.design=walker.FINCH
    case .Loader:
        a.hydraulic=true
        a.hyd=walker.loader(true)
        a.m=&a.oil.body
        a.design=a.hyd.frame
    }
    d:=&a.design
    rod:=d.stands-d.ankle if .Knee in d.has else 0.5
    place:=physics.Place{{0,0,f32(walker.height_over_ground(d,rod))*M},1}
    if a.hydraulic {
        ensure(walker.build_loader(&a.oil,w,&a.hyd,FIRST,place,M)==.None)
    } else {
        ensure(walker.build(a.m,w,d,FIRST,place,M,rod)==.None)
    }
    a.hip,_=physics.find(w,FIRST)
    for i:=0; a.hydraulic && !a.ready; i+=1 {
        ensure(i<30*HZ)
        tick(a,{})
        a.ready=walker.flow_reading(&a.oil,&a.hyd).reserve>=1
    }
    for _ in 0..<3*HZ do tick(a,{})
}

// The controller, contacts and work book run once per game step.
tick :: proc(a:^Rig,wish:walker.Wish) {
    w,d,m:=&a.world,&a.design,a.m
    if a.hydraulic {
        if a.ready {
            ensure(walker.walk_oil(&a.oil,w,&a.hyd,wish,0,DT,M)==.None)
        } else {
            ensure(walker.before_hydraulic(&a.oil,w,&a.hyd,d.stands,0,DT,M)==.None)
        }
    } else {
        poses:=walker.steer(m,w,d,wish,DT,M)
        ensure(walker.before(m,w,d,&poses,DT,M)==.None)
    }
    ensure(physics.step(w,DT)==.None)
    if a.hydraulic {
        ensure(walker.after_hydraulic(&a.oil,w,&a.hyd,DT,M))
    } else do walker.after(m,w,d,DT,M)
    grip :: proc(_:rawptr,_:u64)->f64 { return 0.8 }
    walker.look(&a.report,m,w,d,grip,nil,DT,M)
    a.feel=walker.feel(m,w,d,M)
}

// feel covers the walker alone. Include the lifted body in the overturning moment.
weight :: proc(a:^Rig)->(mass,mgh,gravity_roll:f64) {
    mass=a.feel.mass
    moment:=mass*a.feel.at
    if a.hydraulic {
        pallet,_:=physics.find(&a.world,a.oil.lift)
        kg,centre,ok:=physics.mass_of(&a.world,pallet)
        ensure(ok)
        mass+=f64(kg)
        moment+=f64(kg)*[3]f64{f64(centre.x),f64(centre.y),f64(centre.z)}/M
    }
    pivot:=(a.feel.ankles[0].y+a.feel.ankles[1].y)/2
    return mass,moment.z*G,(mass*pivot-moment.y)*G
}

lower :: proc(a:^Rig,one:bool) {
    for h,i in a.floor {
        p,_:=physics.place_of(&a.world,h)
        p.at.z-=M*(0.40 if one && i==1 else 0.10)
        ensure(physics.set_place(&a.world,h,p)==.None)
    }
}

// Measured shortening from the unloaded setting and remaining compression.
// A telescoping leg compresses against its current rod. Knees use hip to ankle reach.
stroke :: proc(a:^Rig,i:int)->(sag,left:f64) {
    d,f:=&a.design,&a.feel
    if .Slide in d.has {
        sag=a.report.legs[i].pressed*d.power.travel
        return sag,d.power.travel-sag
    }
    hip:=f.middle+f.axes[1]*(d.apart if i==0 else -d.apart)
    reach:=linalg.length(hip-f.ankles[i])
    return d.stands-reach,reach-d.reach[0]
}

shove :: proc(a:^Rig,impulse:f64) {
    p,_:=physics.place_of(&a.world,a.hip)
    ensure(physics.push(&a.world,a.hip,{0,f32(impulse*M),0},p.at+{0,0,M/2})==.None)
}

// Opposed impulses one metre apart, with zero net linear impulse.
couple :: proc(a:^Rig,torque:f64) {
    p,_:=physics.place_of(&a.world,a.hip)
    for sign in ([2]f32{-1,1}) {
        at:=p.at+[3]f32{0,sign*M/2,0}
        ensure(physics.push(&a.world,a.hip,{0,0,sign*f32(torque*DT*M)},at)==.None)
    }
}
