// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package sound

// A source borrows WAV data or delegates incremental decoding to a codec.
// Read returns complete frames, zero at EOF and a negative count on failure.
Source :: struct {
    rate,width,channels:int,
    bytes:[]byte,
    pos:int,
    handle:rawptr,
    read:proc(handle:rawptr,out:[]byte)->int,
    rewind:proc(handle:rawptr)->bool,
}

wav_source :: proc(data:[]byte)->(Source,bool) {
    w,ok:=wave(data)
    if !ok do return {},false
    return Source{rate=w.rate,width=w.width,channels=w.channels,bytes=w.data},true
}

Track :: struct {
    current,loop:Source,
    band:Band,
    playing:bool,
    scratch:[15000]i16,
}

start_track :: proc(t:^Track,intro:Source,loop:=Source{}) {
    t.band={}
    t.current=intro
    t.loop=loop.rate==0 ? intro : loop
    t.playing=intro.rate>0
}

// Decode a whole stream for use as an effect. An effect of over six minutes
// at 44 kHz is refused: a few damaged bytes can claim hours of sound.
decode_effect :: proc(source:^Source,rate:int)->(Effect,bool) {
    size:=source.width*source.channels
    pcm:[dynamic]byte
    defer delete(pcm)
    block:[16384]i16
    for {
        n:=source.read(source.handle,(cast([^]byte)&block)[:size_of(block)/size*size])
        if n<=0 do break
        if len(pcm)+n*size>16<<20*size do return {},false
        append(&pcm,..(cast([^]byte)&block)[:n*size])
    }
    return resample({pcm[:],source.rate,source.width,source.channels},rate)
}

stop_track :: proc(m:^Mixer,t:^Track) {
    t.playing=false
    m.streams[0].end=0
}

next_block :: proc(s:^Source,out:[]byte)->int {
    size:=s.width*s.channels
    if s.read!=nil do return s.read(s.handle,out)
    if s.pos<0 || s.pos>len(s.bytes) do return -1
    n:=copy(out,s.bytes[s.pos:])
    s.pos+=n
    return n/size
}

// Fill only the unpainted part of stream zero. No allocation per refill.
refill :: proc(m:^Mixer,t:^Track,now:int,need:=RING)->bool {
    if !t.playing do return true
    // S_UpdateBackgroundTrack keeps this gain across track changes.
    m.music_gain=(m.music_gain+2*m.music)/4
    if t.band.count>0 {
        if refill_band(m,&t.band,now,need) do return true
        stop_track(m,t)
        return false
    }
    if m.music_gain<=0 do return true
    if m.rate<=0 || now<0 do return false
    stream:=&m.streams[0]
    stream.end=max(stream.end,now)
    restarted:=false
    for stream.end-now<RING {
        s:=&t.current
        if s.rate<=0 || s.rate>384000 || (s.width!=1 && s.width!=2) ||
           (s.channels!=1 && s.channels!=2) { break }
        size:=s.width*s.channels
        count:=min((RING-(stream.end-now))*s.rate/m.rate,30000/size)
        if count==0 do return true
        buf:=(cast([^]byte)&t.scratch)[:count*size]
        n:=next_block(s,buf)
        if n<0 || n>count do break
        if n==0 {
            if restarted do break
            restarted=true
            t.current=t.loop
            t.current.pos=0
            if s.read!=nil && (s.rewind==nil || !s.rewind(s.handle)) do break
            continue
        }
        restarted=false
        if !raw(m,0,now,s.rate,s.width,s.channels,buf[:n*size],m.music_gain) do break
    }
    if stream.end-now>=RING do return true
    stop_track(m,t)
    return false
}
