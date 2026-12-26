// SPDX-License-Identifier: GPL-2.0-or-later
package client

import "core:fmt"
import "../files"
import p "../protocol"

Download :: struct {
    active,complete:bool,
    block,received:int,
    total:int,
    sink:^files.Download,
    error:Line,
}

cancel_download :: proc(cl:^Client) {
    files.end_download(cl.download.sink)
    cl.download={}
}

download_block :: proc(cl:^Client,m:^p.Message)->bool {
    d:=&cl.download
    block:=int(read(m,16))
    if m.failed do return false
    if !d.active {
        if !cl.playback do queue(cl,"stopdl")
        return false
    }
    // A resent first block still carries the size. After the receive window,
    // zero is a wrapped block number and has no size prefix.
    if block==0 && d.block<=48 {
        size:=int(read(m,32))
        if m.failed do return false
        if size<0 {
            msg,ok:=p.read_string(m,d.error.bytes[:])
            if !ok do return false
            d.error.n=len(msg)
            if d.error.n==0 do set(&d.error,"Download refused.")
            return true
        }
        if size==0 || size>files.DOWNLOAD_LIMIT do return false
        if d.block==0 do d.total=size
    }
    size:=int(read(m,16))
    if m.failed || size>1024 || size<0 do return false
    part:[1024]byte
    if !p.read_data(m,part[:size]) do return false
    if block!=d.block&0xffff || d.complete do return true
    if size>d.total-d.received || (size==0 && d.received!=d.total) do return false
    if size!=0 && !files.write_download(d.sink,part[:size]) do return false
    d.received+=size
    d.complete=size==0
    buf:[32]byte
    if !queue(cl,fmt.bprintf(buf[:],"nextdl %d",d.block)) do return false
    d.block+=1
    return true
}
