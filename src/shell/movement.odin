// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package shell

import "core:math"
import c "../console"
import "../core"
import p "../protocol"

movement_settings :: proc(con:^c.Console) -> core.Kind {
    for pair in ([][2]string{
        {"cl_yawspeed","140"},{"cl_pitchspeed","140"},{"cl_anglespeedkey","1.5"},
        {"cl_run","1"},{"cl_freelook","1"},{"sensitivity","5"},{"cl_mouseAccel","0"},
        {"cl_mouseAccelStyle","0"},{"cl_mouseAccelOffset","5"},
        {"m_pitch","0.022"},{"m_yaw","0.022"},{"m_forward","0.25"},{"m_side","0.25"},{"m_filter","0"},
        {"j_pitch","0.022"},{"j_yaw","-0.022"},{"j_forward","-0.25"},{"j_side","0.25"},{"j_up","0"},
        {"j_pitch_axis","3"},{"j_yaw_axis","2"},{"j_forward_axis","1"},{"j_side_axis","0"},{"j_up_axis","4"},
    }) {
        name := pair[0]
        v := c.get(con,name,pair[1],name=="cl_anglespeedkey" ? 0 : c.ARCHIVE) or_return
        if name=="cl_mouseAccelOffset" do c.check_range(con,v,0.001,50000,false)
        if name[:2]=="j_" && len(name)>5 && name[len(name)-5:]=="_axis" do c.check_range(con,v,0,15,true)
    }
    return .None
}

mouse_event :: proc(s:^Shell,dx,dy:i32) {
    if s.catcher & (2|8)==0 {
        s.mouse += [2]i32{dx,dy}
    } else if s.module_mouse!=nil {
        s.module_mouse(s,dx,dy)
    }
}

joystick_event :: proc(s:^Shell,axis:int,value:i32) -> core.Kind {
    if axis<0 || axis>=len(s.axes) do return core.raise_error(s.console.errors,.Drop,"CL_JoystickEvent: bad axis")
    s.axes[axis]=value
    return .None
}

fraction :: proc(s:^Shell,action:Action) -> f32 {
    b := &s.buttons[action]
    ms := b.held
    b.held=0
    if b.active {
        ms = b.since==0 ? s.now : ms+(s.now-b.since)
        b.since=s.now
    }
    return clamp(f32(ms)/f32(s.elapsed),0,1)
}

value :: proc(s:^Shell,name:string) -> f32 {
    return c.find(&s.console,name).number
}

enabled :: proc(s:^Shell,name:string) -> bool {
    return c.find(&s.console,name).integer!=0
}

move :: proc(x:f32) -> i8 {
    return i8(i32(clamp(x,-128,127)))
}

mouse_move :: proc(s:^Shell,cmd:^p.Command,strafe:bool) {
    d := [2]f32{f32(s.mouse.x),f32(s.mouse.y)}
    if enabled(s,"m_filter") {
        sum := s.mouse+s.previous
        d = [2]f32{f32(sum.x)*0.5,f32(sum.y)*0.5}
    }
    s.previous,s.mouse=s.mouse,{}
    if d.x==0 && d.y==0 do return
    sens,accel := value(s,"sensitivity"),value(s,"cl_mouseAccel")
    if accel!=0 && enabled(s,"cl_mouseAccelStyle") {
        offset := value(s,"cl_mouseAccelOffset")
        rates,powers:[2]f32
        for &axis,i in d {
            rate := abs(axis)/f32(s.elapsed)
            power := math.pow(rate/offset,accel)
            rates[i],powers[i]=rate,power
            axis=sens*(axis+(axis<0 ? -power : power)*offset)
        }
        if s.console.debug.mouse!=0 do c.say(&s.console,"ratex: %f, ratey: %f, powx: %f, powy: %f\n",rates.x,rates.y,powers.x,powers.y)
    } else {
        if accel!=0 {
            rate := f32(math.sqrt(f64(d.x*d.x+d.y*d.y))/f64(s.elapsed))
            sens += rate*accel
            if s.console.debug.mouse!=0 do c.say(&s.console,"rate: %f, accelSensitivity: %f\n",rate,sens)
        }
        d *= sens
    }
    d *= s.zoom
    if strafe {
        cmd.rightmove=move(f32(cmd.rightmove)+value(s,"m_side")*d.x)
    } else {
        s.angles.y-=value(s,"m_yaw")*d.x
    }
    if (s.mlook || enabled(s,"cl_freelook")) && !strafe {
        s.angles.x+=value(s,"m_pitch")*d.y
    } else {
        cmd.forwardmove=move(f32(cmd.forwardmove)-value(s,"m_forward")*d.y)
    }
}

axis_value :: proc(s:^Shell,scale,index:string) -> f32 {
    i := c.find(&s.console,index).integer
    return value(s,scale)*f32(s.axes[clamp(i,0,15)])
}

joystick_move :: proc(s:^Shell,cmd:^p.Command,strafe:bool,speed:f32) {
    if round_sticks(s) {
        if s.catcher!=0 do return
        motion:=stick_motion(s,s.sticks)
        s.angles.y+=speed*motion.z
        s.angles.x+=speed*motion.w
        cmd.rightmove=move(f32(cmd.rightmove)+math.round(127*motion.x))
        cmd.forwardmove=move(f32(cmd.forwardmove)+math.round(127*motion.y))
        return
    }
    yaw := axis_value(s,"j_yaw","j_yaw_axis")
    right := axis_value(s,"j_side","j_side_axis")
    forward := axis_value(s,"j_forward","j_forward_axis")
    pitch := axis_value(s,"j_pitch","j_pitch_axis")
    up := axis_value(s,"j_up","j_up_axis")
    if strafe do yaw,right=right,yaw
    if s.mlook do pitch,forward=forward,pitch
    s.angles.y+=speed*yaw
    s.angles.x+=speed*pitch
    cmd.rightmove=move(f32(cmd.rightmove)+math.trunc(right))
    cmd.forwardmove=move(f32(cmd.forwardmove)+math.trunc(forward))
    cmd.upmove=move(f32(cmd.upmove)+math.trunc(up))
}

// now is the input clock. frame_time drives turning and can be scaled,
// while server_time is the timestamp of the command on the wire.
create_command :: proc(s:^Shell,now,frame_time,server_time:i32) -> (cmd:p.Command) {
    s.elapsed=i32(clamp(u32(now-s.now),1,200))
    s.now=now
    old := s.angles.x
    fast,strafe := s.buttons[.Speed].active,s.buttons[.Strafe].active
    speed := f32(0.001*f64(frame_time)*(fast ? f64(value(s,"cl_anglespeedkey")) : 1))
    if !strafe {
        s.angles.y-=speed*value(s,"cl_yawspeed")*fraction(s,.Right)
        s.angles.y+=speed*value(s,"cl_yawspeed")*fraction(s,.Left)
    }
    s.angles.x-=speed*value(s,"cl_pitchspeed")*fraction(s,.Lookup)
    s.angles.x+=speed*value(s,"cl_pitchspeed")*fraction(s,.Lookdown)
    for i in 0..<15 {
        b := &s.buttons[Action(int(Action.Attack)+i)]
        if b.active || b.pressed do cmd.buttons|=1<<uint(i)
        b.pressed=false
    }
    if s.catcher!=0 do cmd.buttons|=2
    if s.any_down>0 && s.catcher==0 do cmd.buttons|=2048
    run := i32(fast)~c.find(&s.console,"cl_run").integer!=0
    scale:f32=run ? 127 : 64
    if run { cmd.buttons &~= 16 } else { cmd.buttons |= 16 }
    // C truncates each compound assignment to an integer before the next.
    side:f32
    if strafe {
        side=math.trunc(scale*fraction(s,.Right))
        side=math.trunc(side-scale*fraction(s,.Left))
    }
    side=math.trunc(side+scale*fraction(s,.Moveright))
    cmd.rightmove=move(side-scale*fraction(s,.Moveleft))
    cmd.upmove=move(math.trunc(scale*fraction(s,.Up))-scale*fraction(s,.Down))
    cmd.forwardmove=move(math.trunc(scale*fraction(s,.Forward))-scale*fraction(s,.Back))
    mouse_move(s,&cmd,strafe)
    joystick_move(s,&cmd,strafe,speed)
    if s.angles.x-old>90 do s.angles.x=old+90
    if old-s.angles.x>90 do s.angles.x=old-90
    cmd.serverTime,cmd.weapon=server_time,s.weapon
    for angle,i in s.angles do cmd.angles[i]=i32(angle*65536/360)&65535
    return
}
