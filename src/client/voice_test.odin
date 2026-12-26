// SPDX-License-Identifier: GPL-2.0-or-later
package client

import "core:testing"
import p "../protocol"

@(test)
own_voice_in_demo :: proc(t:^testing.T) {
    cl:=new(Client)
    defer free(cl)
    buf:[dynamic]byte
    defer delete(buf)
    got:p.Voice
    link:=Voice{hear=proc(host:rawptr,v:^p.Voice) { (cast(^p.Voice)host)^=v^ }}
    cl.voice,cl.host=&link,&got
    cl.state,cl.protocol,cl.message,cl.number=.Active,71,3,2
    cl.config[1]="\\sv_serverid\\97\\sv_voipProtocol\\opus"
    testing.expect(t,voice_enabled(cl))
    r:=Recorder{write=save,dst=&buf}
    testing.expect(t,record(cl,&r))
    cl.waiting=false
    data:[4096]byte
    said:=p.Voice{generation=7,sequence=9,frames=3,flags=p.VOICE_SPATIAL,size=p.VOICE_MAX}
    for &b,i in said.data do b=byte(i*5)
    link.packet,link.pending=said,true
    m:=p.Message{data=data[:]}
    write_voice(cl,&m)
    testing.expect(t,!link.pending && p.size(&m)>p.VOICE_MAX)
    // Nobody to send to: nothing is written.
    link.packet.flags,link.pending=0,true
    m=p.Message{data=data[:]}
    write_voice(cl,&m)
    testing.expect(t,!link.pending && m.bit==0)
    testing.expect(t,stop_recording(cl))
    play(cl)
    rest:=buf[:]
    testing.expect(t,read_demo(cl,&rest)==.Message && read_demo(cl,&rest)==.Message)
    said.sender=2
    testing.expect(t,got==said && read_demo(cl,&rest)==.End)
}
