// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import net "../../../src/net"

record :: proc(name: string, i: int, data: []byte) {
    fmt.printf("%s\t%d\t",name,i)
    for b in data do fmt.printf("%02x",b)
    fmt.println()
}

main :: proc() {
    buf: [16384]byte
    num: [32]byte
    info := net.Info{game="baseq3",hostname="Test",map_name="arena",max_ping=99,
                     capacity=3,clients=1,humans=1,pure=1}
    for i in 0..<64 {
        challenge := fmt.bprint(num[:],i*99)
        players := [?]net.Player{{i32(i-10),i32(i),"unit"}}
        record("query",i,net.info_reply(buf[:],info,challenge))
        record("query",i,net.status_reply(buf[:],"\\sv_hostname\\Test",challenge,players[:]))
    }
}
