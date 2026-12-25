// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import ct "core:c"
import ip "core:net"
import "core:os"
import "core:strings"
import cl "../client"
import c "../console"
import "../core"
import "../files"
import sh "../shell"

// servercache.dat is an array dump in the native serverInfo_t layout.
// netadr_t ends with an unsigned long, 32 bits on Windows and 64 on LP64.
Cached :: struct {
    kind:i32,
    ip4:ip.IP4_Address,
    ip6:[16]byte,
    port:u16be,
    scope:ct.ulong,
    name:[80]byte,
    level,game:[32]byte,
    net_type,game_type,clients,capacity,min_ping,max_ping,ping,visible,pb,humans,password:i32,
}
when ODIN_OS==.Windows { #assert(size_of(Cached)==220) } else { #assert(size_of(Cached)==232) }

cache :: proc(host:rawptr,b:^sh.Browser,save:bool) {
    p:=cast(^Program)host
    size::(4096+128)*size_of(Cached)
    if p.fs.home=="" do return
    data:[]byte
    if save {
        data=make([]byte,12+size)
    } else {
        clear_list(b,2)
        clear_list(b,3)
        path:=strings.concatenate({p.fs.home,"/servercache.dat"})
        defer delete(path)
        if !files.disk_path(path,len(p.fs.home),.Regular) do return
        f,err:=os.open(path)
        if err!=nil do return
        defer os.close(f)
        data=make([]byte,12+size)
        n,e:=os.read(f,data)
        if e!=nil || n!=len(data) { delete(data); return }
    }
    defer delete(data)
    header:=cast(^[3]i32)raw_data(data)
    if save { header^={i32(len(b.lists[2])),i32(len(b.lists[3])),size} }
    if header[2]!=size || header[0]<0 || header[1]<0 || header[0]>4096 || header[1]>128 do return
    for src in 2..=3 {
        for i in 0..<int(header[src-2]) {
            offset:=12+(i+(src==3 ? 4096 : 0))*size_of(Cached)
            bytes:=data[offset:offset+size_of(Cached)]
            item:Cached
            raw:=(cast(^[size_of(Cached)]byte)&item)[:]
            if save {
                row:=b.lists[src][i]
                addr,ok:=row.address.address.(ip.IP4_Address)
                if !ok do continue
                item.kind,item.ip4,item.port=4,addr,u16be(row.address.port)
                copy(item.name[:79],row.name)
                copy(item.level[:31],cl.field(row.info,"mapname"))
                copy(item.game[:31],cl.field(row.info,"game"))
                item.game_type=c.integer(cl.field(row.info,"gametype"))
                item.clients=c.integer(cl.field(row.info,"clients"))
                item.capacity=c.integer(cl.field(row.info,"sv_maxclients"))
                item.humans=c.integer(cl.field(row.info,"g_humanplayers"))
                item.password=c.integer(cl.field(row.info,"g_needpass"))
                item.ping,item.visible,item.net_type=row.ping,i32(row.visible),1
                copy(bytes,raw)
            } else {
                copy(raw,bytes)
                if item.kind!=4 || item.port==0 do continue
                buf:[512]byte
                info:=fmt.bprintf(buf[:],"\\mapname\\%s\\game\\%s\\gametype\\%d\\clients\\%d\\sv_maxclients\\%d\\g_humanplayers\\%d\\g_needpass\\%d",
                    c.c_text(string(item.level[:])),c.c_text(string(item.game[:])),item.game_type,item.clients,item.capacity,item.humans,item.password)
                append(&b.lists[src],sh.Entry{address={item.ip4,int(item.port)},name=strings.clone(c.c_text(string(item.name[:]))),
                    info=strings.clone(info),ping=item.ping,visible=item.visible!=0})
            }
        }
    }
    if save && !files.try_write_home(&p.fs,"servercache.dat",data) {
        c.say(&p.shell.console,"Could not save servercache.dat\n")
    }
}

save_config :: proc(p:^Program)->core.Kind {
    con:=&p.shell.console
    // Never autosave over a profile skipped at startup. Explicit writeconfig still works.
    if p.safe_start || con.modified&c.ARCHIVE==0 || p.fs.home=="" do return .None
    // Retry on a new change, not every frame while the disk is unavailable.
    con.modified &~= c.ARCHIVE
    return write_config(p,files.PROFILE_NAME)
}
