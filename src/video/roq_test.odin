// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package video

import "core:testing"

// A 16 by 16 frame with four 8 by 8 vector blocks.
fixture :: proc()->[56]byte {
    b:[56]byte
    copy(b[:],"\x84\x10\xff\xff\xff\xff\x1e\x00")
    copy(b[8:],"\x01\x10\x08\x00\x00\x00\x00\x00\x10\x00\x10\x00\x08\x00\x04\x00")
    copy(b[24:],"\x02\x10\x0a\x00\x00\x00\x01\x01\x60\x70\x80\x90\x80\x80\x00\x00\x00\x00")
    copy(b[42:],"\x11\x10\x06\x00\x00\x00\x00\x00\x00\xaa\x00\x00\x00\x00")
    return b
}

@(test)
playback :: proc(t:^testing.T) {
    data:=fixture()
    d:Decoder
    defer close(&d)
    testing.expect(t,open(&d,data[:56],hold=true))
    testing.expect(t,next(&d)==.Frame && len(d.rgba)==1024 && d.rgba[3]==255)
    testing.expect(t,next(&d)==.Held && next(&d)==.Held && len(d.rgba)==1024)
    testing.expect(t,open(&d,data[:56],looping=true))
    testing.expect(t,next(&d)==.Frame && next(&d)==.Frame)
    testing.expect(t,open(&d,data[:56]))
    testing.expect(t,next(&d)==.Frame && next(&d)==.End)
    for n in 0..<56 {
        if open(&d,data[:n]) do testing.expect(t,next(&d)==.Invalid)
    }
    for i in ([6]int{10,16,26,31,44,51}) {
        bad:=data
        bad[i]=255
        testing.expect(t,!open(&d,bad[:56]) || next(&d)==.Invalid)
    }
}

@(test)
sound_chunks :: proc(t:^testing.T) {
    d:Decoder
    bytes:=[4]byte{3,130,2,1}
    testing.expect(t,audio(&d,{0x1021,0x0102,bytes[:]}))
    testing.expect(t,d.channels==2 && len(d.pcm)==8)
    testing.expect(t,word(d.pcm)==265 && word(d.pcm[2:])==508 && word(d.pcm[4:])==269)
    testing.expect(t,!audio(&d,{0x1021,0,bytes[:3]}))
    testing.expect(t,audio(&d,{0x1020,0,bytes[:]}))
    testing.expect(t,d.channels==1 && word(d.pcm[2:])==9 && word(d.pcm[4:])==5)
}

@(test)
last_header :: proc(t:^testing.T) {
    base:=fixture()
    d:Decoder
    defer close(&d)
    // Two equal VQ chunks after a leading sound chunk. Its 36 bytes
    // leave a two-chunk gap in the reference's running byte count.
    data:[114]byte
    copy(data[:],base[:8])
    data[8],data[9],data[10]=0x21,0x10,36
    copy(data[52:],base[8:])
    copy(data[100:],base[42:])
    testing.expect(t,open(&d,data[:]) && next(&d)==.Samples)
    for _ in 0..<3 do testing.expect(t,next(&d)==.Frame)
    testing.expect(t,next(&d)==.End)
    // With an eight-byte first payload, C reaches EOF before the last VQ.
    short:[70]byte
    copy(short[:],base[:])
    copy(short[56:],base[42:])
    testing.expect(t,open(&d,short[:]) && next(&d)==.Frame && next(&d)==.End)
}

@(test)
packed_chunks :: proc(t:^testing.T) {
    base:=fixture()
    data:[64]byte
    copy(data[:],base[:8])
    data[8],data[9],data[10],data[14]=0x30,0x10,48,3
    copy(data[16:],base[8:])
    d:Decoder
    defer close(&d)
    testing.expect(t,open(&d,data[:]) && next(&d)==.Frame && next(&d)==.End)
    data[14]=2
    testing.expect(t,open(&d,data[:]) && next(&d)==.Invalid)
    small:[1536]byte
    testing.expect(t,codebook(&d,{0x1002,0,small[:]}))
    testing.expect(t,!codebook(&d,{0x1002,0,small[:1535]}))
}
