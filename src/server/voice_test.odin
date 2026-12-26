// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:testing"
import "../core"
import p "../protocol"
import c "../console"

@(test)
voice_relay :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,12)==.None)
    defer destroy(s)
    for &cl,i in s.clients {
        cl.number,cl.state,cl.interval=i,.Active,50
        testing.expect(t,userinfo(s,&cl,i==5 ? "\\name\\x" : "\\cl_voipProtocol\\opus") && cl.voice.supported==(i!=5))
    }
    voice_command(&s.clients[2],{"voip","muteall"})
    voice_command(&s.clients[3],{"voip","ignore","0"})
    for bad in ([]string{"","64","-1","x","99999999999"}) do voice_command(&s.clients[4],{"voip","ignore",bad})
    voice_command(&s.clients[4],{"voip"})
    // Numbers above the largest i32 wrap to negative ones.
    for line in ([]string{"voip ignore 3000000000","voip unignore 4294967295","voip ignore 2147483648"}) {
        testing.expect(t,client_command(s,&s.clients[4],line)==.None)
    }
    testing.expect(t,s.clients[4].voice.ignored=={})
    s.clients[6].state=.Primed
    count :: proc(s:^Server,want:[]int)->bool {
        ok:=true
        for &cl,i in s.clients {
            n:=0
            for v in want do n+=int(v==i)
            ok&=len(cl.voice.queue)==n
            clear(&cl.voice.queue)
        }
        s.now+=2000
        return ok
    }
    v:=p.Voice{sender=9,frames=3,size=300,flags=0xfe}
    relay_voice(s,&s.clients[0],&v)
    testing.expect(t,count(s,{}))
    v.targets[0]=0xff
    relay_voice(s,&s.clients[0],&v)
    testing.expect(t,s.clients[1].voice.queue[0].sender==0 && s.clients[1].voice.queue[0].flags==p.VOICE_DIRECT)
    testing.expect(t,count(s,{1,4,7}))
    v.targets,v.flags={0,8,0,0,0,0,0,255},p.VOICE_SPATIAL
    relay_voice(s,&s.clients[0],&v)
    testing.expect(t,s.clients[11].voice.queue[0].flags==3 && s.clients[1].voice.queue[0].flags==1)
    testing.expect(t,count(s,{1,4,7,8,9,10,11}))
    relay_voice(s,&s.clients[5],&v)
    relay_voice(s,&s.clients[6],&v)
    s.clients[1].channel.legacy=true
    relay_voice(s,&s.clients[1],&v)
    v.targets={2,0,0,0,0,0,0,0}
    v.flags=0
    relay_voice(s,&s.clients[0],&v)
    s.clients[1].channel.legacy=false
    testing.expect(t,count(s,{}))

    // Speech in real time gets through beside a client that floods.
    heard,flood:=0,0
    buf:[p.MAX_MESSAGE]byte
    for tick in 0..<200 {
        s.now+=60
        for _ in 0..<100 {
            loud:=p.Voice{frames=1,size=p.VOICE_MAX,flags=p.VOICE_SPATIAL}
            relay_voice(s,&s.clients[0],&loud)
        }
        speech:=p.Voice{frames=3,size=450,flags=p.VOICE_SPATIAL}
        relay_voice(s,&s.clients[1],&speech)
        m:=p.Message{data=buf[:]}
        write_voice(&s.clients[7],&m)
        testing.expect(t,!m.failed && p.size(&m)<len(buf)*3/4)
        r:=p.Message{data=buf[:p.size(&m)]}
        for r.bit/8<len(r.data)-1 {
            op,_:=p.read_bits(&r,8)
            got:p.Voice
            testing.expect(t,op==10 && p.read_voice(&r,&got,false))
            if got.sender==1 { heard+=1 } else { flood+=got.size }
        }
        // This one never empties its queue.
        testing.expect(t,len(s.clients[8].voice.queue)<=32)
    }
    testing.expect(t,heard==200 && flood<=13*12000)

    c.set(&s.console,"sv_voip","0",.Engine)
    for &cl in s.clients do clear(&cl.voice.queue)
    s.now+=2000
    relay_voice(s,&s.clients[1],&v)
    testing.expect(t,count(s,{}))
    testing.expect(t,apply_settings(s)==.None && value(s,"sv_voipProtocol")=="")
}

@(test)
voice_input :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,2)==.None)
    defer destroy(s)
    cl:=&s.clients[0]
    cl.channel.outgoing=5
    input:=new(Incoming)
    defer free(input)
    buf:[4096]byte
    // Speex, then Opus, then the end.
    m:=p.Message{data=buf[:]}
    for x in ([3]i32{1,1,0}) do p.write_bits(&m,x,32)
    v:=p.Voice{frames=2,size=40}
    p.write_bits(&m,6,8)
    p.write_voice(&m,&v,true)
    v.sequence=9
    p.write_bits(&m,7,8)
    p.write_voice(&m,&v,true)
    p.write_bits(&m,5,8)
    n:=p.size(&m)
    testing.expect(t,decode(s,cl,buf[:n],input) && input.spoken && input.voice.sequence==9 && input.voice.size==40)
    for cut in 0..<n {
        input^={}
        testing.expect(t,!decode(s,cl,buf[:cut],input))
    }
}
