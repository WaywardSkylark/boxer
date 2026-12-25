// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import sdl "vendor:sdl3"
import "core:os"
import "core:strings"
import "core:time"
import "core:sync"
import c "../console"
import "../core"
import "../render"
import sv "../server"
import sh "../shell"

dedicated :: proc(args:[]string)->bool {
    result:=false
    for i:=0;i+2<len(args);i+=1 {
        if c.same(args[i],"+set") && c.same(args[i+1],"dedicated") do result=c.integer(args[i+2])!=0
    }
    return result
}

home_directory :: proc(args:[]string)->string {
    for i:=len(args)-3;i>=0;i-=1 {
        if c.same(args[i],"+set") && c.same(args[i+1],"fs_homepath") do return strings.clone(args[i+2])
    }
    key:=ODIN_OS==.Windows ? "APPDATA" : "HOME"
    root:=os.get_env(key,context.allocator)
    defer delete(root)
    if root=="" do return ""
    return strings.concatenate({root,ODIN_OS==.Windows ? "/iodinquake3" : "/.local/share/iodinquake3"})
}

loop :: proc(p:^Program)->core.Kind {
    sv.install_signal()
    defer sv.restore_signal()
    start:=time.tick_now()
    previous,bias:=0,0
    for !p.quit && sync.atomic_load(&sv.interrupted)==0 {
        free_all(context.temp_allocator)
        delay:=interval(p)
        now:=int(time.tick_since(start)/time.Millisecond)
        for now-previous<delay-bias {
            time.sleep(time.Duration(max(1,delay-bias-(now-previous)-1))*time.Millisecond)
            now=int(time.tick_since(start)/time.Millisecond)
        }
        if p.display!=nil {
            err:=render.wait_frame(&p.display.gpu)
            now=int(time.tick_since(start)/time.Millisecond)
            if err!=.None {
                finish_frame(p,err) or_return
                previous,bias=now,0
                continue
            }
        }
        bias=clamp(bias+now-previous-delay,0,delay-1)
        when FRAME_RECORD>0 do mark(.Wait)
        frame(p,now-previous) or_return
        when FRAME_RECORD>0 do finish_sample(p)
        previous=now
    }
    return .None
}

prepare_home :: proc(home:string)->bool {
    if home=="" do return false
    err:=os.make_directory_all(home)
    return (err==nil || err==os.General_Error.Exist) && os.is_directory(home)
}

run :: proc(args:[]string)->bool {
    home:=home_directory(args)
    defer delete(home)
    if !prepare_home(home) {
        fmt.eprintln("Cannot create client home directory")
        return false
    }
    p:=new(Program)
    defer free(p)
    defer sdl.Quit()
    defer destroy(p)
    p.log=proc(msg:string){fmt.print(msg)}
    media:=sh.Media{config={width=640,height=480,window_aspect=640.0/480}}
    err:=display(p,true)
    if err==.None do err=init(p,args,home,media)
    if err==.None do err=loop(p)
    if err!=.None {
        for e in ([2]^core.Errors{&p.engine.errors,&p.local.errors}) {
            if e.pending!=.None do fmt.eprintln(string(e.message[:e.length]))
        }
    }
    return err==.None
}
