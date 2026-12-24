// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package vorbis

// Optional decoder. Use Odin's stb collection with a native Vorbis archive.
import stb "stb:vorbis"
import s ".."

read :: proc(handle:rawptr,out:[]byte)->int {
    f:=cast(^stb.vorbis)handle
    info:=stb.get_info(f)
    return int(stb.get_samples_short_interleaved(f,info.channels,cast([^]i16)raw_data(out),i32(len(out)/2)))
}

seek :: proc(handle:rawptr)->bool {
    return stb.seek_start(cast(^stb.vorbis)handle)!=0
}

// The compressed buffer must remain alive until close.
open :: proc(data:[]byte)->(s.Source,bool) {
    if len(data)<4 || len(data)>0x7fffffff || string(data[:4])!="OggS" do return {},false
    f:=stb.open_memory(raw_data(data),i32(len(data)),nil,nil)
    if f==nil do return {},false
    info:=stb.get_info(f)
    if info.channels<1 || info.channels>2 || info.sample_rate==0 || info.sample_rate>384000 {
        stb.close(f)
        return {},false
    }
    return s.Source{handle=f,rate=int(info.sample_rate),width=2,channels=int(info.channels),read=read,rewind=seek},true
}

close :: proc(source:^s.Source) {
    if source.handle!=nil do stb.close(cast(^stb.vorbis)source.handle)
    source^={}
}
