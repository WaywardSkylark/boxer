// SPDX-License-Identifier: GPL-2.0-or-later
package network

import ip "core:net"
import "core:strings"
import "../protocol"

// A nil address denotes the engine's in-process loopback, distinct from UDP.
Address :: ip.Endpoint
Socket :: struct {
    handle: ip.UDP_Socket,
    local: Address,
    open: bool,
}

parse :: proc(text: string, port := 27960) -> (Address, bool) {
    if text == "localhost" do return {}, true
    if text == "" || port < 0 || port > 65535 do return {}, false
    if a, ok := ip.parse_endpoint(text); ok && a.port > 0 && a.port <= 65535 do return a,true
    addr := ip.parse_address(text)
    if addr == nil do return {},false
    return {addr,port},true
}

resolve :: proc(name:string,port:=27960)->(Address,bool) {
    if peer,ok:=parse(name,port); ok do return peer,true
    peer,err:=ip.resolve_ip4(name)
    if peer.port==0 do peer.port=port
    return peer,err==nil && peer.address!=nil
}

format :: proc(a: Address, buf: []byte) -> string {
    if a.address == nil do return "localhost"
    if len(buf) < 64 do return ""
    b := strings.builder_from_bytes(buf)
    return ip.endpoint_to_string(a,&b)
}

open :: proc(s: ^Socket, bind_to: Address) -> bool {
    if s.open || bind_to.address == nil || bind_to.port < 0 || bind_to.port > 65535 do return false
    fd, err := ip.make_unbound_udp_socket(ip.family_from_address(bind_to.address))
    if err != .None do return false
    if ip.set_blocking(fd,false) != .None || ip.bind(fd,bind_to) != .None {
        ip.close(fd)
        return false
    }
    addr, status := ip.bound_endpoint(fd)
    if status != .None { ip.close(fd); return false }
    s^ = {fd,addr,true}
    return true
}

close :: proc(s: ^Socket) {
    if s.open do ip.close(s.handle)
    s^ = {}
}

send :: proc(s: ^Socket, to: Address, data: []byte) -> bool {
    if !s.open || to.address == nil || to.port <= 0 || to.port > 65535 ||
       len(data) == 0 || len(data) > protocol.MAX_MESSAGE { return false }
    n,err := ip.send_udp(s.handle,data,to)
    return err == .None && n == len(data)
}

// Reserve one extra byte so a truncated datagram cannot pass as a full one.
receive :: proc(s: ^Socket, buf: []byte) -> (Address, []byte, bool) {
    if !s.open || len(buf) < 2 do return {},nil,false
    n,from,err := ip.recv_udp(s.handle,buf)
    if err != .None || n <= 0 || n >= len(buf) || n > protocol.MAX_MESSAGE do return {},nil,false
    return from,buf[:n],true
}

Loopback :: struct {
    packets: [16][protocol.MAX_PACKET]byte,
    sizes: [16]int,
    first, count: int,
}

enqueue :: proc(q: ^Loopback, data: []byte) -> bool {
    if len(data) > protocol.MAX_PACKET || len(data) == 0 do return false
    i := (q.first+q.count)%16
    q.sizes[i] = copy(q.packets[i][:],data)
    if q.count == 16 { q.first = (q.first+1)%16 } else { q.count += 1 }
    return true
}

dequeue :: proc(q: ^Loopback, buf: []byte) -> ([]byte,bool) {
    if q.count == 0 do return nil,false
    i := q.first
    q.first = (i+1)%16
    q.count -= 1
    if q.sizes[i] > len(buf) do return nil,false
    return buf[:copy(buf,q.packets[i][:q.sizes[i]])],true
}

local_address :: proc(peer:Address)->bool {
    if peer.address==nil do return true
    switch a in peer.address {
    case ip.IP4_Address:
        return a[0]==127 || a[0]==10 || (a[0]==192 && a[1]==168) ||
               (a[0]==172 && a[1]>=16 && a[1]<=31) || (a[0]==169 && a[1]==254)
    case ip.IP6_Address:
        return a==ip.IP6_Address{0,0,0,0,0,0,0,1} || a[0]&0xfe00==0xfc00 || a[0]&0xffc0==0xfe80
    }
    return false
}
