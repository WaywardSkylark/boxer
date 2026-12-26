// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:crypto"
import "core:fmt"
import "core:math"
import "core:time"
import "core:strings"
import cl "../client"
import c "../console"
import "../core"
import "../files"
import net "../net"
import sv "../server"
import sh "../shell"

// Cmd_ExecuteString gives the listen server a chance between cgame and UI.
game_command :: proc(h:^sh.Modules,args:[]string)->bool {
    s:=&owner(h.shell).server
    if s.game==nil do return false
    previous:=s.args
    s.args=args
    defer s.args=previous
    handled,err:=sv.invoke(s,.Console)
    return err!=.None || handled!=0
}

server_setting :: proc(name:string)->bool {
    for prefix in ([]string{"g_","sv_","bot_"}) {
        if len(name)>=len(prefix) && c.same(name[:len(prefix)],prefix) do return true
    }
    for key in ([]string{"rconPassword","fraglimit","capturelimit","timelimit","dmflags","timescale","vm_game","com_protocol","com_legacyprotocol","ui_singlePlayerActive"}) {
        if c.same(name,key) do return true
    }
    return false
}

sync_server :: proc(p:^Program)->core.Kind {
    con:=&p.server.console
    for v:=p.shell.console.first;v!=nil;v=v.next {
        if !server_setting(v.name) && !c.same(v.name,"fs_game") do continue
        if old:=c.find(con,v.name); old!=nil && old.flags&c.ROM!=0 do continue
        c.set(con,v.name,v.latched ? v.pending : v.value,.Engine) or_return
    }
    return .None
}

connect :: proc(p:^Program,address:string,peer:net.Address)->core.Kind {
    s,h:=&p.shell,&p.modules
    c.replace(&p.address,address)
    h.server_name=p.address
    if peer.address!=nil {
        addr:[96]byte
        update_guid(p,net.format(peer,addr[:])) or_return
    }
    info:=c.info(&s.console,c.USERINFO)
    defer delete(info)
    nonce:i32
    crypto.rand_bytes((cast(^[4]byte)&nonce)[:])
    if !cl.begin(&p.client,peer,info,u16(nonce),nonce,p.real,i32(number(p,"com_protocol")),get(p,"com_gamename"),i32(number(p,"com_legacyprotocol"))) do return fail(p,"Invalid userinfo")
    if peer.address==nil do p.client.state=.Connecting
    s.console.modified &~= c.USERINFO
    p.last_send=p.real-1000
    p.sent={}
    return menu(p,false)
}

load_game :: proc(p:^Program,restart:=false)->core.Kind {
    s,h,x:=&p.shell,&p.modules,&p.client
    unload(p)
    if !restart {
        sh.system_info(s,x) or_return
        // A menu left open in the last match must not pause this one.
        c.set(&s.console,"cl_paused","0",.Engine) or_return
        h.last_command=x.server_seq
        p.clock={}
        s.angles={}
        s.weapon,s.zoom=0,1
    }
    s.disconnected=false
    sh.set_catcher(s,0)
    begin_level(p) or_return
    sh.start_ui(h,true) or_return
    core.mark(&p.engine.hunk)
    sync_dimensions(p)
    sh.start_cgame(h) or_return
    end_level(p) or_return
    if !x.playback {
        if s.server.pure && !cl.send_pure(x) do return fail(p,"Pure command overflow")
        if !restart {
            for _ in 0..<3 do transmit(p) or_return
        }
    }
    p.ready=true
    return .None
}

finish_record :: proc(p:^Program,ok:bool) {
    if p.demo_stream==nil do return
    closed:=files.close_append(p.demo_stream)
    p.demo_stream=nil
    if !closed || !ok do c.say(&p.shell.console,"Demo recording stopped: write failed.\n")
}

stop_record :: proc(p:^Program) {
    if p.demo_stream==nil do return
    if p.client.recording!=nil do cl.stop_recording(&p.client)
    finish_record(p,!p.recorder.failed)
}

demo_path :: proc(name:string,legacy:=false)->string {
    ext:=legacy ? ".dm_68" : ".dm_71"
    return strings.concatenate({"demos/",name,files.suffix(name,ext) ? "" : ext})
}
// CL_WalkDemoExt tries both configured protocols first. Older formats
// are playback-only. An explicit extension selects just that file.
demo_extensions :: proc(name:string,legacy,current:int)->(extensions:[4]string,explicit:bool) {
    dot:=strings.last_index_byte(name,'.')
    explicit=dot>=0 && len(name)-dot>=4 && files.same(name[dot:dot+4],".dm_")
    n:=0
    for protocol in ([4]int{legacy,current,67,66}) {
        ext:string
        switch protocol {
        case 71: ext=".dm_71"
        case 68: ext=".dm_68"
        case 67: ext=".dm_67"
        case 66: ext=".dm_66"
        case: continue
        }
        if explicit && !files.suffix(name,ext) do continue
        duplicate:=false
        for previous in extensions[:n] { if previous==ext do duplicate=true }
        if duplicate do continue
        extensions[n]=ext
        n+=1
    }
    return
}

record :: proc(p:^Program,name:string)->core.Kind {
    if p.demo_stream!=nil || p.client.playback || p.client.state!=.Active do return .None
    path:=demo_path(name,p.client.channel.legacy)
    defer delete(path)
    target:=strings.concatenate({current_game(p),"/",path})
    defer delete(target)
    if files.safe_path(path) do p.demo_stream=files.open_append(&p.fs,target,true)
    if p.demo_stream==nil {
        c.say(&p.shell.console,"Could not open demo for recording.\n")
        return .None
    }
    p.recorder={dst=p,write=proc(host:rawptr,data:[]byte)->bool {
        game:=cast(^Program)host
        if files.append_bytes(game.demo_stream,data) do return true
        finish_record(game,false)
        return false
    }}
    if !cl.record(&p.client,&p.recorder) do finish_record(p,false)
    return .None
}

// Accumulate frame durations without keeping an unbounded sample list.
Demo_Timing :: struct {
    start,last:time.Tick,
    frames:int,
    shortest,longest,mean,m2:f64,
}

sample_demo :: proc(b:^Demo_Timing) {
    now:=time.tick_now()
    if b.frames==0 {
        b.start=now
    } else {
        ms:=f64(time.tick_diff(b.last,now))/f64(time.Millisecond)
        if b.frames==1 || ms<b.shortest do b.shortest=ms
        b.longest=max(b.longest,ms)
        delta:=ms-b.mean
        b.mean+=delta/f64(b.frames)
        b.m2+=delta*(ms-b.mean)
    }
    b.last=now
    b.frames+=1
}

report_demo :: proc(p:^Program) {
    b:=&p.benchmark
    if b.frames==0 || number(p,"timedemo")==0 do return
    ms:=f64(time.tick_since(b.start))/f64(time.Millisecond)
    if ms<=0 do return
    deviation:=math.sqrt(max(0.0,b.m2)/f64(max(1,b.frames-1)))
    c.say(&p.shell.console,"%d frames %.1f seconds %.1f fps %.1f/%.1f/%.1f/%.1f ms\n",
          b.frames,ms/1000,f64(b.frames)*1000/ms,b.shortest,ms/f64(b.frames),b.longest,deviation)
}

demo_message :: proc(p:^Program)->core.Kind {
    x:=&p.client
    gen:=x.generation
    switch cl.read_demo(x,&p.remaining) {
    case .End:
        report_demo(p)
        leave(p) or_return
        if next:=get(p,"nextdemo"); next!="" {
            c.add(&p.shell.console,next)
            c.add(&p.shell.console,"\n")
            c.set(&p.shell.console,"nextdemo","",.Engine) or_return
        }
        return menu(p)
    case .Message:
        if gen!=x.generation do return load_game(p)
    case .Invalid,.Truncated: return fail(p,"Invalid or incomplete demo")
    }
    return .None
}

command :: proc(con:^c.Console,args:[]string)->core.Kind {
    p:=owner(con.host)
    // An immediate UI command can still have a live stack in the hunk.
    if p.modules.runtime.depth!=0 do return fail(p,"Cannot change session inside a module call")
    srv,x:=&p.server,&p.client
    cmd:=args[0]
    arg:=len(args)>1 ? args[1] : ""
    switch {
    case c.same(cmd,"quit"):
        save_config(p) or_return
        p.quit=true
        con.used=0
    case c.same(cmd,"disconnect"),c.same(cmd,"killserver"):
        leave(p) or_return
        c.set(con,"ui_singlePlayerActive","0",.Engine) or_return
        return menu(p)
    case c.same(cmd,"map"),c.same(cmd,"devmap"),c.same(cmd,"spmap"),c.same(cmd,"spdevmap"):
        if arg=="" do return .None
        leave(p) or_return
        single:=c.same(cmd,"spmap") || c.same(cmd,"spdevmap")
        if single {
            c.set(con,"g_gametype","2",.Engine) or_return
            c.set(con,"g_doWarmup","0",.Engine) or_return
            c.set(con,"sv_maxclients","8",.Engine) or_return
        } else if number(p,"g_gametype")==2 {
            c.set(con,"g_gametype","0",.Engine) or_return
        }
        c.set(con,"sv_killserver","0",.Engine) or_return
        c.get(con,"bot_enable","1",c.LATCH) or_return
        sync_server(p) or_return
        sv.spawn(srv,arg,c.same(cmd,"devmap") || c.same(cmd,"spdevmap"),single) or_return
        if srv.game==nil do return menu(p)
        c.set(con,"sv_running","1",.Engine) or_return
        return connect(p,"localhost",{})
    case c.same(cmd,"map_restart"):
        sync_server(p) or_return
        return sv.restart_map(srv,arg=="" ? 5 : c.integer(arg))
    case c.same(cmd,"connect"),c.same(cmd,"reconnect"):
        if c.same(cmd,"reconnect") do arg=p.address
        if arg=="" do return .None
        peer,ok:=resolve(arg)
        if !ok || peer.address==nil { c.say(con,"Bad server address\n"); return .None }
        leave(p) or_return
        c.set(con,"ui_singlePlayerActive","0",.Engine) or_return
        // The stock server page adds this address to the favorites.
        c.set(con,"cl_currentServerAddress",arg,.Engine) or_return
        return connect(p,arg,peer)
    case c.same(cmd,"game_restart"): return restart_game(p,arg)
    case c.same(cmd,"vid_restart"),c.same(cmd,"snd_restart"):
        mode_settings(con) or_return
        // The original UI selects a mod with fs_game followed by vid_restart.
        if mod:=get(p,"fs_game"); !p.shell.server.active && mod!=p.mounted {
            return restart_game(p,mod)
        }
        if c.same(cmd,"snd_restart") do open_audio(&p.audio,number(p,"s_initsound")!=0)
        c.set(con,"cl_paused","0",.Engine) or_return
        if x.state>=.Primed {
            if !x.playback do cl.queue(x,"vdr")
            return load_game(p,true)
        }
        unload(p)
        return menu(p,x.state==.Offline)
    case c.same(cmd,"record"):
        if arg!="" do return record(p,arg)
        buf:[32]byte
        for i in 0..<10000 {
            name:=fmt.bprintf(buf[:],"demo%04d",i)
            path:=demo_path(name,p.client.channel.legacy)
            f,ok:=files.open(&p.fs,path)
            delete(path)
            if !ok do return record(p,name)
            files.close(&f)
        }
    case c.same(cmd,"stoprecord"): stop_record(p)
    case c.same(cmd,"demo"):
        if arg=="" do return .None
        leave(p) or_return
        extensions,explicit:=demo_extensions(arg,number(p,"com_legacyprotocol"),number(p,"com_protocol"))
        if extensions[0]=="" do return fail(p,"Unsupported demo protocol")
        found:=false
        for ext in extensions {
            if ext=="" do break
            path:=strings.concatenate({"demos/",arg,explicit ? "" : ext})
            defer delete(path)
            data,ok:=read(p,path) or_return
            if !ok do continue
            p.demo,p.remaining=data,data[:]
            found=true
            break
        }
        if !found do return fail(p,"Cannot open demo")
        p.shell.disconnected=false
        p.played=0
        p.benchmark={}
        cl.play(x)
        for x.state==.Connected do demo_message(p) or_return
    }
    return .None
}

// The game VM submits its results through the server command buffer.
// Defer UI dispatch until the listen server has finished this frame.
postgame :: proc(con:^c.Console,args:[]string)->core.Kind {
    p:=cast(^Program)(cast(^sv.Server)con.host).host
    if p.server.game==nil do return .None
    for arg in args[1:] {
        if len(arg)==0 do return .None
        for ch in arg {
            if ch!='-' && (ch<'0' || ch>'9') do return .None
        }
    }
    line:=strings.join(args," ")
    defer delete(line)
    if !c.insert(&p.shell.console,line) do return fail(p,"Postgame command overflow")
    return .None
}

// The missionpack game requests a victory orbit or a loss announcement,
// then centres the view during intermission. Only forward the fixed names.
skirmish_command :: proc(con:^c.Console,args:[]string)->core.Kind {
    srv:=cast(^sv.Server)con.host
    if srv.game==nil || len(args)!=1 do return .None
    p:=cast(^Program)srv.host
    for name in ([]string{"spWin","spLose","centerview"}) {
        if c.same(args[0],name) {
            if !c.insert(&p.shell.console,name) do return fail(p,"Skirmish command overflow")
            break
        }
    }
    return .None
}
