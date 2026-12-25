// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import ip "core:net"
import "core:strings"
import cl "../client"
import c "../console"
import "../core"
import net "../net"
import sh "../shell"

Search :: struct {
    lan_until,master_until:int,
    masters:[5]net.Address,
    starts:[32]int,
    statuses:[16]Status,
}

Status :: struct {
    address:net.Address,
    sent:int,
    print:bool,
    data:[8192]byte,
}

resolve :: proc(name:string,port:=27960)->(net.Address,bool) {
    if peer,ok:=net.parse(name,port); ok do return peer,true
    peer,err:=ip.resolve_ip4(name)
    if peer.port==0 do peer.port=port
    return peer,err==nil && peer.address!=nil
}

query :: proc(p:^Program,to:net.Address,msg:string) {
    buf:[1400]byte
    net.send(&p.socket,to,net.packet(buf[:],msg))
}

clear_list :: proc(b:^sh.Browser,n:int) {
    for row in b.lists[n] {
        delete(row.name)
        delete(row.info)
    }
    clear(&b.lists[n])
}

add_address :: proc(b:^sh.Browser,n:int,peer:net.Address) {
    for row in b.lists[n] {
        if row.address==peer do return
    }
    if len(b.lists[n])<(n==2 ? 4096 : 128) {
        append(&b.lists[n],sh.Entry{address=peer,ping= -1,visible=true})
    }
}

master_reply :: proc(b:^sh.Browser,data:[]byte) {
    offset:=strings.index_byte(string(data),'\\')
    if offset<0 do return
    for i:=offset;i+7<len(data) && data[i]=='\\' && data[i+7]=='\\';i+=7 {
        a:=ip.IP4_Address{data[i+1],data[i+2],data[i+3],data[i+4]}
        port:=int(data[i+5])*256+int(data[i+6])
        if port!=0 do add_address(b,2,{a,port})
    }
}

ping :: proc(p:^Program,to:net.Address)->bool {
    b:=&p.modules.browser
    for request in b.pings {
        if request.used && request.address==to do return true
    }
    for &request,i in b.pings {
        if request.used do continue
        request=sh.Ping{used=true,address=to}
        p.search.starts[i]=p.wall
        query(p,to,"getinfo xxx")
        return true
    }
    return false
}

update_pings :: proc(host:rawptr,b:^sh.Browser,src:i32)->bool {
    p:=cast(^Program)host
    busy:=false
    for &request,i in b.pings {
        if !request.used do continue
        if request.elapsed==0 && p.wall-p.search.starts[i]>=max(100,number(p,"cl_maxPing")) {
            for &row in b.lists[src] {
                if row.address==request.address do row.ping=0
            }
            request={}
        } else if request.elapsed>0 { request={} }
        else { busy=true }
    }
    for row in b.lists[src] {
        if row.visible && row.ping<0 {
            if !ping(p,row.address) do break
            busy=true
        }
    }
    return busy
}

status :: proc(host:rawptr,name:string,out:[]byte)->bool {
    p:=cast(^Program)host
    if name=="" { p.search.statuses={}; return false }
    peer,ok:=net.parse(name)
    if !ok do return false
    oldest:=&p.search.statuses[0]
    for &st in p.search.statuses {
        if st.address==peer {
            if len(out)==0 { st={}; return false }
            if st.data[0]!=0 {
                n:=copy(out[:len(out)-1],c.c_text(string(st.data[:])))
                out[n]=0
                st={}
                return true
            }
            if p.wall-st.sent<max(100,number(p,"cl_serverStatusResendTime")) do return false
            oldest=&st
            break
        }
        if st.address.address==nil || st.sent<oldest.sent do oldest=&st
    }
    if len(out)>0 && peer.address!=nil {
        oldest^=Status{address=peer,sent=p.wall}
        query(p,peer,"getstatus")
    }
    return false
}

browser_reply :: proc(p:^Program,from:net.Address,data:[]byte)->bool {
    if !net.connectionless(data) do return false
    b:=&p.modules.browser
    msg:=string(data[4:])
    if strings.has_prefix(msg,"getserversResponse") {
        if p.wall<p.search.master_until {
            for peer in p.search.masters {
                if from==peer { master_reply(b,data[22:]); break }
            }
        }
        return true
    }
    op,body:=cl.split_pair(msg,"\n")
    if op=="statusResponse" {
        for &st in p.search.statuses {
            if from!=st.address do continue
            if st.print { c.say(&p.shell.console,"%s",body); st={}; break }
            n:=0
            i:=0
            for line in strings.split_iterator(&body,"\n") {
                if line=="" || len(line)+n+3>=len(st.data) do break
                if i>0 { st.data[n]='\\'; n+=1 }
                n+=copy(st.data[n:],line)
                if i==0 { st.data[n]='\\'; n+=1 }
                i+=1
            }
            st.data[n],st.data[n+1]='\\',0
            break
        }
        return true
    }
    if op!="infoResponse" do return false
    info,_:=cl.split_pair(body,"\n")
    if len(info)>1023 do return true
    // Dual-protocol servers advertise 68 here and negotiate 71 on connect.
    proto:=cl.field(info,"protocol")
    if proto!=get(p,"com_protocol") && (number(p,"com_legacyprotocol")<=0 || proto!=get(p,"com_legacyprotocol")) do return true
    elapsed:i32= -1
    for &request,i in b.pings {
        if request.used && request.address==from && request.elapsed==0 {
            elapsed=i32(max(1,p.wall-p.search.starts[i]))
            request.elapsed=elapsed
            copy(request.info[:1023],info)
            break
        }
    }
    if elapsed<0 {
        if p.wall>=p.search.lan_until do return true
        add_address(b,0,from)
    }
    for list in b.lists {
        for &row in list {
            if row.address!=from do continue
            c.replace(&row.name,cl.field(info,"hostname"))
            c.replace(&row.info,info)
            if elapsed>0 do row.ping=elapsed
        }
    }
    return true
}

browse :: proc(con:^c.Console,args:[]string)->core.Kind {
    p:=owner(con.host)
    b:=&p.modules.browser
    switch {
    case c.same(args[0],"localservers"):
        clear_list(b,0)
        p.search.lan_until=p.wall+3000
        ip.set_option(p.socket.handle,.Broadcast,true)
        for _ in 0..<2 {
            for port in 27960..<27964 do query(p,{ip.IP4_Address{255,255,255,255},port},"getinfo xxx")
        }
    case c.same(args[0],"globalservers"):
        if len(args)<3 do return .None
        index:=int(c.integer(args[1]))
        if index<0 || index>5 do return .None
        clear_list(b,2)
        p.search.masters={}
        extra:=strings.join(args[2:]," ")
        defer delete(extra)
        buf:[1024]byte
        for i in 1..=5 {
            if index!=0 && index!=i do continue
            name:=get(p,fmt.bprintf(buf[:],"sv_master%d",i))
            if name=="" do continue
            peer,ok:=resolve(name,27950)
            if !ok do continue
            p.search.masters[i-1]=peer
            p.search.master_until=p.wall+10000
            query(p,peer,fmt.bprintf(buf[:],"getservers %s",extra))
        }
    case c.same(args[0],"ping"):
        if len(args)>1 {
            if addr,ok:=resolve(args[1]); ok do ping(p,addr)
        }
    case c.same(args[0],"serverstatus"):
        addr:=p.client.peer
        if len(args)>1 do addr,_=resolve(args[1])
        if addr.address!=nil {
            p.search.statuses[0]={address=addr,sent=p.wall,print=true}
            query(p,addr,"getstatus")
        }
    }
    return .None
}
