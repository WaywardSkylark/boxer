// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:fmt"
import ip "core:net"
import "core:strings"
import c "../console"
import "../core"
import "../client"
import net "../net"
import "../vm"

Entry :: struct {
    address:net.Address,
    name,info:string,
    ping:i32,
    visible:bool,
}
Ping :: struct {
    address:net.Address,
    used:bool,
    elapsed:i32,
    info:[1024]byte,
}
Browser :: struct {
    lists:[4][dynamic]Entry,
    pings:[32]Ping,
    host:rawptr,
    update:proc(rawptr,^Browser,i32)->bool,
    status:proc(rawptr,string,[]byte)->bool,
    cache:proc(rawptr,^Browser,bool),
}

clear_browser :: proc(b:^Browser) {
    for list in b.lists {
        for entry in list {
            delete(entry.name)
            delete(entry.info)
        }
        delete(list)
    }
    b^={}
}

entry_at :: proc(b:^Browser,src,i:i32) -> ^Entry {
    if src<0 || src>=len(b.lists) || i<0 || int(i)>=len(b.lists[src]) do return nil
    return &b.lists[src][i]
}

compare_entries :: proc(left,right:^Entry,key:i32) -> i32 {
    if left==nil || right==nil do return 0
    a,b:=left.name,right.name
    switch key {
    case 0:
    case 1: a,b=client.field(left.info,"mapname"),client.field(right.info,"mapname")
    case 2,3:
        field:=key==2 ? "clients" : "gametype"
        return i32(clamp(i64(c.integer(client.field(left.info,field)))-i64(c.integer(client.field(right.info,field))),-1,1))
    case 4: return i32(clamp(i64(left.ping)-i64(right.ping),-1,1))
    case: return 0
    }
    for i in 0..<min(len(a),len(b)) {
        x,y:=a[i],b[i]
        if x>='a' && x<='z' do x-=32
        if y>='a' && y<='z' do y-=32
        if x!=y do return x<y ? -1 : 1
    }
    return i32(clamp(len(a)-len(b),-1,1))
}

// Use the local transport for the stock browser's network column.
net_type :: proc(addr:net.Address)->int {
    if _,ok:=addr.address.(ip.IP4_Address); ok do return 1
    if _,ok:=addr.address.(ip.IP6_Address); ok do return 2
    return 0
}

lan_call :: proc(h:^Modules,m:^vm.Module,a:[16]i32) -> (result:i32,err:core.Kind) {
    b:=&h.browser
    op,x,y,z:=a[0],a[1],a[2],a[3]
    buf:[64]byte
    e:=entry_at(b,x,y)
    valid:=x==0 || x==2 || x==3
    switch op {
    case 46:
        for p in b.pings {
            if p.used do result+=1
        }
    case 47:
        if x>=0 && x<len(b.pings) do b.pings[x]={}
    case 48,49:
        p:Ping
        if x>=0 && x<len(b.pings) do p=b.pings[x]
        if op==49 {
            info:=c.c_text(string(p.info[:]))
            if info=="" do return 0,put(m,y,z,"")
            tmp:[1040]byte
            return 0,put(m,y,z,fmt.bprintf(tmp[:],"\\nettype\\%d%s",net_type(p.address),info))
        }
        dst:=ptr(m,a[4],i32) or_return
        dst^=p.elapsed
        return 0,put(m,y,z,p.used ? net.format(p.address,buf[:]) : "")
    case 65: return valid ? i32(len(b.lists[x])) : 0,.None
    case 66,67:
        if e==nil do return 0,put(m,z,a[4],"")
        addr:=net.format(e.address,buf[:])
        if op==66 do return 0,put(m,z,a[4],addr)
        tmp:[4096]byte
        info:=fmt.bprintf(tmp[:],"\\hostname\\%s\\addr\\%s\\ping\\%d\\nettype\\%d%s",e.name,addr,e.ping,net_type(e.address),e.info)
        return 0,put(m,z,a[4],info)
    case 68,70:
        if valid {
            for &row,i in b.lists[x] {
                if op==70 { row.ping= -1 }
                else if y== -1 || int(y)==i { row.visible=z!=0 }
            }
        }
    case 69:
        return i32(valid && b.update!=nil && b.update(b.host,b,x)),.None
    case 71,72:
        if b.cache!=nil do b.cache(b.host,b,op==72)
    case 73,74:
        addr:=string_at(m,op==73 ? z : y) or_return
        if !valid do return -1,.None
        endpoint,ok:=net.resolve(addr)
        if !ok do return -1,.None
        list:=&b.lists[x]
        for row,i in list^ {
            if row.address!=endpoint do continue
            if op==74 {
                delete(row.name)
                delete(row.info)
                ordered_remove(list,i)
            }
            return 0,.None
        }
        if op==74 do return 0,.None
        name:=string_at(m,y) or_return
        if len(list^)>=(x==2 ? 4096 : 128) do return -1,.None
        append(list,Entry{address=endpoint,name=strings.clone(name[:min(len(name),31)]),visible=true,ping= -1})
        return 1,.None
    case 82:
        addr:string
        dst:[]byte
        if x!=0 do addr=string_at(m,x) or_return
        if y!=0 {
            dst=vm.span(m,y,int(z)) or_return
            if len(dst)>0 do dst[0]=0
        }
        return i32(b.status!=nil && b.status(b.host,addr,dst)),.None
    case 83: return e!=nil ? e.ping : -1,.None
    case 84: return i32(e!=nil && e.visible),.None
    case 85:
        n:=compare_entries(entry_at(b,x,a[4]),entry_at(b,x,a[5]),y)
        return z!=0 ? -n : n,.None
    }
    return result,.None
}
