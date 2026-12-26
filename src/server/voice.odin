// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package server

import p "../protocol"
import c "../console"

Voice :: struct {
    supported,mute_all:bool,
    ignored:[64]bool,
    spoken:int, // the time up to which this client has used its share
    queue:[dynamic]p.Voice,
}

// Relay a packet without looking inside. Only the client that decodes it can
// tell whether it is sound.
relay_voice :: proc(s:^Server,from:^Client,v:^p.Voice) {
    if number(s,"sv_voip")==0 || !from.voice.supported || from.channel.legacy || from.state!=.Active do return
    // A second of speech in advance, then a quarter more than real time and
    // 12 KB a second. Speech needs half of that.
    spoken:=max(from.voice.spoken,s.now)+max(16*int(v.frames),v.size/12)
    if spoken>s.now+1000 do return
    from.voice.spoken=spoken
    v.sender=i32(from.number)
    spatial:=v.flags&p.VOICE_SPATIAL
    for &to,i in s.clients {
        if to.state!=.Active || to.bot || i==from.number || !to.voice.supported ||
           to.channel.legacy || to.download.pak!=nil || to.voice.mute_all || to.voice.ignored[from.number] { continue }
        v.flags=spatial
        if v.targets[i/8]&(1<<uint(i%8))!=0 do v.flags|=p.VOICE_DIRECT
        if v.flags==0 do continue
        // One talker cannot take the places of the others.
        held:=0
        for &old in to.voice.queue do held+=int(old.sender==v.sender)
        if held<16 && len(to.voice.queue)<64 do append(&to.voice.queue,v^)
    }
}

write_voice :: proc(cl:^Client,m:^p.Message) {
    q:=&cl.voice.queue
    if cl.state!=.Active do clear(q)
    n,total:=0,0
    room:=(len(m.data)-p.size(m))/2
    for &v in q {
        total+=v.size+16
        if total>room do break
        p.write_bits(m,10,8)
        p.write_voice(m,&v,false)
        n+=1
    }
    remove_range(q,0,n)
}

voice_command :: proc(cl:^Client,args:[]string) {
    if len(args)<2 do return
    switch args[1] {
    case "muteall": cl.voice.mute_all=true
    case "unmuteall": cl.voice.mute_all=false
    case "ignore","unignore":
        if len(args)<3 || args[2]=="" || args[2][0]<'0' || args[2][0]>'9' do return
        if id:=c.integer(args[2]); id>=0 && id<64 do cl.voice.ignored[id]=args[1]=="ignore"
    }
}
