// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "core:sync"
import "core:strings"
import cl "../client"
import c "../console"
import "../core"
import "../files"
import sh "../shell"

Downloads :: struct {
    busy,waiting,udp:bool,
    path:string,
    count,stamp:int,
    http:^HTTP,
}

stop_downloads :: proc(p:^Program) {
    d:=&p.downloads
    if !d.busy do return
    if d.http!=nil do cancel_http(d.http)
    cl.cancel_download(&p.client)
    delete(d.path)
    d^={}
    c.set(&p.shell.console,"cl_downloadName","",.Engine)
}

received_gamestate :: proc(p:^Program)->core.Kind {
    x:=&p.client
    stop_downloads(p)
    if x.playback || x.peer.address==nil || number(p,"cl_allowDownload")&1==0 do return load_game(p)
    sh.system_info(&p.shell,x) or_return
    return next_download(p,false)
}

next_download :: proc(p:^Program,again:bool)->core.Kind {
    d,x,con:=&p.downloads,&p.client,&p.shell.console
    names:=cl.field(x.config[1],"sv_referencedPakNames")
    sums:=cl.field(x.config[1],"sv_referencedPaks")
    for {
        name,sum,ok:=files.next_reference(&names,&sums)
        if !ok do break
        if !files.needs_pak(&p.fs,name,sum) do continue
        path:=strings.concatenate({name,".pk3"})
        game,_:=cl.split_pair(name,"/")
        if !files.download_name(path) || (!files.same(game,"baseq3") && !files.same(game,current_game(p))) {
            delete(path)
            return fail(p,"Invalid package name in server list")
        }
        if p.fs.home=="" { delete(path); return fail(p,"Downloads need a writable home folder") }
        d^={busy=true,path=path,stamp=p.wall}
        // Keep the advertised name on the wire even if a different version
        // already occupies the local name.
        target:=path
        for m in p.fs.mounts {
            if m.pak!=nil && files.same(m.game,game) && files.same(m.name,name[len(game)+1:]) {
                target=fmt.tprintf("%s.%08x.pk3",name,u32(sum))
                break
            }
        }
        x.download.sink=files.begin_download(&p.fs,target,sum)
        if x.download.sink==nil do return fail(p,"Cannot create package or file already exists")
        x.state=.Connected
        c.set(con,"cl_downloadName",path,.Engine) or_return
        c.set_number(con,"cl_downloadSize",0) or_return
        c.set_number(con,"cl_downloadCount",0) or_return
        c.set_number(con,"cl_downloadTime",f32(p.real)) or_return
        local:=number(p,"cl_allowDownload")
        remote:=int(c.integer(cl.field(x.config[0],"sv_allowDownload")))
        url:=cl.field(x.config[0],"sv_dlURL")
        if remote&1==0 do return fail(p,"Required package missing. Server downloads disabled.")
        d.udp=(local|remote)&4==0
        if (local|remote)&2==0 && url!="" {
            d.http=start_http(url,path,x.peer)
            if d.http!=nil do return .None
            if !d.udp do return fail(p,"Invalid or unavailable HTTP download")
        }
        return request_udp(p)
    }
    if !again do return load_game(p)
    d^={busy=true,waiting=true,stamp=p.wall}
    x.state=.Connected
    if !cl.queue(x,"donedl") do return fail(p,"Download acknowledgement overflow")
    return transmit(p)
}

request_udp :: proc(p:^Program)->core.Kind {
    d:=&p.downloads
    if !d.udp do return fail(p,"Required package missing. UDP downloads disabled.")
    d.stamp=p.wall
    buf:[320]byte
    p.client.download.active=true
    if !cl.queue(&p.client,fmt.bprintf(buf[:],"download %s",d.path)) do return fail(p,"Download request overflow")
    return transmit(p)
}

download_progress :: proc(p:^Program)->core.Kind {
    d,x,con:=&p.downloads,&p.client,&p.shell.console
    if x.state==.Offline { stop_downloads(p); return .None }
    if p.wall-d.stamp>30000 do return fail(p,"Package download timed out")
    if d.waiting do return .None
    dl:=&x.download
    if dl.error.n!=0 do return fail(p,cl.text(&dl.error))
    total,count:=dl.total,dl.received
    if d.http!=nil {
        done:=http_done(d.http)
        if n:=sync.atomic_load(&d.http.ready); n!=0 {
            if !files.write_download(dl.sink,d.http.chunk[:n]) do return fail(p,"Cannot write HTTP package")
            sync.atomic_store(&d.http.ready,0)
        }
        total,count=sync.atomic_load(&d.http.total),dl.sink.written
        if done {
            if d.http.failure!="" {
                if !d.udp || count!=0 do return fail(p,d.http.failure)
                cancel_http(d.http)
                d.http=nil
                return request_udp(p)
            }
            dl.complete=true
        }
    }
    if count!=d.count {
        d.count,d.stamp=count,p.wall
        c.set_number(con,"cl_downloadSize",f32(total)) or_return
        c.set_number(con,"cl_downloadCount",f32(count)) or_return
        if d.http==nil && (!dl.complete && dl.block%8==0) do transmit(p) or_return
    }
    if !dl.complete do return .None
    saved:=files.end_download(dl.sink,total)
    dl.sink=nil
    if !saved do return fail(p,"Package failed verification, already exists or could not be saved")
    if d.http==nil {
        for _ in 0..<2 do transmit(p) or_return
    }
    stop_downloads(p)
    sh.switch_game(&p.shell.server,get(p,"fs_game"),x.feed) or_return
    cl.system_info(x,true)
    return next_download(p,true)
}
