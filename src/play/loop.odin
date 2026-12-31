// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "base:intrinsics"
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
import "../upgrade"
import "../files"

dedicated :: proc(args:[]string)->bool {
    result:=false
    for i:=0;i+2<len(args);i+=1 {
        if c.same(args[i],"+set") && c.same(args[i+1],"dedicated") do result=c.integer(args[i+2])!=0
    }
    return result
}

home_directory :: proc(args:[]string,game:=Game{})->string {
    for i:=len(args)-3;i>=0;i-=1 {
        if c.same(args[i],"+set") && c.same(args[i+1],"fs_homepath") do return strings.clone(args[i+2])
    }
    key:=ODIN_OS==.Windows ? "APPDATA" : "HOME"
    root:=os.get_env(key,context.allocator)
    defer delete(root)
    if root=="" do return ""
    folder:=strings.to_lower(game_name(game),context.temp_allocator)
    return strings.concatenate({root,ODIN_OS==.Windows ? "/" : "/.local/share/",folder})
}

// Keep fractional milliseconds for the limiter. The simulation still gets
// the difference between successive whole-millisecond clock readings.
frame_period :: proc(p:^Program)->time.Duration {
    fps:=number(p,"com_maxfps")
    if fps<=0 || number(p,"timedemo")!=0 do return time.Millisecond
    return time.Second/time.Duration(min(fps,1000))
}

wait_for_frame :: proc(p:^Program,deadline:time.Tick)->core.Kind {
    for {
        left:=time.tick_diff(time.tick_now(),deadline)
        if left<=0 do break
        // SDL requests a 1 ms Windows timer period at initialization.
        // Leave the fractional part to the monotonic clock.
        ms:=i32(left/time.Millisecond)
        if ms==0 {
            intrinsics.cpu_relax()
        } else if !p.socket.open {
            time.sleep(time.Duration(ms)*time.Millisecond)
        } else if readable(&p.socket,ms) {
            when FRAME_RECORD>0 do mark(.Wait)
            udp_events(p) or_return
            when FRAME_RECORD>0 do mark(.Events)
        }
    }
    if p.display!=nil {
        render.set_vsync(&p.display.gpu,number(p,"r_swapInterval")!=0)
        render.wait_frame(&p.display.gpu) or_return
    }
    return .None
}

loop :: proc(p:^Program)->core.Kind {
    sv.install_signal()
    defer sv.restore_signal()
    start:=time.tick_now()
    last:=start
    previous:=0
    when BENCH {
        frame_record.step=number(p,"bench_step")
    }
    for !p.quit && sync.atomic_load(&sv.interrupted)==0 {
        free_all(context.temp_allocator)
        deadline:=time.tick_add(last,frame_period(p))
        when BENCH do deadline=last
        err:=wait_for_frame(p,deadline)
        last=time.tick_now()
        now:=int(time.tick_diff(start,last)/time.Millisecond)
        when FRAME_RECORD>0 do mark(.Wait)
        if err!=.None {
            finish_frame(p,err) or_return
        } else {
            elapsed:=now-previous
            when BENCH {
                if frame_record.step>0 do elapsed=frame_record.step
            }
            frame(p,elapsed) or_return
        }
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

run :: proc(args:[]string,game:=Game{})->bool {
    session:upgrade.Session
    defer upgrade.destroy(&session)
    defer files.renamed_program=""
    local:=game
    if files.attached() {
        if check_update(&session,args) do return true
        local.update=&session
        local.options.version=session.version
    }
    defer upgrade.presented(&session,true)
    home:=home_directory(args,game)
    defer delete(home)
    if !prepare_home(home) {
        fmt.eprintln("Cannot create client home directory")
        return false
    }
    p:=new(Program)
    p.game=local
    defer free(p)
    defer sdl.Quit()
    p.log=proc(msg:string){fmt.print(msg)}
    media:=sh.Media{config={width=640,height=480,window_aspect=640.0/480}}
    when BENCH do frame_record.launch=time.tick_now()
    err:=display(p,true)
    if err==.None do err=init(p,args,home,media)
    if err==.None do err=loop(p)
    text:=""
    if err!=.None {
        for e in ([2]^core.Errors{&p.engine.errors,&p.local.errors}) {
            if e.pending!=.None do text=fmt.tprintf("%s%s\n",text,string(e.message[:e.length]))
        }
    }
    destroy(p)
    if err!=.None {
        fmt.eprint(text)
        // Started from a file manager there is no terminal to read. The game
        // window is gone by now, a full-screen one would cover the message.
        sdl.ShowSimpleMessageBox({.ERROR},fmt.ctprint(game_name(game)),fmt.ctprint(text),nil)
    }
    return err==.None
}
