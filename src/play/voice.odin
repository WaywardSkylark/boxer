// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package play

import "core:fmt"
import cl "../client"
import c "../console"
import "../core"
import "../protocol"
import "../render/api"
import sh "../shell"
import s "../sound"
import "../sound/opus"
import "../sound/output"
import sdl "vendor:sdl3"

Speaker :: struct {
    decoder:^opus.Decoder,
    generation:i32,
    sequence:int,
    gain:f32,
    ignored:bool,
}

Voice :: struct {
    codec:opus.Codec,
    tried,ready:bool,
    link:cl.Voice,
    speakers:[64]Speaker,
    mute_all:bool,
    encoder:^opus.Encoder,
    sending,refused:bool,
    held:int, // the key that opened the microphone, plus one
    power:f32,
}

init_voice :: proc(p:^Program)->core.Kind {
    con:=&p.shell.console
    for v in ([]struct{name,val:string,bits:u32}{
        {"cl_voip","1",c.ARCHIVE},{"cl_voipProtocol","",c.USERINFO|c.ROM},
        {"cl_voipSend","0",c.PROTECTED},{"cl_voipSendTarget","spatial",0},
        {"cl_voipGainDuringCapture","0.2",c.ARCHIVE},{"cl_voipCaptureMult","2.0",c.ARCHIVE},
        {"cl_voipUseVAD","0",c.ARCHIVE|c.PROTECTED},{"cl_voipVADThreshold","0.25",c.ARCHIVE},
        {"cl_voipShowMeter","1",c.ARCHIVE},
    }) { c.get(con,v.name,v.val,v.bits) or_return }
    c.register(con,"voip",voice_command)
    for name in ([]string{"+voiprecord","-voiprecord"}) {
        c.register(con,name,proc(con:^c.Console,args:[]string)->core.Kind {
            if untrusted_voice(con) do return .None
            down:=args[0][0]=='+'
            owner(con.host).voice.held=down && len(args)>1 ? int(c.integer(args[1]))+1 : 0
            _,err:=c.set(con,"cl_voipSend",args[0][0]=='+' ? "1" : "0",.Engine)
            return err
        })
    }
    p.voice.link.hear=hear
    p.client.voice=&p.voice.link
    return reset_voice(p)
}

// Only the player's own text opens the microphone or mutes somebody.
untrusted_voice :: proc(con:^c.Console)->bool {
    if con.untrusted do c.say(con,"Voice chat: a game module or server cannot use the voice commands\n")
    return con.untrusted
}

// Forget the players of the last connection and close the microphone.
reset_voice :: proc(p:^Program)->core.Kind {
    v:=&p.voice
    if v.link.hear==nil do return .None
    stop_talking(p) or_return
    output.end_capture(&p.audio.capture)
    v.link.pending,v.mute_all,v.refused=false,false,false
    for &from in v.speakers {
        if from.decoder!=nil do v.codec.decoder_destroy(from.decoder)
        from={generation= -1,gain=1}
    }
    c.set(&p.shell.console,"cl_voipSendTarget","spatial",.Engine) or_return
    return .None
}

close_voice :: proc(p:^Program) {
    v:=&p.voice
    if v.encoder!=nil do v.codec.encoder_destroy(v.encoder)
    opus.unload(&v.codec)
    v^={}
}

// Whether this client takes part, which its userinfo tells the server.
voice_settings :: proc(p:^Program)->(on:bool,err:core.Kind) {
    v,con:=&p.voice,&p.shell.console
    on=number(p,"cl_voip")!=0
    if on && !v.tried {
        v.tried=true
        if opus.load(&v.codec) do v.encoder=v.codec.encoder_create(opus.RATE,1,opus.VOIP,nil)
        v.ready=v.encoder!=nil
        if !v.ready do c.say(con,"Voice chat is off: %s was not found.\n",opus.NAME)
    }
    on=on && v.ready
    if on && number(p,"rate")<25000 {
        c.say(con,"Voice chat is off: it needs a rate of 25000 or more.\n")
        c.set(con,"cl_voip","0",.Engine) or_return
        on=false
    }
    if name:=on ? "opus" : ""; get(p,"cl_voipProtocol")!=name {
        c.set(con,"cl_voipProtocol",name,.Engine) or_return
    }
    return on,.None
}

// The recording ends here. talk still sends what the stream holds.
stop_talking :: proc(p:^Program)->core.Kind {
    v:=&p.voice
    output.stop_capture(&p.audio.capture)
    v.sending=false
    if number(p,"cl_voipSend")==0 do return .None
    _,err:=c.set(&p.shell.console,"cl_voipSend","0",.Engine)
    return err
}

// Once a frame before the client's packet. The microphone is open only while
// the key is held, or while the player has voice activation switched on.
talk :: proc(p:^Program)->core.Kind {
    v,x,mic:=&p.voice,&p.client,&p.audio.capture
    on:=voice_settings(p) or_return
    // A module can delay the console or bind the key anew while it is down,
    // and -voiprecord then comes late or never.
    if v.held>0 && (v.held>len(p.shell.down) || !p.shell.down[v.held-1]) {
        v.held=0
        c.set(&p.shell.console,"cl_voipSend","0",.Engine) or_return
    }
    wanted:=number(p,"cl_voipSend")!=0 || number(p,"cl_voipUseVAD")!=0
    allowed:=on && p.audio.enabled && x.state==.Active && !x.playback && cl.voice_enabled(x) &&
        number(p,"sv_paused")==0 && sh.value(&p.shell,"cl_voipCaptureMult")!=0
    if !wanted do v.refused=false
    if !allowed || v.refused {
        stop_talking(p) or_return
        output.end_capture(mic)
        v.power=0
        return .None
    }
    if wanted && !v.sending {
        targets,spatial:=voice_targets(p) or_return
        if !output.start_capture(mic,opus.RATE) {
            c.say(&p.shell.console,"Voice chat: the microphone could not be opened.\n")
            v.refused=true
            return stop_talking(p)
        }
        v.link.pending=false
        v.link.packet={targets=targets,flags=spatial ? protocol.VOICE_SPATIAL : 0,generation=v.link.packet.generation}
        new_generation(v)
        c.set(&p.shell.console,"cl_voipSend","1",.Engine) or_return
        v.sending=true
    } else if !wanted && v.sending {
        stop_talking(p) or_return
    }
    ready:=output.captured(mic)
    if v.link.pending {
        // Nothing takes the packets. Keep no more than a second.
        if ready>opus.RATE do sdl.ClearAudioStream(mic.stream)
        return .None
    }
    if ready>=(v.sending ? 3 : 1)*opus.FRAME {
        pcm:[3*opus.FRAME]i16
        n:=min(3,ready/opus.FRAME)*opus.FRAME
        if output.take_capture(mic,pcm[:n]) do speak(p,pcm[:n])
    } else if !v.sending && mic.stream!=nil {
        output.end_capture(mic)
        v.power=0
    }
    return .None
}

new_generation :: proc(v:^Voice) {
    out:=&v.link.packet
    out.generation=out.generation%255+1
    out.sequence,out.frames=0,0
    v.power=0
    v.codec.encoder_ctl(v.encoder,opus.RESET)
}

// Encode one to three frames into the packet for the next message.
speak :: proc(p:^Program,pcm:[]i16) {
    v:=&p.voice
    out:=&v.link.packet
    mult:=sh.value(&p.shell,"cl_voipCaptureMult")
    power:f32
    for &x in pcm {
        power+=f32(x)*f32(x)
        x=i16(clamp(f32(x)*mult,-32768,32767))
    }
    power*=100/(32768*32768*f32(len(pcm)))
    if number(p,"cl_voipUseVAD")!=0 && power<sh.value(&p.shell,"cl_voipVADThreshold") {
        new_generation(v)
        return
    }
    v.power=power
    out.sequence+=out.frames
    out.frames=i32(len(pcm)/opus.FRAME)
    out.size=max(0,int(v.codec.encode(v.encoder,raw_data(pcm),i32(len(pcm)),raw_data(&out.data),len(out.data))))
    v.link.pending=out.size>0
}

// all, none, attacker, crosshair, spatial and client numbers, with commas or
// spaces between them. Read once as a recording starts.
voice_targets :: proc(p:^Program)->(bits:[8]byte,spatial:bool,err:core.Kind) {
    rest:=get(p,"cl_voipSendTarget")
    for rest!="" {
        n:=0
        for n<len(rest) && rest[n]!=',' && rest[n]!=' ' do n+=1
        word:=rest[:n]
        rest=rest[min(n+1,len(rest)):]
        id:i32= -1
        switch {
        case word=="": continue
        case c.same(word,"all"): return ~([8]byte{}),false,.None
        case c.same(word,"spatial"): spatial=true
        case c.same(word,"crosshair"): if p.modules.cg.started do id=sh.invoke(&p.modules.cg.image,4) or_return
        case c.same(word,"attacker"): if p.modules.cg.started do id=sh.invoke(&p.modules.cg.image,5) or_return
        case word[0]>='0' && word[0]<='9':
            id=c.integer(word)
            if id>=64 do c.say(&p.shell.console,"Voice chat: %s is not a client number\n",word)
        }
        if id>=0 && id<64 do bits[id/8]|=1<<uint(id%8)
    }
    return
}

hear :: proc(host:rawptr,in_:^protocol.Voice) {
    p:=cast(^Program)host
    v,m:=&p.voice,&p.audio.mixer
    from:=&v.speakers[in_.sender]
    if !v.ready || !p.audio.enabled || number(p,"cl_voip")==0 || v.mute_all || from.ignored || from.gain==0 ||
       (in_.sender==p.client.number && !p.client.playback) { return }
    if from.decoder==nil do from.decoder=v.codec.decoder_create(opus.RATE,1,nil)
    if from.decoder==nil do return
    lost:=int(in_.sequence)-from.sequence
    if in_.generation!=from.generation || lost<0 || lost>3 {
        v.codec.decoder_ctl(from.decoder,opus.RESET)
        lost=0
    }
    from.generation=in_.generation
    from.sequence=int(in_.sequence+in_.frames)
    pcm:[3*opus.FRAME+opus.LONGEST]i16
    n:=0
    // Without data the decoder fills in for a lost frame.
    for _ in 0..<lost do n+=int(max(0,v.codec.decode(from.decoder,nil,0,raw_data(pcm[n:]),opus.FRAME,0)))
    n+=int(max(0,v.codec.decode(from.decoder,raw_data(&in_.data),i32(in_.size),raw_data(pcm[n:]),opus.LONGEST,0)))
    if n==0 do return
    data:=(cast([^]byte)&pcm)[:2*n]
    now,id:=p.audio.cursor,int(in_.sender)
    // Never fall more than half a second behind the talker.
    late:=now+m.rate/2
    if in_.flags&protocol.VOICE_DIRECT!=0 && m.streams[1+id].end<late do s.raw(m,1+id,now,opus.RATE,2,1,data,from.gain*m.master)
    if in_.flags&protocol.VOICE_SPATIAL!=0 && m.streams[65+id].end<late do s.raw(m,65+id,now,opus.RATE,2,1,data,1,id)
}

voice_command :: proc(con:^c.Console,args:[]string)->core.Kind {
    if untrusted_voice(con) do return .None
    p:=owner(con.host)
    v,x:=&p.voice,&p.client
    reason:=""
    switch {
    case x.state!=.Active: reason="not connected to a server"
    case !v.ready: reason=opus.NAME+" was not found"
    case !cl.voice_enabled(x): reason="the server does not support it"
    case !x.playback && (number(p,"g_gametype")==2 || number(p,"ui_singlePlayerActive")!=0): reason="this is a single player game"
    }
    if reason!="" {
        c.say(con,"Voice chat: command ignored, %s\n",reason)
        return .None
    }
    op:=len(args)>1 ? args[1] : ""
    id:= -1
    if len(args)>2 && args[2]!="" && args[2][0]>='0' && args[2][0]<='9' do id=int(c.integer(args[2]))
    buf:[64]byte
    switch op {
    case "muteall","unmuteall":
        v.mute_all=op=="muteall"
        cl.queue(x,fmt.bprintf(buf[:],"voip %s",op))
        c.say(con,"Voice chat: %s\n",v.mute_all ? "all players are muted" : "players can be heard again")
    case "ignore","unignore","gain":
        if id<0 || id>=64 { c.say(con,"Voice chat: that is not a client number\n"); break }
        from:=&v.speakers[id]
        if op!="gain" {
            from.ignored=op=="ignore"
            cl.queue(x,fmt.bprintf(buf[:],"voip %s %d",op,id))
            c.say(con,"Voice chat: client %d is %s\n",id,from.ignored ? "ignored" : "no longer ignored")
            break
        }
        if len(args)>3 {
            gain,ok:=c.number(args[3])
            if !ok { c.say(con,"usage: voip gain <client> [value]\n"); break }
            from.gain=gain>0 ? min(gain,16) : 0
        }
        c.say(con,"Voice chat: client %d has a gain of %g\n",id,from.gain)
    case: c.say(con,"usage: voip [un]ignore <client>\n       voip [un]muteall\n       voip gain <client> [value]\n")
    }
    return .None
}

// The other sounds are lower while the microphone is open.
voice_volume :: proc(p:^Program)->f32 {
    return p.voice.sending ? clamp(sh.value(&p.shell,"cl_voipGainDuringCapture"),0,1) : 1
}

voice_meter :: proc(p:^Program)->core.Kind {
    if !p.voice.sending || p.fullscreen!=0 || number(p,"cl_voipShowMeter")==0 do return .None
    r,m:=&p.modules.media.render,&p.modules.media.config
    text:=[?]byte{'V','o','I','P',':',' ','[',' ',' ',' ',' ',' ',' ',' ',' ',' ',' ',']'}
    for i in 0..<clamp(int(p.voice.power*10),0,10) do text[7+i]='*'
    r.set_color(r.data,&api.Color{1,1,1,1}) or_return
    w,h:=f32(m.width)/640,f32(m.height)/480
    for ch,i in text {
        u,v:=f32(ch&15)/16,f32(ch>>4)/16
        if ch!=' ' do r.draw_stretch_pic(r.data,(320-4*f32(len(text))+8*f32(i))*w,10*h,8*w,8*h,u,v,u+1.0/16,v+1.0/16,p.overlay.font) or_return
    }
    return r.set_color(r.data,nil)
}
