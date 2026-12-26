// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:time"
import c "../../src/console"
import "../../src/core"
import "../../src/play"
import sh "../../src/shell"

legacy :: proc(p:^play.Program,media:sh.Media,root,home,peer:string)->core.Kind {
    args:=[]string{"+set","fs_basepath",root,"+set","net_ip","127.0.0.1","+set","net_port","0"}
    play.init(p,args,home,media) or_return
    con:=&p.shell.console
    if peer!="replay" {
        buf:[128]byte
        c.execute_line(con,fmt.bprintf(buf[:],"connect %s",peer)) or_return
        active:=0
        for _ in 0..<900 {
            play.frame(p,16) or_return
            if p.client.state==.Active {
                if !p.client.channel.legacy || !p.ready || !p.shell.server.pure do return play.fail(p,"Expected pure 68 session")
                active+=1
                if active==1 {
                    c.execute_line(con,"record classic") or_return
                    c.execute_line(con,"say hello") or_return
                }
                if active==100 do break
            }
            if p.client.state==.Offline do break
            time.sleep(16*time.Millisecond)
        }
        if active<100 do return play.fail(p,"Protocol 68 session did not stay active")
        c.execute_line(con,"stoprecord") or_return
    }
    c.add(con,"set timedemo 1\ndemo classic.dm_68\n")
    for _ in 0..<1000 {
        play.frame(p,16) or_return
        if !p.client.playback do break
    }
    fmt.println("Protocol 68 playback",p.played,p.client.demo_status)
    if p.client.demo_status!=.End || p.played<5 do return play.fail(p,"Incomplete legacy demo")
    return .None
}
