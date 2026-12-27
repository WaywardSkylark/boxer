// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"
import "../../../src/lib/physics"
import "../../../src/things"
import "../../../src/walker"

METRE :: 32

// Walks the machine over the yard's strip and round its turn, with nothing but the sticks, and prints how it went.
check_machine :: proc(world:^things.World,name:string) {
    strip(world,at_start(name,"strip"))
    turn(world,at_start(name,"turn"))
}

at_start :: proc(name,course:string)->[3]f32 {
    bytes,err:=os.read_entire_file(fmt.tprintf("%s.starts",name),context.temp_allocator)
    if err!=nil do stop("starts",err)
    text:=string(bytes)
    for line in strings.split_lines_iterator(&text) {
        f:=strings.fields(line,context.temp_allocator)
        if len(f)<4 || f[0]!=course do continue
        p:[3]f32
        for &x,i in p {
            n,ok:=strconv.parse_f64(f[i+1])
            if !ok do stop("bad coordinate",line)
            x=f32(n)
        }
        return p
    }
    stop("no start",course)
}

Drive :: struct {
    world:^things.World,
    d:walker.Design,
    m:walker.Machine,
    f:walker.Feel,
    steps:int,
    // Since the last `begin`.
    first:[3]f64,
    from:int,
    battery,air,lean,slip,way:f64,
}
// Where a foot touches the ground with something that isn't level, or a cell's ground next to another's.
contacts :: proc(d:^Drive) {
    for leg in 0..<walker.LEGS {
        foot,_:=physics.find(&d.world.bodies,walker.body_number(&d.m,leg,.Foot))
        found:[16]physics.Touching
        n:=min(physics.touching(&d.world.bodies,foot,found[:]),len(found))
        for c in found[:n] {
            number,_:=physics.number_of(&d.world.bodies,c.other)
            if c.normal.z>=0.999 || (number>=d.m.first && number<d.m.first+walker.BODIES) do continue
            fmt.printfln("step %d, hips at %.2f: foot %d at %.2f touches at %.3f, normal %.3f, gap %.3f, carries %.0f N",
                d.steps,d.f.at.x,leg,d.f.ankles[leg].x,c.at/METRE,c.normal,c.gap,d.m.record.load[leg])
        }
    }
}
used_air :: proc(d:^Drive)->f64 { return d.m.power.book.lost[.Valve]+d.m.power.book.lost[.Used_Air] }
begin :: proc(d:^Drive) {
    d.first,d.from=d.f.at,d.steps
    d.battery,d.air=d.m.power.battery,used_air(d)
    d.lean,d.slip,d.way=0,0,0
}
place :: proc(d:^Drive,world:^things.World,at:[3]f32) {
    d.world,d.d=world,walker.HARE
    up:=[3]f32{0,0,f32(walker.height_over_ground(&d.d,0.5))*METRE}
    if walker.build(&d.m,&world.bodies,&d.d,1<<61,{at+up,1},METRE,0.5)!=.None do stop("the machine")
    d.f=walker.feel(&d.m,&world.bodies,&d.d,METRE)
}
drive :: proc(d:^Drive,wish:walker.Wish) {
    DT :: 1.0/things.STEPS_A_SECOND
    stood,ankles,at:=d.m.record.stands,d.f.ankles,d.f.at
    poses:=walker.steer(&d.m,&d.world.bodies,&d.d,wish,DT,METRE)
    if walker.before(&d.m,&d.world.bodies,&d.d,&poses,DT,METRE)!=.None || things.step(d.world)!=.None do stop("step")
    walker.after(&d.m,&d.world.bodies,&d.d,DT,METRE)
    d.f=walker.feel(&d.m,&d.world.bodies,&d.d,METRE)
    d.steps+=1
    if len(os.args)>3 && os.args[3]=="contacts" do contacts(d)
    for leg in 0..<walker.LEGS do if stood[leg] && d.m.record.stands[leg] do d.slip+=linalg.length(d.f.ankles[leg].xy-ankles[leg].xy)
    d.way+=linalg.length((d.f.at-at).xy)
    d.lean=max(d.lean,math.to_degrees(math.acos(min(d.f.axes[2].z,1))))
    if d.lean>45 do stop("the machine fell at",d.f.at)
}
report :: proc(d:^Drive,what:string,far:f64) {
    seconds:=f64(d.steps-d.from)/things.STEPS_A_SECOND
    fmt.printf("%s: %.1f m in %.1f s, %.2f m/s; leans %.1f degrees, slips %.0f mm a metre; %.1f kW, air %.0f J a metre\n",
        what,far,seconds,far/seconds,d.lean,1000*d.slip/far,(d.battery-d.m.power.battery)/seconds/1000,(used_air(d)-d.air)/far)
}
halt :: proc(d:^Drive,what:string) {
    begin(d)
    for d.m.gait.walks || d.steps-d.from<60 {
        drive(d,{})
        if d.steps-d.from>20*things.STEPS_A_SECOND do stop("it doesn't come to stand",what)
    }
    fmt.printf("%s: stands after %.1f m and %.1f s, leant %.1f degrees\n",what,linalg.length((d.f.at-d.first).xy),f64(d.steps-d.from)/things.STEPS_A_SECOND,d.lean)
    for _ in 0..<2*things.STEPS_A_SECOND do drive(d,{})
}

// Along the middle, 48 m of each ground, with a stop on each.
strip :: proc(world:^things.World,at:[3]f32) {
    d:Drive
    place(&d,world,at)
    for what,i in ([3]string{"hard","gravel","wet"}) {
        end:=f64(48*(i+1))
        for stopped in 0..<2 {
            // Ten metres to get up to speed, then it counts.
            for goal in ([2]f64{d.f.at.x+10,end-22 if stopped==0 else end-2}) {
                begin(&d)
                for d.f.at.x<goal {
                    aside:=f64(at.y)/METRE-d.f.at.y
                    drive(&d,{move={1,0},look={clamp(aside-3*d.f.forward.y,-1,1),0}})
                }
            }
            report(&d,what,d.f.at.x-d.first.x)
            if stopped==0 do halt(&d,what)
        }
    }
    if abs(d.f.at.y-f64(at.y)/METRE)>3 do stop("it left the strip",d.f.at)
    remove(&d)
}

// 27 m east, round a half circle of 6 m, and back to the foot of the stairs.
turn :: proc(world:^things.World,at:[3]f32) {
    RADIUS :: 6.0
    for stick in ([2]f64{0.5,0.75}) {
        d:Drive
        place(&d,world,at)
        middle:=[2]f64{f64(at.x)/METRE+27,f64(at.y)/METRE+RADIUS}
        furthest:=0.0
        begin(&d)
        for {
            from:=d.f.at.xy-middle
            along,off:=[2]f64{1,0},-RADIUS-from.y        // off: metres to the left of the line's middle it should go
            bend:=0.0
            if from.x>0 {
                out:=linalg.length(from)
                along,off,bend={-from.y/out,from.x/out},out-RADIUS,1/RADIUS
            } else if from.y>0 {
                along,off={-1,0},from.y-RADIUS
                if from.x< -5 do break
            }
            // How far the nose is left of the way.
            nose:=along.x*d.f.forward.y-along.y*d.f.forward.x
            if along.x*d.f.forward.x+along.y*d.f.forward.y<0 do stop("it looks backwards",d.f.at)
            furthest=max(furthest,abs(off))
            speed:=stick*d.d.gait.forward
            drive(&d,{move={stick,0},look={clamp((speed*bend+0.3*off-1.0*nose)/d.d.gait.turning,-1,1),0}})
            if d.steps>60*things.STEPS_A_SECOND do stop("the turn takes too long",d.f.at)
        }
        report(&d,fmt.tprintf("turn, stick at %.2f, %.2f m from the middle of the 6 m lane",stick,furthest),d.way)
        halt(&d,"turn")
        if furthest>2 do stop("it left the lane")
        remove(&d)
    }
}

remove :: proc(d:^Drive) {
    has:[walker.BODIES]physics.Handle
    parts:=has[:walker.bodies(&d.m)]
    for &p,i in parts do p,_=physics.find(&d.world.bodies,d.m.first+u64(i))
    physics.remove_part(&d.world.bodies,parts)
}
