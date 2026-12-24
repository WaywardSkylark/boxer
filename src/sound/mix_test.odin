// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package sound

import "core:testing"

fixture :: proc()->[48]byte {
    buf:[48]byte
    copy(buf[:],"RIFF\x28\x00\x00\x00WAVEfmt ")
    buf[16],buf[20],buf[22],buf[24],buf[25]=16,1,1,0x22,0x56
    buf[32],buf[34]=1,8
    copy(buf[36:],"data\x04\x00\x00\x00\x00\x80\xff\x01")
    return buf
}

@(test)
pcm_limits :: proc(t:^testing.T) {
    data:=fixture()
    for i in 0..<len(data) {
        _,ok:=wave(data[:i])
        testing.expect(t,!ok)
    }
    e,ok:=load(data[:],22050)
    defer release(&e)
    testing.expect(t,ok && len(e.pcm)==4 && e.pcm[0]== -32768 && e.pcm[2]==32512)
    for i in ([7]int{0,8,16,20,22,34,40}) {
        b:=data
        b[i]=255
        _,valid:=wave(b[:])
        testing.expect(t,!valid)
    }
}

@(test)
channels :: proc(t:^testing.T) {
    data:=fixture()
    fx,ok:=load(data[:],22050)
    defer release(&fx)
    m:Mixer
    testing.expect(t,ok && init(&m))
    defer stop_all(&m)
    testing.expect(t,start(&m,&fx,1,1,0))
    testing.expect(t,!start(&m,&fx,1,1,49))
    testing.expect(t,start(&m,&fx,1,1,50))
    for i in 2..<5 do testing.expect(t,start(&m,&fx,1,1,i*50))
    testing.expect(t,!start(&m,&fx,1,1,250))
    buf:[8]Frame
    mix(&m,0,buf[:])
    mix(&m,8,buf[:])
    testing.expect(t,m.available==96 && buf[0]==(Frame{}))
    testing.expect(t,!raw(&m,0,16,22050,2,2,data[:3],1))
    testing.expect(t,!raw(&m,129,16,22050,1,1,data[:3],1))
}

@(test)
intro_and_loop :: proc(t:^testing.T) {
    intro:=fixture()
    loop:=fixture()
    loop[44]=255
    a,ok:=wav_source(intro[:])
    b,valid:=wav_source(loop[:])
    testing.expect(t,ok && valid)
    m:Mixer
    init(&m)
    defer stop_all(&m)
    track:Track
    start_track(&track,a,b)
    m.master,m.music=1,0.5
    testing.expect(t,refill(&m,&track,0))
    out:[12]Frame
    mix(&m,0,out[:])
    testing.expect(t,out[0].x== -16384 && out[4].x==16256 && out[8]==out[4])
    m.music=0
    testing.expect(t,refill(&m,&track,12) && m.streams[0].end==RING)
    stop_track(&m,&track)
    testing.expect(t,m.streams[0].end==0 && !track.playing)
}
