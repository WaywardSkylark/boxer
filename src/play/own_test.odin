// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:os"
import "core:testing"
import "core:fmt"
import c "../console"
import sh "../shell"
import "../own"

@(test)
select_base :: proc(t:^testing.T) {
    dir,err:=os.make_directory_temp("","base-choice-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(dir)
    defer os.remove_all(dir)
    testing.expect(t,os.make_directory_all(fmt.tprintf("%s/base",dir))==nil)
    for name in ([3]string{"","baseq3","custom"}) {
        p:=new(Program)
        defer free(p)
        con:=&p.shell.console
        c.init(con,&p.engine.errors)
        defer c.destroy(con)
        c.set(con,"fs_basepath",dir)
        if name!="" do c.set(con,"com_basegame",name)
        testing.expect(t,choose_base(p)==.None && base_game(p)==(name=="" ? "base" : name))
    }
}

@(test)
walk_controls :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    h:=&p.shell
    testing.expect(t,sh.init(h,&p.engine.errors)==.None)
    defer sh.destroy(h)
    h.owner=p
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    con:=&h.console
    testing.expect(t,pad_settings(con)==.None && graphics_settings(con)==.None)
    c.get(con,"r_swapInterval","0",c.ARCHIVE)
    testing.expect(t,own_settings(p)==.None && !sh.enabled(h,"r_swapInterval"))
    p.own.menu,p.own.missing_game,p.own.walking=true,true,true
    testing.expect(t,own_settings(p)==.None && sh.enabled(h,"in_joystick"))
    testing.expect(t,sh.enabled(h,"r_swapInterval"))
    sh.bind_key(h,'w',"+back")
    own_bindings(h)
    down:=sh.key_number("PAD0_DPAD_DOWN")
    testing.expect(t,h.bindings['g']=="shiftgear" && h.bindings[down]=="paddown")
    testing.expect(t,h.bindings['w']=="+back")
    testing.expect(t,h.bindings[sh.key_number("PAD0_BACK")]=="toggle cg_thirdPerson")
    // An older profile gets the new keys once, where they are free, and nothing else back.
    e,x,f5:=int('e'),sh.key_number("PAD0_X"),sh.key_number("F5")
    for k in ([]int{e,x,f5,int('d')}) do sh.bind_key(h,k,"")
    sh.bind_key(h,f5,"mine")
    testing.expect(t,new_bindings(p)==.None)
    testing.expect(t,h.bindings[e]=="ride" && h.bindings[x]=="ride" && h.bindings[f5]=="mine" && h.bindings['d']=="")
    sh.bind_key(h,e,"")
    testing.expect(t,new_bindings(p)==.None && h.bindings[e]=="")
    // From one version to the next only what came between them.
    y:=sh.key_number("PAD0_Y")
    sh.bind_key(h,y,"")
    c.set(con,"in_knownKeys","1",.Engine)
    testing.expect(t,new_bindings(p)==.None && h.bindings[y]=="callride" && h.bindings[e]=="")
    up:=sh.key_number("PAD0_DPAD_UP")
    sh.bind_key(h,up,"")
    sh.bind_key(h,'t',"mine")
    c.set(con,"in_knownKeys","3",.Engine)
    testing.expect(t,new_bindings(p)==.None && h.bindings[up]=="padup" && h.bindings['t']=="mine")
    sh.bind_key(h,up,"")
    testing.expect(t,new_bindings(p)==.None && h.bindings[up]=="")
    sh.bind_key(h,down,"")
    sh.bind_key(h,'g',"mine")
    c.set(con,"in_knownKeys","4",.Engine)
    testing.expect(t,new_bindings(p)==.None && h.bindings[down]=="paddown" && h.bindings['g']=="mine")
    s:=&p.own.session
    s.page,s.noclip=.Walk,true
    own_input(p)
    testing.expect(t,h.catcher==0)
    testing.expect(t,c.execute_line(con,"holdtool")==.None && s.hand.tool==.Grab)
    testing.expect(t,c.execute_line(con,"paddown")==.None && s.hand.wheel==1)
    testing.expect(t,c.execute_line(con,"padup")==.None && s.hand.wheel==0)
    testing.expect(t,c.execute_line(con,"nexttool")==.None && s.hand.tool==.Launcher)
    r:=new(own.Ride)
    defer free(r)
    things:=own.Things{ride=r}
    s.space.things=&things
    testing.expect(t,c.execute_line(con,"callride LoAdEr")==.None && r.called && r.requested==.Loader)
    r.called=false
    testing.expect(t,c.execute_line(con,"callride unknown")==.None && !r.called)
    r.kind=.Loader
    testing.expect(t,c.execute_line(con,"nextride")==.None && r.called && r.requested==.Finch)
    testing.expect(t,c.execute_line(con,"callride MuLe")==.None && r.called && r.requested==.Mule)
    testing.expect(t,c.execute_line(con,"callride")==.None && r.requested==.Loader)
    r.on=true
    testing.expect(t,c.execute_line(con,"shiftgear")==.None && r.oil.body.order.gear==0) // no ratios
    r.kind,r.on=.Mule,false
    r.design.shaft.usable=2
    testing.expect(t,c.execute_line(con,"shiftgear")==.None && r.machine.order.gear==0) // on foot
    r.on,r.machine.order.gear=true,1
    buttons:[21]bool
    buttons[down-sh.key_number("PAD0_A")]=true
    for _ in 0..<3 {
        pad_state(p,buttons,{})
        testing.expect(t,c.execute(con)==.None && r.machine.order.gear==0)
    }
    pad_state(p,{},{})
    testing.expect(t,c.execute(con)==.None && r.machine.order.gear==0)
    pad_state(p,buttons,{})
    testing.expect(t,c.execute(con)==.None && r.machine.order.gear==1)
    pad_state(p,{},{})
    r.design.shaft.usable=3
    testing.expect(t,c.execute_line(con,"shiftgear")==.None && r.machine.order.gear==2)
    testing.expect(t,c.execute_line(con,"shiftgear")==.None && r.machine.order.gear==0)
    s.space.things=nil
    s.page=.Main
    own_input(p)
    sh.char_event(h,'r')
    testing.expect(t,s.page==.Main && h.catcher==2)
    s.page=.Walk
    own_input(p)
    pad_state(p,{},{0,-16000,16000,0,0,0})
    own.tick(s,h,16,16)
    half:=abs(s.yaw)
    testing.expect(t,half>0 && s.player.pos.x>0)
    pad_state(p,{},{0,-32767,32767,0,0,0})
    own.tick(s,h,32,16)
    testing.expect(t,abs(s.yaw)>2*half)
    c.set(con,"in_joystick","0")
    testing.expect(t,pad_settings(con)==.None && !sh.enabled(h,"in_joystick"))
}

@(test)
side_bindings :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    h:=&p.shell
    testing.expect(t,sh.init(h,&p.engine.errors)==.None)
    defer sh.destroy(h)
    h.owner=p
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    con:=&h.console
    testing.expect(t,pad_settings(con)==.None)
    p.own.walking=true
    left,right:=sh.key_number("PAD0_LEFTTRIGGER"),sh.key_number("PAD0_RIGHTTRIGGER")
    one,two:=sh.key_number("MOUSE1"),sh.key_number("MOUSE2")
    c.get(con,"in_knownKeys","2",c.ARCHIVE)
    sh.bind_key(h,left,"+zoom")
    sh.bind_key(h,right,"+attack")
    sh.bind_key(h,one,"+attack")
    sh.bind_key(h,two,"mine")
    testing.expect(t,new_bindings(p)==.None && h.bindings['e']=="")
    testing.expect(t,h.bindings[one]=="+sideleft" && h.bindings[two]=="mine")
    testing.expect(t,h.bindings[left]=="+sideleft" && h.bindings[right]=="+sideright")
    testing.expect(t,h.bindings['1']=="launcher" && h.bindings['2']=="holdtool")
    testing.expect(t,h.bindings[sh.key_number("PAD0_RIGHTSHOULDER")]=="nexttool")
    testing.expect(t,h.bindings[sh.key_number("MOUSE3")]=="+button3")
    pad_state(p,{},{0,0,0,0,1,16384})
    testing.expect(t,h.triggers==[2]f64{1.0/32767,16384.0/32767})
    pad_state(p,{},{0,0,0,0,32767,-1})
    testing.expect(t,h.triggers==[2]f64{1,0} && !h.down[left])
    sh.set_catcher(h,2)
    pad_state(p,{},{0,0,0,0,32767,32767})
    testing.expect(t,h.triggers=={})
    pad_state(p,{},{})
    sh.set_catcher(h,0)
    h.disconnected=false
    sh.key_event(h,one,true,20)
    testing.expect(t,c.execute(con)==.None && h.buttons[.Sideleft].active)
    sh.key_event(h,one,false,40)
    testing.expect(t,c.execute(con)==.None && !h.buttons[.Sideleft].active)
    sh.bind_key(h,one,"")
    testing.expect(t,new_bindings(p)==.None && h.bindings[one]=="")
    // What the package's default.cfg binds must not hide a new control.
    for since in ([]string{"0","1","2"}) {
        for k in 0..<len(h.bindings) do sh.bind_key(h,k,"")
        for pair in ([][2]string{{"c","+movedown"},{"MOUSE1","+attack"},{"MOUSE2","+moveup"},{"SPACE","+moveup"}}) do sh.bind_key(h,sh.key_number(pair[0]),pair[1])
        c.set(con,"in_knownKeys",since,.Engine)
        testing.expect(t,new_bindings(p)==.None)
        testing.expect(t,h.bindings['t']=="nextride" && h.bindings[sh.key_number("PAD0_DPAD_UP")]=="padup")
        testing.expect(t,h.bindings['r']=="callride" && h.bindings['c']=="+movedown" && h.bindings[sh.key_number("PAD0_Y")]=="callride")
        testing.expect(t,h.bindings[one]=="+sideleft" && h.bindings[two]=="+sideright")
    }
}
