// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package video

// The caller keeps the compressed input alive until close. A decoded image
// or PCM slice is borrowed until the next call. No device or renderer needed.
Pixel :: [4]byte
Event :: enum { Invalid, Frame, Samples, End, Held }
Decoder :: struct {
    file,packet:[]byte,
    pos,remaining:int,
    first_size,previous_size,tail:int,
    fps,width,height,count:int,
    looping,hold:bool,
    status:Event,
    rgba,pcm:[]byte,
    channels:int,
    audio:[65536]byte,
    images:[2][]Pixel,
    small:[256][4]Pixel,
    large:[256][16]Pixel,
}

word :: proc(b:[]byte)->int { return int(b[0])+int(b[1])*256 }

close :: proc(d:^Decoder) {
    for img in d.images do delete(img)
    d^={}
}

open :: proc(d:^Decoder,file:[]byte,looping:=false,hold:=false)->bool {
    close(d)
    if len(file)<16 || word(file)!=0x1084 do return false
    first,ok:=chunk(file[8:])
    if !ok do return false
    d.file,d.pos=file,8
    d.first_size=len(first.data)
    d.fps=word(file[6:])
    if d.fps==0 do d.fps=30
    d.looping,d.hold=looping,hold
    d.status=.Frame
    return true
}

Chunk :: struct { id,flags:int, data:[]byte }
chunk :: proc(b:[]byte)->(Chunk,bool) {
    if len(b)<8 do return {},false
    n:=word(b[2:])+int(b[4])*65536
    if b[5]!=0 || n>65536 || n>len(b)-8 do return {},false
    return {word(b),word(b[6:]),b[8:8+n]},true
}

convert :: proc(y,u,v:byte)->Pixel {
    a,b:=f32(2*int(u)-255),f32(2*int(v)-255)
    l:=int(y)*64 | (int(y)>>2)
    r:=l+int((f32(1.402)*32+0.5)*b+32)
    g:=l+int(-(f32(0.34414)*32+0.5)*a)+int(-(f32(0.71414)*32+0.5)*b+32)
    blue:=l+int((f32(1.772)*32+0.5)*a+32)
    return {byte(clamp(r>>6,0,255)),byte(clamp(g>>6,0,255)),byte(clamp(blue>>6,0,255)),255}
}

codebook :: proc(d:^Decoder,c:Chunk)->bool {
    n,k:=c.flags>>8,c.flags&255
    if n==0 do n=256
    // A 256-entry small-only table and a full table both encode zero.
    if c.flags==0 && len(c.data)!=1536 do k=256
    if n*6+k*4>len(c.data) do return false
    for i in 0..<n {
        p:=c.data[i*6:]
        for j in 0..<4 do d.small[i][j]=convert(p[j],p[4],p[5])
    }
    for i in 0..<k {
        for j in 0..<4 {
            q:=d.small[c.data[n*6+i*4+j]]
            start:=j/2*8+j%2*2
            for x in 0..<4 do d.large[i][start+x/2*4+x%2]=q[x]
        }
    }
    return true
}

Codes :: struct { bytes:[]byte, pos,word,left:int }

block :: proc(d:^Decoder,r:^Codes,x,y,size,dx,dy:int)->bool {
    if r.left==0 {
        if len(r.bytes)-r.pos<2 do return false
        r.word=word(r.bytes[r.pos:])
        r.pos+=2
        r.left=8
    }
    r.left-=1
    op:=(r.word>>uint(r.left*2))&3
    // Skip keeps this buffer's two-frames-old pixels.
    if op==0 do return true
    if op==3 && size==8 {
        for i in 0..<4 {
            if !block(d,r,x+i%2*4,y+i/2*4,4,dx,dy) do return false
        }
        return true
    }
    if r.pos>=len(r.bytes) do return false
    id:=int(r.bytes[r.pos])
    r.pos+=1
    dst:=d.images[d.count&1]
    w:=d.width
    at:=y*w+x
    if op==1 {
        src:=d.images[1-(d.count&1)]
        step:=w==d.height*4 ? 2 : 1
        from:=at-(((id&15)+dy-8)*w+((id>>4)+dx-8))*step
        if from<0 || from+(size-1)*w+size>len(src) do return false
        for j in 0..<size {
            copy(dst[at+j*w:][:size],src[from+j*w:][:size])
        }
    } else if op==2 {
        scale:=size/4
        for j in 0..<size {
            for i in 0..<size do dst[at+j*w+i]=d.large[id][j/scale*4+i/scale]
        }
    } else {
        if len(r.bytes)-r.pos<3 do return false
        for j in 0..<4 {
            q:=d.small[r.bytes[r.pos-1+j]]
            start:=at+j/2*2*w+j%2*2
            for k in 0..<4 do dst[start+k/2*w+k%2]=q[k]
        }
        r.pos+=3
    }
    return true
}

frame :: proc(d:^Decoder,c:Chunk)->bool {
    if d.width==0 do return false
    r:=Codes{bytes=c.data}
    dx,dy:=int(i8(c.flags>>8)),int(i8(c.flags))
    for y:=0; y<d.height; y+=16 {
        for x:=0; x<d.width; x+=16 {
            for i in 0..<4 {
                if !block(d,&r,x+i%2*8,y+i/2*8,8,dx,dy) do return false
            }
        }
    }
    img:=d.images[d.count&1]
    if d.count==0 do copy(d.images[1],img)
    d.rgba=(cast([^]byte)raw_data(img))[:len(img)*4]
    d.count+=1
    return true
}
// Preserve the reference's mono quirk. It expands to pairs then submits
// only the first half of that buffer as a mono stream.
audio :: proc(d:^Decoder,c:Chunk)->bool {
    stereo:=c.id==0x1021
    if len(c.data)==0 || (stereo && len(c.data)%2!=0) do return false
    n:=len(c.data)*2
    if n>len(d.audio) do return false
    d.channels=stereo ? 2 : 1
    prev:=[2]int{stereo ? c.flags&0xff00 : c.flags,(c.flags&255)<<8}
    for b,i in c.data {
        channel:=i%d.channels
        x:=int(b&127)
        prev[channel]+=b<128 ? x*x : -x*x
        v:=prev[channel]
        for j in 0..<2/d.channels {
            k:=(i*(2/d.channels)+j)*2
            if k>=n do break
            d.audio[k],d.audio[k+1]=byte(v),byte(v>>8)
        }
    }
    d.pcm=d.audio[:n]
    return true
}

info :: proc(d:^Decoder,data:[]byte)->bool {
    if len(data)<8 do return false
    w,h:=word(data),word(data[2:])
    if w==0 || h==0 || w%16!=0 || h%16!=0 || w*h>512*512 do return false
    if d.width!=0 do return d.width==w && d.height==h
    d.width,d.height=w,h
    for &img in d.images do img=make([]Pixel,w*h)
    return true
}

advance :: proc(d:^Decoder)->Event {
    for {
        if d.pos==len(d.file) && d.remaining==0 {
            if d.count==0 do return .Invalid
            if d.hold do return .Held
            if !d.looping do return .End
            d.count,d.pos=0,8
            d.tail,d.previous_size=0,0
        }
        b:=d.remaining>0 ? d.packet : d.file[d.pos:]
        c,ok:=chunk(b)
        if !ok do return .Invalid
        n:=8+len(c.data)
        if d.remaining>0 {
            d.packet=b[n:]
            d.remaining-=1
            if d.remaining==0 && len(d.packet)>0 do return .Invalid
        } else {
            d.pos+=n
            // RoQ_init counts the first payload as eight bytes. Each
            // interrupt tests that count before displaying the frame.
            // When consecutive payloads have the same length, the final
            // short read leaves this frame's header in the lookahead
            // slot. Replay only a complete, validated VQ chunk, never
            // interpret arbitrary leftover bytes as headers.
            if d.pos==len(d.file) && d.count>0 {
                if d.first_size<=8 do continue
                if c.id==0x1011 && len(c.data)==d.previous_size && d.tail+n<d.first_size-8 {
                    d.pos-=n
                    d.tail+=n
                }
            }
            d.previous_size=len(c.data)
            if c.id==0x1030 {
                if c.flags<1 || c.flags>len(c.data)/8 do return .Invalid
                d.packet,d.remaining=c.data,c.flags
                continue
            }
        }
        switch c.id {
        case 0x1001:
            if !info(d,c.data) do return .Invalid
        case 0x1002:
            if !codebook(d,c) do return .Invalid
        case 0x1011:
            if !frame(d,c) do return .Invalid
            return .Frame
        case 0x1020,0x1021:
            if !audio(d,c) do return .Invalid
            return .Samples
        case 0x1012,0x1013: continue
        case: return .Invalid
        }
    }
}

next :: proc(d:^Decoder)->Event {
    if d.status==.Samples || d.status==.Frame do d.status=advance(d)
    return d.status
}
