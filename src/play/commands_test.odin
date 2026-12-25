// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:strings"
import "core:testing"
import cl "../client"
import c "../console"
import net "../net"
import sh "../shell"

@(test)
console_commands :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    s,x:=&p.shell,&p.client
    testing.expect(t,sh.init(s,&p.engine.errors)==.None)
    defer sh.destroy(s)
    con:=&s.console
    s.owner,s.connection=p,x
    testing.expect(t,client_commands(con)==.None)
    x.state=.Active
    x.config[0]="\\sv_maxclients\\2"
    x.config[545]="\\n\\^2Red Fox"
    c.execute_line(con,"model visor")
    testing.expect(t,get(p,"model")=="visor" && get(p,"headmodel")=="visor")
    f:=sh.Field{width=78}
    f.length=copy(f.data[:],"sayto re")
    sh.complete(con,&f,false)
    testing.expect(t,sh.text(&f)=="sayto Red\\0x20Fox ")
    c.execute_line(con,"sayto Red\\0x20Fox hello world")
    testing.expect(t,x.seq==1 && cl.text(&x.outgoing[1])=="tell 1 \"hello world\"")
    f.length=copy(f.data[:],"rcon configstr")
    sh.complete(con,&f,false)
    testing.expect(t,sh.text(&f)=="rcon configstrings ")
    // Decode a loopback datagram with the server parser without logging credentials.
    c.set(con,"rconPassword","fixture",.Engine)
    c.execute_line(con,"rcon set sv_hostname \"local test\"")
    buf:[1400]byte
    data,ok:=net.dequeue(&p.to_server,buf[:])
    scratch:=new(net.Scratch)
    defer free(scratch)
    limits:=new(net.Limits)
    defer free(limits)
    peer,_:=net.parse("127.0.0.1:27960")
    request:=net.parse_query(limits,scratch,peer,1000,data,"fixture")
    testing.expect(t,ok && request.authorized && request.extra=="set sv_hostname \"local test\"")
    captured:strings.Builder
    defer strings.builder_destroy(&captured)
    p.modules.media.host=&captured
    con.print=proc(host:rawptr,text:string) {
        strings.write_string(cast(^strings.Builder)owner(host).modules.media.host,text)
    }
    for cmd in ([]string{"clientinfo","configstrings","fs_openedList","fs_referencedList","showip"}) {
        testing.expect(t,c.execute_line(con,cmd)==.None)
    }
    for expected in ([]string{"Client Information","Red Fox","Opened PK3 Names","Referenced PK3 Names"}) {
        testing.expect(t,strings.contains(strings.to_string(captured),expected))
    }
    strings.builder_reset(&captured)
    reply:=net.packet(buf[:],"print\naccepted")
    testing.expect(t,!rcon_reply(p,peer,reply) && rcon_reply(p,{},reply))
    testing.expect(t,strings.to_string(captured)=="accepted")
    testing.expect(t,rcon_reply(p,{},net.packet(buf[:],"print\ncontinued")) && strings.to_string(captured)=="acceptedcontinued")
    p.wall+=501
    testing.expect(t,!rcon_reply(p,{},reply))
}
