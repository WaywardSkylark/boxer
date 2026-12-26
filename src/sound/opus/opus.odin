// SPDX-License-Identifier: GPL-2.0-or-later
package opus

import "core:dynlib"
import "core:os"
import "core:path/filepath"

RATE :: 48000
FRAME :: 960 // 20 ms
LONGEST :: 5760 // no packet decodes to more
NAME :: "opus.dll" when ODIN_OS==.Windows else "libopus.so.0"
VOIP :: 2048
RESET :: 4028

Encoder :: struct {}
Decoder :: struct {}
Codec :: struct {
    encoder_create:proc "c" (rate,channels,application:i32,error:^i32)->^Encoder,
    encoder_ctl:proc "c" (e:^Encoder,request:i32,#c_vararg args:..any)->i32,
    encoder_destroy:proc "c" (e:^Encoder),
    encode:proc "c" (e:^Encoder,pcm:[^]i16,frames:i32,data:[^]byte,size:i32)->i32,
    decoder_create:proc "c" (rate,channels:i32,error:^i32)->^Decoder,
    decoder_ctl:proc "c" (d:^Decoder,request:i32,#c_vararg args:..any)->i32,
    decoder_destroy:proc "c" (d:^Decoder),
    decode:proc "c" (d:^Decoder,data:[^]byte,size:i32,pcm:[^]i16,frames,fec:i32)->i32,
    library:dynlib.Library,
}

load :: proc(x:^Codec)->bool {
    path:string=NAME
    when ODIN_OS==.Windows {
        // Only the copy beside the program, never one from the current folder.
        dir,err:=os.get_executable_directory(context.temp_allocator)
        if err!=nil do return false
        path,_=filepath.join({dir,NAME},context.temp_allocator)
    }
    n,ok:=dynlib.initialize_symbols(x,path,"opus_","library")
    if ok && n==8 do return true
    unload(x)
    return false
}

unload :: proc(x:^Codec) {
    if x.library!=nil do dynlib.unload_library(x.library)
    x^={}
}
