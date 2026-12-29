// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:math"
import c "../console"

// Only local games that register the stick panel opt in. Other clients
// retain their per-axis bindings, scale factors and thresholds.
round_sticks :: proc(s:^Shell)->bool {
    return s.seats.exclusive && c.find(&s.console,"j_aimX")!=nil
}

// Rescale the usable radius before shaping it. Even a square gate can
// never exceed full speed, and the two components keep their ratio.
stick_pair :: proc(x,y:i16,dead,curve:f32)->[2]f32 {
    dx,dy:=f32(x)/32767,f32(y)/32767
    radius:=math.sqrt(dx*dx+dy*dy)
    if radius<=dead do return {}
    r:=(min(1,radius)-dead)/(1-dead)
    r*=(1-curve)+curve*r
    return [2]f32{dx,dy}*(r/radius)
}

stick_speed :: proc(level:f32,vertical:bool)->f32 {
    mid:=f32(200 if vertical else 300)
    return mid*level/5 if level<=5 else mid+(level-5)*(720-mid)/5
}

// Strafe, forward, yaw and pitch per second, shared by both samplers.
stick_motion :: proc(s:^Shell,axes:[4]i16)->[4]f32 {
    get :: proc(h:^Shell,key:string,lo,hi:f32)->f32 {
        v:=value(h,key)
        return clamp(v,lo,hi) if v==v else lo
    }
    move:=stick_pair(axes[0],axes[1],get(s,"j_moveDead",0,0.4),0)
    aim:=stick_pair(axes[2],axes[3],get(s,"j_aimDead",0,0.4),get(s,"j_aimCurve",0,4)*0.25)
    yaw:=stick_speed(get(s,"j_aimX",1,10),false)
    pitch:=stick_speed(get(s,"j_aimY",1,10),true)
    if get(s,"j_aimInvert",0,1)>0 do pitch= -pitch
    return {move.x,-move.y,-aim.x*yaw,aim.y*pitch}
}
