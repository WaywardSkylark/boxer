// SPDX-License-Identifier: GPL-2.0-or-later
package network

import "core:testing"
import c "../console"
import "../core"
import p "../protocol"

@(test)
packet_diagnostics :: proc(t:^testing.T) {
    out:string
    defer delete(out)
    con:=new(c.Console)
    defer free(con)
    errors:core.Errors
    c.init(con,&errors)
    defer c.destroy(con)
    con.host=&out
    con.print=proc(h:rawptr,line:string) { c.replace(cast(^string)h,line) }
    ch:=p.Channel{incoming=4,client=true,dropped=2}
    data:=[]byte{4,0,0,0}
    con.debug.drop=1
    packet_log(con,&ch,data,false,.Complete,{})
    testing.expect(t,out=="localhost:Dropped 2 packets at 4\n")
    con.debug.packets=1
    packet_log(con,&ch,data,true,.Complete,{})
    testing.expect(t,out=="client send    4 : s=4 ack=4\n")
}
