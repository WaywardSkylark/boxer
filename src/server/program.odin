// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:crypto"
import "core:fmt"
import "core:time"
import "core:strings"
import c "../console"
import "../core"
import "../files"
import net "../net"
import cm "../world"

dedicated :: proc(s: ^Server) -> core.Kind {
    c.debug_settings(&s.console,false) or_return
    for name in tool_names do c.register(&s.console,name,dedicated_tool)
    for v in ([]struct{name,initial:string,flags:u32}{
        {"vm_game","2",c.ARCHIVE},{"bot_enable","1",c.LATCH},{"dedicated","1",c.INIT|c.PROTECTED},{"version",core.BUILD,c.ROM},{"fs_basepath",files.default_base(),c.INIT|c.PROTECTED},{"fs_homepath","",c.INIT|c.PROTECTED},
        {"fs_game","",c.INIT|c.SYSTEMINFO},{"net_ip","127.0.0.1",c.LATCH|c.PROTECTED},
        {"sv_master1","master.quake3arena.com",0},{"sv_master2","directory.ioquake3.org",0},
        {"sv_master3","",c.ARCHIVE},{"sv_master4","",c.ARCHIVE},{"sv_master5","",c.ARCHIVE},
        {"net_port","27960",c.LATCH|c.PROTECTED},{"sv_mapChecksum","",c.ROM},
    }) {
        _,err := c.get(&s.console,v.name,v.initial,v.flags)
        if err != .None do return err
    }
    _,err := c.set(&s.console,"sv_running","0",.Engine)
    if err != .None do return err
    c.register(&s.console,"quit",control)
    c.register(&s.console,"heartbeat",control)
    c.register(&s.console,"tell",admin)
    for name in ([]string{"map","devmap","map_restart","killserver"}) do c.register(&s.console,name,control)
    return .None
}

control :: proc(con: ^c.Console,args: []string) -> core.Kind {
    s := cast(^Server)con.host
    if c.same(args[0],"heartbeat") { s.next_heartbeat=0; return .None }
    if c.same(args[0],"quit") {
        s.quit = true
        con.used = 0
        return .None
    }
    if s.program != nil && s.program.module.active != 0 do return bad(s,"recursive map load")
    if c.same(args[0],"killserver") do return shutdown(s)
    if c.same(args[0],"map_restart") {
        delay := len(args) > 1 ? c.integer(args[1]) : i32(5)
        return restart_map(s,delay)
    }
    if len(args) < 2 do return .None
    return spawn(s,args[1],c.same(args[0],"devmap"))
}

CLOCK_LIMIT :: 0x70000000

next_frame :: proc(s: ^Server,msec: int) {
    s.frame_number += 1
    // Bound the ID and VM clock independently of game ticks. Idle time
    // and a slow timescale can otherwise carry it past signed milliseconds.
    s.clock += i32(clamp(msec,0,5000))
    if s.game == nil && s.clock > CLOCK_LIMIT do s.clock = 0
}

next_id :: proc(s: ^Server) -> i32 {
    s.last_reset = s.frame_number
    s.serial = max(s.serial+1,s.clock)
    return s.serial
}

apply_settings :: proc(s: ^Server) -> core.Kind {
    con := &s.console
    for name in ([]string{"sv_maxclients","sv_pure","sv_voip","g_gametype","bot_enable"}) {
        v := c.find(con,name)
        if v==nil do continue
        _,err := c.get(con,name,v.initial,v.flags)
        if err != .None do return err
        v.modified = false
    }
    c.set(con,"sv_voipProtocol",number(s,"sv_voip")!=0 ? "opus" : "",.Engine) or_return
    count := clamp(number(s,"sv_maxclients"),1,64)
    for &cl,i in s.clients {
        if cl.state >= .Connected do count = max(count,i+1)
    }
    if count != number(s,"sv_maxclients") do c.set_number(con,"sv_maxclients",f32(count)) or_return
    c.find(con,"sv_maxclients").modified = false
    if count != len(s.clients) {
        resized := make([]Client,count)
        for &cl,i in s.clients {
            if cl.state < .Connected { release_client(&cl); continue }
            resized[i] = cl
            resized[i].channel.storage = resized[i].assembly[:]
        }
        delete(s.clients)
        s.clients = resized
    }
    return .None
}

restart_map :: proc(s: ^Server,delay: i32) -> core.Kind {
    con := &s.console
    if s.program == nil { c.say(con,"Server is not running.\n"); return .None }
    if s.last_reset == s.frame_number || s.level.restart_at != 0 do return .None
    if delay != 0 && number(s,"g_doWarmup") == 0 {
        s.level.restart_at = s.level.time+delay*1000
        buf: [32]byte
        return set_config(s,5,fmt.bprint(buf[:],s.level.restart_at))
    }
    if c.find(con,"sv_maxclients").modified || c.find(con,"g_gametype").modified {
        c.say(con,"variable change -- restarting.\n")
        return spawn(s,value(s,"mapname"),number(s,"sv_cheats") != 0,true)
    }
    g := s.program
    s.flags ~= 4
    s.level.id = next_id(s)
    buf: [32]byte
    _,err := c.set(con,"sv_serverid",fmt.bprint(buf[:],s.level.id),.Engine)
    if err != .None do return err
    for &cl in s.clients {
        if cl.state == .Primed do cl.old_time = s.level.restart_at
    }
    s.level.restarting = true
    stop_game(s,true) or_return
    cm.reset_portals(&s.bsp)
    copy(g.module.memory,g.initial)
    g.seed = s.clock
    initialize_game(s,g,true) or_return
    c.say(con,"Restarted map %s\n",value(s,"mapname"))
    return .None
}

spawn :: proc(s: ^Server,map_name: string,dev := false,reloading := false) -> core.Kind {
    name := strings.clone(map_name)
    defer delete(name)
    path := strings.concatenate({"maps/",name,".bsp"})
    defer delete(path)
    if len(path)>=64 || !files.safe_path(name) {
        c.say(&s.console,"Invalid map name\n")
        return .None
    }
    f,found := files.open(s.fs,path)
    if !found {
        c.say(&s.console,"Can't find map %s\n",path)
        return .None
    }
    files.close(&f)
    if !s.bans_loaded do rehash_bans(s)
    c.say(&s.console,"Loading map %s\n",name)
    stop_game(s) or_return
    apply_settings(s) or_return
    if number(s,"bot_enable")==0 || dev {
        for &cl in s.clients { if cl.bot do release_client(&cl) }
    }
    if !reloading && number(s,"g_gametype") == 2 do c.set_number(&s.console,"g_gametype",0) or_return
    c.find(&s.console,"g_gametype").modified = false
    _,next_err := c.set(&s.console,"nextmap","map_restart 0",.Engine)
    if next_err != .None do return next_err
    if s.program == nil do s.program = new(Game)
    core.clear_hunk(&s.engine.hunk)
    feed: i32
    crypto.rand_bytes((cast(^[4]byte)&feed)[:])
    files.restart(s.fs,feed,nil)
    load_map(s,path) or_return
    begin_level(s,name,next_id(s),feed) or_return
    _,err := c.set(&s.console,"sv_running","1",.Engine)
    if err != .None do return err
    start_game(s,s.program,map_world(&s.bsp),s.clock) or_return
    c.change(&s.console,s.console.cheats,dev ? "1" : "0",true)
    core.mark(&s.engine.hunk)
    s.next_heartbeat=0
    c.say(&s.console,"Running map %s\n",name)
    return .None
}

shutdown :: proc(s: ^Server) -> core.Kind {
    if s.game!=nil {
        // Two final heartbeats prompt the masters to poll the closing server.
        heartbeat(s,true)
        heartbeat(s,true)
    }
    s.next_heartbeat,s.masters=0,{}
    if s.engine.errors.pending == .None {
        for &cl in s.clients {
            if cl.state >= .Connected && drop(s,&cl,"Server shutdown") != .None do break
        }
    }
    err := stop_game(s)
    stop_bots(s)
    for &cl in s.clients do release_client(&cl)
    clear_level(s)
    release_map(s)
    if s.program != nil { free(s.program); s.program = nil }
    s.now,s.clock,s.serial = 0,0,0
    s.frame_number,s.last_reset,s.flags = 0,0,0
    s.bans_loaded=false
    s.challenges,s.limits = {},{}
    c.change(&s.console,c.find(&s.console,"sv_running"),"0",true)
    return err
}

roll_clock :: proc(s: ^Server) -> core.Kind {
    buf: [96]byte
    cmd := fmt.bprintf(buf[:],"map \"%s\"",value(s,"mapname"))
    c.say(&s.console,"Restarting server due to time wrapping\n")
    shutdown(s) or_return
    if !c.insert(&s.console,cmd) do return bad(s,"Cannot queue map after clock reset")
    return .None
}

// Com_ModifyMsec scales the elapsed time once, never the simulation tick.
simulation_msec :: proc(con:^c.Console,elapsed,limit:int)->int {
    if fixed:=c.find(con,"fixedtime"); fixed!=nil && fixed.integer!=0 do return clamp(int(fixed.integer),1,limit)
    scale:=c.find(con,"timescale").number
    if scale==0 {
        if camera:=c.find(con,"com_cameraMode"); camera!=nil && camera.integer!=0 do return 0
        return clamp(elapsed,1,limit)
    }
    scaled:=f32(elapsed)*scale
    // Reject unordered values before converting to an integer.
    if !(scaled>=1) do return 1
    if scaled>=f32(limit) do return limit
    return int(scaled)
}

step :: proc(s: ^Server,socket: ^net.Socket,msec: int) -> core.Kind {
    timed:=socket!=nil && s.observer.debug.speeds!=0
    start:time.Tick
    if timed do start=time.tick_now()
    next_frame(s,msec)
    c.execute(&s.console) or_return
    if s.quit || s.game == nil do return .None
    collision_settings(&s.bsp,s.observer)
    if socket != nil do poll(s,socket) or_return
    if s.quit || s.game == nil do return .None
    advance(s,msec) or_return
    if s.game!=nil do heartbeat(s)
    if socket!=nil && (timed || s.observer.debug.trace!=0) do report_server(s,start,timed)
    return .None
}

frame_msec :: proc(s:^Server)->int {
    fps:=number(s,"sv_fps")
    if fps<1 do fps=10
    return max(1,1000/fps)
}

wait_msec :: proc(s:^Server,spent:int)->int {
    if s.game==nil do return 50
    return clamp(frame_msec(s)-s.level.residual-spent,0,100)
}
