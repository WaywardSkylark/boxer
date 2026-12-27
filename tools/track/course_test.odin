// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:math"
import "core:testing"
import "../../src/lib/physics"

// The ground is what its name says, and the judge sees a machine that only glides along it.
@(test)
ground_is_as_named :: proc(t:^testing.T) {
    height :: proc(w:^physics.World,x,y:f64)->(z:f64,normal:[3]f32) {
        hit,found:=physics.ray(w,{f32(x),f32(y),60}*M,{0,0,-120*M})
        return found ? f64(hit.at.z/M) : -99,hit.normal
    }
    for kind in Section {
        w:physics.World
        testing.expect_value(t,physics.init(&w,{gravity={0,0,-9.8*M},metre=M}),physics.Error.None)
        defer physics.destroy(&w)
        line,from,to:=lay(&w,kind,5,0)
        before,_:=height(&w,from-0.2,0)
        testing.expectf(t,abs(before)<1e-3 && to-from>18,"%v: %v, %v to %v",kind,before,from,to)
        low,high,lean:=0.0,0.0,f32(0)
        for x:=from+0.01;x<to;x+=0.05 {
            z,n:=height(&w,x,0)
            low,high=min(low,z),max(high,z)
            if n.z<1 do lean=max(lean,math.to_degrees(math.acos(min(n.z,1))))
        }
        #partial switch kind {
        case .Up: testing.expectf(t,abs(high-30*math.sin(math.to_radians(f64(15))))<0.05 && abs(lean-15)<0.1,"%v %v",high,lean)
        case .Down: testing.expectf(t,abs(low+30*math.sin(math.to_radians(f64(15))))<0.05 && abs(lean-15)<0.1,"%v %v",low,lean)
        case .Across: testing.expectf(t,abs(lean-15)<0.1 && high-low<0.01,"%v %v %v",lean,low,high)
        case .Steps: testing.expectf(t,abs(high-0.9)<1e-3 && abs(low)<1e-3,"%v %v",low,high)
        case .Gaps: testing.expectf(t,abs(low+1)<1e-3 && abs(high)<1e-3,"%v %v",low,high)
        case .Stones: testing.expectf(t,high<=STONE+1e-3,"%v",high)
        case: testing.expectf(t,abs(low)+abs(high)<1e-3,"%v: %v %v",kind,low,high)
        }
        if kind==.Stones do continue
        Glide :: struct { x,y,falls,speed:f64 }
        g:=Glide{falls=from+5 if kind==.Wet else 1e9}
        j:=Judged{data=&g,
            step=proc(data:rawptr,w:^physics.World,line:Course,stick,dt:f64)->bool {
                g:=cast(^Glide)data
                _,along:=where_on(line,{g.x,g.y})
                g.speed=5 if stick>0 else max(g.speed-2.5*dt,0)
                to:=point_on(line,along+g.speed*dt)
                g.x,g.y=to.x,to.y
                return true
            },
            see=proc(data:rawptr,w:^physics.World)->Seen { g:=cast(^Glide)data; return {at={g.x,g.y,0},speed={g.speed,0,0},fallen=g.x>g.falls,why="it tipped over"} },
            shove=proc(data:rawptr,w:^physics.World,faster:[3]f64) {},
        }
        r:=judge(&j,&w,kind,line,from,to,1,1.0/60)
        if kind==.Wet do testing.expectf(t,r.end==.Fell && abs(r.at-5)<0.2,"%v",r)
        else do testing.expectf(t,r.end==.Through && abs(r.metres-(to-from))<0.1 && abs(r.metres/r.seconds-5)<0.1,"%v: %v",kind,r)
        if kind==.Level {
            testing.expectf(t,abs(r.stop-5)<0.1,"it stops within %v m",r.stop)
            g={falls=2}
            early:=judge(&j,&w,kind,line,from,to,1,1.0/60)
            testing.expect(t,early.end==.Before && early.why=="it tipped over")
            testing.expect(t,abs(early.at-2)<0.1 && abs(early.before_time-0.4)<0.02)
            testing.expect(t,early.seconds==0 && early.metres==0)
        }
    }
}

// At 70 m/s too the ground is level, long enough, and as wide as it says.
@(test)
fast_ground_is_long_enough :: proc(t:^testing.T) {
    for kind in ([]Section{.Level,.Bend}) {
        w:physics.World
        testing.expect_value(t,physics.init(&w,{gravity={0,0,-9.8*M},metre=M}),physics.Error.None)
        defer physics.destroy(&w)
        line,from,to:=lay(&w,kind,70,0)
        testing.expectf(t,abs(from-980)<1e-6 && to-from>=840-1e-6,"%v: %v to %v",kind,from,to)
        if kind==.Bend do testing.expectf(t,line.radius>1490 && line.radius<1510,"%v",line)
        for along:=0.0;along<to+50;along+=9.7 {
            q:=point_on(line,along)
            left,on:=where_on(line,q)
            testing.expectf(t,abs(left)<1e-6 && abs(on-along)<1e-6,"%v at %v: %v %v",kind,along,left,on)
            for beside in ([]f64{-11,11}) {
                hit,found:=physics.ray(&w,{f32(q.x),f32(q.y+beside),2}*M,{0,0,-4*M})
                testing.expectf(t,found && abs(hit.at.z/M)<1e-3 && hit.normal.z>0.9999,"%v at %v: %v",kind,along,hit)
            }
        }
    }
}

// The rider's circle: straight ahead no turn, and in a bend the turn that keeps to it.
@(test)
the_rider_follows_the_way :: proc(t:^testing.T) {
    straight:=follows({},{at={3,0,1},speed={5,0,0},ahead={1,0,0}},3,5)
    testing.expect_value(t,straight.turn,0.0)
    beside:=follows({},{at={3,1,1},speed={5,0,0},ahead={1,0,0}},3,5)
    testing.expect(t,beside.turn<-0.5)
    bend:=follows({radius=30,run_up=0},{speed={6,0,0},ahead={1,0,0}},0,6)
    testing.expectf(t,abs(bend.turn-6.0/30)<0.002,"%v",bend.turn)
    back:=follows({},{at={3,0.1,1},speed={},ahead={-1,0,0}},3,5)
    testing.expect(t,abs(back.turn)==1)
    testing.expect(t,follows({},{at={3,1,1},ahead={1,0,0}},3,0)=={})
}

@(test)
course_arguments :: proc(t:^testing.T) {
    for arg in ([]string{"stick=0","target=nan","hz=19","only=-1","only=10","threads=1.5","sub=65","starts=","trace"}) {
        _,_,problem:=course_value(arg)
        testing.expectf(t,problem!="","accepted %s",arg)
    }
    for arg in ([]string{"stick=0.01","target=80","hz=960","only=0","only=9","threads=2","sub=1","starts=100"}) {
        _,_,problem:=course_value(arg)
        testing.expectf(t,problem=="","%s: %s",arg,problem)
    }
}
