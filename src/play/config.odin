// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package play

import "core:slice"
import "core:strings"
import c "../console"
import "../core"
import "../files"
import net "../net"
import sh "../shell"

safe_arg :: proc(arg:string)->bool {
    return c.same(arg,"+safe") || c.same(arg,"+cvar_restart")
}

execute_configs :: proc(p:^Program,safe:bool)->core.Kind {
    con:=&p.shell.console
    // Also when a menu asked for the restart.
    untrusted:=con.untrusted
    defer con.untrusted=untrusted
    con.untrusted=false
    for file in ([]string{"default.cfg",files.PROFILE_NAME,"autoexec.cfg"}) {
        c.exec(con,file,false)
        c.execute(con) or_return
        if file=="default.cfg" && p.own.missing_game do own_bindings(&p.shell)
        if file==files.PROFILE_NAME && p.own.missing_game do new_bindings(p) or_return
        if file==files.PROFILE_NAME && p.own.menu do new_graphics(p) or_return
        if safe do break
    }
    return .None
}

startup_ui :: proc(p:^Program,activate:bool)->core.Kind {
    con:=&p.shell.console
    c.set(con,"r_uiFullScreen","1",.Engine) or_return
    menu(p,activate) or_return
    c.set(con,"ui_singlePlayerActive","0",.Engine) or_return
    return .None
}

mount_games :: proc(p:^Program,mod:string)->core.Kind {
    base,path:=get(p,"fs_basepath"),get(p,"fs_homepath")
    next:[2]files.System
    defer { for &fs in next do files.destroy(&fs) }
    for &fs,i in next {
        files.init(&fs,i==0 ? &p.engine.errors : &p.local.errors,path)
        if files.attached() {
            files.mount_attached(&fs,base_game(p)) or_return
        } else {
            for game in ([2]string{base_game(p),mod}) {
                if game=="" do continue
                files.add_game(&fs,base,game) or_return
                if path!="" && path!=base do files.add_game(&fs,path,game) or_return
            }
        }
        files.set_pure(&fs,nil)
    }
    files.destroy(&p.fs)
    files.destroy(&p.mounts)
    p.fs,p.mounts=next[0],next[1]
    p.fs.console,p.mounts.console=&p.shell.console,&p.shell.console
    next={}
    c.replace(&p.mounted,mod)
    check_modules(p)
    return .None
}

bind_socket :: proc(p:^Program)->core.Kind {
    net.close(&p.socket)
    addr,ok:=net.parse(get(p,"net_ip"),number(p,"net_port"))
    if ok {
        for _ in 0..<10 {
            if net.open(&p.socket,addr) do break
            addr.port+=1
        }
    }
    if !p.socket.open do return core.raise_error(&p.engine.errors,.Fatal,"Cannot bind UDP socket")
    return .None
}

restart_game :: proc(p:^Program,game:string)->core.Kind {
    if !p.initialized || p.restarting do return .None
    if game!="" && (!files.safe_path(game) || strings.contains(game,"/")) {
        c.say(&p.shell.console,"Invalid game directory\n")
        return .None
    }
    p.restarting=true
    defer p.restarting=false
    mod:=strings.clone(game)
    defer delete(mod)
    con:=&p.shell.console
    leave(p) or_return
    mount_games(p,mod) or_return
    c.set(con,"fs_game",mod,.Engine) or_return
    c.restart(con,true)
    p.server.console.used,p.server.console.wait=0,0
    // Keep commands following game_restart behind the new game's config.
    tail,origins:=slice.clone(con.queue[:con.used]),slice.clone(con.origins[:con.used])
    defer { delete(tail); delete(origins) }
    con.used=0
    execute_configs(p,false) or_return
    at:=con.used
    if c.add(con,string(tail)) do copy(con.origins[at:],origins)
    bind_socket(p) or_return
    update_guid(p) or_return
    mode_settings(con) or_return
    restart_input(con,nil) or_return
    return startup_ui(p,true)
}

write_command :: proc(con:^c.Console,args:[]string)->core.Kind {
    if len(args)!=2 {
        c.say(con,"Usage: writeconfig <filename>\n")
        return .None
    }
    name:=args[1]
    if strings.last_index_byte(name,'.')<=strings.last_index_byte(name,'/') {
        name=strings.concatenate({name,".cfg"})
        defer delete(name)
        return write_command(con,[]string{args[0],name})
    }
    if len(name)>63 || !files.safe_path(name) || !files.suffix(name,".cfg") {
        c.say(con,"Expected a relative .cfg filename\n")
        return .None
    }
    return write_config(owner(con.host),name)
}

write_config :: proc(p:^Program,name:string)->core.Kind {
    text:=sh.config(&p.shell)
    defer delete(text)
    // The UI can set fs_game one frame before requesting vid_restart.
    // Save the current settings under the still-mounted game.
    dir:=p.mounted
    if p.shell.server.active do dir=get(p,"fs_game")
    if dir=="" do dir=base_game(p)
    path:=strings.concatenate({dir,"/",name})
    defer delete(path)
    if !files.try_write_home(&p.fs,path,transmute([]byte)text) {
        c.say(&p.shell.console,"Could not save %s\n",path)
    }
    return .None
}

dump_console :: proc(con:^c.Console,args:[]string)->core.Kind {
    if len(args)!=2 || !files.safe_path(args[1]) {
        c.say(con,"Usage: condump <filename.txt>\n")
        return .None
    }
    p:=owner(con.host)
    name:=args[1]
    ext:=""
    if strings.last_index_byte(name,'.')<=strings.last_index_byte(name,'/') do ext=".txt"
    path:=strings.concatenate({current_game(p),"/",name,ext})
    defer delete(path)
    if !files.mutable(path) || !files.suffix(path,".txt") {
        c.say(con,"Expected a relative .txt filename\n")
        return .None
    }
    b:=&p.shell.screen
    text:[dynamic]byte
    defer delete(text)
    for row in b.current-b.rows+1..=b.current {
        cells:=sh.line(b,row)
        end:=len(cells)
        for end>0 && cells[end-1].glyph==' ' do end-=1
        if end==0 && len(text)==0 do continue
        for cell in cells[:end] do append(&text,cell.glyph)
        append(&text,'\n')
    }
    if p.fs.home=="" || !files.replace_home(p.fs.home,path,text[:]) {
        c.say(con,"Could not write %s\n",path)
    } else {
        c.say(con,"Dumped console text to %s\n",path)
    }
    return .None
}
