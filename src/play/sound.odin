// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:strings"
import c "../console"
import "../core"
import sh "../shell"
import s "../sound"
import "../sound/output"
import "../sound/vorbis"
import sdl "vendor:sdl3"

Audio :: struct {
    mixer:s.Mixer,
    device:output.Output,
    cursor:int,
    effects:[4096]s.Effect,
    names:[4096]string,
    count:int,
    track:s.Track,
    tracks:[3]Sound_File,
    enabled,focused:bool,
    song:bool, // the menu's own, until any other music or a stop
    capture:output.Capture,
}

stop_music :: proc(a:^Audio) {
    s.stop_track(&a.mixer,&a.track)
    for &file in a.tracks do close_sound(&file)
    a.track,a.song={},false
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
    output.end_capture(&a.capture)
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

// An open sound file. The source reads from data.
Sound_File :: struct { data:[dynamic]byte, source:s.Source }

close_sound :: proc(f:^Sound_File) {
    vorbis.close(&f.source)
    delete(f.data)
    f^={}
}

// S_CodecGetSound: the named file if its type is known and it is sound, else
// the other types under the same name. A .wav goes before an .ogg.
sound_file :: proc(p:^Program,name:string)->(Sound_File,bool) {
    if name=="" || name[0]=='*' do return {},false
    types:=[2]string{".wav",".ogg"}
    base,tried:=name, -1
    for ext,i in types {
        if len(name)<len(ext) || !c.same(name[len(name)-len(ext):],ext) do continue
        if f,ok:=open_sound(p,name,i==1); ok do return f,true
        base,tried=name[:len(name)-len(ext)],i
    }
    for ext,i in types {
        if i==tried do continue
        path:=strings.concatenate({base,ext})
        defer delete(path)
        if f,ok:=open_sound(p,path,i==1); ok do return f,true
    }
    return {},false
}

open_sound :: proc(p:^Program,path:string,ogg:bool)->(f:Sound_File,ok:bool) {
    f.data,_,_=read(p,path)
    if ogg { f.source,ok=vorbis.open(f.data[:]) } else { f.source,ok=s.wav_source(f.data[:]) }
    if !ok do close_sound(&f)
    return
}

music :: proc(p:^Program,intro,loop:string) {
    a:=&p.audio
    stop_music(a)
    if intro=="" do return
    for name,i in ([2]string{intro,loop}) {
        if i==1 && (name=="" || name==intro) do break
        a.tracks[i],_=sound_file(p,name)
    }
    s.start_track(&a.track,a.tracks[0].source,a.tracks[1].source)
}

// A game's menu may have a song. It ends when a map opens and begins again on the way back.
menu_song :: proc(p:^Program) {
    a,style:=&p.audio,p.game.options.style
    if p.own.walking {
        if a.song do stop_music(a)
    } else if style!=nil && style.song.loop!="" && !a.song && !a.track.playing {
        music(p,style.song.intro,style.song.loop)
        a.song=true // also without the files, so that they are looked for once
    }
}

register_sound :: proc(p:^Program,name:string)->i32 {
    a:=&p.audio
    for i in 1..=a.count {
        if a.names[i]==name do return i32(i)
    }
    if a.count+1>=len(a.effects) do return 0
    file,found:=sound_file(p,name)
    if !found do return 0
    defer close_sound(&file)
    fx:s.Effect
    ok:bool
    if file.source.read!=nil { fx,ok=s.decode_effect(&file.source,a.mixer.rate) } else { fx,ok=s.load(file.data[:],a.mixer.rate) }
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
    // In the local menu the first slider controls the entire mix.
    if local_game(p) do a.mixer.music*=a.mixer.master
    a.mixer.doppler=number(p,"s_doppler")!=0
    d:=p.display
    minimized:=d!=nil && d.window!=nil && .MINIMIZED in sdl.GetWindowFlags(d.window)
    muted:=mute_audio(p,minimized)
    if muted!=(number(p,"s_muted")!=0) do c.set(&p.shell.console,"s_muted",muted ? "1" : "0",.Engine)
    output.pump(&a.device,&a.mixer,&a.cursor,!muted,&a.track)
    if a.device.stream!=nil do sdl.SetAudioStreamGain(a.device.stream,voice_volume(p))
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

// Music for a local game. Names have the same search rules as console music.
// The compressed files belong to Audio until the song changes or the map closes.
Song :: struct {
    parts:[3]string,
    frames,bpm,beats:int,
    changes:[2]s.Meter,
}

play_song :: proc(p:^Program,song:Song,levels:s.Levels)->bool {
    a:=&p.audio
    stop_music(a)
    parts:[3]s.Source
    count:=0
    for name,i in song.parts {
        if name=="" do break
        file,ok:=sound_file(p,name)
        if !ok { stop_music(a); return false }
        a.tracks[i],parts[i]=file,file.source
        count+=1
    }
    if !s.start_band(&a.track,parts[:count],song.frames,song.bpm,song.beats,levels,song.changes) {
        stop_music(a)
        return false
    }
    return true
}

// A short, cached sound over the band, at music volume. A new one replaces it.
song_accent :: proc(p:^Program,name:string) {
    b:=&p.audio.track.band
    if b.count==0 do return
    if fx:=effect(&p.audio,register_sound(p,name));fx!=nil && len(fx.pcm)>0 do b.accent,b.offset=fx,0
}
