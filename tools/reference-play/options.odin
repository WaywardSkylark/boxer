// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:os"
import "core:strings"
import c "../../src/console"
import "../../src/core"
import "../../src/play"
import sh "../../src/shell"

// Click Automatic Downloading in the stock Game Options menu, then Defaults.
// The first is the one protected setting a menu may change. The second runs
// default.cfg, cvar_restart and vid_restart as a module's text.
options_menu :: proc(p:^play.Program,media:sh.Media)->core.Kind {
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_enabled","0","+set","s_initsound","0","+safe","+echo","start"}
    play.init(p,args,os.args[2],media) or_return
    s:=&p.shell
    ui:=&p.modules.ui.image
    sh.invoke(ui,7,2) or_return
    play.frame(p,16) or_return
    // Setup leaves Defaults out while the game is paused.
    c.set(&s.console,"cl_paused","0",.Engine) or_return
    click(p,320,208) or_return // Setup
    play.frame(p,16) or_return
    click(p,320,246) or_return // Game Options
    play.frame(p,16) or_return
    for want in ([]int{1,0,1}) {
        click(p,364,334) or_return // Automatic Downloading
        play.frame(p,16) or_return
        if play.number(p,"cl_allowDownload")!=want do return play.fail(p,"Automatic Downloading did not change")
    }
    saved:=sh.config(s)
    defer delete(saved)
    if !strings.contains(saved,"\nseta cl_allowDownload \"1\"\n") do return play.fail(p,"Automatic Downloading was not saved")
    sh.key_event(s,27,true,10)
    sh.key_event(s,27,false,11)
    play.frame(p,16) or_return
    c.add(&s.console,"bind w echo; set sensitivity 9; bind F9 +voiprecord; cl_voipUseVAD 1\n")
    play.frame(p,16) or_return
    click(p,320,314) or_return // Defaults
    play.frame(p,16) or_return
    sh.invoke(ui,3,'y',1) or_return
    for _ in 0..<4 do play.frame(p,16) or_return
    // The player's protected choices stay. The stock keys work again.
    if s.bindings['w']!="+forward" || sh.value(s,"sensitivity")!=5 || play.number(p,"cl_voipUseVAD")!=1 {
        return play.fail(p,"Defaults")
    }
    sh.key_event(s,'w',true,12)
    sh.set_catcher(s,0)
    s.disconnected=false
    sh.key_event(s,'w',true,13)
    c.execute(&s.console) or_return
    if !s.buttons[.Forward].active do return play.fail(p,"A default key does nothing")
    return .None
}
