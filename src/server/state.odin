// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:fmt"
import "core:strings"
import "core:time"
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
    bot: bool,
    address: net.Address,
    channel: p.Channel,
    download: Transfer,
    assembly: [p.MAX_MESSAGE]byte,
    fragments: []byte,
    fragment_due: int,
    number: int,
    userinfo, name: string,
    connected, last_packet, timeouts, next_snapshot, last_size, interval, rate, next_command: int,
    pure, delayed, dropping: bool,
    ping, old_time: i32,
    last: p.Command,
    last_line: [1024]byte,
    line_length: int,
    received, sequence, ack, message, delta, gamestate: i32,
    reliable: [64]string,
    pending: [1024]bool,
    history: []Snapshot,
    voice: Voice,
}
Level :: struct {
    id, feed, time, first_id, restart_at: i32,
    residual: int,
    loading, restarting: bool,
    config: [1024]string,
    baseline: [1024]p.Entity,
}
Event :: enum i32 {
    Init, Shutdown, Connect, Begin, Userinfo, Disconnect, Command, Think, Frame, Console, Bot_Frame,
}
Server :: struct {
    observer:^c.Console,
    quit: bool,
    bots: ^Bot_Server,
    program: ^Game,
    bsp: Map,
    serial, clock: i32,
    started:time.Tick,
    milliseconds:proc()->i32,
    frame_number, last_reset: u64,
    engine: ^core.Engine,
    fs: ^files.System,
    console: c.Console,
    level: Level,
    clients: []Client,
    challenges: [2048]Challenge,
    limits: net.Limits,
    scratch: net.Scratch,
    now: int,
    bans: [1024]Ban,
    ban_count: int,
    bans_loaded: bool,
    masters: [5]Master,
    next_heartbeat: int,
    bind_warned: bool,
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
    redirect_peer:net.Address,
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
    if !s.redirecting {
        if s.log!=nil do s.log(s.host,text)
        return
    }
    rest:=text
    for len(rest)>0 {
        n:=copy(s.redirect[s.redirect_n:],rest)
        s.redirect_n+=n
        rest=rest[n:]
        if len(rest)==0 do break
        // Status rows arrive in several print calls. Carry a partial row
        // forward unless a single line itself fills the whole packet.
        end:=strings.last_index_byte(string(s.redirect[:]),'\n')+1
        if end==0 do end=len(s.redirect)
        notice(s,s.redirect_peer,string(s.redirect[:end]))
        s.redirect_n=copy(s.redirect[:],s.redirect[end:])
    }
}

read_script :: proc(host: rawptr, name: string) -> (text: string,untrusted,ok: bool) {
    s := cast(^Server)host
    if s.fs == nil do return
    file,found,err := files.read_file(s.fs,s.engine,name)
    if !found || err != .None do return
    defer files.free_file(s.fs,&file)
    if len(file.bytes) >= len(s.console.queue) do return
    c.replace(&s.exec_buffer,string(file.bytes))
    return s.exec_buffer,files.foreign_script(s.fs,name,s.exec_buffer),true
}

forward :: proc(host: rawptr,line: string,args: []string) {
    s := cast(^Server)host
    previous := s.args
    s.args = args
    defer s.args = previous
    handled,err := invoke(s,.Console)
    if handled == 0 && err == .None do c.say(&s.console,"Unknown command %s\n",args[0])
}

admin_names := [?]string{"status","kick","kickall","kickbots","kicknum","clientkick","dumpuser","serverinfo","systeminfo",
    "banaddr","exceptaddr","bandel","exceptdel","listbans","flushbans","rehashbans","banUser","banClient"}

init :: proc(s: ^Server,e: ^core.Engine,fs: ^files.System,capacity: int,owner: ^c.Console=nil) -> core.Kind {
    if capacity < 1 || capacity > 64 do return core.raise_error(&e.errors,.Drop,"bad client count")
    s.engine,s.fs = e,fs
    s.observer=&s.console
    s.started=time.tick_now()
    s.clients = make([]Client,capacity)
    con := &s.console
    c.init(con,&e.errors,owner)
    con.host,con.print,con.read,con.forward = s,output,read_script,forward
    for name in admin_names do c.register(con,name,admin)
    buf: [32]byte
    defaults := [?]struct{name,initial:string, bits:u32}{
        {"sv_maxclients",fmt.bprint(buf[:],capacity),c.SERVERINFO|c.LATCH},
        {"nextmap","",c.TEMP},{"sv_privateClients","0",c.SERVERINFO},{"sv_privatePassword","",0},
        {"sv_hostname","UnnamedPlayer",c.SERVERINFO},{"mapname","",c.SERVERINFO|c.ROM},
        {"com_protocol","71",c.INIT},{"com_legacyprotocol","68",c.INIT},
        {"protocol","71",c.SERVERINFO|c.ROM},{"com_gamename","Quake3Arena",c.SERVERINFO|c.INIT},
        {"sv_serverid","0",c.SYSTEMINFO|c.ROM},{"sv_pure","1",c.SYSTEMINFO|c.LATCH},
        {"sv_allowDownload","0",c.SERVERINFO},{"sv_dlURL","",c.SERVERINFO|c.ARCHIVE},
        {"sv_banFile","serverbans.dat",c.ARCHIVE|c.PROTECTED},
        {"sv_voip","1",c.LATCH},{"sv_voipProtocol","opus",c.SYSTEMINFO|c.ROM},
        {"g_gametype","0",c.SERVERINFO|c.LATCH},{"sv_fps","20",0},{"sv_timeout","200",0},
        {"sv_zombietime","2",0},{"sv_reconnectlimit","3",0},{"sv_floodProtect","1",c.SERVERINFO},
        {"sv_minRate","0",c.ARCHIVE|c.SERVERINFO},{"sv_maxRate","0",c.ARCHIVE|c.SERVERINFO},
        {"sv_lanForceRate","1",c.ARCHIVE},{"sv_minPing","0",c.SERVERINFO},{"sv_maxPing","0",c.SERVERINFO},
        {"rconPassword","",0},{"fixedtime","0",0},{"timescale","1",0},{"sv_running","1",c.ROM},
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
    delete(cl.fragments)
    delete(cl.voice.queue)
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
    stop_bots(s)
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
    old_time := s.level.time
    clear_level(s)
    s.level.first_id = id
    s.flags ~= 4
    s.level.id,s.level.feed,s.level.loading = id,feed,true
    buf: [32]byte
    _,err := c.set(&s.console,"sv_serverid",fmt.bprint(buf[:],id),.Engine)
    if err != .None do return err
    _,err = c.set(&s.console,"protocol",number(s,"com_protocol")==68 ? "68" : "71",.Engine)
    if err != .None do return err
    _,err = c.set(&s.console,"mapname",name,.Engine)
    if err != .None do return err
    s.console.modified |= c.SERVERINFO|c.SYSTEMINFO
    for &cl in s.clients {
        if cl.state < .Connected do continue
        cl.download={}
        cancel_fragments(&cl)
        cl.state,cl.delta,cl.gamestate,cl.pure = .Connected,-1,-1,false
        cl.last,cl.pending,cl.old_time = {},{},old_time
    }
    return sync_info(s)
}
