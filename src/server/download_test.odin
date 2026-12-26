// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:testing"
import "core:os"
import "core:strings"
import "../files"
import "../core"
import c "../console"
import net "../net"

@(test)
download_window :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,1)==.None)
    defer destroy(s)
    cap:Capture
    s.send,s.host=capture,&cap
    cl:=&s.clients[0]
    cl.state=.Primed
    cl.address,_=net.parse("127.0.0.1")
    cl.channel.outgoing=1
    client_command(s,cl,"download mod/map.pk3")
    testing.expect(t,cl.download.pak==nil && cap.count==1)
    c.set(&s.console,"sv_allowDownload","1",.Engine)
    client_command(s,cl,"download baseq3/pak0.pk3")
    testing.expect(t,cl.download.pak==nil && cap.count==2)
    root,err:=os.make_directory_temp("","transfer-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    path:=strings.concatenate({root,"/fixture"})
    defer delete(path)
    data:[1030]byte
    testing.expect(t,os.write_entire_file(path,data[:])==nil)
    f,open_err:=os.open(path)
    testing.expect(t,open_err==nil)
    if open_err!=nil do return
    defer os.close(f)
    pak:=files.Pak{file=f}
    cl.download={pak=&pak,size=len(data)}
    send_download(s,cl)
    testing.expect(t,cl.download.sent==3 && cap.count==5)
    send_download(s,cl)
    testing.expect(t,cap.count==5)
    client_command(s,cl,"nextdl 0")
    s.now+=1001
    send_download(s,cl)
    testing.expect(t,cap.count==7)
    client_command(s,cl,"nextdl 1")
    client_command(s,cl,"nextdl 2")
    testing.expect(t,cl.download.pak==nil)
    cl.download={pak=&pak,size=len(data)}
    client_command(s,cl,"stopdl")
    testing.expect(t,cl.download.pak==nil)
}
