// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:fmt"
import ip "core:net"
import p "../protocol"
import "../core"
import net "../net"
import c "../console"

send :: proc(s: ^Server, to: net.Address, data: []byte) {
    if s.send != nil && len(data) != 0 do s.send(s.host,to,data)
}

header :: proc(m: ^p.Message, cl: ^Client) {
    p.write_bits(m,cl.received,32)
    for seq := cl.ack+1; seq <= cl.sequence; seq += 1 {
        p.write_bits(m,5,8)
        p.write_bits(m,seq,32)
        p.write_string(m,cl.reliable[seq&63])
    }
}

gamestate :: proc(s: ^Server,cl: ^Client,m: ^p.Message) -> bool {
    header(m,cl)
    p.write_bits(m,2,8)
    p.write_bits(m,cl.sequence,32)
    for text,i in s.level.config {
        if text == "" do continue
        p.write_bits(m,3,8)
        p.write_bits(m,i32(i),16)
        p.write_string(m,text,true)
    }
    for &base in s.level.baseline {
        if base.number == 0 do continue
        p.write_bits(m,4,8)
        p.write_entity(m,nil,&base,true)
    }
    p.write_bits(m,8,8)
    p.write_bits(m,i32(cl.number),32)
    p.write_bits(m,s.level.feed,32)
    return p.write_bits(m,8,8)
}

snapshot :: proc(s: ^Server,cl: ^Client,m: ^p.Message,now,old: ^Snapshot) -> bool {
    header(m,cl)
    p.write_bits(m,7,8)
    p.write_bits(m,s.level.time+cl.old_time,32)
    p.write_bits(m,old != nil ? now.sequence-old.sequence : 0,8)
    flags := s.flags
    if cl.delayed do flags |= 1
    if cl.state != .Active do flags |= 2
    p.write_bits(m,flags,8)
    if now.area_count < 0 || now.area_count > len(now.areas) ||
       now.count < 0 || now.count > len(now.entities) { return false }
    p.write_bits(m,i32(now.area_count),8)
    p.write_data(m,now.areas[:now.area_count])
    p.write_player(m,old != nil ? &old.ps : nil,&now.ps)
    // A sorted merge emits updates, additions against baselines and removals.
    n := old == nil ? 0 : old.count
    i,j := 0,0
    for i < n || j < now.count {
        a := i < n ? old.entities[i].number : 1024
        b := j < now.count ? now.entities[j].number : 1024
        if j < now.count && (b < 0 || b >= 1023 || (j > 0 && now.entities[j-1].number >= b)) {
            return false
        }
        if a == b {
            p.write_entity(m,&old.entities[i],&now.entities[j])
            i += 1
            j += 1
        } else if b < a {
            p.write_entity(m,&s.level.baseline[b],&now.entities[j],true)
            j += 1
        } else {
            p.write_entity(m,&old.entities[i],nil)
            i += 1
        }
    }
    p.write_bits(m,1023,10)
    write_voice(cl,m)
    return p.write_bits(m,8,8)
}

// Only rate-limited peers retain a payload between frames. A channel has
// one outgoing sequence until its final (possibly empty) fragment.
cancel_fragments :: proc(cl:^Client) {
    if cl.fragments==nil do return
    delete(cl.fragments)
    cl.fragments=nil
    cl.channel.sent=0
    cl.channel.outgoing+=1
}

send_payload :: proc(s:^Server,cl:^Client,payload:[]byte) {
    buf:[p.MAX_PACKET]byte
    for {
        data,status:=p.transmit(&cl.channel,payload,buf[:])
        if status==.Rejected { cancel_fragments(cl); return }
        if s.observer.debug.packets!=0 do net.packet_log(s.observer,&cl.channel,data,true,status,cl.address)
        cl.last_size=len(data)
        send(s,cl.address,data)
        if status==.Complete {
            if cl.fragments!=nil {
                delete(cl.fragments)
                cl.fragments=nil
                cl.next_snapshot=max(cl.next_snapshot,s.now+rate_delay(s,cl))
            }
            return
        }
        if delay:=rate_delay(s,cl); delay>0 {
            if cl.fragments==nil {
                cl.fragments=make([]byte,len(payload))
                copy(cl.fragments,payload)
            }
            cl.fragment_due=s.now+delay
            return
        }
    }
}

transmit :: proc(s:^Server,cl:^Client,m:^p.Message) {
    payload:=m.data[:p.size(m)]
    if cl.channel.legacy {
        p.legacy_message(payload,4,cl.channel.challenge~cl.channel.outgoing,string(cl.last_line[:cl.line_length]))
    }
    send_payload(s,cl,payload)
}

prime :: proc(s: ^Server,cl: ^Client) -> core.Kind {
    data: [p.MAX_MESSAGE]byte
    m := p.Message{data=data[:]}
    if !gamestate(s,cl,&m) do return drop(s,cl,"Gamestate overflow")
    cancel_fragments(cl)
    cl.gamestate,cl.state,cl.pure = cl.channel.outgoing,.Primed,false
    cl.pending = {}
    transmit(s,cl,&m)
    return .None
}

send_snapshot :: proc(s: ^Server,cl: ^Client) -> core.Kind {
    if cl.bot {
        snap := &cl.history[0]
        snap^ = {}
        if s.view!=nil && cl.state==.Active do s.view(s,cl.number,snap) or_return
        return .None
    }
    seq := cl.channel.outgoing
    snap := &cl.history[seq&31]
    snap^ = Snapshot{sequence=seq,sent=s.now,ping= -1}
    if s.view != nil && cl.state == .Active do s.view(s,cl.number,snap) or_return
    old: ^Snapshot
    if cl.state == .Active && cl.delta > 0 && cl.delta < seq && seq-cl.delta < 29 {
        f := &cl.history[cl.delta&31]
        if f.sequence == cl.delta do old = f
    }
    buf: [p.MAX_MESSAGE]byte
    m := p.Message{data=buf[:]}
    if !snapshot(s,cl,&m,snap,old) do return drop(s,cl,"Snapshot overflow")
    transmit(s,cl,&m)
    // The in-process host can receive updated command acknowledgements
    // between simulation ticks. UDP clients still observe their snaps interval.
    if cl.address.address==nil {
        cl.next_snapshot,cl.delayed=s.now,false
        return .None
    }
    interval:=cl.interval
    delay:=rate_delay(s,cl)
    cl.delayed=delay>interval
    cl.next_snapshot=s.now+max(delay,interval)
    return .None
}

drop :: proc(s: ^Server,cl: ^Client,reason: string,expire := false) -> core.Kind {
    if cl.state < .Connected || cl.dropping do return .None
    cl.dropping = true
    defer cl.dropping = false
    cl.last_packet = s.now
    for &ch in s.challenges {
        if ch.address == cl.address && ch.token == cl.channel.challenge do ch = {}
    }
    // Discard unacknowledged commands only on the departing channel. Keep
    // it primed through the game callback so it sees the same ordering.
    cl.sequence,cl.gamestate = cl.ack,-1
    notice_buf,final_buf: [1024]byte
    notice := fmt.bprintf(notice_buf[:],"print \"%s^7 %s\n\"",cl.name,reason)
    // A nested VM call can overwrite the guest string holding the reason.
    final := fmt.bprintf(final_buf[:],"disconnect \"%s\"",reason)
    command(s,-1,notice) or_return
    _,err := invoke(s,.Disconnect,cl.number)
    if err != .None do return err
    if cl.bot { free_bot(s,cl.number); return .None }
    queue(cl,final)
    cancel_fragments(cl)
    cl.download={}
    cl.state = .Zombie
    population_changed(s,false)
    delete(cl.userinfo)
    cl.userinfo,cl.name = "",""
    if expire do return .None
    cl.next_snapshot = s.now+1000
    return send_snapshot(s,cl)
}

frame :: proc(s: ^Server,msec: int) -> core.Kind {
    next_frame(s,msec)
    c.execute(&s.console) or_return
    return advance(s,msec)
}

advance :: proc(s: ^Server,msec: int) -> core.Kind {
    if s.engine.errors.pending != .None do return s.engine.errors.pending
    if msec < 0 do return bad(s,"negative server frame time")
    if msec > CLOCK_LIMIT-s.now || s.clock > CLOCK_LIMIT || s.serial > CLOCK_LIMIT do return roll_clock(s)
    tick:=frame_msec(s)
    s.level.residual += msec
    if s.level.restart_at != 0 && s.level.time >= s.level.restart_at {
        s.level.restart_at = 0
        c.add(&s.console,"map_restart 0\n")
        return .None
    }
    sync_info(s) or_return
    bot_frame(s,s.level.residual) or_return
    for s.level.residual >= tick {
        s.level.residual -= tick
        if tick > CLOCK_LIMIT-s.now do return roll_clock(s)
        s.now += tick
        s.level.time += i32(tick)
        _,err := invoke(s,.Frame,int(s.level.time))
        if err != .None do return err
    }
    for &cl in s.clients {
        if cl.state == .Free do continue
        if cl.bot {
            if cl.state==.Active do send_snapshot(s,&cl) or_return
            continue
        }
        age := s.now-cl.last_packet
        if cl.state == .Zombie {
            if age > 1000*number(s,"sv_zombietime") { release_client(&cl); continue }
        } else if age > 1000*number(s,"sv_timeout") {
            cl.timeouts += 1
            if cl.timeouts > 5 {
                drop(s,&cl,"timed out",true) or_return
                release_client(&cl)
                continue
            }
        } else { cl.timeouts = 0 }
        if cl.fragments!=nil {
            if s.now>=cl.next_snapshot do cl.delayed=true
            if s.now>=cl.fragment_due do send_payload(s,&cl,cl.fragments)
            continue
        }
        if cl.download.pak!=nil { send_download(s,&cl); continue }
        if cl.state != .Connected && s.now >= cl.next_snapshot do send_snapshot(s,&cl) or_return
    }
    return .None
}

// Apply the byte budget to the last datagram, including its UDP/IP headers.
rate_delay :: proc(s:^Server,cl:^Client)->int {
    if cl.address.address==nil || (number(s,"sv_lanForceRate")!=0 && net.local_address(cl.address)) do return 0
    rate:=max(1000,cl.rate)
    if high:=number(s,"sv_maxRate"); high!=0 do rate=min(rate,max(high,1000))
    if low:=number(s,"sv_minRate"); low!=0 do rate=max(rate,max(low,1000))
    _,v6:=cl.address.address.(ip.IP6_Address)
    header:=v6 ? 48 : 28
    return (cl.last_size+header)*1000/rate
}
