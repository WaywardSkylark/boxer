// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:crypto"
import c "../console"
import "../core"
import "../files"
import net "../net"

dedicated :: proc(s: ^Server) -> core.Kind {
    for v in ([]struct{name,initial:string,flags:u32}{
        {"dedicated","1",c.ROM},{"fs_basepath",".",c.INIT},{"fs_homepath","",c.INIT},
        {"fs_game","",c.INIT|c.SYSTEMINFO},{"net_ip","127.0.0.1",c.INIT},
        {"net_port","27960",c.INIT},
    }) {
        _,err := c.get(&s.console,v.name,v.initial,v.flags)
        if err != .None do return err
    }
    _,err := c.set(&s.console,"sv_running","0",.Engine)
    if err != .None do return err
    c.register(&s.console,"quit",control)
    c.register(&s.console,"map",control)
    return .None
}

control :: proc(con: ^c.Console,args: []string) -> core.Kind {
    s := cast(^Server)con.host
    if c.same(args[0],"quit") {
        s.quit = true
        con.used = 0
    } else if len(args) == 2 {
        if s.program != nil && s.program.module.active != 0 do return bad(s,"recursive map load")
        return spawn(s,args[1])
    }
    return .None
}

spawn :: proc(s: ^Server,name: string) -> core.Kind {
    if !files.safe_path(name) || len(name)>55 do return bad(s,"Invalid map name")
    c.say(&s.console,"Loading map %s\n",name)
    stop_game(s) or_return
    if s.program == nil do s.program = new(Game)
    core.clear_hunk(&s.engine.hunk)
    feed: i32
    crypto.rand_bytes((cast(^[4]byte)&feed)[:])
    files.restart(s.fs,feed,nil)
    s.serial += 1
    begin_level(s,name,s.serial,feed) or_return
    _,err := c.set(&s.console,"sv_running","1",.Engine)
    if err != .None do return err
    world := World{entities=`{ "classname" "worldspawn" } { "classname" "info_player_deathmatch" "origin" "0 0 64" }`}
    start_game(s,s.program,world,feed) or_return
    core.mark(&s.engine.hunk)
    c.say(&s.console,"Running map %s\n",name)
    return .None
}

shutdown :: proc(s: ^Server) -> core.Kind {
    err := stop_game(s)
    for &cl in s.clients do release_client(&cl)
    clear_level(s)
    if s.program != nil { free(s.program); s.program = nil }
    c.change(&s.console,c.find(&s.console,"sv_running"),"0",true)
    return err
}

step :: proc(s: ^Server,socket: ^net.Socket,msec: int) -> core.Kind {
    c.execute(&s.console) or_return
    if s.quit || s.game == nil do return .None
    if socket != nil do poll(s,socket) or_return
    if s.quit || s.game == nil do return .None
    return advance(s,msec)
}
