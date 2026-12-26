// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "../../../src/own"
import "../../../src/own/move"
import "../../../src/core"
import "../../../src/world"

main :: proc() {
    data,e:=os.read_entire_file(os.args[1],context.allocator)
    assert(e==nil)
    defer delete(data)
    w:world.World
    err:core.Errors
    assert(world.load(&w,data,&err)==.None,string(err.message[:err.length]))
    defer world.destroy(&w)
    space:=own.Space{world=&w}
    env:=own.collision(&space)
    for x,i in ([10]f32{-896,-736,-576,-416,-192,-64,64,192,448,448}) {
        s:=move.State{pos={x,480,24}}
        for n in 0..<(i==9 ? 840 : 206) {
            s=move.advance(s,{ms=8,axes={127,0,i==9 ? -127 : 0},yaw=90},env)
        }
        fmt.println("lane",i,s.pos)
        if i<4 {
            assert((s.pos.y>850)==(i!=3))
        } else if i<8 {
            assert((s.pos.z>152)==(i<6))
        } else {
            assert((s.pos.y>912)==(i==9))
        }
    }
    // Full running speed, no strafe. Leave early on short gaps to
    // avoid running right over the far side of the landing platform.
    // Check both sides of the edge, so a misplaced stand cannot pass
    // merely because the jump fell short of the expected coordinate.
    gaps:=[4]f32{64,128,192,320}
    stands:=[4]f32{-896,-704,-448,-128}
    for x,i in stands {
        edge:=x+64+gaps[i]
        for dx in ([2]f32{-1,1}) {
            hit:=own.trace(&space,{edge+dx,1364,130},{edge+dx,1364,80},{},{})
            assert((hit.fraction<1)==(dx>0))
        }
    }
    offsets:=[4]f32{-88,-40,0,0}
    for ms in ([6]int{4,8,10,11,16,17}) {
        for x,i in stands {
            distance:=gaps[i]
            offset:=offsets[i]
            s:=move.State{pos={x+64+offset,1364,120.125},velocity={320,0,0}}
            for n in 0..<1000/ms {
                s=move.advance(s,{ms=ms,axes={127,0,n==0 ? 127 : 0}},env)
                if n==0 do assert(s.velocity.z>0)
                if s.grounded do break
            }
            dx:=s.pos.x-(x+64+distance)
            landed:=s.grounded && s.pos.z>=120 && dx>= -15 && dx<=143
            fmt.println(ms,"ms gap",distance,"landed",landed,"relative x",dx)
            assert(landed==(i<3))
        }
    }
    s:=move.State{pos={624,1630,-130}}
    submerged:=false
    for n in 0..<440 {
        s=move.advance(s,{ms=8,axes={127,0,0},yaw= -90,pitch= -30},env)
        if s.water==3 do submerged=true
    }
    fmt.println("out",s.pos,s.water)
    assert(submerged && s.water==0 && s.pos.y<1268 && s.pos.z>=24)
}
