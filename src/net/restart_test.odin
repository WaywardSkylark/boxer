// SPDX-License-Identifier: GPL-2.0-or-later
package network

import "core:testing"
import "core:fmt"
import c "../console"
import "../core"

@(test)
restart_socket :: proc(t:^testing.T) {
    con:=new(c.Console)
    defer free(con)
    errors:core.Errors
    c.init(con,&errors)
    defer c.destroy(con)
    c.get(con,"net_ip","127.0.0.1",c.LATCH|c.PROTECTED)
    port,_:=c.get(con,"net_port","0",c.LATCH|c.PROTECTED)
    loop,_:=parse("127.0.0.1",0)
    sock,peer:Socket
    defer close(&sock)
    defer close(&peer)
    if !open(&sock,loop) || !open(&peer,loop) {
        testing.expect(t,false,"Cannot bind test sockets")
        return
    }
    old:=sock.local
    testing.expect(t,restart(&sock,con)==.None && sock.local==old)
    c.set(con,"net_port","65536")
    testing.expect(t,restart(&sock,con)==.None && sock.local==old && port.integer==0)
    dest:=peer.local
    close(&peer)
    c.set(con,"net_port",fmt.tprintf("%d",dest.port))
    testing.expect(t,port.latched && restart(&sock,con)==.None && sock.local==dest && !port.latched)
    testing.expect(t,open(&peer,old) && send(&peer,dest,[]byte{42}) && wait_readable(&sock,1000))
}
