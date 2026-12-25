// SPDX-License-Identifier: GPL-2.0-or-later
package network

import "core:testing"
import "core:time"
import "../protocol"

@(test)
udp :: proc(t: ^testing.T) {
    loop,ok := parse("127.0.0.1",0)
    testing.expect(t,ok)
    a,b: Socket
    defer close(&a)
    defer close(&b)
    if !open(&a,loop) || !open(&b,loop) {
        testing.expect(t,false,"UDP loopback bind failed")
        return
    }
    buf: [80]byte
    _,_,empty := receive(&b,buf[:])
    testing.expect(t,!empty)
    testing.expect(t,send(&a,b.local,transmute([]byte)string("ping")))
    testing.expect(t,wait_readable(&b,1000))
    for _ in 0..<100 {
        from,data,received := receive(&b,buf[:])
        if received {
            testing.expect(t,string(data) == "ping" && from.port == a.local.port)
            break
        }
        time.sleep(time.Millisecond)
    }
    testing.expect(t,string(buf[:4]) == "ping")
    v6,valid := parse("[2001:db8::1]:27960")
    testing.expect(t,valid && format(v6,buf[:]) == "[2001:db8::1]:27960")
}

@(test)
loopback :: proc(t: ^testing.T) {
    q: Loopback
    buf: [1]byte
    for i in 0..<20 {
        buf[0] = byte(i)
        testing.expect(t,enqueue(&q,buf[:]))
    }
    for i in 4..<20 {
        data,ok := dequeue(&q,buf[:])
        testing.expect(t,ok && data[0] == byte(i))
    }
    _,ok := dequeue(&q,buf[:])
    testing.expect(t,!ok)
}

@(test)
requests :: proc(t: ^testing.T) {
    l := new(Limits)
    defer free(l)
    scratch: Scratch
    from,_ := parse("127.0.0.1")
    data: [1024]byte
    for i in 0..<11 {
        from.port += 1
        r := parse_query(l,&scratch,from,5000,packet(data[:],"getstatus xyz"),"")
        testing.expect(t,(r.kind == .Status) == (i < 10))
    }
    r := parse_query(l,&scratch,from,6000,packet(data[:],"getchallenge 5 baseq3"),"")
    testing.expect(t,r.kind == .Challenge && r.value == "5" && r.extra == "baseq3")
    r = parse_query(l,&scratch,from,7000,packet(data[:],"rcon test echo \"a b\""),"test")
    testing.expect(t,r.authorized && r.extra == "echo \"a b\"")
    r = parse_query(l,&scratch,from,8000,packet(data[:],"rcon wrong echo 1"),"test")
    testing.expect(t,!r.authorized && r.kind == .Rcon)
    packet(data[:],"connect ")
    src := "\"\\name\\aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\""
    tail,ok := protocol.compress(&scratch.tree,transmute([]byte)src,data[12:])
    testing.expect(t,ok)
    for n in 0..<len(tail) {
        bad := parse_query(l,&scratch,{},9000,data[:12+n],"")
        testing.expect(t,bad.kind == .Invalid)
    }
    r = parse_query(l,&scratch,{},9000,data[:12+len(tail)],"")
    testing.expect(t,r.kind == .Connect && r.value == src[1:len(src)-1])
}

@(test)
discovery_limit :: proc(t: ^testing.T) {
    l := new(Limits)
    defer free(l)
    scratch: Scratch
    first,_ := parse("127.0.0.1:29000")
    second,_ := parse("127.0.0.2:29000")
    data: [512]byte
    for _ in 0..<10 {
        r := parse_query(l,&scratch,first,3000,packet(data[:],"getinfo 1"),"")
        testing.expect(t,r.kind == .Info)
    }
    testing.expect(t,parse_query(l,&scratch,second,3000,packet(data[:],"getstatus"),"").kind == .Invalid)
    for _ in 0..<20 {
        parse_query(l,&scratch,second,3000,packet(data[:],"unknown"),"")
    }
    r := parse_query(l,&scratch,second,3000,packet(data[:],"rcon fixture status"),"fixture")
    testing.expect(t,r.kind == .Rcon && r.authorized)
    packet(data[:],"connect ")
    info := "\"\\name\\aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\""
    tail,ok := protocol.compress(&scratch.tree,transmute([]byte)info,data[12:])
    testing.expect(t,ok)
    r = parse_query(l,&scratch,first,3000,data[:12+len(tail)],"")
    testing.expect(t,r.kind == .Connect && l.outbound.burst == 10)
}
