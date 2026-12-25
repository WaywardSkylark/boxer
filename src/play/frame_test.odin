// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import c "../console"
import cl "../client"
import net "../net"

@(test)
time_delta :: proc(t:^testing.T) {
    clock:=Clock{delta=100,time=500}
    adjust(&clock,601,0,1)
    testing.expect(t,clock.delta==601 && clock.time==601)
    adjust(&clock,101,0,1)
    testing.expect(t,clock.delta==351 && clock.time==601)
    adjust(&clock,451,0,1)
    testing.expect(t,clock.delta==352)
    clock.extra=true
    adjust(&clock,351,0,2)
    testing.expect(t,clock.delta==352 && clock.extra)
    adjust(&clock,351,0,1)
    testing.expect(t,clock.delta==350 && !clock.extra)
}

@(test)
local_packets :: proc(t:^testing.T) {
    for text,i in ([]string{"localhost","127.0.0.1","10.0.0.1","192.168.2.1","172.31.255.254","172.32.1.3","192.0.2.1"}) {
        a,ok:=net.parse(text)
        testing.expect(t,ok && local_address(a)==(i<5))
    }
}

@(test)
console_and_timeout :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    c.get(con,"scr_conspeed","2",c.ARCHIVE)
    p.shell.catcher=1
    animate_console(p,125)
    testing.expect(t,p.overlay.fraction==0.25)
    animate_console(p,500)
    testing.expect(t,p.overlay.fraction==0.5)
    p.shell.catcher=0
    animate_console(p,300)
    testing.expect(t,p.overlay.fraction==0)
    c.get(con,"cl_paused","1",c.ROM)
    c.get(con,"sv_paused","1",c.ROM)
    c.get(con,"name","test",c.USERINFO)
    x:=&p.client
    testing.expect(t,cl.begin(x,{},"",1,1,0))
    x.state=.Connected
    p.real=300000
    p.last_send=p.real
    testing.expect(t,send_commands(p,16)==.None && x.seq==0 && x.strikes==0)
    pause,_:=c.set(con,"cl_paused","0",.Engine)
    pause.modified=false
    x.strikes=5
    // The sixth timeout must precede the next movement packet.
    testing.expect(t,send_commands(p,16)==.None && x.state==.Offline)
    testing.expect(t,x.seq==2 && cl.text(&x.outgoing[1])=="userinfo \"\\name\\test\"" && cl.text(&x.outgoing[2])=="disconnect")
}
