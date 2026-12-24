// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "../../../src/core"
import c "../../../src/console"
import s "../../../src/server"
import net "../../../src/net"

capture :: proc(host: rawptr,text: string) {
    for b in transmute([]byte)text do fmt.printf("%02x",b)
}

main :: proc() {
    e: core.Engine
    srv := new(s.Server)
    defer free(srv)
    assert(s.init(srv,&e,nil,2) == .None)
    defer s.destroy(srv)
    srv.log = capture
    assert(s.begin_level(srv,"arena",10,0) == .None)
    cl := &srv.clients[1]
    cl.address,_ = net.parse("127.0.0.1:27000")
    assert(s.userinfo(cl,"\\name\\^2unit\\rate\\9000",false))
    for i in 0..<32 {
        cl.state = s.State(1+i%4)
        cl.ping = i32(i*513)
        fmt.printf("admin\t%d\t",i)
        assert(c.execute_line(&srv.console,"status") == .None)
        fmt.println()
    }
    for cmd,i in ([]string{"dumpuser unit","dumpuser missing","clientkick 2","clientkick bad","clientkick 0"}) {
        fmt.printf("admin\t%d\t",32+i)
        assert(c.execute_line(&srv.console,cmd) == .None)
        fmt.println()
    }
}
