// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package vorbis

import "core:encoding/base64"
import "core:slice"
import "core:testing"
import s ".."

@(private)
decode :: proc(source:^s.Source,out:[]i16)->int {
    total:=0
    for total<len(out) {
        n:=source.read(source.handle,slice.to_bytes(out[total:]))
        if n<=0 do break
        total+=n
    }
    return total
}

@(test)
stream_and_rewind :: proc(t:^testing.T) {
    data,_:=base64.decode(TEST_TONE)
    defer delete(data)
    source,found:=open(data)
    if !testing.expect(t,found && source.rate==8000 && source.channels==1) do return
    defer close(&source)
    first,again:[1000]i16
    testing.expect_value(t,decode(&source,first[:]),400)
    loud:i16
    for v in first do loud=max(loud,v)
    testing.expect(t,loud>14000 && loud<19000)
    testing.expect(t,source.rewind(source.handle))
    testing.expect_value(t,decode(&source,again[:]),400)
    testing.expect(t,first==again)

    testing.expect(t,source.rewind(source.handle))
    fx,ok:=s.decode_effect(&source,22050)
    defer s.release(&fx)
    testing.expect(t,ok && s.frames(&fx)==1102)

    m:=new(s.Mixer)
    defer free(m)
    s.init(m)
    defer s.stop_all(m)
    track:=new(s.Track)
    defer free(track)
    s.start_track(track,source)
    testing.expect(t,s.refill(m,track,0) && m.streams[0].end>s.RING-4)
}

@(test)
damaged_files :: proc(t:^testing.T) {
    data,_:=base64.decode(TEST_TONE)
    defer delete(data)
    out:[4096]i16
    try :: proc(data:[]byte,out:[]i16)->int {
        source,ok:=open(data)
        if !ok do return 0
        defer close(&source)
        n:=decode(&source,out)
        source.rewind(source.handle)
        return max(n,decode(&source,out))
    }
    for size in 0..<len(data) do testing.expect(t,try(data[:size],out[:])<=400)
    for &b in data {
        old:=b
        for bad in ([3]byte{0,255,old~16}) {
            b=bad
            try(data,out[:])
        }
        b=old
    }
    testing.expect_value(t,try(data,out[:]),400)
}
