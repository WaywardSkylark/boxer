// SPDX-License-Identifier: GPL-2.0-or-later
package move

import "core:math"
import "core:testing"

floor :: proc(_:rawptr,a,b,lo,hi:Vec)->Hit {
    if b.z+lo.z>=0 do return {fraction=1,end=b}
    t:=clamp((a.z+lo.z)/(a.z-b.z),0,1)
    return {fraction=t,end=a+t*(b-a),normal={0,0,1}}
}

@(test)
jump_release :: proc(t:^testing.T) {
    env:=Space{trace=floor}
    s:=State{pos={0,0,24}}
    cmd:=Input{ms=16,axes={0,0,127}}
    s=advance(s,cmd,env)
    testing.expect(t,s.pos.z>24 && !s.grounded && s.jump_held)
    for _ in 0..<70 do s=advance(s,cmd,env)
    testing.expect(t,s.grounded && s.velocity.z==0)
    s=advance(s,{ms=16},env)
    testing.expect(t,advance(s,cmd,env).velocity.z>200)
}

@(test)
crouch_and_fly :: proc(t:^testing.T) {
    env:=Space{trace=floor}
    s:=State{pos={0,0,24}}
    for _ in 0..<30 do s=advance(s,{ms=16,axes={127,0,-127}},env)
    testing.expect(t,s.crouch && eye(s)==12 && s.velocity.x==80)
    s=advance(s,{ms=16},env)
    testing.expect(t,!s.crouch && eye(s)==26)
    s=advance(s,{ms=100,axes={0,0,-127},noclip=true},{})
    testing.expect(t,s.pos.z<24)
}

// Hold forward and right. Try quarter-degree turns from the direction
// of travel and keep the one giving the most horizontal speed.
best_turn :: proc(s:State,ms:int,up:f32,env:Space)->State {
    heading:=math.atan2(s.velocity.y,s.velocity.x)*(180/math.PI)
    best:State
    top:f32= -1
    for i in 0..<720 {
        next:=advance(s,{ms=ms,axes={127,127,up},yaw=heading+0.25*f32(i)},env)
        if speed:=horizontal_speed(next); speed>top do best,top=next,speed
    }
    return best
}

horizontal_speed :: proc(s:State)->f32 {
    v:=s.velocity
    return math.sqrt(v.x*v.x+v.y*v.y)
}

@(test)
circle_and_strafe_jumps :: proc(t:^testing.T) {
    env:=Space{trace=floor}
    targets:=[2]f32{780,751}
    for pattern,i in ([][]int{{8},{16,17,17}}) {
        s:=State{pos={0,0,24}}
        elapsed,jumps:=0,0
        last:f32
        // Bound the run even if a regression prevents landing.
        for frame in 0..<600 {
            ms:=pattern[frame%len(pattern)]
            if elapsed<800 {
                s=advance(s,{ms=ms,axes={127,0,0}},env)
            } else if elapsed<1200 {
                s=best_turn(s,ms,0,env)
                last=horizontal_speed(s)
            } else {
                if jumps==0 && s.grounded do testing.expect(t,last>320)
                s=best_turn(s,ms,s.grounded ? 127 : 0,env)
                if s.grounded {
                    speed:=horizontal_speed(s)
                    testing.expect(t,speed>last)
                    last=speed
                    jumps+=1
                    if jumps==3 do break
                }
            }
            elapsed+=ms
        }
        testing.expectf(t,jumps==3 && abs(last-targets[i])<2,
            "%v ms, %d jumps, %.2f units/s, expected about %.0f",pattern,jumps,last,targets[i])
    }
}

// A raised attempt can scrape a nearly vertical side on the way down.
// Keep the ordinary slide unless the higher landing can support the walk.
@(test)
step_beside_a_crate :: proc(t:^testing.T) {
    for scrape in ([2]bool{true,false}) {
        side:=scrape
        f:=Frame{dt=0.016,top=32,space={data=&side,trace=proc(data:rawptr,a,b,lo,hi:Vec)->Hit {
            if a.z==24 && b.x>1 {
                return {fraction=1/b.x,end={1,0,24},normal={-1,0,0}}
            }
            if b.z<a.z && a.x>1 {
                if (cast(^bool)data)^ do return {end=a,normal={-1,0,0.000094}}
                return {fraction=0.5,end=(a+b)*0.5,normal={0,0,1}}
            }
            return floor(nil,a,b,lo,hi)
        }}}
        s:=State{pos={0,0,24},velocity={150,0,0}}
        ordinary:=s
        slide(&f,&ordinary,false)
        step_slide(&f,&s,false)
        if side {
            testing.expect_value(t,s.pos,ordinary.pos)
            testing.expect_value(t,s.velocity,ordinary.velocity)
        } else {
            testing.expect(t,s.pos.z==33 && s.pos.x>1)
        }
    }
}

// Someone without footing comes down from any height: the ground takes the fall and leaves the way over it. Then they stop.
@(test)
lands_knocked :: proc(t:^testing.T) {
    env:=Space{trace=floor}
    for i in 0..<200 {
        s:=State{pos={0,0,60+f32(i)*0.37},velocity={200,0,0},knocked=2000}
        for _ in 0..<60 do s=advance(s,{ms=16},env)
        testing.expectf(t,s.grounded && s.knocked>0 && s.velocity=={200,0,0},"from %.1f: %v",60+f32(i)*0.37,s.velocity)
        for _ in 0..<120 do s=advance(s,{ms=16},env)
        testing.expect(t,s.knocked==0 && s.velocity=={})
    }
}
