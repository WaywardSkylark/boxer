// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package sound

import "core:math"

Vec :: [3]f32
Frame :: [2]i16
Pair :: [2]i32
ANNOUNCER :: 7
RING :: 16384

Channel :: struct {
    effect:^Effect,
    entity,kind,allocated,start:int,
    fixed:bool,
    origin:Vec,
    gain:Pair,
    scale:f32,
}
Loop :: struct {
    effect:^Effect,
    origin:Vec,
    transient:bool,
    scale:f32,
}
Raw :: struct { end:int, data:[]Pair }
Mixer :: struct {
    rate,listener:int,
    head,left:Vec,
    master,music,music_gain:f32,
    mute,doppler:bool,
    channels,loops:[96]Channel,
    pool:[96]int,
    available,loop_count:int,
    sources:[1024]Loop,
    streams:[129]Raw,
    paint:[4096]Pair,
}

init :: proc(m:^Mixer,rate:=22050)->bool {
    if rate<1 || rate>384000 do return false
    m.rate,m.master,m.music,m.music_gain=rate,0.8,0.25,0.5
    m.left={0,1,0}
    m.doppler=true
    stop_all(m)
    return true
}

stop_all :: proc(m:^Mixer) {
    for &s in m.streams do delete(s.data)
    m.streams={}
    m.channels={}
    m.sources={}
    m.loop_count=0
    m.available=len(m.pool)
    for &id,i in m.pool do id=i
}

dot :: proc(a,b:Vec)->f32 { return a.x*b.x+a.y*b.y+a.z*b.z }
square :: proc(v:Vec)->f32 { return dot(v,v) }

spatial :: proc(m:^Mixer,origin:Vec,volume:i32)->Pair {
    v:=origin-m.head
    d:=square(v)
    if d!=0 {
        inv:=1/f32(math.sqrt(f64(d)))
        d*=inv
        v*=inv
    }
    d=max(0,d-80)*0.0008
    pan:= -dot(v,m.left)
    result:Pair
    for &g,i in result {
        side:=i==0 ? -pan : pan
        s:=max(0,f32(0.5*(1+f64(side))))
        g=max(0,i32(f32(volume)*f32((1-f64(d))*f64(s))))
    }
    return result
}

position :: proc(m:^Mixer,entity:int,origin:Vec)->bool {
    if entity<0 || entity>=len(m.sources) do return false
    m.sources[entity].origin=origin
    return true
}

pick :: proc(m:^Mixer,entity,ms:int)->int {
    if m.available>0 {
        m.available-=1
        return m.pool[m.available]
    }
    for pass in 0..<3 {
        // The last fallback in snd_dma checks the first channel only.
        if pass==2 && m.channels[0].entity!=m.listener do break
        best,oldest:= -1,ms
        for &ch,i in m.channels {
            if pass==0 && ch.entity!=entity do continue
            if pass<2 && (ch.kind==ANNOUNCER || ch.entity==m.listener) do continue
            if ch.allocated<oldest { best,oldest=i,ch.allocated }
        }
        if best>=0 do return best
    }
    return -1
}

// The caller owns the effect until every channel referencing it has stopped.
start :: proc(m:^Mixer,fx:^Effect,entity,kind,ms:int,origin:^Vec=nil,local:=false)->bool {
    if fx==nil || len(fx.pcm)==0 do return false
    if local do return start(m,fx,m.listener,kind,ms,&m.head)
    if origin==nil && (entity<0 || entity>=len(m.sources)) do return false
    count:=0
    for &ch in m.channels {
        if ch.effect!=fx || ch.entity!=entity do continue
        if ms-ch.allocated<50 do return false
        count+=1
    }
    if count>(entity==m.listener ? 8 : 4) do return false
    id:=pick(m,entity,ms)
    if id<0 do return false
    pos:=origin!=nil ? origin^ : m.sources[entity].origin
    m.channels[id]=Channel{effect=fx,entity=entity,kind=kind,allocated=ms,start= -1,
        fixed=origin!=nil,origin=pos,gain={127,127},scale=1}
    return true
}

clear_loops :: proc(m:^Mixer,all:=false) {
    for &s in m.sources {
        if all || s.transient do s.effect=nil
    }
    m.loop_count=0
}

add_loop :: proc(m:^Mixer,id:int,fx:^Effect,origin,velocity:Vec,permanent:=false)->bool {
    if id<0 || id>=len(m.sources) || fx==nil || len(fx.pcm)==0 do return false
    s:=&m.sources[id]
    s^=Loop{fx,origin,!permanent,1}
    if !permanent && m.doppler && square(velocity)>0 {
        ear:=m.sources[m.listener].origin
        a,b:=square(ear-origin),square(ear-(origin+velocity))
        if b>0 do s.scale=a==0 ? 50 : clamp(b/(a*100),1,50)
    }
    return true
}

listen :: proc(m:^Mixer,entity:int,head,left:Vec)->bool {
    if entity<0 || entity>=len(m.sources) do return false
    m.listener,m.head,m.left=entity,head,left
    for &ch in m.channels {
        if ch.effect==nil do continue
        // The player followed by a spectator may change mid-sound.
        if ch.entity==entity {
            ch.gain={127,127}
            continue
        }
        ch.gain=spatial(m,ch.fixed ? ch.origin : m.sources[ch.entity].origin,127)
    }
    merged:[1024]bool
    m.loop_count=0
    for &s,i in m.sources {
        if s.effect==nil || merged[i] do continue
        gain:=spatial(m,s.origin,s.transient ? 127 : 90)
        for &other,j in m.sources[i+1:] {
            if other.effect!=s.effect || other.scale>1 do continue
            merged[i+1+j]=true
            gain+=spatial(m,other.origin,other.transient ? 127 : 90)
        }
        if gain==(Pair{}) do continue
        for &v in gain do v=min(v,255)
        m.loops[m.loop_count]=Channel{effect=s.effect,gain=gain,scale=s.scale}
        m.loop_count+=1
        if m.loop_count==len(m.loops) do break
    }
    return true
}
