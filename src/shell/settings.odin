// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package shell

import "core:strings"
import "../client"
import c "../console"
import "../core"
import "../files"

Server_Settings :: struct {
    active,pure,cheats,switched:bool,
    previous_game:string,
    fs:^files.System,
    previous:files.System,
}

server_settings_init :: proc(s:^Shell) -> core.Kind {
    c.get(&s.console,"fs_game","",c.SYSTEMINFO|c.INIT) or_return
    c.get(&s.console,"sv_pure","1",c.SYSTEMINFO|c.LATCH) or_return
    c.get(&s.console,"sv_voip","1",c.LATCH) or_return
    c.get(&s.console,"sv_serverid","0",c.SYSTEMINFO|c.ROM) or_return
    return .None
}

// Build the new search path before releasing any mounts. Preserve the
// original roots and their ordering across multiple server map changes.
switch_game :: proc(st:^Server_Settings,game:string,feed:i32) -> core.Kind {
    fs:=st.fs
    if fs==nil do return .None
    if fs.borrows!=0 do return core.raise_error(fs.errors,.Drop,"Game change with files in use")
    next:files.System
    files.init(&next,fs.errors,fs.home,feed)
    next.console=fs.console
    defer files.destroy(&next)
    for dir,index in ([2]string{"baseq3",game}) {
        if dir=="" || (index==1 && c.same(game,"baseq3")) do continue
        for root in fs.roots do files.add_game(&next,root,dir) or_return
    }
    if !st.switched {
        st.previous=fs^
        st.switched=true
    } else {
        files.destroy(fs)
    }
    fs^=next
    next={}
    return .None
}

// Apply after a gamestate or CS_SYSTEMINFO replacement. The connection
// and its file system must outlive the session, including restore_settings.
system_info :: proc(s:^Shell,cl:^client.Client,restart:=true) -> core.Kind {
    info:=cl.config[1]
    cl.id=c.integer(client.field(info,"sv_serverid"))
    if cl.playback do return .None
    st,con:=&s.server,&s.console
    mod:=c.find(con,"fs_game")
    if !st.active {
        st.previous_game=strings.clone(mod.value)
        st.fs=cl.fs
        st.active=true
    } else if st.fs!=cl.fs {
        return core.raise_error(con.errors,.Drop,"File system changed during connection")
    }
    st.cheats=c.integer(client.field(info,"sv_cheats"))!=0
    if !st.cheats do c.reset_cheats(con)
    rest:=strings.trim_prefix(info,"\\")
    game:=""
    for rest!="" {
        key,v:=client.split_pair(rest,"\\")
        if key=="" do break
        val,tail:=client.split_pair(v,"\\")
        rest=tail
        if c.same(key,"fs_game") {
            if val!="" && (!files.safe_path(val) || strings.contains(val,"/")) {
                c.say(con,"^3WARNING: Server sent invalid fs_game value %s\n",val)
                continue
            }
            game=val
            continue
        }
        vptr:=c.find(con,key)
        if vptr!=nil && vptr.flags&(c.SYSTEMINFO|c.SERVER_CREATED|c.USER_CREATED)==0 &&
           !c.same(key,"g_synchronousClients") && !c.same(key,"pmove_fixed") && !c.same(key,"pmove_msec") {
            c.say(con,"^3WARNING: server is not allowed to set %s=%s\n",key,val)
            continue
        }
        c.server_set(con,key,val) or_return
    }
    changed:=mod.value!=game
    if changed {
        if mod.flags&c.PROTECTED!=0 do return core.raise_error(con.errors,.Drop,"Protected fs_game")
        switch_game(st,game,cl.feed) or_return
        c.server_set(con,"fs_game",game) or_return
    }
    // The connection parser also handles this for stand-alone clients.
    // Reapply its list to any new mounts and keep both paths identical.
    client.system_info(cl,restart || changed)
    st.pure=enabled(s,"sv_pure")
    return .None
}

restore_settings :: proc(s:^Shell) {
    st:=&s.server
    if !st.active do return
    if st.switched {
        files.destroy(st.fs)
        st.fs^=st.previous
    }
    if st.fs!=nil do files.set_pure(st.fs,nil)
    c.change(&s.console,c.find(&s.console,"fs_game"),st.previous_game,true)
    c.change(&s.console,s.console.cheats,"1",true)
    delete(st.previous_game)
    st^={}
}
