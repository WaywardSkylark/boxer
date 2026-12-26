// SPDX-License-Identifier: GPL-2.0-or-later
package client

import "core:testing"
import "core:os"
import p "../protocol"
import "../files"

@(test)
download_blocks :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","client-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    fs:=files.System{home=root}
    x:=new(Client)
    defer free(x)
    defer cancel_download(x)
    block :: proc(x:^Client,i,size:i32,data:string)->bool {
        buf:[4096]byte
        m:=p.Message{data=buf[:]}
        p.write_bits(&m,x.seq,32)
        p.write_bits(&m,6,8)
        p.write_bits(&m,i&0xffff,16)
        if i==0 do p.write_bits(&m,size,32)
        p.write_bits(&m,i32(len(data)),16)
        p.write_data(&m,transmute([]byte)data)
        p.write_bits(&m,8,8)
        return parse(x,x.message+1,buf[:p.size(&m)])
    }
    x.download.active=true
    x.download.sink=files.begin_download(&fs,"mod/test.pk3",0)
    testing.expect(t,!block(x,0,files.DOWNLOAD_LIMIT+1,"a"))
    testing.expect(t,block(x,0,4,"ab"))
    testing.expect(t,block(x,2,0,"ef") && x.download.received==2 && x.seq==1)
    testing.expect(t,!block(x,1,0,""))
    testing.expect(t,!block(x,1,0,"cde"))
    testing.expect(t,block(x,1,0,"cd") && x.download.sink.written==4)
    testing.expect(t,block(x,2,0,"") && x.download.complete && text(&x.outgoing[3])=="nextdl 2")
    cancel_download(x)
    testing.expect(t,x.download.sink==nil && !x.download.active)
    x.download.active=true
    x.download.sink=files.begin_download(&fs,"mod/test.pk3",0)
    testing.expect(t,block(x,0,5,"ab"))
    for index in ([]int{1,48}) {
        x.download.block=index
        testing.expect(t,block(x,0,5,"ab") && x.download.received==2 && x.download.block==index)
    }
    x.download.block=65536
    testing.expect(t,block(x,65536,0,"cde") && x.download.received==5 && x.download.block==65537)
    disconnect(x,"cancel")
    testing.expect(t,x.download.sink==nil && !x.download.active)
}
