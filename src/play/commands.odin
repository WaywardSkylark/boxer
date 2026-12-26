// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package play

import "core:fmt"
import sdl "vendor:sdl3"
import ip "core:net"
import "core:strings"
import cl "../client"
import c "../console"
import "../core"
import "../files"
import net "../net"
import sh "../shell"
import sv "../server"

client_commands :: proc(con:^c.Console)->core.Kind {
    // Only the local console gets these handlers. Network player text
    // stays in server.client_command and goes to the game module.
    for name in sv.admin_names {
        c.register(con,name,proc(local:^c.Console,args:[]string)->core.Kind {
            p:=owner(local.host)
            if p.server.game==nil { c.say(local,"Server is not running.\n"); return .None }
            return sv.admin(&p.server.console,args)
        })
    }
    con.changed=proc(host:rawptr,v:^c.Var) {
        p:=owner(host)
        if p.server.game==nil || !server_setting(v.name) || v.flags&(c.ROM|c.SERVER_CREATED)!=0 do return
        // Use console permissions, including the server's own latch rules.
        c.set(&p.server.console,v.name,v.value,.Console)
    }
    for name in ([]string{"net_restart","path","which","dir","touchFile","gfxinfo","minimize","screenshot","screenshotJPEG","clientinfo","configstrings","model","showip","fs_openedList","fs_referencedList","sayto"}) {
        c.register(con,name,client_command)
    }
    c.get(con,"rconPassword","",c.TEMP) or_return
    c.get(con,"rconAddress","",0) or_return
    // The forwarding hook retains the user's original command quoting.
    c.register(con,"rcon",nil)
    con.forward=proc(host:rawptr,line:string,args:[]string) {
        if len(args)>0 && c.same(args[0],"rcon") {
            text:=strings.trim_left(line," \t")
            if len(text)>4 do rcon(owner(host),strings.trim_left(text[4:]," \t"))
        } else {
            sh.forward(host,line,args)
        }
    }
    return .None
}

rcon :: proc(p:^Program,line:string) {
    con,x:=&p.shell.console,&p.client
    password:=get(p,"rconPassword")
    if password=="" {
        c.say(con,"Set rconPassword before issuing an rcon command.\n")
        return
    }
    to:=x.peer
    if x.state<.Connected || x.playback {
        addr:=get(p,"rconAddress")
        ok:=false
        if addr!="" do to,ok=resolve(addr)
        if !ok || to.address==nil {
            c.say(con,"Connect to a server or set rconAddress.\n")
            return
        }
    }
    buf:[1024]byte
    if len(password)+len(line)+11>len(buf) {
        c.say(con,"Rcon command too long.\n")
        return
    }
    msg:=fmt.bprintf(buf[4:],"rcon %s %s\x00",password,line)
    p.rcon_peer,p.rcon_until=to,p.wall+3000
    send_client(p,to,net.packet(buf[:],msg))
}

rcon_reply :: proc(p:^Program,from:net.Address,data:[]byte)->bool {
    if p.wall>=p.rcon_until || from!=p.rcon_peer || !net.connectionless(data) do return false
    msg:=c.c_text(string(data[4:]))
    if !strings.has_prefix(msg,"print\n") do return false
    // No end marker. Accept the rest of this peer's burst briefly.
    p.rcon_until=min(p.rcon_until,p.wall+500)
    c.say(&p.shell.console,"%s",msg[6:])
    return true
}

client_command :: proc(con:^c.Console,args:[]string)->core.Kind {
    p:=owner(con.host)
    x,cmd:=&p.client,args[0]
    switch {
    case c.same(cmd,"net_restart"): return net.restart(&p.socket,con)
    case c.same(cmd,"path"):
        c.say(con,"Current search path:\n")
        for m in p.fs.order {
            c.say(con,"%s%s\n",m.path,(m.pak!=nil && !m.allowed) ? " (not pure)" : "")
        }
    case c.same(cmd,"which"),c.same(cmd,"touchFile"):
        if len(args)!=2 {c.say(con,"Usage: %s <file>\n",cmd);return .None}
        if c.same(cmd,"touchFile") {
            if f,ok:=files.open(&p.fs,args[1]);ok do files.close(&f)
        } else if path:=files.which(&p.fs,args[1]);path!="" {
            c.say(con,"File %s found in %s\n",args[1],path)
        } else {c.say(con,"File not found: %s\n",args[1])}
    case c.same(cmd,"dir"):
        if len(args)<2 || len(args)>3 {c.say(con,"usage: dir <directory> [extension]\n");return .None}
        ext:=len(args)==3 ? args[2] : ""
        names:=files.list(&p.fs,args[1],ext)
        defer files.free_list(names)
        c.say(con,"Directory of %s %s\n---------------\n",args[1],ext)
        for name in names do c.say(con,"%s\n",name)
    case c.same(cmd,"minimize"):
        if d:=p.display;d!=nil && d.window!=nil do sdl.MinimizeWindow(d.window)
    case c.same(cmd,"gfxinfo"):
        cfg:=&p.modules.media.config
        c.say(con,"%s  %s\n%dx%d, %d colour, %d depth, %d stencil bits\n",
            strings.truncate_to_byte(string(cfg.renderer[:]),0),strings.truncate_to_byte(string(cfg.version[:]),0),
            cfg.width,cfg.height,cfg.color_bits,cfg.depth_bits,cfg.stencil_bits)
    case c.same(cmd,"screenshot"),c.same(cmd,"screenshotJPEG"):
        request_shot(p,args)
    case c.same(cmd,"clientinfo"):
        states:=[?]int{1,3,4,5,7,8}
        c.say(con,"--------- Client Information ---------\nstate: %d\nServer: %s\nUser info settings:\n",states[x.state],p.modules.server_name)
        for v:=con.first;v!=nil;v=v.next {
            if v.flags&c.USERINFO==0 || v.value=="" do continue
            if c.same(v.name,"password") || c.same(v.name,"cl_guid") || c.same(v.name,"rconPassword") || c.same(v.name,"cl_cdkey") do continue
            c.say(con,"%-20s%s\n",v.name,v.value)
        }
        c.say(con,"--------------------------------------\n")
    case c.same(cmd,"configstrings"):
        if x.state!=.Active { c.say(con,"Not connected to a server.\n"); return .None }
        for value,i in x.config {
            if value!="" do c.say(con,"%4d: %s\n",i,value)
        }
    case c.same(cmd,"model"):
        if len(args)<2 || args[1]=="" { c.say(con,"model is set to %s\n",get(p,"model")); return .None }
        c.set(con,"model",args[1],.Engine) or_return
        c.set(con,"headmodel",args[1],.Engine) or_return
    case c.same(cmd,"showip"):
        interfaces,err:=ip.enumerate_interfaces()
        if err!=.None { c.say(con,"Cannot enumerate local addresses.\n"); return .None }
        defer ip.destroy_interfaces(interfaces)
        for device in interfaces {
            for lease in device.unicast {
                addr:=ip.address_to_string(lease.address,context.allocator)
                defer delete(addr)
                c.say(con,"IP: %s\n",addr)
            }
        }
    case c.same(cmd,"fs_openedList"),c.same(cmd,"fs_referencedList"):
        opened:=c.same(cmd,"fs_openedList")
        names:=files.pak_list(&p.fs,opened ? .Names : .Referenced_Names)
        defer delete(names)
        c.say(con,"%s PK3 Names: %s\n",opened ? "Opened" : "Referenced",names)
    case c.same(cmd,"sayto"):
        if len(args)<3 { c.say(con,"sayto <player name> <text>\n"); return .None }
        buf:[1024]byte
        for i in 0..<sh.player_count(x) {
            name:=sh.player_name(x,i,buf[:],false)
            if name=="" || (!c.same(name,args[1]) && !c.same(sh.player_name(x,i,buf[:],true),args[1])) do continue
            text:=strings.join(args[2:]," ")
            defer delete(text)
            line:=fmt.bprintf(buf[:],"tell %d \"%s\"",i,text)
            if !cl.queue(x,line) do return fail(p,"Client command overflow")
            return .None
        }
        c.say(con,"No such player name: %s.\n",args[1])
    }
    return .None
}
