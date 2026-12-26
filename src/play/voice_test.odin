// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:log"
import "core:math"
import "core:testing"
import cl "../client"
import c "../console"
import "../protocol"
import sh "../shell"
import s "../sound"
import "../sound/opus"
import sdl "vendor:sdl3"

@(private)
voice_program :: proc(t:^testing.T)->^Program {
    p:=new(Program)
    testing.expect(t,sh.init(&p.shell,&p.engine.errors)==.None)
    p.shell.owner=p
    s.init(&p.audio.mixer)
    p.audio.mixer.master=1
    p.audio.enabled=true
    c.get(&p.shell.console,"rate","25000",0)
    c.get(&p.shell.console,"sv_paused","0",0)
    testing.expect(t,init_voice(p)==.None)
    p.client.host,p.client.protocol,p.client.state=p,71,.Active
    p.client.config[1]="\\sv_voipProtocol\\opus"
    return p
}
@(private)
voice_free :: proc(p:^Program) {
    p.audio.enabled=false
    reset_voice(p)
    close_voice(p)
    s.stop_all(&p.audio.mixer)
    sh.destroy(&p.shell)
    free(p)
}
@(private)
targets :: proc(p:^Program,text:string)->([8]byte,bool) {
    c.set(&p.shell.console,"cl_voipSendTarget",text,.Engine)
    bits,spatial,_:=voice_targets(p)
    return bits,spatial
}

@(test)
voice_target_words :: proc(t:^testing.T) {
    p:=voice_program(t)
    defer voice_free(p)
    for v in ([]struct{text:string,bits:[8]byte,spatial:bool}{
        {"none",{},false},{"",{},false},{"spatial",{},true},{"all",{255,255,255,255,255,255,255,255},false},
        {"0, 9,63",{1,2,0,0,0,0,0,128},false},{"3,spatial",{8,0,0,0,0,0,0,0},true},
        {"64,99999999999,-1,crosshair,attacker,2",{4,0,0,0,0,0,0,0},false},{", ,",{},false},
    }) {
        bits,spatial:=targets(p,v.text)
        testing.expectf(t,bits==v.bits && spatial==v.spatial,"%q",v.text)
    }
}

@(test)
voice_round_trip :: proc(t:^testing.T) {
    p:=voice_program(t)
    defer voice_free(p)
    on,_:=voice_settings(p)
    if !on { log.warnf("skipped: %s is not installed",opus.NAME); return }
    testing.expect(t,get(p,"cl_voipProtocol")=="opus")
    v,m,x:=&p.voice,&p.audio.mixer,&p.client
    x.number=2
    c.set(&p.shell.console,"cl_voipCaptureMult","1",.Engine)
    new_generation(v)
    v.link.packet.flags=protocol.VOICE_SPATIAL
    v.link.packet.targets[0]=1

    // A second of a 440 Hz tone. The third packet is lost on the way.
    phase:=0
    out:[22050]s.Frame
    at:=0
    for i in 0..<17 {
        pcm:[3*opus.FRAME]i16
        for &sample in pcm {
            sample=i16(8000*math.sin(f64(phase)*440*math.TAU/opus.RATE))
            phase+=1
        }
        speak(p,pcm[:])
        testing.expect(t,v.link.pending && v.link.packet.sequence==i32(3*i))
        data:[4096]byte
        w:=protocol.Message{data=data[:]}
        cl.write_voice(x,&w)
        testing.expect(t,!v.link.pending && !w.failed)
        r:=protocol.Message{data=data[:protocol.size(&w)]}
        op,_:=protocol.read_bits(&r,8)
        heard:protocol.Voice
        testing.expect(t,op==7 && protocol.read_voice(&r,&heard,true))
        if i==2 do continue
        // From the server, by way of the client's parser.
        heard.sender,heard.flags=5,protocol.VOICE_DIRECT
        w=protocol.Message{data=data[:]}
        protocol.write_bits(&w,0,32)
        protocol.write_bits(&w,10,8)
        protocol.write_voice(&w,&heard,false)
        protocol.write_bits(&w,8,8)
        testing.expect(t,cl.parse(x,1,data[:protocol.size(&w)]))
        for m.streams[6].end-p.audio.cursor>=1323 && at+1323<=len(out) {
            s.mix(m,p.audio.cursor,out[at:at+1323])
            p.audio.cursor+=1323
            at+=1323
        }
    }
    testing.expect(t,at>18000)
    // Most of what comes out is that tone, about as loud as it went in.
    re,im,all:f64
    n:=at-4000
    for f,i in out[4000:at] {
        a:=f64(i)*440*math.TAU/22050
        re+=f64(f.x)*math.cos(a)
        im+=f64(f.x)*math.sin(a)
        all+=f64(f.x)*f64(f.x)
    }
    loud:=2*math.sqrt(re*re+im*im)/f64(n)
    testing.expectf(t,loud>6000 && loud<9500 && loud*loud/2>0.8*all/f64(n),"tone %v, all %v",loud,math.sqrt(2*all/f64(n)))

    // Who is not heard: the player, ignored and muted clients.
    wire:=v.link.packet
    wire.flags=protocol.VOICE_DIRECT
    for i in 0..<6 {
        wire.sender=7
        from:=&v.speakers[7]
        x.playback=i==5
        switch i {
        case 0: from.ignored=true
        case 1: from.gain=0
        case 2: v.mute_all=true
        case 3: c.set(&p.shell.console,"cl_voip","0",.Engine)
        case 4,5: wire.sender=x.number
        }
        hear(p,&wire)
        testing.expect(t,(m.streams[1+wire.sender].end!=0)==(i==5))
        from.ignored,from.gain,v.mute_all=false,1,false
        c.set(&p.shell.console,"cl_voip","1",.Engine)
    }
    // Noise in place of Opus, and floods, keep the backlog short.
    for i in 0..<3000 {
        wire.sender,wire.size=i32(i%4)+20,i%protocol.VOICE_MAX+1
        for &b,j in wire.data do b=byte(i*j*31+i*7+j)
        wire.sequence=i32(i*i*7919&0x7fffffff)
        wire.generation=i32(i/50%256)
        hear(p,&wire)
        testing.expect(t,m.streams[1+wire.sender].end-p.audio.cursor<m.rate)
    }

    // Silence is not sent with voice activation on.
    c.set(&p.shell.console,"cl_voipUseVAD","1",.Engine)
    quiet:[opus.FRAME]i16
    old:=v.link.packet.generation
    speak(p,quiet[:])
    testing.expect(t,!v.link.pending && v.link.packet.generation==old%255+1)
}

@(test)
voice_commands :: proc(t:^testing.T) {
    p:=voice_program(t)
    defer voice_free(p)
    con:=&p.shell.console
    x:=&p.client
    v:=&p.voice
    p.voice.ready=true
    for line in ([]string{"voip ignore 3","voip gain 4 0.5","voip gain 5 -2","voip gain 6 1e30","voip gain 7 nan",
        "voip muteall","voip ignore 64","voip ignore x","voip","voip gain","voip other"}) { c.execute_line(con,line) }
    testing.expect(t,v.speakers[3].ignored && v.speakers[4].gain==0.5 && v.speakers[5].gain==0 &&
        v.speakers[6].gain==16 && v.speakers[7].gain==0 || v.speakers[7].gain==1)
    testing.expect(t,v.mute_all && x.seq==2 && cl.text(&x.outgoing[1])=="voip ignore 3" && cl.text(&x.outgoing[2])=="voip muteall")
    c.execute_line(con,"voip unignore 3")
    c.execute_line(con,"voip unmuteall")
    testing.expect(t,!v.speakers[3].ignored && !v.mute_all && x.seq==4)
    c.execute_line(con,"+voiprecord")
    testing.expect(t,number(p,"cl_voipSend")==1)
    c.execute_line(con,"-voiprecord")
    testing.expect(t,number(p,"cl_voipSend")==0)
    // A game module cannot open the microphone by setting these.
    for name in ([]string{"cl_voipSend","cl_voipUseVAD"}) {
        _,err:=c.set(con,name,"1",.Restricted)
        testing.expect(t,err==.Drop && number(p,name)==0)
        con.errors.pending=.None
    }
    c.execute_line(con,"set cl_voipUseVAD 1")
    testing.expect(t,number(p,"cl_voipUseVAD")==1)
    // Nor with the commands.
    for line in ([]string{"+voiprecord","+VOIPrecord 5 0","voip ignore 3","set cl_voipSend 1","toggle cl_voipUseVAD"}) {
        c.execute_line(con,"-voiprecord; set cl_voipUseVAD 0")
        c.set(con,"cl_voipUseVAD","0",.Engine)
        con.untrusted=true
        c.execute_line(con,line)
        con.untrusted=false
        testing.expectf(t,number(p,"cl_voipSend")==0 && number(p,"cl_voipUseVAD")==0 && !v.speakers[3].ignored,"%s",line)
    }
    p.voice.ready=false
}

// The microphone opens for a held key and closes again in the same frame the
// key goes up. SDL's dummy driver stands in for it.
@(test)
voice_microphone :: proc(t:^testing.T) {
    p:=voice_program(t)
    defer voice_free(p)
    con:=&p.shell.console
    mic:=&p.audio.capture
    if on,_:=voice_settings(p); !on { log.warnf("skipped: %s is not installed",opus.NAME); return }
    p.audio.enabled=false
    // Never the real microphone, whatever the environment says.
    sdl.SetHintWithPriority(sdl.HINT_AUDIO_DRIVER,"dummy",.OVERRIDE)
    set_device(&p.audio,true)
    testing.expect(t,p.audio.enabled)
    defer close_audio(&p.audio)
    testing.expect(t,talk(p)==.None && mic.device==0 && mic.stream==nil)
    c.execute_line(con,"+voiprecord")
    testing.expect(t,talk(p)==.None && mic.device!=0 && p.voice.sending && voice_volume(p)==f32(0.2))
    c.execute_line(con,"-voiprecord")
    testing.expect(t,talk(p)==.None && mic.device==0 && !p.voice.sending && voice_volume(p)==1)
    // A module holds up the console, or takes the key while it is down.
    sh.bind_key(&p.shell,'v',"+voiprecord")
    for steal in ([]string{"wait 9999\n","bind v echo\n","/*"}) {
        sh.bind_key(&p.shell,'v',"+voiprecord")
        sh.key_event(&p.shell,'v',true,1)
        testing.expect(t,c.execute(con)==.None && talk(p)==.None && mic.device!=0)
        con.untrusted=true
        c.add(con,steal)
        con.untrusted=false
        c.execute(con)
        sh.key_event(&p.shell,'v',false,2)
        testing.expectf(t,talk(p)==.None && mic.device==0 && !p.voice.sending,"%s",steal)
        con.used,con.wait=0,0
    }
    // Voice activation reopens it. Losing the server closes it.
    c.set(con,"cl_voipUseVAD","1",.Engine)
    testing.expect(t,talk(p)==.None && mic.device!=0 && number(p,"cl_voipSend")==1)
    p.client.state=.Primed
    testing.expect(t,talk(p)==.None && mic.device==0 && mic.stream==nil && number(p,"cl_voipSend")==0)
    p.client.state=.Active
    p.client.config[1]=""
    testing.expect(t,talk(p)==.None && mic.device==0)
}
