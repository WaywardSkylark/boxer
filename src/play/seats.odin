// SPDX-License-Identifier: GPL-2.0-or-later
package play

import sdl "vendor:sdl3"
import "../core"
import sh "../shell"

start_seats :: proc(p:^Program,two_pads:bool)->core.Kind {
    d:=p.display
    if d==nil do return core.raise_error(&p.engine.errors,.Drop,"Local controls need a display")
    if p.shell.seats.active do close_seats(p)
    pad_state(p,{},{})
    if d.pad.device!=nil do sdl.CloseGamepad(d.pad.device)
    d.pad={}
    sh.clear_keys(&p.shell)
    sh.flush_seats(&p.shell)
    p.shell.seats={active=true,two_pads=two_pads}
    return scan_pads(p)
}

close_seats :: proc(p:^Program) {
    for &device in p.display.pad.devices {
        if device!=nil do sdl.CloseGamepad(device)
        device=nil
    }
    p.shell.seats={}
}

stop_seats :: proc(p:^Program)->core.Kind {
    if !p.shell.seats.active do return .None
    sh.clear_keys(&p.shell)
    sh.flush_seats(&p.shell)
    close_seats(p)
    return scan_pads(p)
}

seats_ready :: proc(p:^Program)->bool {
    return p.shell.seats.ready && p.audio.focused && p.shell.catcher==0
}

// Keep connected devices in their seats across list reordering. Fill only
// empty seats, starting at the user's preferred joystick on initial entry.
scan_seats :: proc(p:^Program,ids:[]sdl.JoystickID,index:int) {
    seats,pads:=&p.shell.seats,&p.display.pad.devices
    for &device,i in pads {
        if device==nil || sdl.GamepadConnected(device) do continue
        sdl.CloseGamepad(device)
        device=nil
        seats.inputs[i]={}
        seats.ready=false
    }
    if number(p,"in_joystick")==0 {
        for &device in pads {
            if device!=nil do sdl.CloseGamepad(device)
            device=nil
        }
        seats.inputs={}
        seats.ready=false
        return
    }
    for &device,i in pads {
        if device!=nil || i==0 && !seats.two_pads do continue
        for k in 0..<len(ids) {
            id:=ids[(index+k)%len(ids)]
            if other:=pads[1-i]; other!=nil && sdl.GetGamepadID(other)==id do continue
            device=sdl.OpenGamepad(id)
            if device!=nil do break
        }
    }
}

seat_button :: proc(seat:^sh.Seat,button:int,down:bool) {
    if button>=0 && button<21 do sh.seat_key(seat,sh.key_number("PAD0_A")+button+(button>=15 ? 10 : 0),down)
}

seat_axis :: proc(seat:^sh.Seat,axis:int,raw:i16,threshold:f32) {
    if axis<0 || axis>=6 do return
    magnitude:=min(1,f32(abs(i32(raw)))/32767)
    active:=magnitude>threshold
    first:=sh.key_number("PAD0_LEFTSTICK_LEFT")
    if axis>=4 {
        sh.seat_key(seat,first+axis+4,raw>0 && active)
        return
    }
    seat.raw[axis]=raw
    seat.axes[axis]=0
    if active do seat.axes[axis]=(magnitude-threshold)/(1-threshold)*(raw<0 ? -1 : 1)
    sh.seat_key(seat,first+2*axis,raw<0 && active)
    sh.seat_key(seat,first+2*axis+1,raw>0 && active)
}

// Polling supplies current levels. Also take gamepad transitions so a
// press and release between pictures survive until a simulation tick.
seat_event :: proc(p:^Program,ev:^sdl.Event) {
    if !seats_ready(p) do return
    for device,i in p.display.pad.devices {
        if device==nil do continue
        id:=sdl.GetGamepadID(device)
        seat:=&p.shell.seats.inputs[i]
        if ev.type==.GAMEPAD_AXIS_MOTION {
            if ev.gaxis.which==id do seat_axis(seat,int(ev.gaxis.axis),ev.gaxis.value,clamp(sh.value(&p.shell,"joy_threshold"),0,1))
        } else if ev.gbutton.which==id {
            seat_button(seat,int(ev.gbutton.button),ev.type==.GAMEPAD_BUTTON_DOWN)
        }
    }
}

poll_seats :: proc(p:^Program) {
    s,pads:=&p.shell,&p.display.pad.devices
    was:=s.seats.ready
    ready:=p.audio.focused && s.catcher==0
    sdl.UpdateGamepads()
    buttons:[21]bool
    axes:[6]i16
    if p.audio.focused do for device in pads do if device!=nil && sdl.GamepadConnected(device) {
        for &b,j in buttons do b|=sdl.GetGamepadButton(device,sdl.GamepadButton(j))
        for &v,j in axes do if raw:=sdl.GetGamepadAxis(device,sdl.GamepadAxis(j));abs(i32(raw))>abs(i32(v)) do v=raw
    }
    for device,i in pads {
        if i==0 && !s.seats.two_pads do continue
        if device==nil || !sdl.GamepadConnected(device) {
            ready=false
            s.seats.inputs[i]={}
            continue
        }
        seat:=&s.seats.inputs[i]
        for j in 0..<21 do seat_button(seat,j,sdl.GetGamepadButton(device,sdl.GamepadButton(j)))
        threshold:=clamp(sh.value(s,"joy_threshold"),0,1)
        for j in 0..<6 do seat_axis(seat,j,sdl.GetGamepadAxis(device,sdl.GamepadAxis(j)),threshold)
    }
    s.seats.ready=ready
    // While nobody fights, any pad works the menu. What is still held from the fight counts only when it goes down again.
    if ready { pad_state(p,{},{}) }
    else if was { p.display.pad.buttons=buttons }
    else { pad_state(p,buttons,axes) }
    if !ready || !was {
        sh.flush_seats(s)
    } else if s.seats.two_pads {
        s.mouse,s.previous={},{}
    }
}
