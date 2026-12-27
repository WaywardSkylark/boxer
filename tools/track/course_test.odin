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
        _,from,to:=lay(&w,kind,10,30,0)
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
        Glide :: struct { x,y:f64, falls:f64 }
        g:=Glide{falls=from+5 if kind==.Wet else 1e9}
        j:=Judged{data=&g,
            step=proc(data:rawptr,w:^physics.World,line:Course,stick,dt:f64)->bool {
                g:=cast(^Glide)data
                _,along:=where_on(line,{g.x,g.y})
                to:=point_on(line,along+5*dt)
                g.x,g.y=to.x,to.y
                return true
            },
            see=proc(data:rawptr,w:^physics.World)->Seen { g:=cast(^Glide)data; return {at={g.x,g.y,0},fallen=g.x>g.falls} },
            shove=proc(data:rawptr,w:^physics.World,faster:[3]f64) {},
        }
        line,a,b:=Course{radius=15,run_up=10} if kind==.Bend else Course{},from,to
        r:=judge(&j,&w,kind,line,a,b,1,1.0/60)
        if kind==.Wet do testing.expectf(t,r.end==.Fell && abs(r.at-5)<0.2,"%v",r)
        else do testing.expectf(t,r.end==.Through && abs(r.metres-(b-a))<0.1 && abs(r.metres/r.seconds-5)<0.1,"%v: %v",kind,r)
    }
}
