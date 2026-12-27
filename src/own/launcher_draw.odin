// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math"
import "../core"
import "../render/api"
import "move"

draw_rockets :: proc(s:^Session,r:^api.Calls)->core.Kind {
    if r.add_entity==nil || s.flare==0 do return .None
    e:=api.Entity{kind=.Sprite,custom_shader=s.flare}
    for shot in s.launcher.shots {
        if shot.left<=0 do continue
        for j in 0..<5 {
            e.origin=shot.at-shot.dir*f32(j*5)
            e.radius=f32(10-j)
            e.shader_rgba={byte(255-j*44),byte(220-j*52),byte(100-j*25),255}
            r.add_entity(r.data,&e) or_return
        }
    }
    for b in s.launcher.bursts {
        if b.left<=0 do continue
        t:=1-f32(b.left)/260
        v:=255*(1-t)
        if r.add_light!=nil do r.add_light(r.data,b.at,320*(1-t),{1,0.52,0.18},true) or_return
        e.origin=b.at
        e.radius=38+78*t
        e.shader_rgba={byte(v),byte(v*(1-t)),byte(v*0.45),255}
        r.add_entity(r.data,&e) or_return
        for i in 0..<18 {
            sn,cs:=math.sincos(f32(i)*2.4)
            e.origin=b.at+move.Vec{sn,cs,f32(i%7)*0.32-0.75}*((16+f32(i%4)*14)*(2-t)*t)
            e.radius=13-10*t
            e.shader_rgba={byte(v),byte(v*0.55),byte(v*0.1),255}
            r.add_entity(r.data,&e) or_return
        }
    }
    return .None
}

hand_display :: proc(d:Canvas,third:bool)->core.Kind {
    s:=d.s
    id:=s.white
    tint:=api.Color{1,0.64,0.18,1}
    label:="1   ROCKET"
    fraction:=1-f32(s.launcher.wait)/REFIRE
    if s.hand.tool==.Grab {
        tint={0.32,0.93,1,1}
        label="2   GRAB"
        fraction=0
        if s.hand.grab.body!=0 {
            label="2   THROW"
            fraction=s.hand.grab.distance/GRAB_REACH
        }
    } else if s.launcher.wait>REFIRE-90 {
        picture(d,id,0,0,1280,720,{1,0.63,0.19,f32(s.launcher.wait-(REFIRE-90))*0.0016}) or_return
    }
    if barrel:=s.barrels[s.hand.tool]; !third && barrel!=0 {
        recoil:=s.hand.tool==.Launcher ? f32(max(0,s.launcher.wait-620))*0.2 : 0
        if s.hand.tool==.Grab do recoil=f32(max(0,s.hand.push_wait-(PUSH_WAIT-100)))*0.14
        picture(d,barrel,768+recoil,456+recoil+d.top/d.scale,288,288,{1,1,1,1}) or_return
    }
    for sign in ([2]f32{-1,1}) {
        picture(d,id,638,358+sign*11,4,5,{0,0,0,0.8}) or_return
        picture(d,id,638+sign*11,358,5,4,{0,0,0,0.8}) or_return
        picture(d,id,639,358+sign*11,2,5,tint) or_return
        picture(d,id,638+sign*11,359,5,2,tint) or_return
    }
    picture(d,id,638,358,4,4,{1,1,1,1}) or_return
    picture(d,id,1050,630,184,52,{0.02,0.04,0.06,0.85}) or_return
    picture(d,id,1050,630,6,52,tint) or_return
    text(d,1074,640,26,label) or_return
    if fraction>0 do picture(d,id,1056,677,178*fraction,5,tint) or_return
    return .None
}
