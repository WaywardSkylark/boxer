// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package client

import p "../protocol"
import c "../console"

// Shared with the owner of the sound device, which outlives a connection.
Voice :: struct {
    pending:bool, // packet waits for the next outgoing message
    packet:p.Voice,
    hear:proc(host:rawptr,v:^p.Voice),
}

// The server announces the codec it relays. Protocol 68 has no voice.
voice_enabled :: proc(cl:^Client)->bool {
    return !cl.channel.legacy && c.same(field(cl.config[1],"sv_voipProtocol"),"opus")
}

write_voice :: proc(cl:^Client,m:^p.Message) {
    v:=cl.voice
    if v==nil || !v.pending do return
    v.pending=false
    spoken:=v.packet.flags&p.VOICE_SPATIAL!=0 || v.packet.targets!={}
    if cl.state!=.Active || !spoken || p.size(m)>len(m.data)/2 do return
    p.write_bits(m,7,8)
    p.write_voice(m,&v.packet,true)
    if cl.recording==nil || cl.waiting do return
    // The server does not send a player's own voice back. Save it to the
    // demo as if it did.
    data:[2*p.VOICE_MAX]byte
    own:=p.Message{data=data[:]}
    v.packet.sender=cl.number
    p.write_bits(&own,cl.ack,32)
    p.write_bits(&own,10,8)
    p.write_voice(&own,&v.packet,false)
    if p.write_bits(&own,8,8) && !record_message(cl.recording,cl.message,data[:p.size(&own)]) do cl.recording=nil
}

// Speex packets of old servers are skipped.
voice :: proc(cl:^Client,m:^p.Message,opus:bool)->bool {
    v:p.Voice
    if p.read_voice(m,&v,false) && opus && cl.voice!=nil && voice_enabled(cl) do cl.voice.hear(cl.host,&v)
    return !m.failed
}
