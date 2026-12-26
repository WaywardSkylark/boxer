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
    testing.expect(t,out[0].x== -12288 && out[4].x==12192 && out[8]==out[4])
    m.music=0
    testing.expect(t,refill(&m,&track,12) && m.streams[0].end==RING+12)
    stop_track(&m,&track)
    testing.expect(t,m.streams[0].end==0 && !track.playing)
}

@(test)
raw_levels :: proc(t:^testing.T) {
    m:Mixer
    init(&m)
    defer stop_all(&m)
    // A sample of 256 makes the mixed result equal to the integer gain.
    data:=[2]byte{0,1}
    out:[1]Frame
    for effects,i in ([3]f32{0.8,0,1}) {
        m.master=effects
        testing.expect(t,raw(&m,1,i,m.rate,2,1,data[:],1))
        mix(&m,i,out[:])
        testing.expect(t,out[0]==Frame{256,256})
    }
    stop_all(&m)
    track:Track
    pcm:[RING]i16
    for &x in pcm do x=256
    start_track(&track,Source{rate=m.rate,width=2,channels=1,bytes=(cast([^]byte)&pcm)[:size_of(pcm)]})
    for i in 0..<8 {
        m.master=i==0 ? 0.8 : 0
        testing.expect(t,refill(&m,&track,i*RING))
        mix(&m,i*RING,out[:])
        if i==0 do testing.expect(t,out[0].x==64)
        if i==7 do testing.expect(t,out[0].x==42)
    }
    m.music=1
    testing.expect(t,refill(&m,&track,8*RING))
    mix(&m,8*RING,out[:])
    testing.expect(t,out[0].x==138)
}

@(test)
listener_change :: proc(t:^testing.T) {
    m:Mixer
    init(&m)
    defer stop_all(&m)
    data:=fixture()
    fx,ok:=load(data[:],m.rate)
    defer release(&fx)
    testing.expect(t,ok && position(&m,0,{100,0,0}))
    testing.expect(t,start(&m,&fx,0,1,0))
    testing.expect(t,start(&m,&fx,1,1,0))
    for listener in ([3]int{0,1,0}) {
        testing.expect(t,listen(&m,listener,{},{0,1,0}))
        count:=0
        for ch in m.channels {
            if ch.effect==nil do continue
            count+=1
            if ch.entity==listener {
                testing.expect(t,ch.gain==Pair{127,127})
            } else {
                testing.expect(t,ch.gain.x<127 && ch.gain.y<127)
            }
        }
        testing.expect(t,count==2)
    }
}

@(test)
stereo_effect :: proc(t:^testing.T) {
    m:=new(Mixer)
    defer free(m)
    init(m)
    m.master=1
    defer stop_all(m)
    // The same sound in one channel and in two, the right one twice as loud.
    one,two:[3000]i16
    both:[6000]i16
    for i in 0..<3000 {
        one[i]=i16(i%700*10)
        two[i]=one[i]*2
        both[2*i],both[2*i+1]=one[i],two[i]
    }
    left,right,wide:=Effect{one[:],1},Effect{two[:],1},Effect{both[:],2}
    testing.expect_value(t,frames(&wide),3000)
    render :: proc(m:^Mixer,fx:^Effect,scale:f32,out:[]Pair) {
        ch:=Channel{effect=fx,gain={100,100},scale=scale}
        for at:=0;at<len(out);at+=500 do paint_channel(&ch,out[at:at+500],at,255)
    }
    for scale in ([3]f32{1,1.25,2.5}) {
        a,b,c:[1000]Pair
        render(m,&left,scale,a[:])
        render(m,&right,scale,b[:])
        render(m,&wide,scale,c[:])
        same:=true
        for v,i in c do same&=v.x==a[i].x && v.y==b[i].y
        testing.expectf(t,same,"scale %v",scale)
    }
    testing.expect(t,start(m,&wide,0,1,0,nil,true))
    out:[4000]Frame
    mix(m,0,out[:])
    testing.expect(t,out[600].y>out[600].x && out[2999]!=(Frame{}) && out[3000]==(Frame{}))
}
