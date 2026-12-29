// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package play

import "core:strings"
import sdl "vendor:sdl3"
import c "../console"
import "../core"
import sh "../shell"

Pad :: struct {
    devices:[2]^sdl.Gamepad,
    device:^sdl.Gamepad,
    buttons:[21]bool,
    directions:[10]bool,
}

pad_settings :: proc(con:^c.Console)->core.Kind {
    c.get(con,"in_joystick","0",c.ARCHIVE|c.LATCH) or_return
    c.get(con,"in_joystickNo","0",c.ARCHIVE) or_return
    c.get(con,"in_joystickUseAnalog","0",c.ARCHIVE) or_return
    c.get(con,"in_availableJoysticks","",c.ROM) or_return
    c.get(con,"joy_threshold","0.15",c.ARCHIVE) or_return
    return .None
}

restart_input :: proc(con:^c.Console,_:[]string)->core.Kind {
    p:=owner(con.host)
    pad_settings(con) or_return
    if p.display==nil || p.display.window==nil do return .None
    return scan_pads(p)
}

scan_pads :: proc(p:^Program)->core.Kind {
    con,pad:=&p.shell.console,&p.display.pad
    count:i32
    ids:=sdl.GetGamepads(&count)
    defer if ids!=nil do sdl.free(ids)
    names:strings.Builder
    defer strings.builder_destroy(&names)
    for id in ids[:count] {
        if name:=sdl.GetGamepadNameForID(id); name!=nil do strings.write_string(&names,string(name))
        strings.write_byte(&names,'\n')
    }
    c.set(con,"in_availableJoysticks",strings.to_string(names),.Engine) or_return
    index:=number(p,"in_joystickNo")
    if index<0 || index>=int(count) {
        index=0
        c.set_number(con,"in_joystickNo",0) or_return
    }
    if p.shell.seats.active { scan_seats(p,ids[:count],index); return .None }
    id:sdl.JoystickID
    if count>0 && number(p,"in_joystick")!=0 do id=ids[index]
    if pad.device!=nil {
        if sdl.GamepadConnected(pad.device) && sdl.GetGamepadID(pad.device)==id do return .None
        pad_state(p,{},{})
        sdl.CloseGamepad(pad.device)
        pad^={}
    }
    if id!=0 {
        pad.device=sdl.OpenGamepad(id)
        if pad.device==nil do c.say(con,"Cannot open gamepad: %s\n",string(sdl.GetError()))
    }
    return .None
}

PAD_AXES := [?][4]string{
    {"+forward","+back","j_forward","j_forward_axis"},
    {"+moveright","+moveleft","j_side","j_side_axis"},
    {"+lookdown","+lookup","j_pitch","j_pitch_axis"},
    {"+left","+right","j_yaw","j_yaw_axis"},
    {"+moveup","+movedown","j_up","j_up_axis"},
}

pad_setup :: proc(con:^c.Console,_:[]string)->core.Kind {
    s:=&owner(con.host).shell
    joystick:=c.find(con,"in_joystick")
    if joystick.integer==0 || joystick.latched {
        c.set(con,"in_joystick","1",.Engine) or_return
        restart_input(con,nil) or_return
        c.say(con,"set in_joystick 1\n")
    }
    if !sh.enabled(s,"in_joystickUseAnalog") {
        c.set(con,"in_joystickUseAnalog","1",.Engine) or_return
        c.say(con,"set in_joystickUseAnalog 1\n")
    }
    for pair in ([][2]string{{"j_forward","-0.003876"},{"j_side","0.003876"}}) {
        v:=c.find(con,pair[0])
        initial,_:=c.number(v.initial)
        if v.number==initial {
            c.set(con,v.name,pair[1],.Engine) or_return
            c.say(con,"set %s %s\n",v.name,v.value)
        } else {
            c.say(con,"kept %s %s\n",v.name,v.value)
        }
    }
    for pair in ([][2]string{
        {"PAD0_RIGHTTRIGGER","+attack"},{"PAD0_LEFTTRIGGER","+zoom"},
        {"PAD0_A","+moveup"},{"PAD0_B","+movedown"},{"PAD0_X","+button2"},
        {"PAD0_LEFTSHOULDER","weapprev"},{"PAD0_RIGHTSHOULDER","weapnext"},
        {"PAD0_BACK","+scores"},{"PAD0_START","togglemenu"},
        {"PAD0_LEFTSTICK_UP","+forward"},{"PAD0_LEFTSTICK_DOWN","+back"},
        {"PAD0_LEFTSTICK_LEFT","+moveleft"},{"PAD0_LEFTSTICK_RIGHT","+moveright"},
        {"PAD0_RIGHTSTICK_UP","+lookup"},{"PAD0_RIGHTSTICK_DOWN","+lookdown"},
        {"PAD0_RIGHTSTICK_LEFT","+left"},{"PAD0_RIGHTSTICK_RIGHT","+right"},
    }) {
        key:=sh.key_number(pair[0])
        old:=s.bindings[key]
        if old=="" {
            sh.bind_key(s,key,pair[1])
            c.say(con,"bind %s %s\n",pair[0],pair[1])
        } else {
            c.say(con,"kept %s %s\n",pair[0],old)
        }
        if key>=sh.key_number("PAD0_LEFTSTICK_LEFT") {
            cmd:=s.bindings[key]
            for row in PAD_AXES {
                if (c.same(cmd,row[0]) || c.same(cmd,row[1])) && sh.value(s,row[2])==0 {
                    c.say(con,"%s inactive while %s is zero\n",pair[0],row[2])
                }
            }
        }
    }
    return .None
}

// Analog directions are determined by their key bindings. A trigger bound
// to +attack still acts like a button with analog movement enabled.
axis_binding :: proc(s:^sh.Shell,key:int)->(axis:int,sign:i32) {
    cmd:=s.bindings[key]
    if len(cmd)==0 || cmd[0]!='+' do return 0,0
    for row in PAD_AXES {
        if c.same(cmd,row[0]) { sign=1 }
        else if c.same(cmd,row[1]) { sign= -1 }
        else { continue }
        if sh.value(s,row[2])<=0 do sign= -sign
        axis=int(c.find(&s.console,row[3]).integer)
        if axis<0 || axis>=len(s.axes) do return 0,0
        return
    }
    return 0,0
}

// A focus or catcher change can release the shell key before SDL reports
// the physical release. Do not send a second minus command or count it twice.
pad_key :: proc(s:^sh.Shell,key:int,pressed:bool,now:i32) {
    if pressed || s.down[key] do sh.key_event(s,key,pressed,now)
}

pad_state :: proc(p:^Program,buttons:[21]bool,axes:[6]i16) {
    pad,s,now:=&p.display.pad,&p.shell,i32(p.wall)
    first:=sh.key_number("PAD0_A")
    for pressed,i in buttons {
        if pressed!=pad.buttons[i] {
            pad_key(s,first+i+(i>=15 ? 10 : 0),pressed,now)
        }
    }
    pad.buttons=buttons
    analog:=sh.enabled(s,"in_joystickUseAnalog") && !(local_game(p) && s.catcher&2!=0)
    threshold:=clamp(sh.value(s,"joy_threshold"),0,1)
    directions:[10]bool
    translated:[16]i32
    base:=first+15
    s.triggers={}
    s.sticks={axes[0],axes[1],axes[2],axes[3]}
    for raw,i in axes {
        // A trigger has a physical zero. Preserve the whole travel even
        // when the sticks use a dead zone or act like buttons.
        if i>=4 && raw>0 && local_game(p) && s.catcher==0 {
            if s.seats.exclusive {
                s.triggers[i-4]=f64(raw)/32767
                continue
            }
            bind:=s.bindings[base+i+4]
            if c.same(bind,"+sideleft") || c.same(bind,"+sideright") {
                side:=int(c.same(bind,"+sideright"))
                s.triggers[side]=max(s.triggers[side],f64(raw)/32767)
                continue
            }
        }
        if raw==0 || threshold>=1 do continue
        f:=(f32(abs(i32(raw)))/32767-threshold)/(1-threshold)
        if f<=0 do continue
        amount:=i32(32767*f)
        if amount==0 || (i>=4 && raw<0) do continue
        direction:=i<4 ? 2*i+int(raw>0) : i+4
        if s.seats.exclusive && s.catcher==0 && i<4 {
            translated[i]=amount if raw>0 else -amount
            continue
        }
        if analog {
            axis,sign:=axis_binding(s,base+direction)
            if sign!=0 {
                if i==3 && local_game(p) && sh.value(s,"j_pitch")<0 do sign= -sign
                translated[axis]=amount*sign
                continue
            }
        }
        directions[direction]=true
    }
    // Release the old direction first when a stick crosses the origin.
    for down in ([2]bool{false,true}) {
        for held,i in directions {
            if held==down && held!=pad.directions[i] do pad_key(s,base+i,held,now)
        }
    }
    pad.directions=directions
    s.axes=translated
}

poll_pad :: proc(p:^Program) {
    if p.shell.seats.active { poll_seats(p); return }
    pad:=&p.display.pad
    if pad.device==nil do return
    buttons:[21]bool
    axes:[6]i16
    if p.audio.focused && sdl.GamepadConnected(pad.device) {
        sdl.UpdateGamepads()
        for &b,i in buttons do b=sdl.GetGamepadButton(pad.device,sdl.GamepadButton(i))
        for &v,i in axes do v=sdl.GetGamepadAxis(pad.device,sdl.GamepadAxis(i))
    }
    pad_state(p,buttons,axes)
}
