// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import "../own"
import "core:sync"
import sdl "vendor:sdl3"
import c "../console"
import sh "../shell"

@(test)
pad_bindings :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    s:=&p.shell
    testing.expect(t,sh.init(s,&p.engine.errors)==.None)
    defer sh.destroy(s)
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    testing.expect(t,pad_settings(&s.console)==.None)
    up,down:=sh.key_number("PAD0_LEFTSTICK_UP"),sh.key_number("PAD0_LEFTSTICK_DOWN")
    trigger:=sh.key_number("PAD0_RIGHTTRIGGER")
    sh.bind_key(s,up,"+forward")
    sh.bind_key(s,down,"+back")
    sh.bind_key(s,trigger,"+attack")
    pad_state(p,{},{0,-4000,0,0,0,0})
    testing.expect(t,!s.down[up] && !s.down[down])
    pad_state(p,{},{0,-32768,0,0,0,0})
    testing.expect(t,s.down[up] && !s.down[down])
    pad_state(p,{},{0,32767,0,0,0,0})
    testing.expect(t,!s.down[up] && s.down[down])
    c.set_number(&s.console,"in_joystickUseAnalog",1)
    pad_state(p,{},{0,-32767,0,0,0,32767})
    testing.expect(t,!s.down[up] && !s.down[down] && s.axes[1]==-32767)
    testing.expect(t,s.down[trigger])
    pad_state(p,{},{0,16384,0,0,0,0})
    testing.expect(t,s.axes[1]>13000 && s.axes[1]<14000 && !s.down[trigger])
    pad_state(p,{},{})
    testing.expect(t,s.axes=={} && s.any_down==0)
}

// SDL numbers virtual pads in one process-wide list. Keep it stable
// while either test connects and disconnects controllers by index.
virtual_devices:sync.Mutex

@(test)
virtual_gamepad :: proc(t:^testing.T) {
    sync.lock(&virtual_devices)
    defer sync.unlock(&virtual_devices)
    if !sdl.InitSubSystem(sdl.INIT_GAMEPAD) { testing.expect(t,false); return }
    defer sdl.QuitSubSystem(sdl.INIT_GAMEPAD)
    desc:=sdl.VirtualJoystickDesc{version=size_of(sdl.VirtualJoystickDesc),
        type=u16(sdl.JoystickType.GAMEPAD),naxes=6,nbuttons=15,name="Virtual pad"}
    id:=sdl.AttachVirtualJoystick(desc)
    testing.expect(t,id!=0)
    if id==0 do return
    defer if sdl.IsJoystickVirtual(id) do _=sdl.DetachVirtualJoystick(id)
    count:i32
    ids:=sdl.GetGamepads(&count)
    defer if ids!=nil do sdl.free(ids)
    selected:= -1
    for device,i in ids[:count] {
        if device==id do selected=i
    }
    testing.expect(t,selected>=0)
    if selected<0 do return
    p:=new(Program)
    defer free(p)
    s:=&p.shell
    testing.expect(t,sh.init(s,&p.engine.errors)==.None)
    defer sh.destroy(s)
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    p.audio.focused=true
    testing.expect(t,pad_settings(&s.console)==.None)
    s.owner=p
    c.register(&s.console,"in_restart",restart_input)
    c.set(&s.console,"in_joystick","1")
    testing.expect(t,number(p,"in_joystick")==0)
    testing.expect(t,c.execute_line(&s.console,"in_restart")==.None && number(p,"in_joystick")==1)
    // Headless tests call the scanner explicitly in place of a window.
    c.set_number(&s.console,"in_joystickNo",f32(selected))
    testing.expect(t,scan_pads(p)==.None)
    device:=p.display.pad.device
    testing.expect(t,device!=nil && sdl.GetGamepadID(device)==id)
    if device==nil do return
    joy:=sdl.GetGamepadJoystick(device)
    testing.expect(t,sdl.SetJoystickVirtualButton(joy,0,true))
    testing.expect(t,sdl.SetJoystickVirtualAxis(joy,0,27000))
    poll_pad(p)
    testing.expect(t,s.down[sh.key_number("PAD0_A")] && s.down[sh.key_number("PAD0_LEFTSTICK_RIGHT")])
    // A hand-bound direction must still produce analog movement after setup.
    sh.bind_key(s,sh.key_number("PAD0_LEFTSTICK_RIGHT"),"+moveright")
    testing.expect(t,pad_setup(&s.console,nil)==.None)
    poll_pad(p)
    cmd:=sh.create_command(s,16,16,16)
    testing.expect(t,cmd.rightmove>0 && cmd.rightmove<127 && s.any_down==1)
    sh.clear_keys(s)
    p.audio.focused=false
    poll_pad(p)
    testing.expect(t,s.axes=={} && s.any_down==0)
    p.audio.focused=true
    poll_pad(p)
    testing.expect(t,s.axes[0]>0 && s.any_down==1)

    // Inserting another controller must not interrupt the selected one.
    second:=sdl.AttachVirtualJoystick(desc)
    testing.expect(t,second!=0)
    if second==0 do return
    defer if sdl.IsJoystickVirtual(second) do _=sdl.DetachVirtualJoystick(second)
    testing.expect(t,scan_pads(p)==.None && p.display.pad.device==device)
    more:=sdl.GetGamepads(&count)
    defer if more!=nil do sdl.free(more)
    for other,i in more[:count] {
        if other==second do c.set_number(&s.console,"in_joystickNo",f32(i))
    }
    testing.expect(t,scan_pads(p)==.None && sdl.GetGamepadID(p.display.pad.device)==second)
    poll_pad(p)
    testing.expect(t,s.axes=={} && s.any_down==0)
    c.set_number(&s.console,"in_joystickNo",f32(selected))
    testing.expect(t,scan_pads(p)==.None && sdl.GetGamepadID(p.display.pad.device)==id)
    joy=sdl.GetGamepadJoystick(p.display.pad.device)
    testing.expect(t,sdl.SetJoystickVirtualButton(joy,0,true))
    poll_pad(p)
    testing.expect(t,s.down[sh.key_number("PAD0_A")])
    testing.expect(t,sdl.DetachVirtualJoystick(id))
    poll_pad(p)
    testing.expect(t,s.any_down==0 && s.axes=={})
    c.set_number(&s.console,"in_joystick",0)
    testing.expect(t,scan_pads(p)==.None && p.display.pad.device==nil)
}

@(test)
pad_release_after_clear :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    s:=&p.shell
    testing.expect(t,sh.init(s,&p.engine.errors)==.None)
    defer sh.destroy(s)
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    testing.expect(t,pad_settings(&s.console)==.None)
    sh.bind_key(s,sh.key_number("PAD0_A"),"+attack")
    sh.bind_key(s,sh.key_number("PAD0_LEFTSTICK_UP"),"+forward")
    pad_state(p,{0=true},{0,-20000,0,0,0,0})
    testing.expect(t,s.any_down==2)
    // Focus loss and menu transitions release keys before the next pad poll.
    sh.clear_keys(s)
    used:=s.console.used
    sh.key_event(s,'w',true,16)
    pad_state(p,{},{})
    testing.expect(t,s.console.used==used)
    testing.expect(t,s.down['w'] && s.any_down==1)
}

@(test)
pad_setup_preserves_profile :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    s:=&p.shell
    testing.expect(t,sh.init(s,&p.engine.errors)==.None)
    defer sh.destroy(s)
    s.owner=p
    con:=&s.console
    testing.expect(t,pad_settings(con)==.None)
    testing.expect(t,number(p,"in_joystick")==0 && !sh.enabled(s,"in_joystickUseAnalog"))
    testing.expect(t,sh.value(s,"j_forward")== -0.25 && sh.value(s,"j_side")==0.25)
    c.register(con,"padsetup",pad_setup)
    c.set(con,"j_side","0.01")
    c.set(con,"in_joystick","1") // pending, not yet active
    sh.bind_key(s,sh.key_number("PAD0_A"),"+attack")
    sh.bind_key(s,sh.key_number("PAD0_LEFTSTICK_UP"),"+back")
    sh.bind_key(s,sh.key_number("PAD0_RIGHTSTICK_UP"),"+moveup")
    sh.bind_key(s,'w',"+forward")
    testing.expect(t,c.execute_line(con,"padsetup")==.None)
    testing.expect(t,number(p,"in_joystick")==1 && !c.find(con,"in_joystick").latched && sh.enabled(s,"in_joystickUseAnalog"))
    testing.expect(t,sh.value(s,"j_side")==0.01 && sh.value(s,"j_forward")== -0.003876)
    testing.expect(t,s.bindings['w']=="+forward" && s.bindings[sh.key_number("PAD0_A")]=="+attack")
    testing.expect(t,s.bindings[sh.key_number("PAD0_LEFTSTICK_UP")]=="+back")
    testing.expect(t,s.bindings[sh.key_number("PAD0_RIGHTSTICK_UP")]=="+moveup")
    testing.expect(t,s.bindings[sh.key_number("PAD0_B")]=="+movedown")
    testing.expect(t,s.bindings[sh.key_number("PAD0_RIGHTTRIGGER")]=="+attack")
    before:=sh.config(s)
    defer delete(before)
    con.modified=0
    testing.expect(t,c.execute_line(con,"padsetup")==.None && con.modified==0)
    after:=sh.config(s)
    defer delete(after)
    testing.expect(t,before==after)
}

@(test)
independent_controls :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    h:=&p.shell
    testing.expect(t,sh.init(h,&p.engine.errors)==.None)
    defer sh.destroy(h)
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    testing.expect(t,pad_settings(&h.console)==.None)
    p.own.walking=true
    h.seats={listen=true,exclusive=true}
    sh.bind_key(h,'w',"+forward")
    sh.key_event(h,'w',true,0)
    c.execute(&h.console)
    testing.expect(t,h.seats.inputs[0].held['w'] && !h.buttons[.Forward].active)
    sh.key_event(h,'w',false,1)
    // Neither a lever's identity nor the sign of the look stick depends
    // on which console command happened to be bound in another game.
    sh.bind_key(h,sh.key_number("PAD0_RIGHTTRIGGER"),"+sideleft")
    pad_state(p,{},{0,0,0,16000,0,32767})
    testing.expect(t,h.triggers[0]==0 && h.triggers[1]==1 && h.axes[3]>0)
    c.set_number(&h.console,"j_pitch",-0.022)
    pad_state(p,{},{0,0,0,16000,32767,0})
    testing.expect(t,h.triggers[0]==1 && h.triggers[1]==0 && h.axes[3]>0)
    sh.set_catcher(h,2)
    pad_state(p,{},{0,0,0,0,32767,0})
    testing.expect(t,h.down[sh.key_number("PAD0_LEFTTRIGGER")] && h.triggers=={})
}

@(test)
stick_panel :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    h:=&p.shell
    testing.expect(t,sh.init(h,&p.engine.errors)==.None)
    defer sh.destroy(h)
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    p.own.walking=true
    con:=&h.console
    testing.expect(t,pad_settings(con)==.None)
    h.seats={exclusive=true,ready=true,active=true,two_pads=true}
    testing.expect(t,!sh.round_sticks(h))
    spec:=own.Options{sticks=true}
    testing.expect(t,own.register_options(con,spec)==.None)
    s:=&p.own.session
    s.settings.spec=spec
    own.page(s,.Pause)
    own.open_settings(s,con)
    own.choose_tab(s,int(own.Tab.Pad))
    own.key(s,con,13)
    testing.expect(t,s.settings.sticks)
    own.key(s,con,sh.key_number("PAD0_RIGHTSTICK_LEFT"))
    own.key(s,con,sh.key_number("PAD0_LEFTSTICK_DOWN"))
    testing.expect(t,s.selected==0)
    own.key(s,con,sh.key_number("PAD0_DPAD_RIGHT"))
    testing.expect(t,sh.value(h,"j_aimX")==6)
    own.key(s,con,sh.key_number("LEFTARROW"))
    own.key(s,con,27)
    testing.expect(t,s.page==.Settings && !s.settings.sticks)
    testing.expect(t,sh.stick_motion(h,{3000,3000,2700,2700})=={})
    edge:=sh.stick_motion(h,{4916,0,3933,0})
    testing.expect(t,edge.x>0 && edge.x<0.001 && edge.z<0 && edge.z> -0.001)
    half:=sh.stick_pair(0,18350,0.12,1)
    diagonal:=sh.stick_pair(12345,12345,0.12,1)
    testing.expect(t,abs(half.y-0.25)<0.0001 && diagonal.x==diagonal.y && diagonal.x>0)
    for axes in ([4][6]i16{{0,0,0,0,0,0},{32767,0,32767,0,0,0},{0,-32768,0,32767,0,0},{8300,-8100,13000,-13000,0,0}}) {
        h.angles={}
        pad_state(p,{},axes)
        cmd:=sh.create_command(h,8,8,0)
        for raw,i in axes do seat_axis(&h.seats.inputs[1],i,raw,0.15)
        seat:=sh.seat_command(h,1,8,0,0)
        testing.expect(t,abs(h.angles.y-seat.yaw)<0.00001 && abs(h.angles.x-seat.pitch)<0.00001)
        testing.expect(t,abs(f32(cmd.rightmove)/127-seat.right)<0.004 && abs(f32(cmd.forwardmove)/127-seat.ahead)<0.004)
    }
    testing.expect(t,sh.stick_motion(h,{0,0,32767,0}).z== -300 && sh.stick_motion(h,{0,0,0,32767}).w==200)
    c.set_number(con,"j_aimInvert",1)
    c.set_number(con,"j_aimY",10)
    testing.expect(t,sh.stick_motion(h,{0,0,0,32767}).w== -720)
}
