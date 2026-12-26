// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "../core"
import "../files"
import net "../net"
import p "../protocol"
import c "../console"

Incoming :: struct {
    id, message, ack, received: i32,
    strings: [64][1024]byte,
    lines: [64]string,
    count, moves: int,
    delta: bool,
    cmds: [32]p.Command,
    spoken: bool,
    voice: p.Voice,
}

@(private)
read :: proc(m: ^p.Message,n: int) -> i32 {
    x,_ := p.read_bits(m,n)
    return x
}

// Decode the entire packet before accepting acknowledgments or invoking game code.
decode :: proc(s: ^Server,cl: ^Client,data: []byte,input: ^Incoming) -> bool {
    m := p.Message{data=data}
    input.id = read(&m,32)
    input.message = read(&m,32)
    input.ack = read(&m,32)
    input.received = cl.received
    if m.failed || input.message < 0 || input.message >= cl.channel.outgoing ||
       input.ack < cl.ack || input.ack > cl.sequence || cl.sequence-input.ack >= 64 { return false }
    if cl.channel.legacy {
        p.legacy_message(data,12,cl.channel.challenge~input.id~input.message,cl.reliable[input.ack&63])
    }
    op := read(&m,8)
    for op == 4 {
        if input.count >= 64 do return false
        seq := read(&m,32)
        line,ok := p.read_string(&m,input.strings[input.count][:1023])
        if !ok || seq <= 0 || seq > input.received+1 do return false
        if seq > input.received {
            input.received = seq
            input.lines[input.count] = line
            input.count += 1
        }
        op = read(&m,8)
    }
    // Voice in Speex comes from old clients and is skipped.
    if op == 6 {
        p.read_voice(&m,&input.voice,true)
        op = read(&m,8)
    }
    if op == 7 {
        input.spoken = p.read_voice(&m,&input.voice,true)
        op = read(&m,8)
    }
    if op == 2 || op == 3 {
        input.delta = op == 2
        input.moves = int(read(&m,8))
        if input.moves < 1 || input.moves > 32 do return false
        key := s.level.feed ~ input.message ~ p.hash_key(cl.reliable[input.ack&63],32)
        last: p.Command
        for &cmd in input.cmds[:input.moves] {
            cmd,_ = p.read_command(&m,key,last)
            if m.failed do return false
            last = cmd
        }
        op = read(&m,8)
    }
    return op == 5 && !m.failed && p.size(&m) == len(data)
}

client_command :: proc(s: ^Server,cl: ^Client,line: string) -> core.Kind {
    argv: [1024]string
    args := c.tokenize(line,argv[:])
    if len(args) == 0 do return .None
    switch args[0] {
    case "disconnect": return drop(s,cl,"disconnected")
    case "userinfo":
        if len(args) != 2 || !userinfo(s,cl,args[1]) do return drop(s,cl,"Invalid userinfo")
        _,err := invoke(s,.Userinfo,cl.number)
        return err
    case "vdr": cl.pure = false
    case "cp":
        if number(s,"sv_pure") == 0 do return .None
        if len(args) < 6 || args[4] != "@" || s.fs == nil do return drop(s,cl,"Invalid pure response")
        sums: [1024]i32
        for v,i in args[5:len(args)-1] do sums[i] = c.integer(v)
        result := files.check_client(s.fs,s.level.first_id,c.integer(args[1]),c.integer(args[2]),
                                     c.integer(args[3]),sums[:len(args)-6],c.integer(args[len(args)-1]))
        if result == .Reject do return drop(s,cl,"Cannot validate pure client!")
        if result == .Accept do cl.pure = true
    case "voip": voice_command(cl,args)
    case "download","stopdl","nextdl": return download_command(s,cl,args)
    case "donedl":
        if cl.state==.Primed { cl.download={}; return prime(s,cl) }
    case:
        // Team selection can arrive after the gamestate but before the first move.
        if cl.state != .Active && cl.state != .Primed do return .None
        if cl.address.address != nil && s.now < cl.next_command && number(s,"sv_floodProtect") != 0 do return .None
        cl.next_command = s.now+1000
        before := s.args
        s.args = args
        defer s.args = before
        _,err := invoke(s,.Command,cl.number)
        return err
    }
    return .None
}

execute :: proc(s: ^Server,cl: ^Client,input: ^Incoming) -> core.Kind {
    cl.last_packet = s.now
    cl.message,cl.ack = input.message,input.ack
    if input.id != s.level.id || cl.state == .Connected {
        if input.id >= s.level.first_id && input.id < s.level.id do return .None
        if cl.state != .Active && input.message > cl.gamestate do return prime(s,cl)
        return .None
    }
    cl.old_time = 0
    for line in input.lines[:input.count] {
        cl.received += 1
        if cl.channel.legacy do cl.line_length=copy(cl.last_line[:],line)
        client_command(s,cl,line) or_return
        if cl.state == .Zombie do return .None
    }
    if input.spoken do relay_voice(s,cl,&input.voice)
    if cl.download.pak!=nil do return .None
    if input.moves == 0 do return .None
    cl.delta = input.delta ? cl.message : -1
    f := &cl.history[cl.message&31]
    if f.sequence == cl.message && f.ping < 0 {
        f.ping = s.now-f.sent
        total,n := 0,0
        for &snap in cl.history {
            if snap.sequence > 0 && snap.ping >= 0 { total += snap.ping; n += 1 }
        }
        cl.ping = i32(min(999,total/max(1,n)))
    }
    if number(s,"sv_pure") != 0 && !cl.pure do return .None
    if cl.state == .Primed {
        cl.last = input.cmds[0]
        enter_world(s,cl) or_return
    }
    for cmd in input.cmds[:input.moves] {
        if cl.state != .Active do break
        if cmd.serverTime <= cl.last.serverTime || cmd.serverTime > input.cmds[input.moves-1].serverTime do continue
        cl.last = cmd
        _,err := invoke(s,.Think,cl.number)
        if err != .None do return err
    }
    return .None
}

packet :: proc(s: ^Server, from: net.Address, data: []byte) -> core.Kind {
    if s.engine.errors.pending != .None do return s.engine.errors.pending
    if net.connectionless(data) do return query(s,from,data)
    if len(data) < 6 do return .None
    qport := u16(data[4]) | u16(data[5])<<8
    for &cl in s.clients {
        if cl.bot || cl.state < .Connected || cl.address.address != from.address || cl.channel.qport != qport do continue
        chan := cl.channel
        payload,status := p.receive(&chan,data)
        log:=s.observer
        if log.debug.packets!=0 || log.debug.drop!=0 do net.packet_log(log,&chan,data,false,status,from)
        if status == .More do cl.channel = chan
        if status != .Complete do return .None
        input: Incoming
        if !decode(s,&cl,payload,&input) do return .None
        if log.debug.loss!=0 && chan.dropped>0 do c.say(log,"client %d: lost %d packets at %d\n",cl.number,chan.dropped,chan.incoming)
        cl.address.port = from.port
        cl.channel = chan
        return execute(s,&cl,&input)
    }
    return .None
}

// Bound the work between frames even if the socket stays readable.
poll :: proc(s: ^Server,socket: ^net.Socket) -> core.Kind {
    buf: [p.MAX_MESSAGE+1]byte
    for _ in 0..<64 {
        from,data,ok := net.receive(socket,buf[:])
        if !ok do break
        packet(s,from,data) or_return
        if s.quit || number(s,"sv_running")==0 do break
    }
    return .None
}

enter_world :: proc(s: ^Server,cl: ^Client) -> core.Kind {
    cl.state,cl.delta,cl.next_snapshot = .Active,-1,0
    for changed,i in cl.pending {
        if changed do config_command(s,cl,i) or_return
        if cl.state != .Active do return .None
    }
    cl.pending = {}
    _,err := invoke(s,.Begin,cl.number)
    if err != .None do return err
    return .None
}
