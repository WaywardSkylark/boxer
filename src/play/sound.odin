// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:strings"
import c "../console"
import "../core"
import sh "../shell"
import s "../sound"
import "../sound/output"
import sdl "vendor:sdl3"

Audio :: struct {
    mixer:s.Mixer,
    device:output.Output,
    cursor:int,
    effects:[4096]s.Effect,
    names:[4096]string,
    count:int,
    track:s.Track,
    tracks:[2][dynamic]byte,
    enabled,focused:bool,
}

stop_music :: proc(a:^Audio) {
    s.stop_track(&a.mixer,&a.track)
    for &data in a.tracks { delete(data); data=nil }
    a.track={}
}

release_audio :: proc(a:^Audio) {
    stop_music(a)
    s.stop_all(&a.mixer)
    for i in 1..=a.count {
        s.release(&a.effects[i])
        delete(a.names[i])
        a.names[i]=""
    }
    a.count=0
}

close_audio :: proc(a:^Audio) {
    release_audio(a)
    output.close(&a.device)
    if a.enabled do sdl.QuitSubSystem(sdl.INIT_AUDIO)
    a.enabled=false
}

open_audio :: proc(a:^Audio,device:bool) {
    close_audio(a)
    s.init(&a.mixer)
    a.cursor=0
    set_device(a,device)
}

// The mixer can accept registrations from config commands before SDL opens.
set_device :: proc(a:^Audio,device:bool) {
    if device==a.enabled do return
    if !device {
        output.close(&a.device)
        sdl.QuitSubSystem(sdl.INIT_AUDIO)
    }
    a.enabled=device && sdl.InitSubSystem(sdl.INIT_AUDIO)
    if a.enabled do output.open(&a.device,a.mixer.rate)
}

sound_file :: proc(p:^Program,name:string)->[dynamic]byte {
    if name=="" || name[0]=='*' do return nil
    data,found,err:=read(p,name)
    if found || err!=.None do return data
    if !strings.has_suffix(name,".wav") {
        path:=strings.concatenate({name,".wav"})
        defer delete(path)
        data,_,_=read(p,path)
    }
    return data
}

music :: proc(p:^Program,intro,loop:string) {
    a:=&p.audio
    stop_music(a)
    if intro=="" do return
    src:[2]s.Source
    for name,i in ([2]string{intro,loop}) {
        if i==1 && (name=="" || name==intro) do break
        a.tracks[i]=sound_file(p,name)
        src[i],_=s.wav_source(a.tracks[i][:])
    }
    s.start_track(&a.track,src[0],src[1])
}

register_sound :: proc(p:^Program,name:string)->i32 {
    a:=&p.audio
    for i in 1..=a.count {
        if a.names[i]==name do return i32(i)
    }
    if a.count+1>=len(a.effects) do return 0
    data:=sound_file(p,name)
    defer delete(data)
    fx,ok:=s.load(data[:],a.mixer.rate)
    if !ok do return 0
    a.count+=1
    a.effects[a.count]=fx
    a.names[a.count]=strings.clone(name)
    return i32(a.count)
}

effect :: proc(a:^Audio,id:i32)->^s.Effect {
    if id<1 || int(id)>a.count do return nil
    return &a.effects[id]
}

sound_call :: proc(host:rawptr,b:^sh.Media_Call)->i32 {
    p:=cast(^Program)host
    a,m:=&p.audio,&p.audio.mixer
    op,x:=b.args[0],b.args
    if b.ui {
        switch op {
        case 31: op=34
        case 32: op=29
        case 62: op=69
        case 63: op=35
        }
    }
    id:=int(x[1])
    switch op {
    case 28: s.start(m,effect(a,x[4]),int(x[2]),int(x[3]),p.real,sh.typed(b.spans[1],s.Vec))
    case 29: s.start(m,effect(a,x[1]),0,int(x[2]),p.real,nil,true)
    case 30: s.clear_loops(m,x[1]!=0)
    case 31,80:
        s.add_loop(m,id,effect(a,x[4]),sh.typed(b.spans[2],s.Vec)^,sh.typed(b.spans[3],s.Vec)^,op==80)
    case 32: s.position(m,id,sh.typed(b.spans[2],s.Vec)^)
    case 33: s.listen(m,id,sh.typed(b.spans[2],s.Vec)^,sh.array(b.spans[3],s.Vec)[1])
    case 34: return register_sound(p,b.names[1])
    case 35: music(p,b.names[1],b.names[2])
    case 69: stop_music(a)
    case 81: if id>=0 && id<len(m.sources) do m.sources[id].effect=nil
    }
    return 0
}

mute_audio :: proc(p:^Program,minimized:bool)->bool {
    return (minimized && number(p,"s_muteWhenMinimized")!=0) ||
           (!p.audio.focused && number(p,"s_muteWhenUnfocused")!=0)
}

pump :: proc(p:^Program) {
    a:=&p.audio
    if !a.enabled do return
    // Leave the mixer and track cursors in place until play resumes.
    if number(p,"sv_paused")!=0 {
        if a.device.stream!=nil && a.device.started {
            sdl.ClearAudioStream(a.device.stream)
            a.device.started=false
        }
        return
    }
    a.mixer.master=clamp(sh.value(&p.shell,"s_volume"),0,1)
    a.mixer.music=clamp(sh.value(&p.shell,"s_musicvolume"),0,1)
    a.mixer.doppler=number(p,"s_doppler")!=0
    d:=p.display
    minimized:=d!=nil && d.window!=nil && .MINIMIZED in sdl.GetWindowFlags(d.window)
    muted:=mute_audio(p,minimized)
    if muted!=(number(p,"s_muted")!=0) do c.set(&p.shell.console,"s_muted",muted ? "1" : "0",.Engine)
    output.pump(&a.device,&a.mixer,&a.cursor,!muted,&a.track)
}

sound_command :: proc(con:^c.Console,args:[]string)->core.Kind {
    a:=&owner(con.host).audio
    switch {
    case c.same(args[0],"s_stop"):
        stop_music(a)
        s.stop_all(&a.mixer)
        if a.device.stream!=nil do sdl.ClearAudioStream(a.device.stream)
        a.device.started=false
    case c.same(args[0],"s_info"):
        c.say(con,"Sound output: %s, stereo, %d Hz, %d effects\n",
            a.device.stream==nil ? "closed" : "open",a.mixer.rate,a.count)
    case c.same(args[0],"s_list"):
        total:=0
        for i in 1..=a.count {
            size:=len(a.effects[i].pcm)*size_of(i16)
            total+=size
            c.say(con,"%8d %s\n",size,a.names[i])
        }
        c.say(con,"%d bytes of sound effects\n",total)
    }
    return .None
}
