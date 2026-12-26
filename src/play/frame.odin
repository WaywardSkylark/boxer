// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package play

import "core:fmt"
import "core:time"
import cl "../client"
import c "../console"
import "../core"
import net "../net"
import "../protocol"
import "../sound"
import sv "../server"
import sh "../shell"

Clock :: struct {
    delta,time,last,base,seq:i32,
    active,extra,skipped:bool,
}

adjust :: proc(t:^Clock,snap,now:i32,scale:f32) {
    delta:=snap-now
    diff:=abs(i64(delta)-i64(t.delta))
    if diff>500 {
        t.delta,t.time=delta,snap
    } else if diff>100 {
        t.delta=i32((i64(t.delta)+i64(delta))>>1)
    } else if scale==0 || scale==1 {
        t.delta+=t.extra ? -2 : 1
        t.extra=false
    }
}

set_time :: proc(p:^Program)->core.Kind {
    x,t,now:=&p.client,&p.clock,i32(p.real)
    if x.state<.Primed do return .None
    if x.playback && !t.active {
        if !t.skipped { t.skipped=true; return .None }
        demo_message(p) or_return
    }
    snap:=x.latest
    if x.state!=.Active || snap==nil do return .None
    if !t.active {
        if action:=c.find(&p.shell.console,"activeAction"); action!=nil && action.value!="" {
            c.add_value(&p.shell.console,action)
            c.set(&p.shell.console,"activeAction","",.Engine) or_return
        }
        t.active=true
        t.delta,t.time,t.base,t.seq=snap.time-now,snap.time,snap.time,snap.seq
    } else if snap.time<t.last do return fail(p,"Server time went backwards")
    t.last=snap.time
    if !x.playback || number(p,"cl_freezeDemo")==0 {
        t.time=max(t.time,now+t.delta-i32(clamp(number(p,"cl_timeNudge"),-30,30)))
        if now+t.delta>=snap.time-5 do t.extra=true
    }
    if t.seq!=snap.seq && !x.playback {
        adjust(t,snap.time,now,sh.value(&p.shell,"timescale"))
        t.seq=snap.seq
    }
    if x.playback {
        p.played+=1
        if number(p,"timedemo")!=0 {
            sample_demo(&p.benchmark)
            t.time=t.base+i32(p.benchmark.frames)*50
        }
        for x.playback && x.latest!=nil && t.time>=x.latest.time do demo_message(p) or_return
    }
    return .None
}

send_client :: proc(host:rawptr,to:net.Address,data:[]byte) {
    p:=cast(^Program)host
    if !net.connectionless(data) {
        p.packets+=1
        if p.trace!=nil do p.trace(p,data)
    }
    if to.address==nil { net.enqueue(&p.to_server,data) }
    else { net.send(&p.socket,to,data) }
}
send_server :: proc(host:rawptr,to:net.Address,data:[]byte) {
    p:=cast(^Program)host
    when BENCH {
        if to.address==nil && !net.connectionless(data) do frame_record.bytes+=len(data)
    }
    if to.address==nil { net.enqueue(&p.to_client,data) }
    else { net.send(&p.socket,to,data) }
}

transmit :: proc(p:^Program)->core.Kind {
    x:=&p.client
    p.sent[x.channel.outgoing&31]={i32(p.real),x.cmds[x.cmd_num&63].serverTime}
    if !cl.write_packet(x,number(p,"cl_packetdup"),number(p,"cl_nodelta")!=0) do return fail(p,"Client packet overflow")
    p.last_send=p.real
    return .None
}

local_address :: net.local_address

send_commands :: proc(p:^Program,ms:int)->core.Kind {
    x,s:=&p.client,&p.shell
    if x.playback do return .None
    if x.state>=.Connected {
        pause:=c.find(&s.console,"cl_paused")
        paused:=pause.integer!=0 || pause.modified
        if !paused && s.console.modified&c.USERINFO!=0 {
            s.console.modified &~= c.USERINFO
            info:=c.info(&s.console,c.USERINFO)
            defer delete(info)
            buf:[1100]byte
            if !cl.queue(x,fmt.bprintf(buf[:],"userinfo \"%s\"",info)) do return fail(p,"Userinfo overflow")
        }
        if p.fullscreen!=0 || (paused && number(p,"sv_paused")!=0) {
            x.strikes=0
        } else {
            cl.tick(x,p.real)
            if x.state==.Offline do return .None
        }
        if paused && number(p,"sv_paused")!=0 && p.server.game!=nil do return .None
        if p.downloads.busy {
            if p.real-p.last_send>=100 do transmit(p) or_return
            return .None
        }
        if x.state>=.Primed {
            if x.latest!=nil do s.delta_pitch=x.latest.ps.delta_angles[0]
            if axis:=s.console.debug.move; axis==1 || axis==2 {
                before:=s.angles[2-axis]
                cl.push(x,sh.create_command(s,i32(p.wall),i32(ms),p.clock.time))
                sample(&p.monitor,abs(s.angles[2-axis]-before))
            } else {
                cl.push(x,sh.create_command(s,i32(p.wall),i32(ms),p.clock.time))
            }
        } else if p.real-p.last_send<1000 do return .None
        if x.peer.address==nil || (number(p,"cl_lanForcePackets")!=0 && local_address(x.peer)) ||
           p.real-p.last_send>=1000/clamp(number(p,"cl_maxpackets"),15,125) { transmit(p) or_return }
        else if s.console.debug.send!=0 do c.say(&s.console,". ")
    } else if x.state!=.Offline && p.real>=x.retry do p.modules.connect_count+=1
    return .None
}

receive :: proc(p:^Program,from:net.Address,data:[]byte)->core.Kind {
    x:=&p.client
    gen,old:=x.generation,x.latest
    if cl.packet(x,from,data,p.real) && !net.connectionless(data) {
        c.find(&p.shell.console,"cl_paused").modified=false
    }
    if x.state==.Offline && !p.shell.disconnected do return fail(p,cl.text(&x.reason))
    if gen!=x.generation do received_gamestate(p) or_return
    if p.downloads.busy do download_progress(p) or_return
    if x.latest!=nil && old!=x.latest {
        ping:i32=999
        for i in 1..=32 {
            sent:=p.sent[(int(x.channel.outgoing)-i)&31]
            if sent.command<=x.latest.ps.commandTime { ping=i32(p.real)-sent.time; break }
        }
        sh.received_snapshot(&p.modules,x.latest,ping)
    }
    return .None
}

udp_events :: proc(p:^Program)->core.Kind {
    buf:[protocol.MAX_MESSAGE+1]byte
    for _ in 0..<64 {
        from,data,ok:=net.receive(&p.socket,buf[:])
        if !ok do break
        if rcon_reply(p,from,data) do continue
        if browser_reply(p,from,data) do continue
        if p.server.game!=nil { sv.packet(&p.server,from,data) or_return }
        else { receive(p,from,data) or_return }
    }
    return .None
}

events :: proc(p:^Program)->core.Kind {
    if p.events!=nil do p.events(p) or_return
    if local_game(p) do return c.execute(&p.shell.console)
    udp_events(p) or_return
    buf:[protocol.MAX_MESSAGE+1]byte
    for {
        data,ok:=net.dequeue(&p.to_client,buf[:])
        if !ok do break
        if rcon_reply(p,{},data) do continue
        receive(p,{},data) or_return
    }
    for {
        data,ok:=net.dequeue(&p.to_server,buf[:])
        if !ok do break
        if p.server.game!=nil do sv.packet(&p.server,{},data) or_return
    }
    return c.execute(&p.shell.console)
}

// The UI requests pause. Only a local player alone with bots can grant it.
pause_local :: proc(p:^Program)->(bool,core.Kind) {
    paused:=p.server.game!=nil && p.client.state==.Active && p.client.peer.address==nil &&
            number(p,"cl_paused")!=0
    if paused {
        humans:=0
        for &cl in p.server.clients {
            if cl.state>=.Connected && !cl.bot do humans+=1
        }
        paused=humans==1
    }
    if paused!=(number(p,"sv_paused")!=0) {
        _,err:=c.set(&p.shell.console,"sv_paused",paused ? "1" : "0",.Engine)
        return paused,err
    }
    return paused,.None
}

update :: proc(p:^Program,elapsed:int)->core.Kind {
    s,x:=&p.shell,&p.client
    m,d:=&p.monitor,&s.console.debug
    m.timed=d.speeds!=0
    if m.timed {
        m.started=time.tick_now()
        m.events,m.server,m.renderer=0,0,0
    }
    save_config(p) or_return
    p.wall+=elapsed
    when FRAME_RECORD>0 do mark(.Other)
    if m.timed do m.stamp=time.tick_now()
    events(p) or_return
    if m.timed do m.events+=time.tick_since(m.stamp)
    when FRAME_RECORD>0 do mark(.Events)
    if p.quit do return .None
    if local_game(p) do return own_frame(p,elapsed)
    ms:=sv.simulation_msec(&s.console,elapsed,p.server.game!=nil ? 200 : 5000)
    when FRAME_RECORD>0 do mark(.Other)
    // The Team Arena UI requests shutdown when it opens the result page.
    // Keep its VM, registered assets and menu stack across the disconnect.
    if number(p,"sv_killserver")!=0 {
        c.set(&s.console,"sv_killserver","0",.Engine) or_return
        if p.server.game!=nil {
            leave(p,true) or_return
            s.disconnected=true
            c.set(&s.console,"ui_singlePlayerActive","0",.Engine) or_return
        }
    }
    paused:=pause_local(p) or_return
    sv.collision_settings(&p.modules.collision,&s.console)
    if m.timed do m.stamp=time.tick_now()
    if !paused do sv.step(&p.server,nil,ms) or_return
    if m.timed do m.server=time.tick_since(m.stamp)
    when FRAME_RECORD>0 do mark(.Server)
    if m.timed do m.stamp=time.tick_now()
    events(p) or_return
    if m.timed do m.events+=time.tick_since(m.stamp)
    when FRAME_RECORD>0 do mark(.Events)
    if p.quit do return .None
    // Run queued commands first. Between chained movies fullscreen is
    // zero until the next cinematic command has claimed its decoder.
    if d:=p.display; d!=nil && d.resize_at!=0 && p.wall>=d.resize_at && p.fullscreen==0 {
        d.resize_at=0
        c.execute_line(&s.console,"vid_restart") or_return
    }
    if p.need_cd && p.modules.ui.started {
        p.need_cd=false
        sh.invoke(&p.modules.ui.image,7,3) or_return
    } else if p.fullscreen==0 && x.state==.Offline && s.catcher&2==0 && p.server.game==nil && p.modules.ui.started {
        stop_music(&p.audio)
        sound.stop_all(&p.audio.mixer)
        sh.invoke(&p.modules.ui.image,7,1) or_return
    }
    p.real+=ms
    s.realtime=i32(p.real)
    x.timeout=int(clamp(sh.value(s,"cl_timeout"),0,86400)*1000)
    if p.downloads.busy do download_progress(p) or_return
    talk(p) or_return
    send_commands(p,ms) or_return
    if x.state<.Connected do cl.tick(x,p.real)
    if x.state==.Offline && !s.disconnected do return fail(p,cl.text(&x.reason))
    // Menu animations keep real time. Exclude the pause from game time
    // and the local connection timeout, including the first resumed frame.
    if paused {
        p.clock.delta-=i32(ms)
        x.last+=ms
    } else {
        set_time(p) or_return
    }
    when FRAME_RECORD>0 do mark(.Other)
    if d.timegraph!=0 do sample(m,f32(elapsed)*0.25)
    screen(p) or_return
    when FRAME_RECORD>0 do mark(.Draw)
    pump(p)
    if p.fullscreen!=0 && advance_movie(p,p.fullscreen-1)==2 do end_movie(p) or_return
    animate_console(p,ms)
    if d.trace!=0 do sv.report_traces(&s.console,&p.modules.collision,&p.server.bsp)
    if m.timed do speed_report(p)
    p.frames+=1
    return .None
}

frame :: proc(p:^Program,elapsed:int)->core.Kind {
    return finish_frame(p,update(p,elapsed))
}

finish_frame :: proc(p:^Program,err:core.Kind)->core.Kind {
    e:=&p.engine
    if p.local.errors.pending!=.None do e=&p.local
    if err==.None && e.errors.pending==.None do return .None
    if e.errors.pending==.None do core.raise_error(&e.errors,err,"Frame error")
    msg:=string(e.errors.message[:e.errors.length])
    c.say(&p.shell.console,"ERROR: %s\n",msg)
    leave(p)
    kind:=core.finish_frame(e,p.wall)
    if kind==.Fatal do return .Fatal
    if kind==.Need_CD {
        p.need_cd=true
        return menu(p,false)
    }
    c.set(&p.shell.console,"com_errorMessage",msg,.Engine) or_return
    return menu(p)
}

// SCR_DrawScreenField uses the UI's fullscreen flag independently of the
// key catcher. A connecting UI also needs a refresh before its overlay.
screen :: proc(p:^Program)->core.Kind {
    h,s,x:=&p.modules,&p.shell,&p.client
    begin_frame(p) or_return
    if !h.ui.started do return .None
    ui:=&h.ui.image
    full:=sh.invoke_frame(ui,6) or_return
    if p.fullscreen!=0 {
        draw_movie(p,p.fullscreen-1) or_return
    } else if full==0 {
        if h.cg.started {
            when FRAME_RECORD>0 do mark(.Draw)
            when BENCH do sh.picture_time=0
            sh.invoke_frame(&h.cg.image,3,p.clock.time,0,i32(x.playback)) or_return
            when FRAME_RECORD>0 do mark(.Cgame)
            when BENCH do frame_record.current[.Cgame]-=sh.picture_time
        }
        if x.state!=.Offline && x.state<.Active {
            sh.invoke_frame(ui,5,s.realtime) or_return
            sh.invoke_frame(ui,9,i32(x.state==.Primed)) or_return
        }
    }
    if s.catcher&2!=0 do sh.invoke_frame(ui,5,s.realtime) or_return
    if p.monitor.timed {
        start:=time.tick_now()
        present(p) or_return
        p.monitor.renderer=time.tick_since(start)
        return .None
    }
    return present(p)
}
