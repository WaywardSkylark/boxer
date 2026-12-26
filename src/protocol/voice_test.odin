// SPDX-License-Identifier: GPL-2.0-or-later
package protocol

import "core:testing"

@(test)
voice_packets :: proc(t:^testing.T) {
    buf:[4096]byte
    a,b:Voice
    a={sender=9,generation=255,sequence=0x7ffffff0,frames=3,flags=1,targets={1,2,4,8,16,32,64,128},size=VOICE_MAX}
    for &x,i in a.data do x=byte(i*7)
    for to_server in ([2]bool{false,true}) {
        m:=Message{data=buf[:]}
        testing.expect(t,write_voice(&m,&a,to_server) && write_bits(&m,77,8))
        n:=size(&m)
        r:=Message{data=buf[:n]}
        ok:=read_voice(&r,&b,to_server)
        next,_:=read_bits(&r,8)
        testing.expect(t,ok && next==77 && !r.failed)
        want:=a
        if to_server { want.sender=0 } else { want.targets={} }
        testing.expect(t,b==want)
        for cut in 0..<n-2 {
            r=Message{data=buf[:cut]}
            testing.expect(t,!read_voice(&r,&b,to_server))
        }
    }
    // Unusable packets are skipped whole. What follows them is still read.
    for i in 0..<6 {
        n:=100
        v:=a
        switch i {
        case 0: n=0
        case 1: n=VOICE_MAX+1
        case 2: v.sender=64
        case 3: v.sequence= -1
        case 4: v.frames=0
        case 5: v.frames=4
        }
        m:=Message{data=buf[:]}
        write_bits(&m,v.sender,16)
        write_bits(&m,v.generation,8)
        write_bits(&m,v.sequence,32)
        write_bits(&m,v.frames,8)
        write_bits(&m,i32(n),16)
        write_bits(&m,v.flags,2)
        for _ in 0..<n do write_bits(&m,5,8)
        write_bits(&m,77,8)
        r:=Message{data=buf[:size(&m)]}
        ok:=read_voice(&r,&b,false)
        next,_:=read_bits(&r,8)
        testing.expectf(t,!ok && next==77 && b.size==0,"case %d",i)
    }
}
