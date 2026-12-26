// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import "../../src/core"
import "../../src/play"
import sh "../../src/shell"

resource :: proc(_:rawptr,_:string)->(i32,core.Kind) { return 1,.None }

// voice-client GAME HOME SECONDS ARGUMENTS...
// The client without a window. Sound goes through SDL as in the game.
main :: proc() {
    seconds,_:=strconv.parse_int(os.args[3])
    home:=os.args[2]
    // Shadow any installed key with an empty one in the test's own home.
    dir:=strings.concatenate({home,"/baseq3"})
    if !play.prepare_home(dir) do os.exit(1)
    if os.write_entire_file(strings.concatenate({dir,"/q3key"}),"")!=nil do os.exit(1)
    p:=new(play.Program)
    p.log=proc(msg:string) { fmt.eprint(msg) }
    media:=sh.Media{config={width=640,height=480,window_aspect=640.0/480},
        render={register_model=resource,register_skin=resource,register_shader=resource,register_shader_no_mip=resource}}
    args:[dynamic]string
    append(&args,"+set","fs_basepath",os.args[1],"+set","com_introplayed","1","+set","g_log","")
    append(&args,..os.args[4:])
    if play.init(p,args[:],home,media)!=.None {
        fmt.eprintln(string(p.engine.errors.message[:p.engine.errors.length]))
        os.exit(1)
    }
    start,last:=time.tick_now(),time.tick_now()
    open:=false
    for !p.quit && time.duration_seconds(time.tick_since(start))<f64(seconds) {
        now:=time.tick_now()
        ms:=int(time.duration_milliseconds(time.tick_diff(last,now)))
        if ms<16 { time.sleep(2*time.Millisecond); continue }
        last=time.tick_add(last,time.Duration(ms)*time.Millisecond)
        if play.frame(p,ms)!=.None do os.exit(1)
        if mic:=p.audio.capture.device!=0; mic!=open {
            open=mic
            fmt.eprintfln("microphone %s at %.1f",mic ? "open" : "closed",time.duration_seconds(time.tick_since(start)))
        }
    }
    play.destroy(p)
}
