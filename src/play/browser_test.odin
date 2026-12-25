// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import c "../console"
import net "../net"
import sh "../shell"

@(test)
browser_packets :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    c.get(con,"com_protocol","71",c.INIT)
    c.get(con,"com_legacyprotocol","0",c.INIT)
    b:=&p.modules.browser
    defer sh.clear_browser(b)
    addr,_:=net.parse("127.0.0.1:27960")
    master,_:=net.parse("127.0.0.1:27950")
    buf:[2048]byte
    reply:=net.packet(buf[:],"getserversResponse\\\x7f\x00\x00\x01\x6d\x38\\EOT")
    browser_reply(p,master,reply)
    testing.expect(t,len(b.lists[2])==0)
    p.search.masters[0]=master
    p.search.master_until=1000
    browser_reply(p,master,reply)
    browser_reply(p,master,reply)
    testing.expect(t,len(b.lists[2])==1 && b.lists[2][0].address==addr)
    ping(p,addr)
    p.wall=10
    browser_reply(p,addr,net.packet(buf[:],"infoResponse\n\\protocol\\99\\hostname\\other\n"))
    testing.expect(t,b.lists[2][0].ping<0)
    browser_reply(p,addr,net.packet(buf[:],"infoResponse\n\\protocol\\68\\hostname\\other\n"))
    testing.expect(t,b.lists[2][0].ping<0)
    c.set(con,"com_legacyprotocol","68",.Engine)
    p.wall=25
    browser_reply(p,addr,net.packet(buf[:],"infoResponse\n\\protocol\\68\\hostname\\local\n"))
    testing.expect(t,b.lists[2][0].ping==25 && b.lists[2][0].name=="local")
    text:[1024]byte
    testing.expect(t,!status(p,"127.0.0.1",text[:]))
    browser_reply(p,addr,net.packet(buf[:],"statusResponse\n\\key\\value\n1 2 user\n"))
    testing.expect(t,status(p,"127.0.0.1",text[:]) && c.c_text(string(text[:]))=="\\key\\value\\\\1 2 user\\")
}

@(test)
mod_directory :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    s:=&p.shell
    testing.expect(t,sh.init(s,&p.engine.errors)==.None)
    defer sh.destroy(s)
    p.client.config[1]="\\fs_game\\mod"
    testing.expect(t,sh.system_info(s,&p.client)==.None)
    testing.expect(t,current_game(p)=="mod")
    sh.restore_settings(s)
    testing.expect(t,current_game(p)=="baseq3")
}
