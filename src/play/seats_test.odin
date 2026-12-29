// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import "core:sync"
import sdl "vendor:sdl3"
import c "../console"
import sh "../shell"

@(test)
two_local_streams :: proc(t:^testing.T) {
    sync.lock(&virtual_devices)
    defer sync.unlock(&virtual_devices)
    if !sdl.InitSubSystem(sdl.INIT_GAMEPAD) { testing.expect(t,false); return }
    defer sdl.QuitSubSystem(sdl.INIT_GAMEPAD)
    desc:=sdl.VirtualJoystickDesc{version=size_of(sdl.VirtualJoystickDesc),
        type=u16(sdl.JoystickType.GAMEPAD),naxes=6,nbuttons=15,name="Local player"}
    a:=sdl.AttachVirtualJoystick(desc)
    b:=sdl.AttachVirtualJoystick(desc)
    defer if sdl.IsJoystickVirtual(a) do _=sdl.DetachVirtualJoystick(a)
    defer if sdl.IsJoystickVirtual(b) do _=sdl.DetachVirtualJoystick(b)
    count:i32
    ids:=sdl.GetGamepads(&count)
    defer if ids!=nil do sdl.free(ids)
    first:= -1
    for id,i in ids[:count] do if id==a do first=i
    testing.expect(t,first>=0 && b!=0)
    if first<0 || b==0 do return
    p:=new(Program)
    defer free(p)
    s:=&p.shell
    testing.expect(t,sh.init(s,&p.engine.errors)==.None)
    defer sh.destroy(s)
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    p.audio.focused=true
    s.owner=p
    testing.expect(t,pad_settings(&s.console)==.None)
    c.register(&s.console,"in_restart",restart_input)
    c.set(&s.console,"in_joystick","1")
    testing.expect(t,c.execute_line(&s.console,"in_restart")==.None)
    c.set_number(&s.console,"in_joystickNo",f32(first))
    testing.expect(t,start_seats(p,false)==.None)
    poll_pad(p)
    devices:=&p.display.pad.devices
    testing.expect(t,seats_ready(p) && devices[0]==nil && devices[1]!=nil)
    if devices[1]==nil do return
    joy:=sdl.GetGamepadJoystick(devices[1])
    jump,fire:=sh.key_number("PAD0_A"),sh.key_number("MOUSE1")
    testing.expect(t,sdl.SetJoystickVirtualAxis(joy,1,-26000))
    testing.expect(t,sdl.SetJoystickVirtualAxis(joy,2,24000))
    testing.expect(t,sdl.SetJoystickVirtualButton(joy,0,true))
    poll_pad(p)
    poll_pad(p)
    sh.key_event(s,fire,true,1)
    sh.key_event(s,fire,false,2)
    sh.mouse_event(s,-20,0)
    one,two:=sh.seat_command(s,0,8,0,0),sh.seat_command(s,1,8,180,0)
    testing.expect(t,one.yaw>0 && one.ahead==0 && one.pressed[fire] && !one.held[fire] && !one.pressed[jump])
    testing.expect(t,two.yaw<180 && two.ahead>0 && two.ahead<1 && !two.pressed[fire] && two.pressed[jump])
    for _ in 0..<4 {
        one=sh.seat_command(s,0,8,one.yaw,one.pitch)
        two=sh.seat_command(s,1,8,two.yaw,two.pitch)
        testing.expect(t,one.pressed=={} && two.pressed=={} && two.held[jump])
    }
    testing.expect(t,start_seats(p,true)==.None)
    poll_pad(p)
    testing.expect(t,seats_ready(p) && devices[0]!=nil && devices[1]!=nil)
    if devices[0]==nil || devices[1]==nil do return
    testing.expect(t,sdl.GetGamepadID(devices[0])==a && sdl.GetGamepadID(devices[1])==b)
    // Reopening a virtual device can reset its axes. Feed this pair afresh.
    joy=sdl.GetGamepadJoystick(devices[0])
    testing.expect(t,sdl.SetJoystickVirtualAxis(joy,2,26000))
    testing.expect(t,sdl.SetJoystickVirtualAxis(sdl.GetGamepadJoystick(devices[1]),0,20000))
    // A complete tap between polls, consumed in reverse seat order.
    ev:sdl.Event
    ev.type=.GAMEPAD_BUTTON_DOWN
    ev.gbutton.which=b
    ev.gbutton.button=0
    seat_event(p,&ev)
    ev.type=.GAMEPAD_BUTTON_UP
    seat_event(p,&ev)
    sh.mouse_event(s,40,50)
    poll_pad(p)
    two=sh.seat_command(s,1,8,180,0)
    one=sh.seat_command(s,0,8,0,0)
    testing.expect(t,one.yaw<0)
    testing.expect(t,one.pitch==0)
    testing.expect(t,!one.pressed[jump])
    testing.expect(t,two.right>0 && one.right==0)
    testing.expect(t,two.yaw==180 && two.pitch==0 && two.pressed[jump] && !two.held[jump])
    testing.expect(t,sh.seat_command(s,1,8,180,0).pressed=={})
    testing.expect(t,sdl.DetachVirtualJoystick(a))
    poll_pad(p)
    testing.expect(t,!seats_ready(p) && sh.seat_command(s,0,8,40,10)=={})
    testing.expect(t,scan_pads(p)==.None && sdl.GetGamepadID(devices[1])==b)
    testing.expect(t,stop_seats(p)==.None && !s.seats.active)
}
