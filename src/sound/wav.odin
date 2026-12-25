// SPDX-License-Identifier: GPL-2.0-or-later
// WAV codec portions Copyright (C) 2005 Stuart Dalton
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package sound

// WAV views borrow the file. Loaded effects own their resampled storage.
Wave :: struct { data:[]byte, rate,width,channels:int }
Effect :: struct { pcm:[]i16 }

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
    if !ok || w.channels!=1 || rate<1 || rate>384000 do return {},false
    scale:=f32(w.rate)/f32(rate)
    count:=int(f32(len(w.data)/w.width)/scale)
    if count<1 || count>64*1024*1024 do return {},false
    pcm:=make([]i16,count)
    step:=int(scale*256)
    for &v,i in pcm {
        j:=(i*step)>>8
        if j>=len(w.data)/w.width { delete(pcm); return {},false }
        if w.width==2 { v=i16(word(w.data[2*j:])) }
        else { v=(i16(w.data[j])-128)*256 }
    }
    return {pcm},true
}

release :: proc(e:^Effect) {
    delete(e.pcm)
    e^={}
}
