// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:testing"
import "../core"
import "../client"
import c "../console"
import net "../net"

@(test)
browser_transport :: proc(t:^testing.T) {
    h:=new(Modules)
    defer free(h)
    e:core.Engine
    h.runtime.engine=&e
    h.shell=new(Shell)
    defer free(h.shell)
    settings:c.Variables
    h.shell.console.variables=&settings
    defer clear_browser(&h.browser)
    data:[2048]byte
    ui:=fake(h,true,data[:])
    addr,_:=net.parse("127.0.0.1")
    a:[16]i32
    a[0],a[2],a[3]=49,16,1024
    trap(ui,a)
    testing.expect(t,data[16]==0)
    ping:=&h.browser.pings[0]
    ping.used,ping.address=true,addr
    copy(ping.info[:],`\hostname\test`)
    trap(ui,a)
    info:=c.c_text(string(data[16:]))
    testing.expect(t,client.field(info,"nettype")=="1" && client.field(info,"hostname")=="test")
    append(&h.browser.lists[0],Entry{address=addr,ping=25})
    a[0],a[2],a[3],a[4]=67,0,16,1024
    trap(ui,a)
    testing.expect(t,client.field(c.c_text(string(data[16:])),"nettype")=="1")
}

@(test)
favorite_hostname :: proc(t:^testing.T) {
    h:=new(Modules)
    defer free(h)
    defer clear_browser(&h.browser)
    data:[512]byte
    ui:=fake(h,true,data[:])
    copy(data[16:],"Arena\x00")
    copy(data[32:],"localhost:27967\x00")
    a:[16]i32
    a[0],a[1],a[2],a[3]=73,3,16,32
    result,err:=lan_call(h,ui,a)
    testing.expect(t,err==.None && result==1 && len(h.browser.lists[3])==1)
    if result!=1 do return
    testing.expect(t,h.browser.lists[3][0].address.port==27967)
    a[0],a[2]=74,32
    result,err=lan_call(h,ui,a)
    testing.expect(t,err==.None && result==0 && len(h.browser.lists[3])==0)
}
