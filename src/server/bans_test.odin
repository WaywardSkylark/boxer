// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:os"
import "core:testing"
import "core:strings"
import c "../console"
import "../core"
import "../files"
import net "../net"

@(test)
bans :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","bans-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    e:core.Engine
    fs:files.System
    files.init(&fs,&e.errors,root)
    defer files.destroy(&fs)
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,&fs,2)==.None)
    defer destroy(s)
    cap:Capture
    s.send,s.host=capture,&cap
    con:=&s.console
    a,_:=net.parse("192.0.2.128")
    b,_:=net.parse("192.0.2.254")
    other,_:=net.parse("192.0.2.127")
    s.clients[0].address,s.clients[0].state=a,.Connected
    for cmd in ([]string{"banaddr 0 25","exceptaddr 192.0.2.254","banaddr 192.0.2.200","rehashbans"}) {
        testing.expect(t,c.execute_line(con,cmd)==.None)
    }
    testing.expect(t,s.ban_count==2 && banned(s,a) && !banned(s,b) && !banned(s,other) && !banned(s,{}))
    testing.expect(t,connect(s,a,"")==.None && strings.contains(string(cap.data[:cap.n]),"You are banned"))
    testing.expect(t,s.clients[0].state==.Connected)
    c.execute_line(con,"exceptaddr 192.0.2.0/24")
    testing.expect(t,s.ban_count==2 && banned(s,a))
    c.execute_line(con,"banaddr 192.0.2.0/24")
    testing.expect(t,s.ban_count==2 && banned(s,other) && !banned(s,b))
    c.execute_line(con,"exceptdel 1")
    testing.expect(t,banned(s,b))
    c.execute_line(con,"bandel 192.0.0.0/16")
    testing.expect(t,!banned(s,b) && s.ban_count==0)
    c.execute_line(con,"banaddr 192.0.2.128")
    c.execute_line(con,"banaddr 192.0.2.254")
    c.execute_line(con,"bandel 1")
    testing.expect(t,!banned(s,a) && banned(s,b))
    c.execute_line(con,"flushbans")
    c.execute_line(con,"rehashbans")
    testing.expect(t,s.ban_count==0)
}
