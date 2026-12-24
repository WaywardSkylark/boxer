// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import s "../../../src/server"
import p "../../../src/protocol"

record :: proc(name: string,i: int,data: []byte) {
    digits := "0123456789abcdef"
    out: [32768]byte
    for b,j in data {
        out[2*j],out[2*j+1] = digits[b>>4],digits[b&15]
    }
    fmt.printf("%s\t%d\t%s\n",name,i,string(out[:2*len(data)]))
}

main :: proc() {
    srv := new(s.Server)
    defer free(srv)
    cl: s.Client
    srv.clients = (cast([^]s.Client)&cl)[:1]
    srv.flags,srv.level.feed = 4,123456
    srv.level.baseline[12].number = 12
    a,b: s.Snapshot
    a.sequence,b.sequence = 1,2
    a.count,b.count,b.area_count = 2,2,2
    a.entities[0].number,a.entities[1].number = 7,9
    b.entities[0].number,b.entities[1].number = 7,12
    lengths := [?]int{0,1,999,1000,1999,2111}
    text: [2200]byte
    for &x in text do x = 'x'
    for i in 0..<128 {
        k := i32(i)
        cl.state = .Active
        cl.received = k
        srv.level.time = k*50
        srv.level.config[9] = string(text[:lengths[i%6]])
        assert(s.config_command(srv,&cl,9) == .None)
        for j in 1..=cl.sequence {
            record("config",i,transmute([]byte)cl.reliable[j])
            delete(cl.reliable[j])
            cl.reliable[j] = ""
        }
        cl.sequence = 1
        cl.reliable[1] = "print \"hello\""
        data: [p.MAX_MESSAGE]byte
        m := p.Message{data=data[:]}
        assert(s.gamestate(srv,&cl,&m))
        record("gamestate",i,data[:p.size(&m)])
        b.ps.commandTime,b.ps.stats[2],b.areas[0] = k,-k,byte(k)
        b.entities[0].pos.trBase[0] = f32(k)*0.25
        b.entities[1].frame = k
        data = {}
        m = p.Message{data=data[:]}
        assert(s.snapshot(srv,&cl,&m,&b,i%2==1 ? &a : nil))
        record("snapshot",i,data[:p.size(&m)])
        cl.reliable[1] = ""
        cl.sequence = 0
    }
}
