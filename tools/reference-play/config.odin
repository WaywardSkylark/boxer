// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:os"
import c "../../src/console"
import "../../src/core"
import "../../src/play"
import sh "../../src/shell"

configs :: proc(p:^play.Program,media:sh.Media)->core.Kind {
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1","+set","net_port","0",
        "+set","s_initsound","0","+set","com_legacyprotocol","0",os.args[5],"+echo","start"}
    play.init(p,args,os.args[2],media) or_return
    play.frame(p,16) or_return
    if play.get(p,"test_config")!="" || play.get(p,"test_auto")!="" do return play.fail(p,"Safe mode ran user config")
    if play.number(p,"r_uiFullScreen")!=1 || play.number(p,"ui_singlePlayerActive")!=0 do return play.fail(p,"UI flags")
    if play.number(p,"protocol")!=71 do return play.fail(p,"Disabled legacy protocol")
    con:=&p.shell.console
    for root in ([]string{"fs_basepath","fs_homepath"}) {
        if c.find(con,root).flags&c.PROTECTED==0 do return play.fail(p,"Unprotected filesystem root")
    }
    c.add(con,"set stale_setting 1; game_restart testmod; writeconfig nested/check; writeconfig refused.txt\n")
    play.frame(p,16) or_return
    if play.get(p,"fs_game")!="testmod" || !p.socket.open || !p.modules.ui.started ||
       play.get(p,"stale_setting")!="" || play.get(p,"test_config")!="mod" || play.get(p,"test_auto")!="yes" {
        return play.fail(p,"Mod restart")
    }
    c.set(con,"fs_game","",.Restricted) or_return
    c.add(con,"vid_restart\n")
    play.frame(p,16) or_return
    if p.mounted!="" || play.get(p,"test_config")!="base" || play.get(p,"test_auto")!="yes" {
        return play.fail(p,"Base restart")
    }
    return .None
}

audio_settings :: proc(p:^play.Program,media:sh.Media)->core.Kind {
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1","+set","net_port","0","+echo","start"}
    play.init(p,args,os.args[2],media) or_return
    enabled:=os.args[5]=="1"
    if (p.audio.device.stream!=nil)!=enabled do return play.fail(p,"Audio ignored saved s_initsound")
    p.audio.focused=false
    if play.mute_audio(p,true) do return play.fail(p,"Muted by default")
    con:=&p.shell.console
    c.set(con,"s_muteWhenMinimized","1",.Engine) or_return
    if !play.mute_audio(p,true) || play.mute_audio(p,false) do return play.fail(p,"Minimize policy")
    c.set(con,"s_muteWhenUnfocused","1",.Engine) or_return
    c.execute_line(con,"snd_restart") or_return
    if !play.mute_audio(p,false) do return play.fail(p,"Lost focus across restart")
    p.audio.focused=true
    if play.mute_audio(p,false) do return play.fail(p,"Still muted after restore")
    c.execute_line(con,"play sound/weapons/machinegun/machgf1b.wav") or_return
    m:=&p.audio.mixer
    if m.available==len(m.pool) do return play.fail(p,"No test sound")
    for cmd in ([]string{"s_list","s_info","s_stop","condump refused.cfg","condump nested/audio"}) {
        c.execute_line(con,cmd) or_return
    }
    if m.available!=len(m.pool) do return play.fail(p,"s_stop left active sounds")
    return .None
}
