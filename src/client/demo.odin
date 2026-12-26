// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package client

import p "../protocol"
import "core:mem"

// Synchronous sink. Neither the header nor the payload survives the call.
Write :: #type proc(dst:rawptr,data:[]byte)->bool
Recorder :: struct {
    write:Write,
    dst:rawptr,
    failed:bool,
}

record_message :: proc(r:^Recorder,seq:i32,data:[]byte)->bool {
    header:[8]byte
    m:=p.Message{data=header[:],oob=true}
    p.write_bits(&m,seq,32)
    p.write_bits(&m,seq== -1 ? -1 : i32(len(data)),32)
    if r.failed || !r.write(r.dst,header[:]) || (len(data)>0 && !r.write(r.dst,data)) {
        r.failed=true
        return false
    }
    return true
}

// Start with a freshly encoded gamestate. Until a full snapshot arrives,
// write_packet requests full snapshots and no server frames are saved.
record :: proc(cl:^Client,r:^Recorder)->bool {
    if r==nil || r.write==nil || cl.recording!=nil || cl.playback ||
       cl.state!=.Active || cl.message<1 { return false }
    data:[p.MAX_MESSAGE]byte
    m:=p.Message{data=data[:]}
    p.write_bits(&m,cl.seq,32)
    p.write_bits(&m,2,8)
    p.write_bits(&m,cl.server_seq,32)
    for s,i in cl.config {
        if s=="" do continue
        p.write_bits(&m,3,8)
        p.write_bits(&m,i32(i),16)
        p.write_string(&m,s,true)
    }
    for &ent in cl.baseline {
        if ent.number==0 do continue
        p.write_bits(&m,4,8)
        p.write_entity(&m,nil,&ent,true)
    }
    p.write_bits(&m,8,8)
    p.write_bits(&m,cl.number,32)
    p.write_bits(&m,cl.feed,32)
    if !p.write_bits(&m,8,8) do return false
    if !record_message(r,cl.message-1,data[:p.size(&m)]) do return false
    cl.recording=r
    cl.waiting=true
    return true
}

stop_recording :: proc(cl:^Client)->bool {
    r:=cl.recording
    cl.recording=nil
    cl.waiting=false
    return r!=nil && record_message(r,-1,nil)
}

Demo_Status :: enum { Invalid, Message, End, Truncated }

play :: proc(cl:^Client) {
    if cl.recording!=nil do stop_recording(cl)
    host,send,fs,voice:=cl.host,cl.send,cl.fs,cl.voice
    cancel_download(cl)
    mem.zero(cl,size_of(Client))
    cl.host,cl.send,cl.fs,cl.voice=host,send,fs,voice
    cl.playback=true
    cl.state=.Connected
}

// Advance one length-prefixed demo message. Terminal states are sticky.
// No allocations depend on lengths supplied by the recording.
read_demo :: proc(cl:^Client,remaining:^[]byte)->Demo_Status {
    if !cl.playback do return cl.demo_status
    data:=remaining^
    status:=Demo_Status.Truncated
    if len(data)>=8 {
        m:=p.Message{data=data[:8],oob=true}
        seq,n:=read(&m,32),int(read(&m,32))
        if n== -1 {
            remaining^=data[8:]
            status=.End
        } else if seq<0 || n<=0 || n>p.MAX_MESSAGE {
            status=.Invalid
        } else if n<=len(data)-8 {
            remaining^=data[8+n:]
            if parse(cl,seq,data[8:8+n]) do return .Message
            status=.Invalid
        }
    }
    cl.state=.Offline
    cl.playback=false
    cl.demo_status=status
    return status
}
