// SPDX-License-Identifier: GPL-2.0-or-later
package main

import cl "../../../src/client"
import net "../../../src/net"
import p "../../../src/protocol"
import "core:os"
import "core:fmt"

step:int
dump :: proc(kind:string,data:[]byte) {
    buf:[2*p.MAX_PACKET]byte
    hex:="0123456789abcdef"
    for x,i in data {
        buf[2*i]=hex[x>>4]
        buf[2*i+1]=hex[x&15]
    }
    fmt.printf("%s\t%d\t%s\n",kind,step,string(buf[:len(data)*2]))
}

send :: proc(host:rawptr,to:net.Address,data:[]byte) { dump("packet",data) }

main :: proc() {
    data,err:=os.read_entire_file("build/client/stream",context.allocator)
    assert(err==nil)
    defer delete(data)
    s:=new(cl.Client)
    defer free(s)
    s.send=send
    ok:=cl.begin(s,{},"\\name\\test\\rate\\25000\\snaps\\20\\model\\sarge\\color1\\4\\color2\\5\\cl_anonymous\\0\\handicap\\100\\team_model\\james",2456,7,0)
    assert(ok)
    buf:[256]byte
    ok=cl.packet(s,{},net.challenge_reply(buf[:],123456,7),0)
    assert(ok)
    cl.tick(s,0)
    ok=cl.packet(s,{},net.connect_reply(buf[:],123456),0)
    assert(ok)
    s.id,s.feed,s.server_seq=42,753,1
    cl.set(&s.incoming[1],"print hello")
    cl.queue(s,"say test")
    pos:=0
    for step=1; step<=512; step+=1 {
        n:=int(data[pos])+256*int(data[pos+1])
        pos+=4
        ok=cl.parse(s,i32(step),data[pos:pos+n])
        assert(ok && s.latest!=nil && s.latest.count==1)
        pos+=n
        dump("player",(cast([^]byte)&s.latest.ps)[:size_of(p.Player)])
        dump("entity",(cast([^]byte)&s.latest.entities[0])[:size_of(p.Entity)])
        for j in 0..<step%9 {
            cl.push(s,{serverTime=i32(step*50+j),angles={0,i32(step*31+j),0},
                       forwardmove=i8(step%127),weapon=5,buttons=i32(j)})
        }
        ok=cl.write_packet(s,step%6)
        assert(ok)
    }
    assert(pos==len(data))
}
