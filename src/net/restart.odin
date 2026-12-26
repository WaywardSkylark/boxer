// SPDX-License-Identifier: GPL-2.0-or-later
package network

import c "../console"
import "../core"

// An unchanged configuration must leave a live game on its current port.
// Keep the old settings until a replacement bind succeeds.
restart :: proc(socket:^Socket,con:^c.Console)->core.Kind {
    host,port:=c.find(con,"net_ip"),c.find(con,"net_port")
    if !host.latched && !port.latched do return .None
    name:=host.latched ? host.pending : host.value
    first:=int(port.latched ? c.integer(port.pending) : port.integer)
    addr,ok:=parse(name,first)
    previous:=socket.local
    if ok && addr.address!=nil {
        // Switching between a specific address and a wildcard on the same
        // port requires releasing the first socket before trying the new one.
        if previous.port==addr.port do close(socket)
        for i in 0..<10 {
            if addr.port>65535 do break
            c.say(con,"Opening IP socket: %s:%d\n",name,addr.port)
            next:Socket
            if open(&next,addr) {
                close(socket)
                socket^=next
                c.get(con,"net_ip",host.initial,host.flags) or_return
                c.get(con,"net_port",port.initial,port.flags) or_return
                if i!=0 do c.set_number(con,"net_port",f32(addr.port)) or_return
                return .None
            }
            addr.port+=1
        }
    }
    c.say(con,"WARNING: Couldn't bind to a v4 ip address.\n")
    if !socket.open && !open(socket,previous) do return core.raise_error(con.errors,.Fatal,"Cannot bind UDP socket")
    return .None
}
