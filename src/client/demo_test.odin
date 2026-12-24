// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package client

import "core:testing"
import p "../protocol"

save :: proc(dst:rawptr,data:[]byte)->bool {
    out:=cast(^[dynamic]byte)dst
    append(out,..data)
    return true
}

reject :: proc(dst:rawptr,data:[]byte)->bool { return false }

@(test)
demo_bounds :: proc(t:^testing.T) {
    cl:=new(Client)
    defer free(cl)
    buf:[dynamic]byte
    defer delete(buf)
    cl.state=.Active
    cl.message,cl.feed,cl.number=3,123,2
    cl.config[1]="\\sv_serverid\\97"
    cl.baseline[17].number=17
    cl.baseline[17].time=111
    bad:=Recorder{write=reject}
    testing.expect(t,!record(cl,&bad) && bad.failed && cl.recording==nil)
    r:=Recorder{write=save,dst=&buf}
    testing.expect(t,record(cl,&r) && cl.waiting)
    testing.expect(t,stop_recording(cl) && !cl.waiting)
    play(cl)
    rest:=buf[:]
    testing.expect(t,read_demo(cl,&rest)==.Message && cl.id==97 && cl.feed==123 && cl.number==2)
    testing.expect(t,cl.baseline[17].time==111 && cl.message==2)
    testing.expect(t,read_demo(cl,&rest)==.End && len(rest)==0)
    for n in 0..<len(buf) {
        play(cl)
        rest=buf[:n]
        status:=read_demo(cl,&rest)
        if status==.Message do status=read_demo(cl,&rest)
        testing.expect(t,status==.Truncated && cl.state==.Offline)
    }
    // Valid framing, invalid command byte.
    clear(&buf)
    data:[32]byte
    payload:=p.Message{data=data[:]}
    p.write_bits(&payload,0,32)
    p.write_bits(&payload,255,8)
    testing.expect(t,record_message(&r,4,data[:p.size(&payload)]))
    play(cl)
    rest=buf[:]
    testing.expect(t,read_demo(cl,&rest)==.Invalid && cl.state==.Offline)
    testing.expect(t,read_demo(cl,&rest)==.Invalid)
    for n in ([4]i32{-2,0,p.MAX_MESSAGE+1,0x7fffffff}) {
        play(cl)
        m:=p.Message{data=buf[4:8],oob=true}
        p.write_bits(&m,n,32)
        rest=buf[:]
        testing.expect(t,read_demo(cl,&rest)==.Invalid && cl.state==.Offline)
    }
}
