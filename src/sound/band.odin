// SPDX-License-Identifier: GPL-2.0-or-later
package sound

// All parts share one source position, one fractional resampling phase and
// one rewind. Even silent parts are decoded, so joining costs no seek.
Levels :: [3]f32
Meter :: struct { at,bpm,beats:int } // first source frame of this tempo and time signature
Band :: struct {
    sources:[3]Source,
    count,frames,section:int,
    grid:[3]Meter,
    block:[3][512]Frame,
    base,end,position,phase:int,
    half,next,fade,rest:int,
    gain,want,target:Levels,
    accent:^Effect,
    offset:int,
}

start_band :: proc(t:^Track,parts:[]Source,frames,bpm,beats:int,gain:Levels,changes:[2]Meter={})->bool {
    if len(parts)<1 || len(parts)>3 || frames<=0 || bpm<=0 || bpm>600 || beats<=0 || beats>32 do return false
    for change,i in changes do if change!={} {
        if change.at<=0 || change.at>=frames || change.bpm<=0 || change.bpm>600 || change.beats<=0 || change.beats>32 do return false
        if i>0 && (changes[i-1].at==0 || changes[i-1].at>=change.at) do return false
    }
    for p in parts {
        if p.rate!=parts[0].rate || p.rate<8000 || p.rate>192000 || p.width!=2 || p.channels!=2 do return false
    }
    t^={playing=true}
    b:=&t.band
    b.count,b.frames=len(parts),frames
    b.grid={{0,bpm,beats},changes[0],changes[1]}
    copy(b.sources[:],parts)
    b.gain,b.want,b.target=gain,gain,gain
    return true
}

// Silence starts at the next unpainted sample. Leave queued effects alone.
rest_bars :: proc(t:^Track,bars:int) {
    b:=&t.band
    g:=b.grid[b.section]
    if b.count>0 && bars>0 do b.rest=(b.sources[0].rate*60*g.beats*bars+g.bpm/2)/g.bpm
}

@(private="file")
rewind_band :: proc(b:^Band)->bool {
    for &s in b.sources[:b.count] {
        if s.read!=nil && (s.rewind==nil || !s.rewind(s.handle)) do return false
        s.pos=0
    }
    b.base,b.end,b.half,b.next,b.section=0,0,0,0,0
    return true
}

@(private="file")
block_at :: proc(b:^Band)->bool {
    for b.position>=b.frames {
        b.position-=b.frames
        if !rewind_band(b) do return false
    }
    for b.position>=b.end {
        b.base=b.end
        b.end=min(b.frames,b.base+len(b.block[0]))
        count:=b.end-b.base
        for &s,i in b.sources[:b.count] {
            data:=(cast([^]byte)&b.block[i])[:count*size_of(Frame)]
            if next_block(&s,data)!=count do return false
        }
    }
    return true
}

// Round each boundary from its own section start, never from the previous
// rounded beat. A time signature change always starts a new bar.
@(private="file")
next_half :: proc(b:^Band) {
    if b.section+1<len(b.grid) {
        change:=b.grid[b.section+1].at
        if change>0 && b.position>=change {
            b.section+=1
            b.half=0
        }
    }
    g:=b.grid[b.section]
    b.half+=1
    b.next=g.at+(b.half*b.sources[0].rate*30*g.beats+g.bpm/2)/g.bpm
    if b.section+1<len(b.grid) {
        change:=b.grid[b.section+1].at
        if change>0 do b.next=min(b.next,change)
    }
}

// Mix only up to the output request. Filling the whole music ring ahead
// would delay a stop or miss the next half bar by over half a second.
@(private)
refill_band :: proc(m:^Mixer,b:^Band,now,need:int)->bool {
    if m.rate<=0 || now<0 || need>RING do return false
    stream:=&m.streams[0]
    if stream.data==nil do stream.data=make([]Pair,RING)
    stream.end=max(stream.end,now)
    rate:=b.sources[0].rate
    volume:=f32(0) if m.mute else 256*m.music_gain
    for stream.end<now+need {
        v:Pair
        if b.rest>0 {
            b.phase+=rate
            b.rest-=b.phase/m.rate
            b.phase%=m.rate
            if b.rest<=0 {
                if !rewind_band(b) do return false
                b.position,b.phase,b.fade=0,0,0
                b.gain,b.target={1,0,0},{1,0,0}
                next_half(b)
            }
        } else {
            if b.position>=b.end && !block_at(b) do return false
            if b.position>=b.next {
                next_half(b)
                if b.want!=b.target do b.target,b.fade=b.want,max(1,m.rate*150/1000)
            }
            if b.fade>0 {
                b.gain+=(b.target-b.gain)/f32(b.fade)
                b.fade-=1
            }
            for i in 0..<b.count {
                gain:=b.gain[i]*volume
                for sample,c in b.block[i][b.position-b.base] do v[c]+=i32(f32(sample)*gain)
            }
            b.phase+=rate
            b.position+=b.phase/m.rate
            b.phase%=m.rate
        }
        if fx:=b.accent;fx!=nil {
            for c in 0..<2 do v[c]+=i32(f32(fx.pcm[b.offset+c%fx.channels])*volume)
            b.offset+=fx.channels
            if b.offset>=len(fx.pcm) do b.accent=nil
        }
        stream.data[stream.end&(RING-1)]=v
        stream.end+=1
    }
    return true
}
