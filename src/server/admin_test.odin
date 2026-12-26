// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:testing"
import c "../console"
import "../core"
import net "../net"

@(test)
owner_commands :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,4)==.None && dedicated(s)==.None)
    defer destroy(s)
    out:string
    defer delete(out)
    s.host=&out
    s.log=proc(host:rawptr,text:string) { c.replace(cast(^string)host,text) }
    con:=&s.console
    c.execute_line(con,"kickall")
    testing.expect(t,out=="Server is not running.\n")
    c.set(con,"sv_running","1",.Engine)
    for &cl,i in s.clients {
        cl.state,cl.number=.Active,i
        cl.history=make([]Snapshot,32)
        cl.channel.outgoing=1
        if i==1 do cl.bot=true
        if i>=2 do cl.address,_=net.parse("127.0.0.1")
    }
    c.execute_line(con,"tell 2 \"hello there\"")
    testing.expect(t,out=="console_tell: hello there\n" && s.clients[2].reliable[1]=="chat \"console_tell: hello there\"")
    testing.expect(t,s.clients[0].sequence==0 && s.clients[3].sequence==0)
    c.execute_line(con,"tell 1")
    testing.expect(t,out=="Usage: tell <client number> <text>\n")
    c.execute_line(con,"kicknum 0")
    testing.expect(t,out=="Cannot kick host player\n")
    c.execute_line(con,"kicknum bots")
    testing.expect(t,out=="Bad slot number: bots\n")
    c.execute_line(con,"kickbots")
    testing.expect(t,s.clients[1].state==.Free && s.clients[2].state==.Active)
    c.execute_line(con,"kicknum 2")
    testing.expect(t,s.clients[2].state==.Zombie && s.clients[3].state==.Active)
    c.execute_line(con,"kickall")
    testing.expect(t,s.clients[0].state==.Active && s.clients[3].state==.Zombie)
}
