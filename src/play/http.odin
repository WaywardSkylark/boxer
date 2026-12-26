// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "base:runtime"
import ip "core:net"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import "../files"
import net "../net"

// No engine, console or filesystem pointers enter the worker. Either side
// can finish first, including a disconnect during name resolution.
HTTP :: struct {
    refs,total,received:int,
    cancelled,done:bool,
    url,failure:string,
    peer:net.Address,
    chunk:[64<<10]byte,
    ready:int,
}

http_workers:int

start_http :: proc(base,path:string,peer:net.Address)->^HTTP {
    if len(base)>1024 || !files.download_name(path) do return nil
    if sync.atomic_add(&http_workers,1)>=4 {
        sync.atomic_sub(&http_workers,1)
        return nil
    }
    // The worker can outlive the client allocator after a cancellation.
    context=runtime.default_context()
    h:=new(HTTP)
    h.refs,h.peer=2,peer
    h.url=strings.concatenate({strings.trim_right(base,"/"),"/",path})
    if thread.create_and_start_with_data(h,http_worker,self_cleanup=true)==nil {
        sync.atomic_sub(&http_workers,1)
        delete(h.url)
        free(h)
        return nil
    }
    return h
}

http_done :: proc(h:^HTTP)->bool { return sync.atomic_load(&h.done) }
http_release :: proc(h:^HTTP) {
    if sync.atomic_sub(&h.refs,1)==1 {
        context=runtime.default_context()
        delete(h.url)
        free(h)
    }
}
cancel_http :: proc(h:^HTTP) {
    sync.atomic_store(&h.cancelled,true)
    http_release(h)
}
http_worker :: proc(data:rawptr) {
    h:=cast(^HTTP)data
    context=runtime.default_context()
    defer http_release(h)
    defer sync.atomic_sub(&http_workers,1)
    defer sync.atomic_store(&h.done,true)
    for redirects in 0..=3 {
        next,err:=http_get(h)
        h.failure=err
        if next=="" do return
        delete(h.url)
        h.url=next
    }
    h.failure="Too many HTTP redirects"
}

http_target :: proc(url:string)->(authority,path,err:string) {
    if strings.has_prefix(url,"https://") do return "","","HTTPS downloads are not supported"
    if !strings.has_prefix(url,"http://") || len(url)>2048 do return "","","Invalid HTTP URL"
    for b in transmute([]byte)url {
        if b<=32 || b>=127 || b=='\\' || b=='#' do return "","","Invalid HTTP URL"
    }
    rest:=url[7:]
    slash:=strings.index_byte(rest,'/')
    if slash<=0 || strings.contains_any(rest[:slash],"@?") do return "","","Invalid HTTP server"
    return rest[:slash],rest[slash:],""
}

private_destination :: proc(peer:net.Address)->bool {
    addr,v4:=peer.address.(ip.IP4_Address)
    return net.local_address(peer) || (v4 && addr[0]==100 && addr[1]>=64 && addr[1]<128)
}

http_get :: proc(h:^HTTP)->(redirect,err:string) {
    host,path,problem:=http_target(h.url)
    if problem!="" do return "",problem
    peer,ok:=net.resolve(host,80)
    addr,v4:=peer.address.(ip.IP4_Address)
    if !ok || !v4 || addr[0]==0 || addr[0]>=224 ||
       (private_destination(peer) && !net.local_address(h.peer)) { return "","Invalid HTTP destination" }
    if sync.atomic_load(&h.cancelled) do return "","Cancelled"
    socket,connect_err:=ip.dial_tcp(peer)
    if connect_err!=nil do return "","HTTP connection failed"
    defer ip.close(socket)
    if ip.set_blocking(socket,false)!=.None do return "","HTTP socket setup failed"
    req:=fmt.aprintf("GET %s HTTP/1.0\r\nHost: %s\r\nConnection: close\r\n\r\n",path,host)
    defer delete(req)
    sent,used,total:=0,0,0
    head:[16384]byte
    stamp:=time.tick_now()
    for !sync.atomic_load(&h.cancelled) {
        if time.tick_since(stamp)>30*time.Second do return "","HTTP transfer timed out"
        if sent<len(req) {
            n,e:=ip.send_tcp(socket,transmute([]byte)req[sent:])
            if e==.Would_Block { time.sleep(time.Millisecond); continue }
            if e!=.None || n==0 do return "","HTTP request failed"
            sent+=n
            continue
        }
        if sync.atomic_load(&h.ready)!=0 { time.sleep(time.Millisecond); continue }
        dst:=head[used:]
        pos:=sync.atomic_load(&h.received)
        if total>0 do dst=h.chunk[:min(total-pos,len(h.chunk))]
        if len(dst)==0 do return "","HTTP headers too large"
        n,e:=ip.recv_tcp(socket,dst)
        if e==.Would_Block { time.sleep(time.Millisecond); continue }
        if e!=.None || n==0 do return "","Incomplete HTTP response"
        stamp=time.tick_now()
        if total==0 {
            used+=n
            end:=strings.index(string(head[:used]),"\r\n\r\n")
            if end<0 do continue
            status,length,location:=http_headers(string(head[:end]))
            if status==301 || status==302 || status==303 || status==307 || status==308 {
                if location=="" do return "","Missing HTTP redirect"
                if strings.has_prefix(location,"/") do return strings.concatenate({"http://",host,location}),""
                return strings.clone(location),""
            }
            if status!=200 do return "","HTTP server refused package"
            if length<=0 || length>files.DOWNLOAD_LIMIT || used-end-4>length do return "","Invalid HTTP package size"
            total=length
            sync.atomic_store(&h.total,length)
            n=copy(h.chunk[:],head[end+4:used])
        }
        pos+=n
        sync.atomic_store(&h.received,pos)
        sync.atomic_store(&h.ready,n)
        if pos==total do return "",""
    }
    return "","Cancelled"
}

http_headers :: proc(head:string)->(status,length:int,location:string) {
    rest:=head
    for line in strings.split_iterator(&rest,"\r\n") {
        if status==0 {
            if len(line)<12 || !strings.has_prefix(line,"HTTP/1.") || line[8]!=' ' do return 0,0,""
            status,_=strconv.parse_int(line[9:12],10)
            continue
        }
        colon:=strings.index_byte(line,':')
        if colon<=0 do return 0,0,""
        name,value:=line[:colon],strings.trim_space(line[colon+1:])
        if files.same(name,"Content-Length") {
            n,ok:=strconv.parse_int(value,10)
            if !ok || n<=0 || length!=0 do return 0,0,""
            length=n
        }
        if files.same(name,"Location") do location=value
        if files.same(name,"Transfer-Encoding") do return 0,0,""
    }
    return
}
