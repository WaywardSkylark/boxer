// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:fmt"
import ip "core:net"
import "core:os"
import "core:strconv"
import "core:strings"
import c "../console"
import "../files"
import net "../net"

Ban :: struct {
    address: ip.IP4_Address,
    bits: int,
    except: bool,
}

covers :: proc(rule:Ban, address:ip.IP4_Address)->bool {
    for byte,i in rule.address {
        bits:=clamp(rule.bits-8*i,0,8)
        if (byte~address[i])>>uint(8-bits)!=0 do return false
    }
    return true
}

banned :: proc(s:^Server,peer:net.Address)->bool {
    address,ok:=peer.address.(ip.IP4_Address)
    if !ok do return false
    match:=false
    for rule in s.bans[:s.ban_count] {
        if covers(rule,address) {
            if rule.except do return false
            match=true
        }
    }
    return match
}

prefix :: proc(text:string)->int {
    n,ok:=strconv.parse_int(text,10)
    return ok && n>=1 && n<=32 ? n : 32
}

parse_ban :: proc(input:string)->(rule:Ban,ok:bool) {
    text:=input
    rule.bits=32
    if slash:=strings.index_byte(text,'/'); slash>=0 {
        rule.bits=prefix(text[slash+1:])
        text=text[:slash]
    }
    rule.address,ok=ip.parse_address(text).(ip.IP4_Address)
    return
}

ban_path :: proc(s:^Server,buf:[]byte)->string {
    name:=value(s,"sv_banFile")
    game:=value(s,"fs_game")
    if game=="" do game="baseq3"
    if name=="" do return ""
    if !files.safe_path(game) || !files.mutable(name) || len(name)+1+len(game)>=len(buf) {
        c.say(&s.console,"Invalid ban file path.\n")
        return ""
    }
    return fmt.bprintf(buf,"%s/%s",game,name)
}

rehash_bans :: proc(s:^Server) {
    s.ban_count=0
    s.bans_loaded=true
    buf:[256]byte
    path:=ban_path(s,buf[:])
    if path=="" || s.fs==nil do return
    for root in ([2]string{s.fs.home,value(s,"fs_basepath")}) {
        if root=="" do continue
        full:=strings.concatenate({root,"/",path})
        defer delete(full)
        if !files.disk_path(full,len(root),.Regular) do continue
        f,err:=os.open(full)
        if err!=nil do continue
        defer os.close(f)
        // A full IPv4 list needs less than 24 KiB.
        data:[65536]byte
        n,_:=os.read(f,data[:])
        text:=string(data[:n])
        for raw in strings.split_iterator(&text,"\n") {
            line:=strings.trim_space(raw)
            if len(line)<5 || line[1]!=' ' || (line[0]!='0' && line[0]!='1') do continue
            i:=strings.last_index_byte(line,' ')
            if i<=2 do continue
            rule,ok:=parse_ban(line[2:i])
            if !ok do continue
            rule.bits,rule.except=prefix(line[i+1:]),line[0]=='1'
            s.bans[s.ban_count]=rule
            s.ban_count+=1
            if s.ban_count==len(s.bans) do break
        }
        return
    }
}

save_bans :: proc(s:^Server) {
    buf:[256]byte
    path:=ban_path(s,buf[:])
    if path=="" do return
    data:[1024*24]byte
    out:=strings.builder_from_bytes(data[:])
    for b in s.bans[:s.ban_count] {
        a:=b.address
        fmt.sbprintf(&out,"%d %d.%d.%d.%d %d\n",int(b.except),a[0],a[1],a[2],a[3],b.bits)
    }
    if s.fs==nil || !files.try_write_home(s.fs,path,transmute([]byte)strings.to_string(out)) {
        c.say(&s.console,"Could not save %s. Changes are in memory only.\n",path)
    }
}

show_ban :: proc(con:^c.Console,b:Ban,label:string,index:=0) {
    a:=b.address
    buf:[48]byte
    text:=fmt.bprintf(buf[:],"%d.%d.%d.%d/%d",a[0],a[1],a[2],a[3],b.bits)
    if index>0 { c.say(con,"%s #%d: %s\n",label,index,text) }
    else { c.say(con,"%s %s\n",label,text) }
}

add_ban :: proc(s:^Server,args:[]string,except:bool) {
    con:=&s.console
    if len(args)<2 || len(args)>3 {
        c.say(con,"Usage: %s (ip[/subnet] | clientnum [subnet])\n",args[0])
        return
    }
    rule:Ban
    if strings.contains(args[1],".") {
        ok:bool
        rule,ok=parse_ban(args[1])
        if !ok { c.say(con,"Invalid IPv4 address.\n"); return }
    } else {
        cl:=lookup(s,args[1],true)
        if cl==nil do return
        addr,ok:=cl.address.address.(ip.IP4_Address)
        if !ok || cl.bot { c.say(con,"Can ban players connected via the internet only.\n"); return }
        rule.address,rule.bits=addr,32
        if len(args)==3 do rule.bits=prefix(args[2])
    }
    rule.except=except
    for b in s.bans[:s.ban_count] {
        if b.bits<=rule.bits && (b.except || !except) && covers(b,rule.address) {
            show_ban(con,b,"Already covered by")
            return
        }
        if b.bits>=rule.bits && !b.except && except && covers(rule,b.address) {
            show_ban(con,b,"Exception would override ban")
            return
        }
    }
    n:=0
    for b in s.bans[:s.ban_count] {
        if b.bits>rule.bits && (!b.except || except) && covers(rule,b.address) do continue
        s.bans[n]=b
        n+=1
    }
    if n==len(s.bans) { c.say(con,"Maximum number of bans/exceptions exceeded.\n"); return }
    s.bans[n]=rule
    s.ban_count=n+1
    save_bans(s)
    show_ban(con,rule,except ? "Added ban exception:" : "Added ban:")
}

delete_ban :: proc(s:^Server,args:[]string,except:bool) {
    con:=&s.console
    if len(args)!=2 { c.say(con,"Usage: %s (ip[/subnet] | num)\n",args[0]); return }
    range_rule,by_address:=parse_ban(args[1])
    index,ok:=strconv.parse_int(args[1],10)
    if !by_address && (!ok || index<1) { c.say(con,"Invalid address or number.\n"); return }
    n,count:=0,0
    for b in s.bans[:s.ban_count] {
        if b.except==except {
            count+=1
            if by_address ? (b.bits>=range_rule.bits && covers(range_rule,b.address)) : count==index {
                show_ban(con,b,except ? "Deleting exception" : "Deleting ban")
                continue
            }
        }
        s.bans[n]=b
        n+=1
    }
    if n==s.ban_count { c.say(con,"No matching entry.\n"); return }
    s.ban_count=n
    save_bans(s)
}

ban_command :: proc(s:^Server,args:[]string) {
    cmd:=args[0]
    con:=&s.console
    switch {
    case c.same(cmd,"banUser"),c.same(cmd,"banClient"):
        c.say(con,"The original authorization server is offline. Use banaddr instead.\n")
    case c.same(cmd,"rehashbans"): rehash_bans(s)
    case c.same(cmd,"listbans"):
        for except in ([2]bool{false,true}) {
            index:=0
            for b in s.bans[:s.ban_count] {
                if b.except!=except do continue
                index+=1
                show_ban(con,b,except ? "Except" : "Ban",index)
            }
        }
    case c.same(cmd,"flushbans"):
        s.ban_count=0
        save_bans(s)
        c.say(con,"All bans and exceptions have been deleted.\n")
    case c.same(cmd,"bandel"),c.same(cmd,"exceptdel"): delete_ban(s,args,c.same(cmd,"exceptdel"))
    case: add_ban(s,args,c.same(cmd,"exceptaddr"))
    }
}
