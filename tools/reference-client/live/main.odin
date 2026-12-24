// SPDX-License-Identifier: GPL-2.0-or-later
package main

import cl "../../../src/client"
import net "../../../src/net"
import "../../../src/files"
import "../../../src/core"
import "core:time"
import "core:fmt"
import "core:os"

send :: proc(host:rawptr,to:net.Address,data:[]byte) {
    ok:=net.send(cast(^net.Socket)host,to,data)
    assert(ok)
}

save :: proc(dst:rawptr,data:[]byte)->bool {
    buf:=cast(^[dynamic]byte)dst
    append(buf,..data)
    return true
}

main :: proc() {
    demo:[dynamic]byte
    defer delete(demo)
    rec:=cl.Recorder{write=save,dst=&demo}
    peer,valid:=net.parse("127.0.0.1",28971)
    assert(valid)
    local:=peer
    local.port=0
    sock:net.Socket
    ok:=net.open(&sock,local)
    assert(ok)
    defer net.close(&sock)
    fs:files.System
    errors:core.Errors
    files.init(&fs,&errors,os.args[2])
    defer files.destroy(&fs)
    err:=files.add_game(&fs,os.args[1],"baseq3")
    assert(err==.None)
    s:=new(cl.Client)
    defer free(s)
    s.host,s.send,s.fs=&sock,send,&fs
    ok=cl.begin(s,peer,"\\name\\test\\rate\\25000\\snaps\\20\\model\\sarge\\color1\\4\\color2\\5\\cl_anonymous\\0\\handicap\\100",2456,412356,0)
    assert(ok)
    buf:[16385]byte
    first:=time.tick_now()
    sent:=false
    deltas:=0
    last:i32
    for {
        now:=int(time.tick_since(first)/time.Millisecond)
        if now>35000 do break
        cl.tick(s,now)
        for {
            from,data,received:=net.receive(&sock,buf[:])
            if !received do break
            cl.packet(s,from,data,now)
            if s.latest!=nil && s.latest.seq!=last {
                last=s.latest.seq
                if s.latest.delta>0 do deltas+=1
            }
        }
        if s.state==.Offline || deltas>=20 do break
        if len(os.args)>3 && s.state==.Active && len(demo)==0 {
            ok=cl.record(s,&rec)
            assert(ok)
        }
        if s.state>=.Primed {
            if !sent {
                for path in ([]string{"vm/cgame.qvm","vm/ui.qvm","maps/q3dm1.bsp"}) {
                    f,found:=files.open(&fs,path)
                    assert(found)
                    files.close(&f)
                }
                sent=cl.send_pure(s)
                assert(sent)
            }
            cl.push(s,{serverTime=s.latest!=nil ? s.latest.time+25 : 1})
        }
        if s.state>=.Connected {
            ok=cl.write_packet(s)
            assert(ok)
        }
        time.sleep(25*time.Millisecond)
    }
    fmt.println("client",s.state,"deltas",deltas,"pure sent",sent,"ack",s.ack)
    assert(s.state==.Active && deltas>=20 && s.ack>0)
    if len(os.args)>3 {
        ok=cl.stop_recording(s)
        assert(ok && len(demo)>0)
        assert(os.write_entire_file(os.args[3],demo[:])==nil)
    }
    cl.disconnect(s,"done")
}
