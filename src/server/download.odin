// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "../files"
import p "../protocol"
import c "../console"
import "../core"

Transfer :: struct {
    pak:^files.Pak,
    size,first,next,sent,stamp:int,
}

BLOCK_BYTES :: 1024
WINDOW :: 48

refuse_download :: proc(s:^Server,cl:^Client,reason:string) {
    cl.download={}
    data:[p.MAX_MESSAGE]byte
    m:=p.Message{data=data[:]}
    header(&m,cl)
    p.write_bits(&m,6,8)
    p.write_bits(&m,0,16)
    p.write_bits(&m,-1,32)
    p.write_string(&m,reason)
    p.write_bits(&m,8,8)
    if !m.failed do transmit(s,cl,&m)
}

download_command :: proc(s:^Server,cl:^Client,args:[]string)->core.Kind {
    d:=&cl.download
    switch args[0] {
    case "stopdl": d^={}
    case "download":
        if cl.state!=.Primed do return .None
        cancel_fragments(cl)
        d^={}
        if number(s,"sv_allowDownload")&5!=1 {
            refuse_download(s,cl,"UDP downloads disabled on this server.")
            return .None
        }
        if len(args)==2 && s.fs!=nil {
            d.pak,d.size=files.download_source(s.fs,args[1],value(s,"sv_referencedPakNames"),value(s,"sv_referencedPaks"))
        }
        if d.pak==nil do refuse_download(s,cl,"Package unavailable or too large.")
    case "nextdl":
        if d.pak==nil do return .None
        if len(args)!=2 || int(c.integer(args[1]))!=d.first || d.first>=d.sent do return drop(s,cl,"Broken download")
        if d.first*BLOCK_BYTES>=d.size { d^={}; return .None }
        d.first+=1
        d.next=max(d.first,d.next)
        d.stamp=s.now
    }
    return .None
}

// Data is read from the referenced mount at send time. Keep only the
// window indices so a slow player cannot pin an extra copy of the archive.
send_download :: proc(s:^Server,cl:^Client) {
    d:=&cl.download
    end:=min(d.first+WINDOW,(d.size+BLOCK_BYTES-1)/BLOCK_BYTES+1)
    if d.next>=end {
        if s.now-d.stamp<1000 do return
        d.next=d.first
    }
    block:[BLOCK_BYTES]byte
    data:[p.MAX_MESSAGE]byte
    for _ in 0..<8 {
        if d.next>=end || cl.fragments!=nil do break
        start:=d.next*BLOCK_BYTES
        part:=block[:clamp(d.size-start,0,BLOCK_BYTES)]
        if !files.read_at(d.pak.file,start,part) {
            refuse_download(s,cl,"Could not read package.")
            return
        }
        m:=p.Message{data=data[:]}
        header(&m,cl)
        p.write_bits(&m,6,8)
        p.write_bits(&m,i32(d.next),16)
        if d.next==0 do p.write_bits(&m,i32(d.size),32)
        p.write_bits(&m,i32(len(part)),16)
        p.write_data(&m,part)
        p.write_bits(&m,8,8)
        if m.failed do return
        d.next+=1
        d.sent=max(d.next,d.sent)
        d.stamp=s.now
        transmit(s,cl,&m)
    }
}
