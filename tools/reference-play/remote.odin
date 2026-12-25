// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:strings"
import "core:time"
import c "../../src/console"
import "../../src/core"
import net "../../src/net"
import "../../src/play"
import sh "../../src/shell"

remote :: proc(p:^play.Program,media:sh.Media,root,home,peer:string)->core.Kind {
    args:=[]string{"+set","fs_basepath",root,"+set","net_ip","127.0.0.1","+set","net_port","0"}
    play.init(p,args,home,media) or_return
    local:=strings.clone(play.get(p,"cl_guid"))
    defer delete(local)
    if len(local)!=32 || play.number(p,"protocol")!=68 do return play.fail(p,"Missing local identity or legacy protocol")
    con,b:=&p.shell.console,&p.modules.browser
    addr,ok:=net.parse(peer)
    assert(ok)
    play.add_address(b,3,addr)
    c.replace(&b.lists[3][0].name,"local")
    play.cache(p,b,true)
    play.cache(p,b,false)
    if len(b.lists[3])!=1 || b.lists[3][0].address!=addr || b.lists[3][0].name!="local" {
        return play.fail(p,"Favourite cache roundtrip failed")
    }
    c.add(con,"seta test_saved yes\n")
    data:[8192]byte
    ready:=false
    for _ in 0..<200 {
        play.frame(p,16) or_return
        play.update_pings(p,b,3)
        if !ready do ready=play.status(p,peer,data[:])
        if ready && b.lists[3][0].ping>0 do break
        time.sleep(16*time.Millisecond)
    }
    if !ready || !strings.contains(c.c_text(string(data[:])),"q3dm1") || b.lists[3][0].ping<=0 {
        fmt.eprintln("status",ready,"ping",b.lists[3][0].ping)
        return play.fail(p,"Browser query failed")
    }
    buf:[128]byte
    // Restart before receiving the first reply, then cancel or finish joining.
    for pass in 0..<2 {
        c.execute_line(con,fmt.bprintf(buf[:],"connect %s",peer)) or_return
        c.execute_line(con,"vid_restart") or_return
        if p.shell.disconnected || p.shell.catcher!=0 || !p.modules.ui.started do return play.fail(p,"Restart lost handshake")
        if pass==0 {
            c.execute_line(con,"disconnect") or_return
            if !p.shell.disconnected || p.client.state!=.Offline do return play.fail(p,"Cancel during handshake")
        }
    }
    for pass in 0..<2 {
        if pass==1 do c.add(con,"disconnect\nset cl_guidServerUniq 0\nreconnect\n")
        active:=0
        for _ in 0..<600 {
            play.frame(p,16) or_return
            if p.client.state==.Active {
                active+=1
                if active==5 do c.add(con,"vid_restart\n")
                if active==35 do break
            }
            time.sleep(16*time.Millisecond)
        }
        if active!=35 || p.shell.disconnected || !p.ready || !p.shell.server.pure do return play.fail(p,"Failed remote session")
        if (play.get(p,"cl_guid")==local)!=(pass==1) do return play.fail(p,"Wrong remote identity")
        fmt.eprintln("Pure UDP session",pass+1,"frames",active)
    }
    c.add(con,"disconnect\ndemo missing-test\n")
    play.frame(p,16) or_return
    if p.client.state!=.Offline || !p.modules.ui.started || p.engine.errors.pending!=.None ||
        string(p.engine.errors.message[:p.engine.errors.length])!="Cannot open demo" {
        return play.fail(p,"Did not recover to menu")
    }
    return .None
}
