// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import "core:time"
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

@(test)
limiter_period :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    c.get(con,"com_maxfps","60",0)
    testing.expect(t,frame_period(p)==16_666_666*time.Nanosecond)
    _,_=c.set(con,"com_maxfps","125",.Engine)
    testing.expect(t,frame_period(p)==8*time.Millisecond)
    _,_=c.set(con,"com_maxfps","250",.Engine)
    testing.expect(t,frame_period(p)==4*time.Millisecond)
    c.get(con,"timedemo","1",0)
    testing.expect(t,frame_period(p)==time.Millisecond)
}

@(test)
limiter_udp :: proc(t:^testing.T) {
    addr,_:=net.parse("127.0.0.1",0)
    a,b:net.Socket
    defer net.close(&a)
    defer net.close(&b)
    if !net.open(&a,addr) || !net.open(&b,addr) {
        testing.expect(t,false,"UDP loopback bind failed")
        return
    }
    testing.expect(t,!readable(&a,0))
    testing.expect(t,net.send(&b,a.local,transmute([]byte)string("ping")))
    testing.expect(t,readable(&a,100))
    buf:[16]byte
    _,data,ok:=net.receive(&a,buf[:])
    testing.expect(t,ok && string(data)=="ping" && !readable(&a,0))
}

@(test)
skirmish_settings :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    local,server:=&p.shell.console,&p.server.console
    c.init(local,&p.engine.errors)
    defer c.destroy(local)
    c.init(server,&p.local.errors)
    defer c.destroy(server)
    c.get(local,"ui_singlePlayerActive","1",0)
    c.get(local,"ui_scoreTime","123",0)
    testing.expect(t,sync_server(p)==.None)
    testing.expect(t,c.find(server,"ui_singlePlayerActive").integer==1)
    testing.expect(t,c.find(server,"ui_scoreTime")==nil)
    server.host=&p.server
    p.server.host,p.server.game=p,p
    for cmd in ([]string{"spwin","spLose","centerview","quit"}) {
        testing.expect(t,skirmish_command(server,[]string{cmd})==.None)
    }
    testing.expect(t,string(local.queue[:local.used])=="centerview\nspLose\nspWin\n")
}
