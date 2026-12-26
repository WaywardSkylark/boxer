// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package client

import "core:testing"
import net "../net"
import p "../protocol"
import "../files"
import "../core"

Capture :: struct { n:int, data:[p.MAX_PACKET]byte, size:int }
capture :: proc(host:rawptr,to:net.Address,data:[]byte) {
    out:=cast(^Capture)host
    out.n+=1
    out.size=copy(out.data[:],data)
}

@(test)
handshake :: proc(t:^testing.T) {
    s:=new(Client)
    defer free(s)
    out:Capture
    s.host,s.send=&out,capture
    peer,_:=net.parse("127.0.0.1")
    testing.expect(t,begin(s,peer,"\\name\\test",2456,7,100))
    tick(s,100)
    tick(s,3099)
    testing.expect(t,out.n==1 && string(out.data[4:out.size])=="getchallenge 7 Quake3Arena")
    tick(s,3100)
    buf:[128]byte
    packet(s,peer,net.packet(buf[:],"print\nServer is full\n"),3100)
    testing.expect(t,text(&s.reason)=="Server is full\n")
    testing.expect(t,!packet(s,peer,net.challenge_reply(buf[:],900,8),3101))
    testing.expect(t,!packet(s,{},net.challenge_reply(buf[:],900,7),3101))
    testing.expect(t,packet(s,peer,net.challenge_reply(buf[:],900,7),3101))
    tick(s,3101)
    testing.expect(t,out.n==3 && string(out.data[4:12])=="connect ")
    testing.expect(t,!packet(s,peer,net.connect_reply(buf[:],901),3102))
    testing.expect(t,packet(s,peer,net.connect_reply(buf[:],900),3102))
    s.timeout=1000
    for i in 0..<6 do tick(s,4200+i)
    testing.expect(t,s.state==.Offline && out.n==6)
    testing.expect(t,reconnect(s,19,4300) && s.seq==0 && s.nonce==19 && text(&s.info)=="\\name\\test")
    testing.expect(t,begin(s,peer,"",2456,7,5000,72,"Example"))
    testing.expect(t,reconnect(s,9,5010))
    testing.expect(t,s.peer==peer && s.protocol==72)
    tick(s,5010)
    testing.expect(t,string(out.data[4:out.size])=="getchallenge 9 Example")
    testing.expect(t,!packet(s,peer,net.challenge_reply(buf[:],900,9),5011))
    testing.expect(t,packet(s,peer,net.packet(buf[:],"challengeResponse 900 9 72"),5012))
}

@(test)
server_changes :: proc(t:^testing.T) {
    s:=new(Client)
    defer free(s)
    fs:files.System
    e:core.Errors
    files.init(&fs,&e,"")
    defer files.destroy(&fs)
    s.fs=&fs
    buf:[4096]byte
    m:=p.Message{data=buf[:]}
    p.write_bits(&m,0,32)
    p.write_bits(&m,2,8)
    p.write_bits(&m,0,32)
    p.write_bits(&m,3,8)
    p.write_bits(&m,1,16)
    p.write_string(&m,"\\sv_serverid\\111",true)
    p.write_bits(&m,8,8)
    p.write_bits(&m,3,32)
    p.write_bits(&m,456,32)
    p.write_bits(&m,8,8)
    testing.expect(t,parse(s,1,buf[:p.size(&m)]) && s.id==111 && s.number==3)
    testing.expect(t,send_pure(s) && text(&s.outgoing[1])=="cp 111 @ 456 ")
    m=p.Message{data=buf[:]}
    p.write_bits(&m,1,32)
    lines:=[4]string{"bcs0 10 \"hello \"","bcs1 10 \"there\"","bcs2 10 \"!\"","cs 1 \"\\sv_serverid\\222\""}
    for l,i in lines {
        p.write_bits(&m,5,8)
        p.write_bits(&m,i32(i+1),32)
        p.write_string(&m,l)
    }
    p.write_bits(&m,8,8)
    testing.expect(t,parse(s,2,buf[:p.size(&m)]) && s.id==222 && s.config[10]=="hello there!" && s.ack==1)
    testing.expect(t,parse(s,3,buf[:p.size(&m)]) && s.server_seq==4)
    for _ in 0..<64 do testing.expect(t,queue(s,"test"))
    testing.expect(t,!queue(s,"overflow"))
}

@(test)
missing_frame :: proc(t:^testing.T) {
    s:=new(Client)
    defer free(s)
    buf:[512]byte
    for delta in ([2]i32{1,0}) {
        m:=p.Message{data=buf[:]}
        p.write_bits(&m,0,32)
        p.write_bits(&m,7,8)
        p.write_bits(&m,100,32)
        p.write_bits(&m,delta,8)
        p.write_bits(&m,0,8)
        p.write_bits(&m,0,8)
        ps:p.Player
        p.write_player(&m,nil,&ps)
        p.write_bits(&m,1023,10)
        p.write_bits(&m,8,8)
        testing.expect(t,parse(s,10-delta,buf[:p.size(&m)]))
        testing.expect(t,(s.latest==nil)==(delta==1))
    }
}

@(test)
legacy_handshake :: proc(t:^testing.T) {
    x:=new(Client)
    defer free(x)
    peer,_:=net.parse("127.0.0.1")
    buf:[128]byte
    testing.expect(t,begin(x,peer,"",9,11,0))
    testing.expect(t,!packet(x,{},net.packet(buf[:],"challengeResponse 987"),1))
    testing.expect(t,packet(x,peer,net.packet(buf[:],"challengeResponse 987"),1) && x.channel.legacy)
    testing.expect(t,packet(x,peer,net.packet(buf[:],"connectResponse"),2) && x.state==.Connected)
    testing.expect(t,reconnect(x,12,3))
    testing.expect(t,packet(x,peer,net.challenge_reply(buf[:],111,12),4) && !x.channel.legacy)
    testing.expect(t,!packet(x,peer,net.packet(buf[:],"connectResponse"),5))
    testing.expect(t,begin(x,peer,"",9,13,6,71,"Quake3Arena",0))
    testing.expect(t,!packet(x,peer,net.challenge_reply(buf[:],111,13,68),7))
    testing.expect(t,!packet(x,peer,net.packet(buf[:],"challengeResponse 111"),8))
    testing.expect(t,begin(x,peer,"",9,14,9,68))
    testing.expect(t,packet(x,peer,net.challenge_reply(buf[:],111,14,71),10) && x.channel.legacy)
}
