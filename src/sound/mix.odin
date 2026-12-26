// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package sound

// Input is little-endian interleaved PCM. C treats stereo 8-bit as signed.
raw :: proc(m:^Mixer,stream,now,rate,width,channels:int,data:[]byte,volume:f32,entity:= -1)->bool {
    if stream<0 || stream>=len(m.streams) || now<0 || rate<1 || rate>384000 ||
       (width!=1 && width!=2) || (channels!=1 && channels!=2) ||
       len(data)%(width*channels)!=0 || m.rate<=0 { return false }
    n:=len(data)/(channels*width)
    scale:=f32(rate)/f32(m.rate)
    if n==0 || f32(n)/scale>RING do return false
    gain:=Pair{256,256}
    // Music and cinematics supply their own gain. Only spatial streams
    // belong to the effects slider.
    spatialized:=entity>=0 && entity<len(m.sources)
    if spatialized do gain=spatial(m,m.sources[entity].origin,256)
    for &g in gain {
        g=m.mute ? 0 : i32(f32(g)*volume*(spatialized ? m.master : 1))
        if width==1 do g*=256
    }
    s:=&m.streams[stream]
    if s.data==nil do s.data=make([]Pair,RING)
    s.end=max(s.end,now)
    for i:=0; ; i+=1 {
        j:=int(f32(i)*scale)
        if j>=n do break
        dst:=&s.data[s.end&(RING-1)]
        for k in 0..<2 {
            a:=j*channels+k%channels
            v:i32
            if width==2 { v=i32(i16(word(data[2*a:]))) }
            else if channels==2 { v=i32(i8(data[a])) }
            else { v=i32(data[a])-128 }
            dst[k]=v*gain[k]
        }
        s.end+=1
    }
    return true
}

paint_channel :: proc(ch:^Channel,dst:[]Pair,offset:int,vol:i32) {
    pcm:=ch.effect.pcm
    wide:=ch.effect.channels
    gain:=ch.gain*vol
    if ch.scale<=1 {
        for &v,i in dst {
            at:=(offset+i)*wide
            v.x+=(i32(pcm[at])*gain.x)>>8
            v.y+=(i32(pcm[at+wide-1])*gain.y)>>8
        }
        return
    }
    // Preserve the per-chunk float accumulator and zero-fill the last chunk.
    // A chunk is 1024 samples, so half as many frames in stereo.
    chunk,count:=1024/wide,len(pcm)/wide
    base:=offset &~ (chunk-1)
    at:=f32(offset-base)
    for &v in dst {
        a:=int(at)
        at+=ch.scale
        b:=int(at)
        sum:[2]f32
        for j in a..<b {
            if j==chunk {
                base+=chunk
                if base>=count do base=0
                at-=f32(chunk)
            }
            k:=base+(j&(chunk-1))
            if k<count {
                sum.x+=f32(pcm[k*wide])
                sum.y+=f32(pcm[k*wide+wide-1])
            }
        }
        for &side,k in v do side=i32(f32(side)+sum[k]*f32(gain[k])/f32(256*(b-a)))
    }
}

// first is the absolute sample-pair cursor. Channel lifetimes are scanned
// once per call, even when painting crosses multiple internal blocks.
mix :: proc(m:^Mixer,first:int,out:[]Frame) {
    for &ch,i in m.channels {
        if ch.effect==nil do continue
        if ch.start<0 { ch.start=first; continue }
        if first-ch.start>=frames(ch.effect) {
            ch.effect=nil
            m.pool[m.available]=i
            m.available+=1
        }
    }
    vol:=m.mute ? i32(0) : i32(m.master*255)
    for off:=0; off<len(out); off+=len(m.paint) {
        t:=first+off
        n:=min(len(m.paint),len(out)-off)
        buf:=m.paint[:n]
        for &v in buf do v={}
        for &s in m.streams {
            if s.data==nil do continue
            for i in 0..<min(n,s.end-t) do buf[i]+=s.data[(t+i)&(RING-1)]
        }
        for &ch in m.channels {
            if ch.effect==nil || t<ch.start do continue
            j:=t-ch.start
            count:=min(n,frames(ch.effect)-j)
            if count>0 do paint_channel(&ch,buf[:count],j,vol)
        }
        for &ch in m.loops[:m.loop_count] {
            length:=frames(ch.effect)
            if length==0 do continue
            for i:=0; i<n; {
                j:=(t+i)%length
                count:=min(n-i,length-j)
                paint_channel(&ch,buf[i:i+count],j,vol)
                i+=count
            }
        }
        for v,i in buf {
            for x,k in v do out[off+i][k]=i16(clamp(x>>8,-32768,32767))
        }
    }
}
