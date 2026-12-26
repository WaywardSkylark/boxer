// SPDX-License-Identifier: GPL-2.0-or-later
package server

import ip "core:net"
import c "../console"
import net "../net"

MASTER_NAMES :: [5]string{"sv_master1","sv_master2","sv_master3","sv_master4","sv_master5"}
HEARTBEAT_MSEC :: 300_000
MASTER_DNS_MSEC :: 86_400_000

Master :: struct {
    peer: net.Address,
    changes: i32,
    refresh: int,
}

heartbeat :: proc(s:^Server,force:=false) {
    if !s.engine.dedicated || number(s,"dedicated")!=2 || (!force && s.now<s.next_heartbeat) do return
    s.next_heartbeat=s.now+HEARTBEAT_MSEC
    bind,ok:=net.parse(value(s,"net_ip"))
    address,v4:=bind.address.(ip.IP4_Address)
    if !ok || !v4 || address[0]==127 {
        if !s.bind_warned {
            c.say(&s.console,"Public listing needs a reachable IPv4 address. Use +set net_ip 0.0.0.0 to listen on all interfaces.\n")
            s.bind_warned=true
        }
        return
    }
    buf:[64]byte
    legacy:=c.same(value(s,"com_gamename"),"Quake3Arena")
    packet:=net.packet(buf[:],legacy ? "heartbeat QuakeArena-1\n" : "heartbeat DarkPlaces\n")
    for name,i in MASTER_NAMES {
        v:=c.find(&s.console,name)
        if v==nil || v.value=="" do continue
        master:=&s.masters[i]
        if master.changes!=v.changes || s.now>=master.refresh {
            master.changes,master.refresh=v.changes,s.now+MASTER_DNS_MSEC
            peer,resolved:=net.resolve(v.value,27950)
            if _,ipv4:=peer.address.(ip.IP4_Address); !resolved || !ipv4 {
                master.peer={}
                c.say(&s.console,"Cannot resolve IPv4 master %s.\n",v.value)
                continue
            }
            master.peer=peer
        }
        if master.peer.address!=nil do send(s,master.peer,packet)
    }
}

population_changed :: proc(s:^Server,joined:bool) {
    count:=0
    for &cl in s.clients {
        if cl.state>=.Connected do count+=1
    }
    if (joined && (count==1 || count==len(s.clients))) || (!joined && count==0) do s.next_heartbeat=0
}
