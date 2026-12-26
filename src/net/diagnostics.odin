// SPDX-License-Identifier: GPL-2.0-or-later
package network

import c "../console"
import p "../protocol"

packet_log :: proc(con:^c.Console,ch:^p.Channel,data:[]byte,sending:bool,status:p.Status,peer:Address) {
    if len(data)<4 do return
    m:=p.Message{data=data,oob=true}
    raw,_:=p.read_bits(&m,32)
    seq:=raw&0x7fffffff
    if con.debug.packets!=0 {
        side:=ch.client ? "client" : "server"
        direction:=sending ? "send" : "recv"
        if raw<0 {
            if ch.client==sending do p.read_bits(&m,16)
            if !ch.legacy do p.read_bits(&m,32)
            start,_:=p.read_bits(&m,16)
            n,_:=p.read_bits(&m,16)
            if !m.failed do c.say(con,"%s %s %4d : s=%d fragment=%d,%d\n",side,direction,len(data),seq,start,n)
        } else if sending {
            c.say(con,"%s send %4d : s=%d ack=%d\n",side,len(data),seq,ch.incoming)
        } else {
            c.say(con,"%s recv %4d : s=%d\n",side,len(data),seq)
        }
    }
    if sending do return
    buf:[96]byte
    if status==.Rejected {
        if seq<=ch.incoming { c.say(con,"%s:Out of order packet %d at %d\n",format(peer,buf[:]),seq,ch.incoming) }
        else if raw<0 do c.say(con,"%s:Dropped a message fragment\n",format(peer,buf[:]))
    } else if status==.Complete && ch.dropped>0 {
        c.say(con,"%s:Dropped %d packets at %d\n",format(peer,buf[:]),ch.dropped,seq)
    }
}
