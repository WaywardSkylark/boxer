// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:strings"
import "../core"
import c "../console"
import "../files"
import p "../protocol"
import "../vm"

Vec :: [3]f32
Shared :: struct {
    state, unused: p.Entity,
    linked, links, flags, single, brush: i32,
    mins,maxs: Vec,
    contents: i32,
    absmin,absmax,origin,angles: Vec,
    owner: i32,
}
#assert(size_of(Shared) == 516)

Trace :: struct {
    allsolid,startsolid: i32,
    fraction: f32,
    end: Vec,
    normal: Vec,
    dist: f32,
    kind,sign: byte,
    pad: [2]byte,
    flags,contents,entity: i32,
}
#assert(size_of(Trace) == 56)

Game :: struct {
    runtime: vm.Runtime,
    module: vm.Module,
    world: World,
    links: [1024]Link,
    heads: [31]i32,
    tokens: string,
    entities,players,initial: []byte,
    count,stride,player_stride: int,
    handles: [64]Handle,
    seed: i32,
    starting:bool,
}

shared :: proc(g: ^Game,n: int) -> ^Shared {
    return cast(^Shared)&g.entities[n*g.stride]
}
player :: proc(g: ^Game,n: int) -> ^p.Player {
    return cast(^p.Player)&g.players[n*g.player_stride]
}

game_view :: proc(s: ^Server,n: int,f: ^Snapshot) -> core.Kind {
    g := cast(^Game)s.game
    if g.players == nil do return bad(s,"missing game data")
    f.ps = player(g,n)^
    return visible_entities(s,g,f)
}

bad :: proc(s: ^Server,reason: string) -> core.Kind {
    return core.raise_error(&s.engine.errors,.Drop,reason)
}

// Over 60 times the peak single call in an eight-bot match. Startup and
// map restarts perform bulk work and retain the normal VM allowance.
FRAME_INSTRUCTIONS :: 32_000_000

game_event :: proc(s: ^Server,event: Event,n: int) -> (i32,core.Kind) {
    g := cast(^Game)s.game
    args: [13]i32
    args[0],args[1] = i32(event),i32(n)
    if event == .Init { args[1],args[2],args[3] = s.level.time,g.seed,i32(n) }
    if event == .Connect do args[2] = 1
    if event == .Frame && g.players != nil {
        for &cl,i in s.clients do player(g,i).ping = cl.state == .Active ? cl.ping : 999
    }
    if !g.starting && (event==.Frame || event==.Think || event==.Bot_Frame) {
        return vm.call(&g.module,args,FRAME_INSTRUCTIONS)
    }
    result,err := vm.call(&g.module,args)
    if err != .None do return 0,err
    if event == .Connect && result != 0 {
        reason,kind := guest_string(&g.module,result)
        if kind != .None do return 0,kind
        copy(s.rejection[:1023],reason)
    }
    return result,.None
}

start_game :: proc(s: ^Server,g: ^Game,world: World,seed: i32) -> core.Kind {
    if s.fs == nil || s.game != nil do return bad(s,"invalid game startup")
    file,found,kind := files.read_file(s.fs,s.engine,"vm/qagame.qvm")
    if kind != .None do return kind
    if !found do return bad(s,"qagame.qvm missing")
    g.runtime.engine = s.engine
    g.world,g.tokens,g.seed = world,world.entities,seed
    err := vm.load(&g.runtime,&g.module,file.bytes,game_trap,s)
    g.module.developer=&s.observer.debug.developer
    released := files.free_file(s.fs,&file)
    if err != .None do return err
    if released != .None do return released
    // A fast restart restores only the writable image. Code, map data and
    // collision structures stay in place and no hunk storage is allocated.
    g.initial = core.reserve(s.engine,len(g.module.memory)) or_return
    copy(g.initial,g.module.memory)
    defer { if s.engine.errors.pending!=.None do vm.release(&g.module) }
    initialize_game(s,g,false) or_return
    names := [?]string{"sv_paks","sv_pakNames","sv_referencedPaks","sv_referencedPakNames"}
    kinds := [?]files.Pak_List{.Checksums,.Names,.Referenced_Checksums,.Referenced_Names}
    for name,i in names {
        text := files.pak_list(s.fs,kinds[i])
        defer delete(text)
        _,err = c.set(&s.console,name,text,.Engine)
        if err != .None do return err
    }
    sync_info(s) or_return
    s.level.loading = false
    return .None
}

initialize_game :: proc(s: ^Server,g: ^Game,restart: bool) -> core.Kind {
    g.starting=true
    defer g.starting=false
    // Fast restart restores the guest image and selects the current VM mode.
    if v:=c.find(&s.console,"vm_game"); v!=nil && v.integer==2 && !vm.compile(&g.module) {
        c.say(&s.console,"vm_game compilation unavailable, using interpreter.\n")
    }
    defer { if s.engine.errors.pending!=.None do vm.release(&g.module) }
    g.heads = {}
    for &l in g.links do l = Link{areas={-1,-1},last=-1}
    g.tokens = g.world.entities
    s.game,s.event,s.view = g,game_event,game_view
    _,err := invoke(s,.Init,int(restart))
    if err != .None do return err
    if g.players == nil do return bad(s,"game did not locate data")
    for _ in 0..<3 {
        _,err = invoke(s,.Frame,int(s.level.time))
        if err != .None do return err
        if !restart do bot_frame(s) or_return
        s.level.time += 100
        s.now += 100
    }
    s.level.restarting = false
    if !restart {
        for i in 1..<min(g.count,1023) {
            ent := shared(g,i)
            if ent.linked != 0 {
                ent.state.number = i32(i)
                s.level.baseline[i] = ent.state
            }
        }
    }
    for &cl,i in s.clients {
        if cl.state < .Connected do continue
        if restart {
            command(s,i,"map_restart\n") or_return
            if cl.state < .Connected do continue
        }
        reconnect: [13]i32
        reconnect[0],reconnect[1],reconnect[3] = i32(Event.Connect),i32(i),i32(cl.bot)
        result,code := vm.call(&g.module,reconnect)
        if code != .None do return code
        if result != 0 {
            reason := guest_string(&g.module,result) or_return
            drop(s,&cl,reason) or_return
        } else if restart || cl.bot {
            if cl.state != .Active do cl.last = {}
            enter_world(s,&cl) or_return
        }
    }
    _,err = invoke(s,.Frame,int(s.level.time))
    if err != .None do return err
    if !restart do bot_frame(s) or_return
    s.level.time += 100
    s.now += 100
    return .None
}

stop_game :: proc(s: ^Server,restart := false) -> core.Kind {
    if s.game == nil do return .None
    g := cast(^Game)s.game
    if g.module.active != 0 do return bad(s,"game still active")
    _,err := invoke(s,.Shutdown,int(restart))
    vm.release(&g.module)
    for &h in g.handles do close_file(&h)
    if !restart do stop_bots(s)
    s.game,s.event,s.view = nil,nil,nil
    g.entities,g.players,g.count = nil,nil,0
    return err
}

// Consume one COM_Parse token, including quoted empty values and comments.
token :: proc(rest: ^string) -> (string,bool) {
    for {
        text := strings.trim_left(rest^," \t\r\n")
        if text == "" || text[0] == 0 do return "",false
        if strings.has_prefix(text,"//") {
            n := strings.index_byte(text,'\n')
            if n < 0 do return "",false
            rest^ = text[n+1:]
            continue
        }
        if strings.has_prefix(text,"/*") {
            n := strings.index(text[2:],"*/")
            if n < 0 do return "",false
            rest^ = text[n+4:]
            continue
        }
        if text[0] == '"' {
            n := strings.index_byte(text[1:],'"')
            if n < 0 do return "",false
            rest^ = text[n+2:]
            return text[1:n+1],true
        }
        n := 0
        for n < len(text) && text[n] > ' ' do n += 1
        rest^ = text[n:]
        return text[:n],true
    }
}
