// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:hash"
import "core:strings"
import "core:time"
import c "../console"
import "../core"
import "../files"
import "../vm"
import "../world"
import sv "../server"

Module :: struct {
    image:vm.Module,
    handles:[64]sv.Handle,
    sources:[64]Source,
    parser:Parser,
    started:bool,
    stock_modes:bool,
    pad_keys:[32]int,
}

Modules :: struct {
    shell:^Shell,
    started_at:time.Tick,
    replay_clock:bool,
    fs:^files.System,
    runtime:vm.Runtime,
    ui,cg:Module,
    collision:world.World,
    entities:string,
    args:[]string,
    argv:[1024]string,
    command:[16384]byte,
    media:Media,
    browser:Browser,
    server_name:string,
    game_command:proc(h:^Modules,args:[]string)->bool,
    // Credentials stay with the host. The shell never writes them to config.
    product_key:proc(h:^Modules,game:string)->string,
    save_product_key:proc(h:^Modules,game,key:string),
    check_product_key:proc(h:^Modules,key,checksum:string)->bool,
    connect_count,ping:i32,
    ping_history:[32]struct{seq,ping:i32,valid:bool},
    last_command:i32,
}

attach :: proc(h:^Modules,s:^Shell,e:^core.Engine,fs:^files.System,media:Media) {
    h.started_at=time.tick_now()
    h.shell,h.fs,h.runtime.engine,h.media=s,fs,e,media
    for name in ([]string{"vm_game","vm_cgame","vm_ui"}) {
        c.get(&s.console,name,"2",c.ARCHIVE)
    }
    s.modules=h
    s.module_key=proc(s:^Shell,key:int,down:bool) {
        h:=s.modules
        if s.catcher&2!=0 && h.ui.started {
            invoke(&h.ui.image,3,i32(menu_key(h,key)),i32(down))
        } else if s.catcher&8!=0 && h.cg.started {
            invoke(&h.cg.image,6,i32(key),i32(down))
        } else if key==27 && down && h.ui.started {
            invoke(&h.ui.image,7,2)
        }
    }
    s.module_mouse=proc(s:^Shell,dx,dy:i32) {
        h:=s.modules
        if s.catcher&2!=0 && h.ui.started {
            invoke(&h.ui.image,4,dx,dy)
        } else if s.catcher&8!=0 && h.cg.started {
            invoke(&h.cg.image,7,dx,dy)
        }
    }
    s.chat_target=proc(s:^Shell,attacker:bool)->int {
        h:=s.modules
        if !h.cg.started do return -1
        n,_:=invoke(&h.cg.image,attacker ? 5 : 4)
        return int(n)
    }
}

fault :: proc(h:^Modules,msg:string) -> core.Kind {
    return core.raise_error(&h.runtime.engine.errors,.Drop,msg)
}

load_module :: proc(h:^Modules,ui:bool) -> core.Kind {
    mod:=ui ? &h.ui : &h.cg
    if mod.image.memory!=nil do return fault(h,"Module already loaded")
    f,found:=files.read_file(h.fs,h.runtime.engine,ui ? "vm/ui.qvm" : "vm/cgame.qvm") or_return
    if !found do return fault(h,"Client module missing")
    err:=vm.load(&h.runtime,&mod.image,f.bytes,trap,h)
    mod.image.developer=&h.shell.console.debug.developer
    // Shipped baseq3 UI builds (pak0 through pak8) share a 12-entry
    // resolution list. Other menus may use negative modes directly.
    if ui && err==.None {
        switch hash.crc32(f.bytes) {
        case 0x4e48a32c,0x8e1a4d4b,0x471e05f4,0xbb6ad62b,0xd7edccff,0xab456e4e,0x9e5dd0a3:
            mod.stock_modes=true
        }
    }
    released:=files.free_file(h.fs,&f)
    if err!=.None do return err
    if released!=.None do return released
    name:=ui ? "vm_ui" : "vm_cgame"
    con:=&h.shell.console
    if v:=c.find(con,name); v!=nil && v.integer==2 && !vm.compile(&mod.image) {
        c.say(con,"%s compilation unavailable, using interpreter.\n",name)
    }
    return .None
}

start_ui :: proc(h:^Modules,ingame:bool) -> core.Kind {
    load_module(h,true) or_return
    defer { if !h.ui.started do vm.release(&h.ui.image) }
    api:=invoke(&h.ui.image,0) or_return
    if api!=4 && api!=6 do return fault(h,"Bad UI version")
    invoke(&h.ui.image,1,i32(ingame)) or_return
    h.ui.started=true
    return .None
}

start_cgame :: proc(h:^Modules) -> core.Kind {
    cl:=h.shell.connection
    if cl==nil do return fault(h,"No gamestate")
    load_module(h,false) or_return
    defer { if !h.cg.started do vm.release(&h.cg.image) }
    cl.defer_config=true
    invoke(&h.cg.image,0,cl.message,h.last_command,cl.number) or_return
    h.cg.started=true
    return .None
}

draw_frame :: proc(h:^Modules,server_time,realtime:i32,stereo:i32=0) -> core.Kind {
    h.shell.realtime=realtime
    if h.cg.started do invoke_frame(&h.cg.image,3,server_time,stereo,i32(h.shell.connection.playback)) or_return
    if h.ui.started && h.shell.catcher&2!=0 do invoke_frame(&h.ui.image,5,realtime) or_return
    return .None
}

// VM code and data are hunk allocations. Stop the module before the
// caller restores the corresponding hunk mark.
stop_module :: proc(h:^Modules,ui:bool) -> core.Kind {
    mod:=ui ? &h.ui : &h.cg
    if mod.image.active!=0 do return fault(h,"Cannot unload an active module")
    if mod.started && h.runtime.engine.errors.pending==.None {
        invoke(&mod.image,ui ? 2 : 1)
    }
    for &handle in mod.handles do sv.close_file(&handle)
    for &source in mod.sources do free_source(&source)
    destroy_parser(&mod.parser)
    vm.release(&mod.image)
    mod^={}
    return h.runtime.engine.errors.pending
}

shutdown :: proc(h:^Modules) -> core.Kind {
    if h.runtime.depth!=0 do return fault(h,"Cannot shut down active modules")
    stop_module(h,false)
    stop_module(h,true)
    world.destroy(&h.collision)
    clear_browser(&h.browser)
    s:=h.shell
    s.modules,s.module_key,s.module_mouse,s.chat_target=nil,nil,nil,nil
    h.args,h.entities=nil,""
    return h.runtime.engine.errors.pending
}

tokenize :: proc(h:^Modules,line:string) {
    n:=copy(h.command[:],line)
    h.args=c.tokenize(string(h.command[:n]),h.argv[:])
}

module_command :: proc(h:^Modules,line:string) -> bool {
    tokenize(h,line)
    if h.cg.started {
        handled,err:=invoke(&h.cg.image,2,i32(h.shell.realtime))
        if err!=.None || handled!=0 do return true
    }
    if h.game_command!=nil && h.game_command(h,h.args) do return true
    if h.ui.started {
        handled,err:=invoke(&h.ui.image,8,h.shell.realtime)
        if err!=.None || handled!=0 do return true
    }
    return false
}

trap :: proc(m:^vm.Module,a:[16]i32) -> i32 {
    h:=cast(^Modules)m.user
    if h.runtime.engine.errors.pending!=.None do return 0
    answer,err:=dispatch(h,m,a)
    if err!=.None {
        if h.runtime.engine.errors.pending==.None do fault(h,"Client module service failed")
        return 0
    }
    return answer
}

arg :: proc(h:^Modules,i:i32) -> string {
    if i<0 || int(i)>=len(h.args) do return ""
    return h.args[i]
}

args_text :: proc(h:^Modules) -> string {
    if len(h.args)<=1 do return ""
    return strings.join(h.args[1:]," ")
}

invoke :: proc(m:^vm.Module,op:i32,x:i32=0,y:i32=0,z:i32=0) -> (i32,core.Kind) {
    args:[13]i32
    args[0],args[1],args[2],args[3]=op,x,y,z
    return vm.call(m,args)
}

// Loading views may use the same entry points. Only the ordinary screen
// loop should use the shorter budget.
invoke_frame :: proc(m:^vm.Module,op:i32,x:i32=0,y:i32=0,z:i32=0) -> (i32,core.Kind) {
    return vm.call(m,{0=op,1=x,2=y,3=z},sv.FRAME_INSTRUCTIONS)
}
