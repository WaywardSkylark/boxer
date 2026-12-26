// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:strings"
import c "../../src/console"
import "../../src/core"
import "../../src/play"
import sv "../../src/server"
import sh "../../src/shell"

// Use the actual menu and game modules. Catch the skirmish UI's early
// team request, then wait for the real postgame command and score page.
mission :: proc(p:^play.Program,media:sh.Media)->core.Kind {
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1","+set","net_port","0",
        "+set","s_initsound","0","+set","fs_game","missionpack","+set","cl_motd","0","+echo","ready"}
    p.trace=nil
    play.init(p,args,os.args[2],media) or_return
    frames :: proc(p:^play.Program,n:int)->core.Kind {
        for _ in 0..<n {
            play.frame(p,50) or_return
            free_all(context.temp_allocator)
        }
        return .None
    }
    frames(p,18) or_return
    if images==0 || p.mounted!="missionpack" do return play.fail(p,"Missing Team Arena menu movie")
    click(p,220,95) or_return
    frames(p,25) or_return
    click(p,596,445) or_return
    frames(p,80) or_return
    if p.client.state!=.Active || p.client.latest==nil || p.client.latest.ps.persistant[3]!=1 ||
       sv.number(&p.server,"ui_singlePlayerActive")!=1 || sv.number(&p.server,"g_gametype")!=4 {
        return play.fail(p,"Expected a red player in a private CTF skirmish")
    }
    c.add(&p.shell.console,"set capturelimit 1; set timelimit 1\n")
    orbit:=false
    for _ in 0..<6000 {
        frames(p,1) or_return
        if play.number(p,"cg_cameraOrbit")!=0 do orbit=true
        if p.server.game==nil do break
    }
    frames(p,8) or_return
    elapsed:=play.get(p,"ui_scoreTime2")
    if !orbit || p.client.state!=.Offline || !p.modules.ui.started || p.shell.catcher&2==0 ||
       play.number(p,"ui_singlePlayerActive")!=0 || play.number(p,"sv_running")!=0 ||
       len(elapsed)<5 || strings.contains(elapsed,"-") {
        return play.fail(p,"Missing Team Arena postgame page or time")
    }
    fmt.eprintln("Team Arena skirmish",elapsed,play.get(p,"ui_scoreScore2"))
    return .None
}
