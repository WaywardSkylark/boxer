// SPDX-License-Identifier: GPL-2.0-or-later
package move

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
