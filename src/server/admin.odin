// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:strings"
import ip "core:net"
import c "../console"
import "../core"

clean :: proc(name: string,buf: []byte) -> string {
    n := 0
    for i := 0; i<len(name) && n<len(buf); i += 1 {
        if name[i] == '^' && i+1<len(name) && name[i+1] != '^' { i += 1; continue }
        if name[i] < 32 || name[i] > 126 do continue
        buf[n] = name[i]
        n += 1
    }
    return string(buf[:n])
}

lookup :: proc(s: ^Server,key: string,slot_only: bool) -> ^Client {
    con := &s.console
    numeric := true
    for b in transmute([]byte)key {
        if b<'0' || b>'9' { numeric = false; break }
    }
    if numeric {
        slot := int(c.integer(key))
        if slot >= 0 && slot < len(s.clients) {
            cl := &s.clients[slot]
            if cl.state != .Free do return cl
            if slot_only do c.say(con,"Client %d is not active\n",slot)
        } else if slot_only do c.say(con,"Bad client slot: %d\n",slot)
    } else if slot_only do c.say(con,"Bad slot number: %s\n",key)
    if slot_only do return nil
    buf: [64]byte
    for &cl in s.clients {
        if cl.state != .Free && (c.same(cl.name,key) || c.same(clean(cl.name,buf[:]),key)) do return &cl
    }
    c.say(con,"Player %s is not on the server\n",key)
    return nil
}

print_info :: proc(con: ^c.Console,info: string) {
    rest := info
    for rest != "" {
        k,v,tail := pair(rest)
        c.say(con,"%-20s %s\n",k,v)
        rest = tail
    }
}

live_score :: proc(s:^Server,i:int)->i32 {
    if s.program!=nil && s.program.players!=nil do return player(s.program,i).persistant[0]
    cl:=&s.clients[i]
    index:=cl.bot ? 0 : (cl.channel.outgoing-1)&31
    if int(index)<len(cl.history) do return cl.history[index].ps.persistant[0]
    return 0
}

status :: proc(s: ^Server) {
    con := &s.console
    c.say(con,"map: %s\n",value(s,"mapname"))
    c.say(con,"cl score ping name            address                                 rate \n")
    c.say(con,"-- ----- ---- --------------- --------------------------------------- -----\n")
    spaces := "                                        "
    buf: [96]byte
    for &cl,i in s.clients {
        if cl.state == .Free do continue
        score:=live_score(s,i)
        c.say(con,"%2d %5d ",i,score)
        if cl.state == .Connected { c.say(con,"CON ") }
        else if cl.state == .Zombie { c.say(con,"ZMB ") }
        else { c.say(con,"%4d ",min(cl.ping,9999)) }
        padding := max(1,16-len(clean(cl.name,buf[:])))
        builder := strings.builder_from_bytes(buf[:])
        addr := cl.bot ? "bot" : cl.address.address == nil ? "loopback" : ip.address_to_string(cl.address.address,&builder)
        c.say(con,"%s%s^7%s%s %5d\n",cl.name,spaces[:padding],addr,spaces[:max(1,39-len(addr))],cl.rate)
    }
    c.say(con,"\n")
}

kick_group :: proc(s:^Server,bots_only:bool)->core.Kind {
    for &cl in s.clients {
        if cl.bot || (!bots_only && cl.address.address!=nil) do drop(s,&cl,"was kicked") or_return
    }
    return .None
}

admin :: proc(con: ^c.Console,args: []string) -> core.Kind {
    s := cast(^Server)con.host
    if number(s,"sv_running") == 0 { c.say(con,"Server is not running.\n"); return .None }
    cmd := args[0]
    by_slot:=c.same(cmd,"clientkick") || c.same(cmd,"kicknum")
    if c.same(cmd,"kickall") || c.same(cmd,"kickbots") {
        return kick_group(s,c.same(cmd,"kickbots"))
    } else if c.same(cmd,"tell") {
        if len(args)<3 { c.say(con,"Usage: tell <client number> <text>\n"); return .None }
        cl:=lookup(s,args[1],true)
        if cl==nil do return .None
        text:=strings.join(args[2:]," ")
        defer delete(text)
        c.say(con,"console_tell: %s\n",text)
        line:=strings.concatenate({"chat \"console_tell: ",text,"\""})
        defer delete(line)
        return command(s,cl.number,line)
    } else if c.same(cmd,"status") {
        status(s)
    } else if c.same(cmd,"serverinfo") || c.same(cmd,"systeminfo") {
        system := c.same(cmd,"systeminfo")
        info := c.info(con,system ? c.SYSTEMINFO : c.SERVERINFO,system)
        defer delete(info)
        c.say(con,system ? "System info settings:\n" : "Server info settings:\n")
        print_info(con,info)
    } else if !c.same(cmd,"kick") && !by_slot && !c.same(cmd,"dumpuser") {
        ban_command(s,args)
    } else if len(args) != 2 {
        if c.same(cmd,"dumpuser") { c.say(con,"Usage: dumpuser <userid>\n") }
        else if c.same(cmd,"kick") { c.say(con,"Usage: kick <player name>\nkick all = kick everyone\nkick allbots = kick all bots\n") }
        else { c.say(con,"Usage: %s <client number>\n",cmd) }
    } else {
        cl := lookup(s,args[1],by_slot)
        if cl == nil {
            if c.same(cmd,"kick") && (c.same(args[1],"all") || c.same(args[1],"allbots")) {
                return kick_group(s,c.same(args[1],"allbots"))
            }
        } else if c.same(cmd,"dumpuser") {
            c.say(con,"userinfo\n--------\n")
            print_info(con,cl.userinfo)
        } else if !cl.bot && cl.address.address == nil {
            c.say(con,"Cannot kick host player\n")
        } else {
            return drop(s,cl,"was kicked")
        }
    }
    return .None
}
