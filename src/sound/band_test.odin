// SPDX-License-Identifier: GPL-2.0-or-later
package sound

import "core:testing"

@(test)
layers_share_the_loop :: proc(t:^testing.T) {
    m:Mixer
    init(&m,22050)
    defer stop_all(&m)
    samples:[3][1003]Frame
    parts:[3]Source
    for &a,i in samples {
        for &frame,j in a do frame={i16(j),i16(i)}
        parts[i]={rate=48000,width=2,channels=2,bytes=(cast([^]byte)&a)[:size_of(a)]}
    }
    track:Track
    testing.expect(t,start_band(&track,parts[:],1003,120,4,{1,1,1}))
    m.music,m.music_gain=0.75,0.5
    for n in 0..<500 {
        at:=n*347
        testing.expect(t,refill(&m,&track,at,347))
        for j in at..<at+347 {
            expected:=Pair{i32((j*48000/22050)%1003)*384,384}
            if !testing.expect_value(t,m.streams[0].data[j%RING],expected) do return
        }
    }
    parts[2].rate=44100
    testing.expect(t,!start_band(&track,parts[:],1003,120,4,{1,0,0}))
    parts[2].rate=48000
    parts[1].bytes=parts[1].bytes[:100]
    testing.expect(t,start_band(&track,parts[:],1003,120,4,{1,0,0}))
    stop_all(&m)
    testing.expect(t,!refill(&m,&track,0,512) && !track.playing)
}

@(test)
levels_wait_for_half_bar :: proc(t:^testing.T) {
    m:Mixer
    init(&m,8000)
    defer stop_all(&m)
    samples:[16000]Frame
    src:=Source{rate=8000,width=2,channels=2,bytes=(cast([^]byte)&samples)[:size_of(samples)]}
    parts:=[2]Source{src,src}
    track:Track
    testing.expect(t,start_band(&track,parts[:],len(samples),120,4,{1,0,0}))
    b:=&track.band
    refill(&m,&track,0,1)
    b.want={1,1,0}
    refill(&m,&track,1,7999)
    testing.expect(t,b.gain[1]==0)
    refill(&m,&track,8000,600)
    testing.expect(t,abs(b.gain[1]-0.5)<0.001)
    refill(&m,&track,8600,600)
    testing.expect(t,b.gain[1]==1)
    rest_bars(&track,2)
    hit:=[2]i16{10,-10}
    fx:=Effect{pcm=hit[:],channels=2}
    b.accent=&fx
    refill(&m,&track,9200,16000)
    testing.expect(t,m.streams[0].data[9200][0]>0 && b.accent==nil && b.rest==16000)
    refill(&m,&track,25200,16000)
    testing.expect(t,b.rest==0 && b.gain=={1,0,0} && b.position==0)
    refill(&m,&track,41200,1)
    testing.expect(t,b.gain[1]==0 && b.position==1)
}

@(test)
a_new_meter_starts_a_bar :: proc(t:^testing.T) {
    m:Mixer
    init(&m,8000)
    defer stop_all(&m)
    samples:[16000]Frame
    parts:=[1]Source{{rate=8000,width=2,channels=2,bytes=(cast([^]byte)&samples)[:size_of(samples)]}}
    track:Track
    testing.expect(t,start_band(&track,parts[:],16000,120,4,{1,0,0},{{6000,180,3},{14000,120,4}}))
    b:=&track.band
    refill(&m,&track,0,6000)
    testing.expect(t,b.next==6000)
    refill(&m,&track,6000,1)
    testing.expect(t,b.next==10000 && b.section==1)
    refill(&m,&track,6001,8000)
    testing.expect(t,b.next==22000 && b.section==2)
    refill(&m,&track,14001,2000)
    testing.expect(t,b.next==6000 && b.section==0)
}
