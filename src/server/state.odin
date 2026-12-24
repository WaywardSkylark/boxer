// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:fmt"
import "../core"
import net "../net"
import p "../protocol"
import c "../console"
import "../files"

State :: enum { Free, Zombie, Connected, Primed, Active }
Challenge :: struct {
    address: net.Address,
    token: i32,
    issued: int,
    connected: bool,
}
Snapshot :: struct {
    sequence: i32,
    sent, ping: int,
    ps: p.Player,
    areas: [32]byte,
    area_count, count: int,
    entities: [256]p.Entity,
}
Client :: struct {
    state: State,
    address: net.Address,
    channel: p.Channel,
    assembly: [p.MAX_MESSAGE]byte,
    number: int,
    userinfo, name: string,
    connected, last_packet, timeouts, next_snapshot, interval, rate, next_command: int,
    pure, delayed: bool,
    ping: i32,
    last: p.Command,
    received, sequence, ack, message, delta, gamestate: i32,
    reliable: [64]string,
    pending: [1024]bool,
    history: []Snapshot,
}
Level :: struct {
    id, feed, time: i32,
    residual: int,
    loading: bool,
    config: [1024]string,
    baseline: [1024]p.Entity,
}
Event :: enum i32 {
    Init, Shutdown, Connect, Begin, Userinfo, Disconnect, Command, Think, Frame, Console, Bot_Frame,
}
Server :: struct {
    quit: bool,
    program: ^Game,
    serial: i32,
    engine: ^core.Engine,
    fs: ^files.System,
    console: c.Console,
    level: Level,
    clients: []Client,
    challenges: [2048]Challenge,
    limits: net.Limits,
    scratch: net.Scratch,
    now: int,
    flags: i32,
    host: rawptr,
    send: proc(host: rawptr, to: net.Address, data: []byte),
    game: rawptr,
    event: proc(s: ^Server, kind: Event, n: int) -> (i32,core.Kind),
    view: proc(s: ^Server, n: int, snap: ^Snapshot) -> core.Kind,
    args: []string,
    rejection: [1024]byte,
    redirect: [1008]byte,
    redirect_n: int,
    redirecting: bool,
    exec_buffer: string,
    log: proc(host: rawptr, text: string),
}

invoke :: proc(s: ^Server, kind: Event, n: int = 0) -> (i32,core.Kind) {
    if s.engine.errors.pending != .None do return 0,s.engine.errors.pending
    if s.event == nil do return 0,.None
    return s.event(s,kind,n)
}

value :: proc(s: ^Server, name: string) -> string {
    if v := c.find(&s.console,name); v != nil do return v.value
    return ""
}
number :: proc(s: ^Server, name: string) -> int {
    if v := c.find(&s.console,name); v != nil do return int(v.integer)
    return 0
}

output :: proc(host: rawptr, text: string) {
    s := cast(^Server)host
    if s.redirecting { s.redirect_n += copy(s.redirect[s.redirect_n:],text) }
    else if s.log != nil { s.log(s.host,text) }
}

read_script :: proc(host: rawptr, name: string) -> (string,bool) {
    s := cast(^Server)host
    if s.fs == nil do return "",false
    file,found,err := files.read_file(s.fs,s.engine,name)
    if !found || err != .None do return "",false
    defer files.free_file(s.fs,&file)
    if len(file.bytes) >= len(s.console.queue) do return "",false
    c.replace(&s.exec_buffer,string(file.bytes))
    return s.exec_buffer,true
}

forward :: proc(host: rawptr,line: string,args: []string) {
    s := cast(^Server)host
    previous := s.args
    s.args = args
    defer s.args = previous
    handled,err := invoke(s,.Console)
    if handled == 0 && err == .None do c.say(&s.console,"Unknown command %s\n",args[0])
}

admin :: proc(con: ^c.Console, args: []string) -> core.Kind {
    s := cast(^Server)con.host
    if c.same(args[0],"status") {
        c.say(con,"map: %s\n",value(s,"mapname"))
        for &cl in s.clients {
            if cl.state >= .Connected do c.say(con,"%d %d %s\n",cl.number,cl.ping,cl.name)
        }
    } else if len(args) == 2 {
        for &cl in s.clients {
            if cl.state >= .Connected && (c.same(cl.name,args[1]) || c.same(args[1],"all")) {
                drop(s,&cl,"was kicked") or_return
            }
        }
    }
    return .None
}

init :: proc(s: ^Server,e: ^core.Engine,fs: ^files.System,capacity: int) -> core.Kind {
    if capacity < 1 || capacity > 64 do return core.raise_error(&e.errors,.Drop,"bad client count")
    s.engine,s.fs = e,fs
    s.clients = make([]Client,capacity)
    con := &s.console
    c.init(con,&e.errors)
    con.host,con.print,con.read,con.forward = s,output,read_script,forward
    c.register(con,"status",admin)
    c.register(con,"kick",admin)
    buf: [32]byte
    defaults := [?]struct{name,initial:string, bits:u32}{
        {"sv_maxclients",fmt.bprint(buf[:],capacity),c.SERVERINFO|c.LATCH},
        {"sv_privateClients","0",c.SERVERINFO},{"sv_privatePassword","",0},
        {"sv_hostname","UnnamedPlayer",c.SERVERINFO},{"mapname","",c.SERVERINFO|c.ROM},
        {"protocol","71",c.SERVERINFO|c.ROM},{"com_gamename","Quake3Arena",c.SERVERINFO|c.INIT},
        {"sv_serverid","0",c.SYSTEMINFO|c.ROM},{"sv_pure","1",c.SYSTEMINFO|c.LATCH},
        {"g_gametype","0",c.SERVERINFO|c.LATCH},{"sv_fps","20",0},{"sv_timeout","200",0},
        {"sv_zombietime","2",0},{"sv_reconnectlimit","3",0},{"sv_floodProtect","1",c.SERVERINFO},
        {"sv_minPing","0",c.SERVERINFO},{"sv_maxPing","0",c.SERVERINFO},
        {"rconPassword","",0},{"timescale","1",0},{"sv_running","1",c.ROM},
        {"sv_paks","",c.ROM|c.SYSTEMINFO},{"sv_pakNames","",c.ROM|c.SYSTEMINFO},
        {"sv_referencedPaks","",c.ROM|c.SYSTEMINFO},{"sv_referencedPakNames","",c.ROM|c.SYSTEMINFO},
    }
    for d in defaults { _,err := c.get(con,d.name,d.initial,d.bits); if err != .None do return err }
    return .None
}

release_client :: proc(cl: ^Client) {
    delete(cl.userinfo)
    for text in cl.reliable do delete(text)
    delete(cl.history)
    cl^ = {}
}

clear_level :: proc(s: ^Server) {
    for text in s.level.config do delete(text)
    s.level = {}
}
destroy :: proc(s: ^Server) {
    for &cl in s.clients do release_client(&cl)
    delete(s.clients)
    clear_level(s)
    delete(s.exec_buffer)
    c.destroy(&s.console)
}

queue :: proc(cl: ^Client, text: string) -> bool {
    if cl.state < .Primed || len(text) > 1022 || cl.sequence-cl.ack >= 64 do return false
    cl.sequence += 1
    c.replace(&cl.reliable[cl.sequence&63],text)
    return true
}

command :: proc(s: ^Server, n: int, text: string) -> core.Kind {
    if len(text) > 1022 do return .None
    for &cl,i in s.clients {
        if cl.state >= .Primed && (n == -1 || n == i) && !queue(&cl,text) {
            drop(s,&cl,"Server command overflow") or_return
        }
    }
    return .None
}

config_command :: proc(s: ^Server, cl: ^Client, index: int) -> core.Kind {
    if index == 0 && s.view == game_view {
        g := cast(^Game)s.game
        if cl.number < g.count && shared(g,cl.number).flags&0x200 != 0 do return .None
    }
    text := s.level.config[index]
    buf: [1024]byte
    if len(text) < 1000 {
        return command(s,cl.number,fmt.bprintf(buf[:],"cs %d \"%s\"\n",index,text))
    }
    for start := 0; start < len(text); start += 999 {
        op := start == 0 ? "bcs0" : (len(text)-start < 1000 ? "bcs2" : "bcs1")
        chunk := text[start:min(start+999,len(text))]
        command(s,cl.number,fmt.bprintf(buf[:],"%s %d \"%s\"\n",op,index,chunk)) or_return
    }
    return .None
}

set_config :: proc(s: ^Server,index: int,text: string) -> core.Kind {
    if index < 0 || index >= 1024 || len(text) >= 8192 {
        return core.raise_error(&s.engine.errors,.Drop,"bad configstring")
    }
    if s.level.config[index] == text do return .None
    c.replace(&s.level.config[index],text)
    if s.level.loading do return .None
    for &cl in s.clients {
        if cl.state == .Primed { cl.pending[index] = true }
        else if cl.state == .Active { config_command(s,&cl,index) or_return }
    }
    return .None
}

sync_info :: proc(s: ^Server) -> core.Kind {
    for flag,i in ([2]u32{c.SERVERINFO,c.SYSTEMINFO}) {
        if s.console.modified & flag == 0 do continue
        info := c.info(&s.console,flag,i == 1)
        defer delete(info)
        set_config(s,i,info) or_return
        s.console.modified &~= flag
    }
    return .None
}

begin_level :: proc(s: ^Server, name: string, id, feed: i32) -> core.Kind {
    clear_level(s)
    s.flags ~= 4
    s.level.id,s.level.feed,s.level.loading = id,feed,true
    buf: [32]byte
    _,err := c.set(&s.console,"sv_serverid",fmt.bprint(buf[:],id),.Engine)
    if err != .None do return err
    _,err = c.set(&s.console,"mapname",name,.Engine)
    if err != .None do return err
    s.console.modified |= c.SERVERINFO|c.SYSTEMINFO
    for &cl in s.clients {
        if cl.state < .Connected do continue
        cl.state,cl.delta,cl.gamestate,cl.pure = .Connected,-1,-1,false
        cl.last,cl.pending = {},{}
    }
    return sync_info(s)
}

c_scale :: proc(s: ^Server) -> f32 {
    return clamp(c.find(&s.console,"timescale").number,0,1000)
}
