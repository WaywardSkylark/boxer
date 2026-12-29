// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package output

import sdl "vendor:sdl3"
import s ".."

Output :: struct {
    stream:^sdl.AudioStream,
    rate:int,
    started,muted:bool,
    underruns:int,
    buffer:[2048]s.Frame,
}

close :: proc(o:^Output) {
    if o.stream!=nil do sdl.DestroyAudioStream(o.stream)
    o.stream=nil
    o.started=false
}

// The application owns SDL.InitSubSystem(SDL_INIT_AUDIO) and SDL shutdown.
open :: proc(o:^Output,rate:int)->bool {
    close(o)
    if rate<=0 || rate>384000 do return false
    spec:=sdl.AudioSpec{format=.S16,channels=2,freq=i32(rate)}
    o.stream=sdl.OpenAudioDeviceStream(sdl.AUDIO_DEVICE_DEFAULT_PLAYBACK,&spec,nil,nil)
    o.rate=rate
    return o.stream!=nil
}

// Call from the event loop for the corresponding SDL device removal event.
lost :: proc(o:^Output,id:sdl.AudioDeviceID) {
    if o.stream!=nil && sdl.GetAudioStreamDevice(o.stream)==id do close(o)
}

// How many samples the next pump will mix.
wanted :: proc(o:^Output,rate:int)->int {
    if o.stream==nil do return 0
    return max(ahead(o,rate)-int(max(sdl.GetAudioStreamQueued(o.stream),0))/size_of(s.Frame),0)
}
@(private="file")
ahead :: proc(o:^Output,rate:int)->int { return clamp(rate/16,1,len(o.buffer)) }

// cursor is the first sample not yet submitted. A dry queue preserves that
// position and is primed again. Gameplay can explicitly advance it on a seek.
pump :: proc(o:^Output,m:^s.Mixer,cursor:^int,audible:bool,track:^s.Track=nil)->bool {
    if o.stream==nil || o.rate!=m.rate {
        if !open(o,m.rate) do return false
    }
    if o.muted==audible {
        o.muted=!audible
        if !sdl.ClearAudioStream(o.stream) { close(o); return false }
        o.started=false
    }
    bytes:=sdl.GetAudioStreamQueued(o.stream)
    if bytes<0 || sdl.GetAudioStreamDevice(o.stream)==0 { close(o); return false }
    if bytes==0 && o.started do o.underruns+=1
    need:=ahead(o,m.rate)-int(bytes)/size_of(s.Frame)
    if track!=nil && !s.refill(m,track,cursor^,need) do return false
    if need<=0 do return true
    buf:=o.buffer[:need]
    s.mix(m,cursor^,buf)
    if o.muted {
        for &v in buf do v={}
    }
    if !sdl.PutAudioStreamData(o.stream,raw_data(buf),i32(need*size_of(s.Frame))) {
        close(o)
        return false
    }
    cursor^+=need
    if !o.started && !sdl.ResumeAudioStreamDevice(o.stream) { close(o); return false }
    o.started=true
    return true
}
