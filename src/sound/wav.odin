// SPDX-License-Identifier: GPL-2.0-or-later
// WAV codec portions Copyright (C) 2005 Stuart Dalton
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package sound

// WAV views borrow the file. Loaded effects own their resampled storage.
Wave :: struct { data:[]byte, rate,width,channels:int }
// Stereo effects hold left and right in turn.
Effect :: struct { pcm:[]i16, channels:int }

frames :: proc(e:^Effect)->int { return e.channels==0 ? 0 : len(e.pcm)/e.channels }

word :: proc(b:[]byte)->int { return int(b[0]) | int(b[1])<<8 }
long :: proc(b:[]byte)->int { return word(b) | word(b[2:])<<16 }

wave :: proc(data:[]byte)->(Wave,bool) {
    if len(data)<12 || string(data[:4])!="RIFF" || string(data[8:12])!="WAVE" do return {},false
    end:=8+long(data[4:])
    if end>len(data) do return {},false
    w:Wave
    for i:=12; i+8<=end; {
        tag:=string(data[i:i+4])
        n:=long(data[i+4:])
        i+=8
        if n>end-i do return {},false
        b:=data[i:i+n]
        if tag=="fmt " && w.rate==0 {
            if n<16 || word(b)!=1 do return {},false
            w.channels,w.rate=word(b[2:]),long(b[4:])
            bits:=word(b[14:])
            if (bits!=8 && bits!=16) || (w.channels!=1 && w.channels!=2) ||
               w.rate<1 || w.rate>384000 { return {},false }
            w.width=bits/8
        } else if tag=="data" && w.rate!=0 {
            if n==0 || n%(w.width*w.channels)!=0 do return {},false
            w.data=b
            return w,true
        }
        i+=n+(n&1)
    }
    return {},false
}

load :: proc(data:[]byte,rate:int)->(Effect,bool) {
    w,ok:=wave(data)
    if !ok do return {},false
    return resample(w,rate)
}

resample :: proc(w:Wave,rate:int)->(Effect,bool) {
    if rate<1 || rate>384000 do return {},false
    scale:=f32(w.rate)/f32(rate)
    have:=len(w.data)/(w.width*w.channels)
    count:=int(f32(have)/scale)
    if count<1 || count>64*1024*1024 do return {},false
    pcm:=make([]i16,count*w.channels)
    step:=int(scale*256)
    for i in 0..<count {
        j:=(i*step)>>8
        if j>=have { delete(pcm); return {},false }
        for k in 0..<w.channels {
            at:=j*w.channels+k
            pcm[i*w.channels+k]=w.width==2 ? i16(word(w.data[2*at:])) : (i16(w.data[at])-128)*256
        }
    }
    return {pcm,w.channels},true
}

release :: proc(e:^Effect) {
    delete(e.pcm)
    e^={}
}
