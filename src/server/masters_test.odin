// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:strings"
import "core:testing"
import c "../console"
import "../core"
import net "../net"

@(test)
public_listing :: proc(t:^testing.T) {
    e:core.Engine
    e.dedicated=true
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,2)==.None)
    defer destroy(s)
    testing.expect(t,dedicated(s)==.None)
    loop,_:=net.parse("127.0.0.1",0)
    master,server:net.Socket
    defer net.close(&master)
    defer net.close(&server)
    if !net.open(&master,loop) || !net.open(&server,loop) {
        testing.expect(t,false,"Cannot bind loopback")
        return
    }
    Sink :: struct {
        socket:^net.Socket,
        target:net.Address,
        count,warnings:int,
    }
    sink:=Sink{socket=&server,target=master.local}
    s.host=&sink
    s.send=proc(host:rawptr,to:net.Address,data:[]byte) {
        out:=cast(^Sink)host
        if to==out.target && net.send(out.socket,to,data) do out.count+=1
    }
    s.log=proc(host:rawptr,msg:string) {
        if strings.contains(msg,"net_ip 0.0.0.0") do (cast(^Sink)host).warnings+=1
    }
    con:=&s.console
    for name in MASTER_NAMES do c.set(con,name,"",.Engine)
    buf:[128]byte
    c.set(con,"sv_master5",net.format(master.local,buf[:]),.Engine)
    heartbeat(s,true)
    testing.expect(t,sink.count==0 && sink.warnings==0)
    c.set(con,"dedicated","2",.Engine)
    heartbeat(s,true)
    heartbeat(s,true)
    testing.expect(t,sink.count==0 && sink.warnings==1)
    c.set(con,"net_ip","0.0.0.0",.Engine)
    s.game=new(Game)
    s.program=cast(^Game)s.game
    c.execute_line(con,"heartbeat")
    heartbeat(s)
    testing.expect(t,sink.count==1)
    s.now=299999
    heartbeat(s)
    testing.expect(t,sink.count==1)
    s.now=300000
    heartbeat(s)
    testing.expect(t,sink.count==2)
    c.execute_line(con,"heartbeat")
    heartbeat(s)
    testing.expect(t,sink.count==3)
    testing.expect(t,shutdown(s)==.None && sink.count==5)
    for _ in 0..<5 {
        if !net.wait_readable(&master,1000) { testing.expect(t,false,"Missing heartbeat"); break }
        from,data,ok:=net.receive(&master,buf[:])
        testing.expect(t,ok && from==server.local && string(data)=="\xff\xff\xff\xffheartbeat QuakeArena-1\n")
    }
}
