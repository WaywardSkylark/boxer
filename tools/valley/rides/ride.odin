// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:mem"
import "../../../src/lib/physics"
import "../../../src/things"
import "../../../src/walker"

HZ :: things.STEPS_A_SECOND
SECONDS :: 40
FIRST :: 1<<61 // number of its first body, as in the game
STOP_FOR :: 5 // seconds without a stick, three times, every ten seconds

End :: enum { Through, Fell, Stuck }
Doing :: enum { Walking, Bend, Stopping, Standing, Step_Up, Step_Down, Against }
How :: struct {
    design:walker.Design,
    stick:f64,
    air:bool, // the tank never empties
    grip:f32, // instead of the ground's, when above 0
    trace:bool,
    pace:walker.Help, // what the helper does about its speed
}
Slope :: enum { Level, Uphill, Downhill, Across } // the way it looked, level is under 2 degrees
Result :: struct {
    end:End,
    steps,stops:int,
    metres:f64,
    from:[3]f64,
    level,steepest:f64, // degrees, under its feet at the start and anywhere on the way
    edge:f64, // metres, the highest on the way
    // When it falls: the last moment it was still upright.
    at:[3]f64,
    second:f64,
    doing:Doing,
    tilt:f64,
    slope:Slope,
    bar,wished,speed:f64, // left in the tank, and metres a second forward
    beyond:bool, // the way is steeper than the machine is built for
}

// One place in a world of its own, so that no other ride has a part in it.
ride :: proc(v:^Valley,p:Place,how:How)->(r:Result) {
    DT :: 1.0/HZ
    grips:=GRIP
    low,high:=cells_of(p,f64(v.size)/M,v.from,v.count)
    block:mem.Dynamic_Arena
    mem.dynamic_arena_init(&block,block_size=4<<20,out_band_size=4<<20)
    defer mem.dynamic_arena_destroy(&block)
    world:things.World
    bare:things.World // the same ground without the machine, to look at
    open(v,{&world,&bare},low,high,mem.dynamic_arena_allocator(&block),how.grip>0 ? how.grip : grips[p.kind])
    defer { things.destroy(&world); things.destroy(&bare) }
    w,ground:=&world.bodies,&bare.bodies
    way,steepest,edge:=walkable(ground,p)
    check(len(way)>0,"this valley isn't the one of places.txt",p)
    r.steepest,r.edge,r.from=steepest,edge,way[0]
    // Built for 10 degrees on hard ground, 8 up and 6 down on gravel, 6 on wet earth.
    limit:=grips[p.kind]==0.8 ? 10.0 : grips[p.kind]==0.25 ? 8.0 : 6.0
    r.beyond=steepest>limit
    if p.kind==.Gravel do for i in 4..<len(way) do r.beyond|=way[i-4].z-way[i].z>4*SPACING*0.1051 // the tangent of 6 degrees
    if g,ok:=under(ground,way[0].x,way[0].y,way[0].z+1);ok do r.level=tilt_of(g.normal)

    d:=how.design
    k:walker.Machine
    // As the game sets it up, on the higher of the grounds its feet get.
    ahead:=linalg.normalize(way[4].xy-way[0].xy)
    z:=way[0].z
    for side in ([2]f64{-1,1}) do if g,ok:=under(ground,way[0].x-side*ahead.y*d.apart/2,way[0].y+side*ahead.x*d.apart/2,z+1);ok do z=max(z,g.z)
    // Half the angle, without a sine.
    turn:=ahead.x> -0.999 ? linalg.normalize([2]f64{1+ahead.x,ahead.y}) : [2]f64{0,1}
    at:=[3]f32{f32(way[0].x),f32(way[0].y),f32(z+walker.height_over_ground(&d,0.5))}*M
    check(walker.build(&k,w,&d,FIRST,{at,quaternion(x=f32(0),y=f32(0),z=f32(turn.y),w=f32(turn.x))},M,0.5)==.None,"machine")
    k.helper.pace=how.pace
    f:=walker.feel(&k,w,&d,M)

    near:=0 // the point of the way it is at
    turns:=false
    against,edge_step,goal,goal_step:= -1000,-1000,0,0
    edge_up:=false
    before,upright,looked:=f.at,f.at,f.forward
    upright_at:=0
    doing:=Doing.Standing
    for step in 0..<SECONDS*HZ {
        // ---- The rider
        for near+1<len(way) && linalg.length2(way[near+1].xy-f.at.xy)<=linalg.length2(way[near].xy-f.at.xy) do near+=1
        if near>=len(way)-12 do break // through
        resting:=step<2*HZ // it settles first
        if p.manner==.Stops {
            for i in 1..=3 {
                resting|=step>=10*HZ*i && step<(10*i+STOP_FOR)*HZ
                r.stops+=int(step==10*HZ*i)
            }
        }
        wish:walker.Wish
        curving:=false
        if !resting {
            to:=way[min(near+10,len(way)-1)].xy-f.at.xy // 2.5 m on
            nose:=k.gait.walks ? k.gait.heading : f.forward.xy
            off:=math.atan2(nose.x*to.y-nose.y*to.x,nose.x*to.x+nose.y*to.y)
            // The game's stick: its first part walks, the rest runs.
            WALKS :: 0.6
            forward:=p.manner==.Bends ? 0.75*how.stick : how.stick
            wish.move.x,wish.run=min(forward/WALKS,1),max(forward-WALKS,0)/(1-WALKS)
            curving=p.manner==.Bends && step>5*HZ
            // As the game turns it to where the player looks.
            if abs(off)>math.to_radians(8.0) do turns=true
            if abs(off)<math.to_radians(2.0) do turns=false
            g:=d.gait
            speed:=max(abs(k.gait.speed.x),0.1)
            most:=walker.turns_at_most(&k,&d)
            allowed:=k.run.runs ? most : min(g.turning,0.25/speed)
            wish.look.x=math.copy_sign(min(math.sqrt(2*0.7*g.gaining*abs(off)),allowed)/most,off)
        }

        if how.air do k.power.tank=d.power.full*d.power.tank
        poses:=walker.steer(&k,w,&d,wish,DT,M)
        check(walker.before(&k,w,&d,&poses,DT,M)==.None && things.step(&world)==.None,"step")
        walker.after(&k,w,&d,DT,M)
        f=walker.feel(&k,w,&d,M)
        r.steps=step+1
        r.metres+=linalg.length(f.at.xy-before.xy)
        before=f.at

        // ---- What happens to it
        if touches(w,&k) do against=step
        if step%4==0 {
            // An edge between half a metre behind it and one ahead, the way it goes.
            low_foot:=min(f.ankles[0].z,f.ankles[1].z)
            last:Ground
            for i in -2..=4 {
                q:=f.at.xy+f.forward.xy*(f64(i)*SPACING)
                g,ok:=under(ground,q.x,q.y,low_foot+0.7)
                if !ok do break
                if i> -2 do if e:=edge_between(last,g,SPACING);abs(e)>EDGE do edge_step,edge_up=step,e>0
                last=g
            }
        }
        lean:=f.axes[2].z
        if how.trace && step%3==0 {
            fmt.printf("%6.2f s at %.2f %.2f %.2f, up %.3f, pitch %5.1f roll %5.1f, wished %.2f goes %.2f m/s, stance %d, rods %.2f %.2f, load %5.0f %5.0f N, tank %.1f bar\n",
                f64(step)/HZ,f.at.x,f.at.y,f.at.z,lean,math.to_degrees(f.pitch),math.to_degrees(f.roll),k.gait.speed.x,linalg.dot(f.speed,f.forward),
                k.gait.stance,k.power.legs[0].rod,k.power.legs[1].rod,k.record.load[0],k.record.load[1],walker.pressure_in_tank(&k.power,&d.power)/1e5-1)
        }
        if lean>0.97 { // under 14 degrees: until here nothing was lost
            upright,upright_at,looked=f.at,step,f.forward
            r.bar=(walker.pressure_in_tank(&k.power,&d.power)-walker.OUTSIDE)/1e5
            r.wished,r.speed=k.gait.speed.x,linalg.dot(f.speed,f.forward)
            switch {
            case step-against<HZ: doing=.Against
            case step-edge_step<HZ: doing=edge_up ? .Step_Up : .Step_Down
            case resting: doing=k.gait.walks ? .Stopping : .Standing
            case curving: doing=.Bend
            case: doing=.Walking
            }
        }
        // As the game sees it: over 60 degrees, or down on its folded legs.
        if lean<0.5 || f.middle.z-min(f.ankles[0].z,f.ankles[1].z)<0.7-0.12 {
            r.end=.Fell
            break
        }
        // Eight seconds of full stick and no metre of the way.
        if near>=goal+4 || resting do goal,goal_step=near,step
        if step-goal_step>8*HZ { r.end=.Stuck; break }
    }
    r.at,r.second,r.doing=upright,f64(upright_at)/HZ,doing
    if g,ok:=under(ground,upright.x,upright.y,upright.z);ok {
        r.tilt=tilt_of(g.normal)
        up:=-(g.normal.x*looked.x+g.normal.y*looked.y)
        across:=abs(g.normal.x*looked.y-g.normal.y*looked.x)
        if r.tilt>=2 do r.slope=across>abs(up) ? .Across : up>0 ? .Uphill : .Downhill
    }
    return
}

// Whether it bumps against something: any part but the feet touches anything, or a foot something that isn't ground.
touches :: proc(w:^physics.World,k:^walker.Machine)->bool {
    for i in 0..<walker.BODIES {
        foot:=i==int(walker.body_number(k,0,.Foot)-FIRST) || i==int(walker.body_number(k,1,.Foot)-FIRST)
        body,_:=physics.find(w,FIRST+u64(i))
        found:[16]physics.Touching
        for c in found[:min(physics.touching(w,body,found[:]),len(found))] {
            number,_:=physics.number_of(w,c.other)
            if number>=FIRST && number<FIRST+walker.BODIES || c.gap>0.005*M do continue
            if !foot || c.triangle<0 do return true
        }
    }
    return false
}
