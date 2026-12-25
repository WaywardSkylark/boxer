// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:os"
import c "../../src/console"
import "../../src/core"
import "../../src/play"
import sh "../../src/shell"

click :: proc(p:^play.Program,x,y:i32)->core.Kind {
    ui:=&p.modules.ui.image
    sh.invoke(ui,4,-1000,-1000) or_return
    sh.invoke(ui,4,x,y) or_return
    mouse:=i32(sh.key_number("MOUSE1"))
    sh.invoke(ui,3,mouse,1) or_return
    sh.invoke(ui,3,mouse,0) or_return
    return .None
}

bots :: proc(p:^play.Program,media:sh.Media)->core.Kind {
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1","+set","net_port","0",
        "+set","g_log","","+set","s_initsound","0","+map","q3dm1"}
    play.init(p,args,os.args[2],media) or_return
    con:=&p.shell.console
    for i in 0..<5 {
        switch i {
        case 1:
            sh.invoke(&p.modules.ui.image,7,2) or_return
            click(p,320,122) or_return // Add Bots
            click(p,380,350) or_return // Go
            if con.used==0 do return play.fail(p,"Add Bots did not queue a command")
            sh.invoke(&p.modules.ui.image,7,0) or_return
        case 2: c.add(con,"addbot sarge 4\n")
        case 3:
            c.execute_line(con,"disconnect") or_return
            c.execute_line(con,"levelselect") or_return
            click(p,400,448) or_return // Skirmish
            click(p,580,448) or_return // Next
            click(p,580,448) or_return // Fight
            if con.used==0 do return play.fail(p,"Skirmish did not queue a map")
        case 4: c.add(con,"spmap q3dm1\n")
        }
        ready:=false
        for _ in 0..<250 {
            play.frame(p,32) or_return
            if con.used!=0 || p.client.state!=.Active do continue
            if i==0 {
                if play.number(p,"sv_running")==0 || play.number(p,"bot_enable")==0 || play.number(p,"g_gametype")==2 {
                    return play.fail(p,"Add Bots disabled")
                }
                ready=true
            } else {
                count:=0
                for cl in p.server.clients {
                    if cl.bot && cl.state==.Active do count+=1
                }
                ready=count>=(i==2 ? 2 : 1)
            }
            if ready do break
        }
        if !ready do return play.fail(p,"Local bot check failed")
    }
    return .None
}
