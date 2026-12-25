// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:os"
import "core:strings"
import "core:fmt"
import sv "../../src/server"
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
    pause_menu(p) or_return
    return host_console(p)
}

// Open and close the stock UI through the same key path as SDL.
escape_menu :: proc(p:^play.Program) {
    for down in ([]bool{true,false}) do sh.key_event(&p.shell,27,down,i32(p.wall))
}

pause_menu :: proc(p:^play.Program)->core.Kind {
    for _ in 0..<20 do play.frame(p,50) or_return
    escape_menu(p)
    play.frame(p,50) or_return
    if play.number(p,"cl_paused")==0 || p.shell.catcher&2==0 do return play.fail(p,"Escape did not open the pause menu")
    time,clock,packets:=p.server.level.time,p.clock.time,p.packets
    for _ in 0..<60 do play.frame(p,50) or_return
    if p.server.level.time!=time || p.clock.time!=clock || p.packets!=packets || play.number(p,"sv_paused")==0 {
        return play.fail(p,"Single-player menu advanced the game")
    }
    escape_menu(p)
    for _ in 0..<4 do play.frame(p,50) or_return
    if p.server.level.time!=time+200 || p.clock.time<=clock || p.clock.time>clock+250 || p.packets==packets {
        return play.fail(p,"Pause resume jumped or stayed frozen")
    }
    for restart in ([]string{"vid_restart","snd_restart"}) {
        escape_menu(p)
        for _ in 0..<3 do play.frame(p,50) or_return
        if play.number(p,"sv_paused")==0 do return play.fail(p,"Expected a paused match")
        before,stamp:=p.server.level.time,p.clock.time
        c.execute_line(&p.shell.console,restart) or_return
        for _ in 0..<4 do play.frame(p,50) or_return
        if p.shell.catcher!=0 || play.number(p,"cl_paused")!=0 || play.number(p,"sv_paused")!=0 ||
           p.server.level.time!=before+200 || p.clock.time<=stamp {
            return play.fail(p,"Restart stranded paused game")
        }
    }
    // Leave a paused match for a new map, as the menus do.
    escape_menu(p)
    for _ in 0..<3 do play.frame(p,50) or_return
    if play.number(p,"sv_paused")==0 do return play.fail(p,"Expected a paused match")
    c.add(&p.shell.console,"spmap q3dm17\n")
    for _ in 0..<250 {
        play.frame(p,50) or_return
        if sv.value(&p.server,"mapname")=="q3dm17" && p.client.state==.Active do break
    }
    level:=p.server.level.time
    for _ in 0..<4 do play.frame(p,50) or_return
    if sv.value(&p.server,"mapname")!="q3dm17" || p.client.state!=.Active || play.number(p,"sv_paused")!=0 || p.server.level.time!=level+200 {
        return play.fail(p,"New map stayed paused")
    }
    // A connected human counts before entering the world.
    for &cl in p.server.clients {
        if cl.state!=.Free do continue
        cl.state=.Connected
        cl.last_packet=p.server.now
        defer cl.state=.Free
        escape_menu(p)
        before:=p.server.level.time
        for _ in 0..<4 do play.frame(p,50) or_return
        if play.number(p,"cl_paused")==0 || play.number(p,"sv_paused")!=0 || p.server.level.time!=before+200 {
            return play.fail(p,"Menu stopped multiplayer")
        }
        escape_menu(p)
        return .None
    }
    return play.fail(p,"No spare client slot")
}

status_seen:bool

host_console :: proc(p:^play.Program)->core.Kind {
    previous:=p.log
    defer p.log=previous
    p.log=proc(text:string) { if strings.contains(text,"map: q3dm1") do status_seen=true }
    con,s:=&p.shell.console,&p.server
    c.add(con,"status\nset FragLimit 17\nset dmflags 4\nset timescale 0.5\n")
    play.frame(p,50) or_return
    if !status_seen || sv.number(s,"fraglimit")!=17 || sv.number(s,"dmflags")!=4 || sv.value(s,"timescale")!=play.get(p,"timescale") {
        fmt.eprintln("status, fraglimit, dmflags, timescale",status_seen,sv.value(s,"fraglimit"),sv.value(s,"dmflags"),sv.value(s,"timescale"),play.get(p,"timescale"))
        return play.fail(p,"Local server console did not receive host commands")
    }
    // A stock match protects timescale. Only an accepted change propagates.
    c.set(con,"timescale","0.5",.Engine) or_return
    if sv.value(s,"timescale")!="0.5" do return play.fail(p,"Server timescale stale")
    for &cl in s.clients {
        if cl.bot || cl.state!=.Active do continue
        cl.next_command=0
        sv.client_command(s,&cl,"kick allbots") or_return
        if cl.next_command<=s.now do return play.fail(p,"Player command did not run")
    }
    count:=0
    for &cl in s.clients {
        if cl.bot && cl.state==.Active do count+=1
    }
    if count==0 do return play.fail(p,"Player command reached admin handler")
    c.execute_line(con,"kick allbots") or_return
    for &cl in s.clients {
        if cl.bot && cl.state==.Active do return play.fail(p,"Host kick failed")
    }
    return .None
}

// A startup script can add a bot before the local client's first packet.
full_arena :: proc(p:^play.Program,media:sh.Media)->core.Kind {
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1","+set","net_port","0",
        "+set","g_log","","+set","s_initsound","0","+set","sv_maxclients","1","+map","q3dm1","+addbot","sarge","3"}
    play.init(p,args,os.args[2],media) or_return
    for _ in 0..<80 {
        play.frame(p,16) or_return
        if p.client.state==.Active do break
    }
    if len(p.server.clients)!=1 do return play.fail(p,"Expected a one-slot game")
    cl:=&p.server.clients[0]
    fmt.eprintln("Single slot",cl.state,"bot",cl.bot,"host",p.client.state)
    if cl.bot || cl.state!=.Active || p.client.state!=.Active do return play.fail(p,"No room for host")
    return .None
}
