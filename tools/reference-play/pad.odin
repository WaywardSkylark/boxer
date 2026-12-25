// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:os"
import "core:fmt"
import "core:strings"
import c "../../src/console"
import "../../src/core"
import "../../src/play"
import sh "../../src/shell"

// Read the stock 640x480 Controls menu's Look Up value from its font quads.
pad_row:[24]byte
pad_menu :: proc(p:^play.Program,media:sh.Media)->core.Kind {
    m:=media
    m.render.draw_stretch_pic=proc(_:rawptr,x,y,w,h,s,t,u,v:f32,_:i32)->core.Kind {
        if w==8 && h==16 && y==200 && x>=328 && x<328+8*len(pad_row) {
            pad_row[int((x-328)/8)]=byte(int(s*16)+16*int(t*16))
        }
        return .None
    }
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_enabled","0","+set","s_initsound","0","+safe","+echo","start"}
    play.init(p,args,os.args[2],m) or_return
    s:=&p.shell
    a,b,joy:=sh.key_number("PAD0_A"),sh.key_number("PAD0_B"),sh.key_number("JOY32")
    for cmd,i in s.bindings { if c.same(cmd,"+lookup") do sh.bind_key(s,i,"") }
    sh.bind_key(s,joy,"+scores")
    ui:=&p.modules.ui.image
    sh.invoke(ui,7,2) or_return
    play.frame(p,16) or_return
    click(p,320,208) or_return // Setup
    play.frame(p,16) or_return
    press :: proc(s:^sh.Shell,k:int) {
        sh.key_event(s,k,true,10)
        sh.key_event(s,k,false,11)
    }
    for expected,i in ([]string{"???","PAD A","PAD B","???"}) {
        click(p,320,178) or_return // Controls
        for &ch in pad_row do ch=' '
        play.frame(p,16) or_return
        fmt.eprintln("Stock Look Up",i,string(pad_row[:]))
        if !strings.has_prefix(string(pad_row[:]),expected) do return play.fail(p,"Unexpected Controls binding label")
        if i==1 || i==2 {
            sh.invoke(ui,4,-1000,-1000) or_return
            sh.invoke(ui,4,344,206) or_return
            press(s,sh.key_number("BACKSPACE"))
        }
        if i<2 {
            click(p,344,206) or_return
            press(s,i==0 ? a : b)
        }
        if i==0 do click(p,344,300) or_return // Joystick On
        press(s,27)
        play.frame(p,16) or_return
        if play.number(p,"in_joystick")!=1 do return play.fail(p,"Controls did not restart input")
        c.execute_line(&s.console,"writeconfig padtest") or_return
        sh.bind_key(s,a,"stale")
        sh.bind_key(s,b,"stale")
        c.add(&s.console,"exec padtest.cfg\n")
        play.frame(p,16) or_return
        if s.bindings[joy]!="+scores" || s.bindings[a]!=(i==0 ? "+lookup" : "") || s.bindings[b]!=(i==1 ? "+lookup" : "") {
            return play.fail(p,"Gamepad config round trip")
        }
    }
    return .None
}

// Run twice with the same temporary home to exercise normal profile loading.
pad_setup_game :: proc(p:^play.Program,media:sh.Media,reload:bool)->core.Kind {
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1","+set","net_port","0",
        "+set","g_log","","+set","s_initsound","0","+map","q3dm1"}
    play.init(p,args,os.args[2],media) or_return
    for _ in 0..<80 {
        play.frame(p,16) or_return
        if p.client.state==.Active do break
    }
    s:=&p.shell
    start:=sh.key_number("PAD0_START")
    if p.client.state!=.Active || s.catcher!=0 do return play.fail(p,"Expected an active match")
    if !reload {
        if play.number(p,"in_joystick")!=0 || s.bindings[start]!="" do return play.fail(p,"Setup was not opt-in")
        c.execute_line(&s.console,"padsetup") or_return
    }
    if s.bindings[start]!="togglemenu" || play.number(p,"in_joystick")!=1 || play.number(p,"in_joystickUseAnalog")!=1 ||
       sh.value(s,"j_forward")!= -0.003876 || sh.value(s,"j_side")!=0.003876 {
        return play.fail(p,"Missing controller settings")
    }
    for k,i in ([]int{start,sh.key_number("PAD0_A"),sh.key_number("PAD0_B"),start}) {
        sh.key_event(s,k,true,i32(p.wall))
        play.frame(p,16) or_return
        sh.key_event(s,k,false,i32(p.wall))
        play.frame(p,16) or_return
        if (s.catcher&2!=0)!=(i<3) || s.buttons[.Up].active || s.buttons[.Down].active {
            return play.fail(p,"Unexpected pad menu action")
        }
    }
    return .None
}
