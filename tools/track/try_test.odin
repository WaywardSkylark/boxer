// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:math"
import "core:strings"
import "core:testing"
import "../../src/bodies"

// A table: one leg under each corner, a motor at its top.
@(private="file")
TABLE :: `{ name: "table", mass: 40, source: {kind: "battery", energy: 100000, power: 2000},
  parts: [
    {name: "top", box: [1, 0.6, 0.1], share: 0.8},
    {name: "leg", of: "top", at: [0, 0.25, 0], to: [0, 0, -0.3], thick: 0.05, share: 0.025, mirror: true, copies: [{name: "1", at: [0.4, 0, 0]}, {name: "2", at: [-0.4, 0, 0]}],
      joint: {name: "hip", forward: [-60, 60], sideways: [-30, 45]}},
    {name: "shin", of: "leg", to: [0, 0, -0.3], thick: 0.04, share: 0.025, joint: {name: "knee", forward: [-120, 0]}, touches: [[0, 0, -0.3]], grip: 1} ],
  drives: [
    {name: "a", kind: "motor", over: ["hip"], torque: 100, speed: 20}, {name: "b", kind: "motor", over: ["hip.sideways"], torque: 100, speed: 20},
    {name: "c", kind: "motor", over: ["knee"], torque: KNEE, speed: 20} ] }`

@(test)
the_try_weighs_and_finds_the_weak_joint :: proc(t:^testing.T) {
    for knee in ([]string{"100","0.5"}) {
        b:bodies.Body
        text,_:=strings.replace(TABLE,"KNEE",knee,1,context.temp_allocator)
        p:=bodies.read(&b,transmute([]u8)text)
        defer bodies.destroy(&b)
        testing.expect_value(t,p.text,"")
        r:=try_body(&b,0,1)
        testing.expect_value(t,r.problem,"")
        testing.expect_value(t,len(r.used),3)
        if knee=="100" {
            testing.expectf(t,r.fell=="" && r.weak.name=="" && len(r.feet)==4,"%v %v",r.fell,r.weak)
            for f in r.feet do testing.expectf(t,abs(f.push-98)<2,"%s carries %v N",f.name,f.push)
        } else do testing.expectf(t,strings.has_prefix(r.weak.name,"knee of shin.") && r.weak.asked>1,"%v",r.weak)
        // Drawn: one rod for each part of a leg, and the outline of the top.
        plan:=draw_plan(&b)
        testing.expect_value(t,strings.count(plan,`stroke-linecap="round"`),2*8)
        testing.expect_value(t,strings.count(plan,"<polygon"),2)
        testing.expect(t,!strings.contains(plan,"NaN") && !strings.contains(plan,"%!"))
        o:=strings.builder_make(context.temp_allocator)
        tell(&o,&b,&r,0)
        testing.expect(t,!strings.contains(strings.to_string(o),"%!") && !strings.contains(strings.to_string(o),"NaN"))
    }
}

@(test)
the_outline_of_a_box :: proc(t:^testing.T) {
    hull:[17][2]f64
    n:=around_all({{0,0},{2,0},{0,1},{2,1},{1,0.5},{0,0},{2,1},{1,0}},&hull)
    testing.expect_value(t,n,4)
    area:=0.0
    for i in 0..<n { a,b:=hull[i],hull[(i+1)%n]; area+=(a.x*b.y-a.y*b.x)/2 }
    testing.expect(t,math.abs(math.abs(area)-2)<1e-12)
}
