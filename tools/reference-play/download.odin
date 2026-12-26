// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:time"
import c "../../src/console"
import "../../src/core"
import "../../src/play"
import sh "../../src/shell"

download :: proc(p:^play.Program,media:sh.Media,root,home,peer,operation:string)->core.Kind {
    args:=[]string{"+set","fs_basepath",root,"+set","net_ip","127.0.0.1","+set","net_port","0","+set","cl_allowDownload","1"}
    play.init(p,args,home,media) or_return
    con:=&p.shell.console
    buf:[128]byte
    c.execute_line(con,fmt.bprintf(buf[:],"connect %s",peer)) or_return
    progress:=false
    for _ in 0..<1200 {
        play.frame(p,16) or_return
        if play.get(p,"cl_downloadName")!="" && play.number(p,"cl_downloadSize")>0 &&
           play.number(p,"cl_downloadCount")>0 && play.number(p,"cl_downloadTime")>0 {
            progress=true
            if operation=="cancel" {
                sh.key_event(&p.shell,27,true,i32(p.wall))
                sh.key_event(&p.shell,27,false,i32(p.wall))
                c.execute(con) or_return
                if p.downloads.busy || p.client.state!=.Offline do return play.fail(p,"Download still active")
                return .None
            }
        }
        if p.client.state==.Active {
            if !progress || !p.ready || !p.shell.server.pure do return play.fail(p,"Missing download progress or pure session")
            fmt.println("Downloaded and joined")
            return .None
        }
        if p.client.state==.Offline do break
        time.sleep(16*time.Millisecond)
    }
    return play.fail(p,"No download session")
}
