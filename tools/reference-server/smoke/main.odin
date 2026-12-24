// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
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
    snapshots,deltas: int,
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
        op = get(&m,8)
    }
    if op == 2 {
        cl.reliable = get(&m,32)
        for {
            tag := get(&m,8)
            if tag == 8 do break
            if tag == 3 {
                index := get(&m,16)
                v,ok := p.read_string(&m,text[:])
                assert(ok && index < 1024)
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
        user := p.Command{serverTime=srv.level.time,forwardmove=32,weapon=2}
        p.write_command(&m,key,{},user)
    }
    assert(p.write_bits(&m,5,8))
    wire,status := p.transmit(&cl.channel,buf[:p.size(&m)],packet[:])
    assert(status == .Complete)
    return s.packet(srv,cl.address,wire)
}

run :: proc(e: ^core.Engine,root: string) -> core.Kind {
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
    s.begin_level(srv,"arena",17,fs.feed) or_return
    g := new(s.Game)
    defer free(g)
    world := s.World{
        entities=`{ "classname" "worldspawn" } { "classname" "info_player_deathmatch" "origin" "0 0 64" }`}
    defer s.stop_game(srv)
    s.start_game(srv,g,world,1234) or_return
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
    write(srv,cl,"",false) or_return
    assert(cl.primed && cl.id == 17 && cl.feed == fs.feed)
    cg,found := files.pak_for(&fs,"vm/cgame.qvm")
    ui,ui_found := files.pak_for(&fs,"vm/ui.qvm")
    assert(found && ui_found)
    pure := fmt.bprintf(text[:],"cp %d %d %d @ %d %d",cl.id,cg.pure,ui.pure,cg.pure,cl.feed~cg.pure~1)
    write(srv,cl,pure,true) or_return
    assert(srv.clients[0].state == .Active)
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
    return s.stop_game(srv)
}

main :: proc() {
    if len(os.args) != 2 do os.exit(2)
    e: core.Engine
    err := run(&e,os.args[1])
    if err != .None do fmt.eprintln(string(e.errors.message[:e.errors.length]))
    core.destroy(&e)
    if err != .None do os.exit(1)
}
