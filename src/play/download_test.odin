// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import ip "core:net"

@(test)
download_headers :: proc(t:^testing.T) {
    _,_,problem:=http_target("https://example.org/map.pk3")
    testing.expect(t,problem=="HTTPS downloads are not supported")
    for url in ([]string{"file:///a","http://user@host/x","http://server/a\r\nb"}) {
        _,_,err:=http_target(url)
        testing.expect(t,err!="")
    }
    status,n,_:=http_headers("HTTP/1.0 200 OK\r\nContent-Length: 123")
    testing.expect(t,status==200 && n==123)
    status,n,_=http_headers("HTTP/1.1 200 OK\r\nContent-Length: 123\r\nContent-Length: 12")
    testing.expect(t,status==0)
    code,_,target:=http_headers("HTTP/1.1 302 Found\r\nLocation: /files/map.pk3")
    testing.expect(t,code==302 && target=="/files/map.pk3")
}

@(test)
download_timeout :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    p.downloads={busy=true,waiting=true,stamp=500}
    p.client.state=.Connected
    p.wall=30500
    testing.expect(t,download_progress(p)==.None)
    p.wall+=1
    testing.expect(t,download_progress(p)==.Drop)
}

@(test)
shared_address_space :: proc(t:^testing.T) {
    for b in ([]u8{63,64,127,128}) {
        testing.expect(t,private_destination({address=ip.IP4_Address{100,b,0,1}})==(b==64 || b==127))
    }
}
