// SPDX-License-Identifier: GPL-2.0-or-later
package main

import v "../../../src/video"
import "core:os"
import "core:fmt"

event :: proc(kind:string,id:int,data,buf:[]byte) {
    hex:="0123456789abcdef"
    for x,i in data {
        buf[2*i]=hex[x>>4]
        buf[2*i+1]=hex[x&15]
    }
    fmt.printf("%s\t%d\t",kind,id)
    n:=0
    for n<2*len(data) {
        k,err:=os.write(os.stdout,buf[n:len(data)*2])
        assert(err==nil && k>0)
        n+=k
    }
    fmt.print("\n")
}

main :: proc() {
    data,err:=os.read_entire_file(os.stdin,context.allocator)
    assert(err==nil)
    defer delete(data)
    buf:=make([]byte,512*512*8)
    defer delete(buf)
    d:=new(v.Decoder)
    defer free(d)
    defer v.close(d)
    ok:=v.open(d,data)
    assert(ok)
    frames,samples:=0,0
    for {
        switch v.next(d) {
        case .Frame:
            event("rgba",frames,d.rgba,buf)
            frames+=1
        case .Samples:
            event(d.channels==2 ? "stereo" : "mono",samples,d.pcm,buf)
            samples+=1
        case .End: return
        case .Held,.Invalid:
            fmt.eprintln("decode failed",d.pos,frames,samples)
            os.exit(1)
        }
    }
}
