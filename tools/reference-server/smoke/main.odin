// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:math"
import cm "../../../src/world"
import "../../../src/core"
import "../../../src/files"
import c "../../../src/console"
import s "../../../src/server"
import p "../../../src/protocol"
import net "../../../src/net"

Client :: struct {
    address: net.Address,
    channel: p.Channel,
    assembly: [p.MAX_MESSAGE]byte,
    id, feed, reliable, sent, key: i32,
    challenge: i32,
    connected,primed: bool,
    snapshots,deltas,states,restarts: int,
    move: i8,
    yaw: i32,
    map_name: [64]byte,
    ps: p.Player,
    baseline,entities: [1024]p.Entity,
    present: [1024]bool,
}

get :: proc(m: ^p.Message,n: int) -> i32 {
    v,ok := p.read_bits(m,n)
    assert(ok)
    return v
}

receive :: proc(host: rawptr,to: net.Address,data: []byte) {
    cl := cast(^Client)host
    if net.connectionless(data) {
        argv: [4]string
        args := c.tokenize(string(data[4:]),argv[:])
        assert(len(args) >= 2)
        if args[0] == "challengeResponse" {
            assert(len(args) == 4 && args[2] == "42" && args[3] == "71")
            cl.challenge = c.integer(args[1])
        } else {
            assert(args[0] == "connectResponse" && c.integer(args[1]) == cl.challenge)
            cl.connected = true
        }
        return
    }
    payload,status := p.receive(&cl.channel,data)
    if status == .More do return
    assert(status == .Complete)
    m := p.Message{data=payload}
    assert(get(&m,32) == cl.sent)
    text: [8192]byte
    op := get(&m,8)
    for op == 5 {
        seq := get(&m,32)
        cmd,ok := p.read_string(&m,text[:])
        assert(ok && seq == cl.reliable+1)
        cl.reliable,cl.key = seq,p.hash_key(cmd,32)
        argv: [4]string
        args := c.tokenize(cmd,argv[:])
        if len(args)>0 && args[0]=="map_restart" do cl.restarts += 1
        if len(args)==3 && args[0]=="cs" && args[1]=="1" {
            cl.id = c.integer(s.field(args[2],"sv_serverid"))
        }
        op = get(&m,8)
    }
    if op == 2 {
        cl.states += 1
        cl.baseline,cl.present,cl.ps,cl.map_name = {},{},{},{}
        cl.reliable = get(&m,32)
        for {
            tag := get(&m,8)
            if tag == 8 do break
            if tag == 3 {
                index := get(&m,16)
                v,ok := p.read_string(&m,text[:])
                assert(ok && index < 1024)
                if index == 0 do copy(cl.map_name[:],s.field(v,"mapname"))
                if index == 1 do cl.id = c.integer(s.field(v,"sv_serverid"))
            } else {
                assert(tag == 4)
                id := get(&m,10)
                ent,ok := p.read_entity(&m,nil,id)
                assert(ok)
                cl.baseline[id] = ent
            }
        }
        assert(get(&m,32) == 0)
        cl.feed = get(&m,32)
        cl.primed = true
    } else {
        assert(op == 7)
        get(&m,32)
        delta := get(&m,8)
        get(&m,8)
        count := get(&m,8)
        for _ in 0..<count do get(&m,8)
        if delta == 0 { cl.present = {} } else { cl.deltas += 1 }
        ps,ok := p.read_player(&m,delta == 0 ? nil : &cl.ps)
        assert(ok)
        cl.ps = ps
        for {
            id := get(&m,10)
            if id == 1023 do break
            ent,valid := p.read_entity(&m,cl.present[id] ? &cl.entities[id] : &cl.baseline[id],id)
            assert(valid)
            cl.entities[id],cl.present[id] = ent,ent.number != 1023
        }
        cl.snapshots += 1
    }
    assert(get(&m,8) == 8 && p.size(&m) == len(payload))
}

write :: proc(srv: ^s.Server,cl: ^Client,cmd: string,move: bool) -> core.Kind {
    buf,packet: [p.MAX_PACKET]byte
    m := p.Message{data=buf[:]}
    p.write_bits(&m,cl.id,32)
    p.write_bits(&m,cl.channel.incoming,32)
    p.write_bits(&m,cl.reliable,32)
    if cmd != "" {
        cl.sent += 1
        p.write_bits(&m,4,8)
        p.write_bits(&m,cl.sent,32)
        p.write_string(&m,cmd)
    }
    if move {
        p.write_bits(&m,cl.snapshots == 0 ? 3 : 2,8)
        p.write_bits(&m,1,8)
        key := cl.feed ~ cl.channel.incoming ~ cl.key
        user := p.Command{serverTime=srv.level.time,forwardmove=cl.move,weapon=2}
        user.angles[1] = cl.yaw-cl.ps.delta_angles[1]
        p.write_command(&m,key,{},user)
    }
    assert(p.write_bits(&m,5,8))
    wire,status := p.transmit(&cl.channel,buf[:p.size(&m)],packet[:])
    assert(status == .Complete)
    return s.packet(srv,cl.address,wire)
}

run :: proc(e: ^core.Engine,root: string,real: bool) -> core.Kind {
    core.start(e,16<<20) or_return
    fs: files.System
    files.init(&fs,&e.errors,"",731)
    defer files.destroy(&fs)
    files.add_game(&fs,root,"baseq3") or_return
    srv := new(s.Server)
    defer free(srv)
    s.init(srv,e,&fs,4) or_return
    defer s.destroy(srv)
    cl := new(Client)
    defer free(cl)
    srv.host,srv.send = cl,receive
    _,err := c.set(&srv.console,"g_log","",.Engine)
    if err != .None do return err
    defer s.shutdown(srv)
    if real {
        s.dedicated(srv) or_return
        c.execute_line(&srv.console,"map q3dm17") or_return
        if srv.program == nil do return core.raise_error(&e.errors,.Drop,"missing test map")
    } else {
        cl.move = 32
        s.begin_level(srv,"arena",17,fs.feed) or_return
        g := new(s.Game)
        srv.program = g
        world := s.World{
            entities=`{ "classname" "worldspawn" } { "classname" "info_player_deathmatch" "origin" "0 0 64" }`}
        s.start_game(srv,g,world,1234) or_return
    }
    connect(srv,cl) or_return
    if real {
        ticks(srv,cl,3) or_return
        srv.now = s.CLOCK_LIMIT-1
        srv.clients[0].next_snapshot = srv.now+50
        srv.clients[0].last_packet = srv.now
        srv.limits.outbound.burst = 10
        srv.limits.outbound.last = srv.now
        s.step(srv,nil,50) or_return
        assert(srv.game == nil && srv.now == 0 && srv.clock == 0 && srv.serial == 0)
        assert(srv.clients[0].state == .Free && srv.clients[0].last_packet == 0 && srv.clients[0].next_snapshot == 0)
        assert(srv.limits.outbound.burst == 0 && srv.challenges[0].token == 0)
        s.step(srv,nil,10) or_return
        assert(srv.game != nil && srv.level.id == 10 && srv.program.seed == 10)
        cl^ = {}
        connect(srv,cl) or_return
        return exercise_map(srv,cl)
    }
    start := srv.level.time
    for i in 0..<12000 {
        s.frame(srv,50) or_return
        write(srv,cl,"",true) or_return
        assert(srv.clients[0].state == .Active)
    }
    assert(srv.level.time-start == 600000 && cl.snapshots > 0 && cl.deltas > 0)
    assert(srv.clients[0].last.serverTime == srv.level.time)
    write(srv,cl,"disconnect",false) or_return
    assert(srv.clients[0].state == .Zombie)
    s.frame(srv,2100) or_return
    assert(srv.clients[0].state == .Free)
    fmt.printf("session\t12000\t600000 %d %d\n",cl.snapshots,cl.deltas)
    return .None
}

main :: proc() {
    if len(os.args) != 2 && len(os.args) != 3 do os.exit(2)
    e: core.Engine
    err := run(&e,os.args[1],len(os.args)==3)
    if err != .None do fmt.eprintln(string(e.errors.message[:e.errors.length]))
    core.destroy(&e)
    if err != .None do os.exit(1)
}

join :: proc(srv: ^s.Server,cl: ^Client) -> core.Kind {
    text: [1024]byte
    cl.primed = false
    write(srv,cl,"",false) or_return
    assert(cl.primed && cl.id == srv.level.id && cl.feed == srv.fs.feed)
    cg,found := files.pak_for(srv.fs,"vm/cgame.qvm")
    ui,ui_found := files.pak_for(srv.fs,"vm/ui.qvm")
    assert(found && ui_found)
    pure := fmt.bprintf(text[:],"cp %d %d %d @ %d %d",cl.id,cg.pure,ui.pure,cg.pure,cl.feed~cg.pure~1)
    write(srv,cl,pure,true) or_return
    assert(srv.clients[0].state == .Active)
    return .None
}

ticks :: proc(srv: ^s.Server,cl: ^Client,count: int) -> core.Kind {
    for _ in 0..<count {
        s.frame(srv,50) or_return
        write(srv,cl,"",true) or_return
        assert(srv.clients[0].state == .Active)
    }
    return .None
}

// Choose a level route from the spawn to a vertical surface. Probe the BSP
// directly, then check the independent result of movement through qagame.
route :: proc(w: ^cm.World,p: s.Vec) -> (yaw: i32,dir: s.Vec,distance: f32) {
    hull := cm.Bounds{{-15,-15,-24},{15,15,32}}
    for i in 0..<64 {
        a := f32(i)*f32(math.PI/32)
        v := s.Vec{math.cos(a),math.sin(a),0}
        hit := cm.trace(w,p,p+v*900,hull,0,0x10001)
        length := hit.fraction*900
        if hit.fraction == 1 || length < 32 || abs(hit.plane.normal[2]) > 0.01 do continue
        if v[0]*hit.plane.normal[0]+v[1]*hit.plane.normal[1] > -0.999 do continue
        high := p+s.Vec{0,0,20}
        if cm.trace(w,high,high+v*(length+4),hull,0,0x10001).fraction == 1 do continue
        level := true
        for d: f32 = 0; d<length; d+=8 {
            here := p+v*d
            if cm.trace(w,here,here-s.Vec{0,0,2},hull,0,0x10001).fraction == 1 {
                level = false
                break
            }
        }
        if level && (distance == 0 || length < distance) {
            yaw,dir,distance = i32(i*1024),v,length
        }
    }
    return
}

exercise_map :: proc(srv: ^s.Server,cl: ^Client) -> core.Kind {
    assert(c.c_text(string(cl.map_name[:])) == "q3dm17")
    ticks(srv,cl,30) or_return
    assert(cl.ps.groundEntityNum == 1022 && cl.ps.velocity[2] == 0)
    start := cl.ps.origin
    yaw,dir,distance := route(&srv.bsp,start)
    assert(distance > 0)
    cl.move,cl.yaw = 100,yaw
    ticks(srv,cl,30+int(distance/10)) or_return
    delta := cl.ps.origin-start
    walked := dir[0]*delta[0]+dir[1]*delta[1]
    assert(walked > 16 && abs(walked-distance) < 3)
    stopped := cl.ps.origin
    ticks(srv,cl,10) or_return
    drift := cl.ps.origin-stopped
    assert(abs(dir[0]*drift[0]+dir[1]*drift[1]) < 1)
    cl.move = 0
    id,feed := cl.id,cl.feed
    memory := raw_data(srv.program.module.memory)
    c.execute_line(&srv.console,"map_restart 1") or_return
    assert(srv.level.restart_at != 0)
    ticks(srv,cl,26) or_return
    assert(cl.restarts == 1 && cl.id > id && cl.id == srv.level.id && cl.feed == feed)
    assert(cl.states == 1 && raw_data(srv.program.module.memory) == memory)
    id = cl.id
    c.execute_line(&srv.console,"map q3dm1") or_return
    assert(srv.clients[0].state == .Connected)
    join(srv,cl) or_return
    ticks(srv,cl,20) or_return
    assert(cl.states == 2 && cl.id > id && c.c_text(string(cl.map_name[:])) == "q3dm1")
    write(srv,cl,"disconnect",false) or_return
    assert(srv.clients[0].state == .Zombie)
    s.frame(srv,2100) or_return
    assert(srv.clients[0].state == .Free)
    fmt.printf("maps\t%d\t%d %d\n",cl.states,cl.restarts,cl.snapshots)
    return .None
}

connect :: proc(srv: ^s.Server,cl: ^Client) -> core.Kind {
    cl.address,_ = net.parse("127.0.0.1:29121")
    buf: [1400]byte
    s.packet(srv,cl.address,net.packet(buf[:],"getchallenge 42 Quake3Arena")) or_return
    assert(cl.challenge != 0)
    text: [1024]byte
    info := fmt.bprintf(text[:],`"\protocol\71\challenge\%d\qport\27\name\unit\rate\90000\snaps\20\model\default\color1\1\color2\2\handicap\100\cl_predictItems\1\cg_predictItems\1\cl_anonymous\0\sex\male\team_model\default\team_headmodel\default\headmodel\default\cl_guid\00000000000000000000000000000000"`,cl.challenge)
    tree: p.Adaptive
    net.packet(buf[:],"connect ")
    tail,ok := p.compress(&tree,transmute([]byte)info,buf[12:])
    assert(ok)
    s.packet(srv,cl.address,buf[:12+len(tail)]) or_return
    assert(cl.connected)
    cl.channel = p.Channel{client=true,qport=27,outgoing=1,challenge=cl.challenge,storage=cl.assembly[:]}
    join(srv,cl) or_return
    return .None
}
