// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package vorbis

import s ".."

// stb_vorbis as the compiler distribution ships it. The build scripts put the
// compiled decoder in build/ unless a client supplies its own object.
when ODIN_OS==.Windows { LIB::#config(BOXER_VORBIS, "../../../build/stb_vorbis.lib") } else { LIB::#config(BOXER_VORBIS, "../../../build/stb_vorbis.o") }
when !#exists(LIB) { #panic("The Vorbis decoder is not built. Run ./build.sh or .\\build.ps1 once first.") }
foreign import lib { LIB }

Decoder :: struct {}
Info :: struct { rate:u32, channels:i32, setup,setup_temp,temp:u32, frame:i32 }
Memory :: struct { data:rawptr, size:i32 }

@(default_calling_convention="c",link_prefix="stb_vorbis_",private)
foreign lib {
    open_memory :: proc(data:[^]byte,size:i32,error:^i32,memory:^Memory)->^Decoder ---
    get_info :: proc(f:^Decoder)->Info ---
    get_samples_short_interleaved :: proc(f:^Decoder,channels:i32,out:[^]i16,count:i32)->i32 ---
    seek_start :: proc(f:^Decoder)->i32 ---
}

// The decoder never allocates: a damaged header can ask for gigabytes. Real
// files need a quarter of a megabyte, and room for their comments.
@(private) WORK :: 1<<20
@(private) MAX_FILE :: 256<<20

Stream :: struct { decoder:^Decoder, channels:int, memory:[]byte }

read :: proc(handle:rawptr,out:[]byte)->int {
    f:=cast(^Stream)handle
    return int(get_samples_short_interleaved(f.decoder,i32(f.channels),cast([^]i16)raw_data(out),i32(len(out)/2)))
}

seek :: proc(handle:rawptr)->bool {
    return seek_start((cast(^Stream)handle).decoder)!=0
}

// The compressed buffer must remain alive until close.
open :: proc(data:[]byte)->(s.Source,bool) {
    if len(data)<4 || len(data)>MAX_FILE || string(data[:4])!="OggS" do return {},false
    f:=new(Stream)
    f.memory,_=make_aligned([]byte,WORK+len(data),16)
    memory:=Memory{raw_data(f.memory),i32(len(f.memory))}
    f.decoder=open_memory(raw_data(data),i32(len(data)),nil,&memory)
    source:=s.Source{handle=f,width=2,read=read,rewind=seek}
    if f.decoder!=nil {
        info:=get_info(f.decoder)
        f.channels=int(info.channels)
        source.channels,source.rate=f.channels,int(info.rate)
    }
    if source.channels<1 || source.channels>2 || source.rate<1 || source.rate>384000 {
        close(&source)
        return {},false
    }
    return source,true
}

close :: proc(source:^s.Source) {
    if f:=cast(^Stream)source.handle; f!=nil {
        delete(f.memory)
        free(f)
    }
    source^={}
}
