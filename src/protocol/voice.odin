// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package protocol

// ioquake3 clients never encode more than this in one packet.
VOICE_MAX :: 1024
VOICE_SPATIAL :: 1
VOICE_DIRECT :: 2

// One to three frames of 20 ms in one Opus packet. A new generation starts
// with every recording and the sequence counts its frames.
Voice :: struct {
    sender,generation,sequence,frames,flags:i32,
    targets:[8]byte, // one bit for each client, to the server only
    size:int,
    data:[VOICE_MAX]byte,
}

write_voice :: proc(m:^Message,v:^Voice,to_server:bool)->bool {
    if !to_server do write_bits(m,v.sender,16)
    write_bits(m,v.generation,8)
    write_bits(m,v.sequence,32)
    write_bits(m,v.frames,8)
    if to_server {
        write_data(m,v.targets[:])
        write_bits(m,v.flags,8)
    }
    write_bits(m,i32(v.size),16)
    if !to_server do write_bits(m,v.flags,2)
    return write_data(m,v.data[:v.size])
}

// False for a packet to ignore. The message itself fails only when it ends
// too early, so what follows an unusable packet can still be read.
read_voice :: proc(m:^Message,v:^Voice,to_server:bool)->bool {
    v^={}
    if !to_server do v.sender=get(m,16)
    v.generation=get(m,8)
    v.sequence=get(m,32)
    v.frames=get(m,8)
    if to_server {
        read_data(m,v.targets[:])
        v.flags=get(m,8)
    }
    n:=int(get(m,16))
    if !to_server do v.flags=get(m,2)
    for i in 0..<n {
        b:=byte(get(m,8))
        if m.failed do return false
        if i<len(v.data) do v.data[i]=b
    }
    if m.failed || n<1 || n>len(v.data) || v.sender>=64 || v.sequence<0 || v.frames<1 || v.frames>3 do return false
    v.size=n
    return true
}
