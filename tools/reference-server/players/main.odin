// SPDX-License-Identifier: GPL-2.0-or-later
package main

import cl "../../../src/client"
import net "../../../src/net"
import "../../../src/files"
import "../../../src/server"
import cm "../../../src/world"
import "../../../src/core"
import c "../../../src/console"
import p "../../../src/protocol"
import "core:time"
import "core:fmt"
import "core:os"
import "core:math"
import "core:strings"
import "core:sys/posix"

Player :: struct {
    client: cl.Client,
    socket: net.Socket,
    index, target, forward: int,
    fire, paused: bool,
    last, generation: i32,
    next: int,
}

send :: proc(host: rawptr,to: net.Address,data: []byte) {
    pl := cast(^Player)host
    if !net.send(&pl.socket,to,data) { fmt.eprintln("send failed",pl.index,pl.socket.open,to,len(data)); os.exit(2) }
}

command :: proc(players: []Player,line: string,now: int) {
    argv: [16]string
    a := c.tokenize(line,argv[:])
    if len(a)<2 do return
    i := int(c.integer(a[0]))
    pl := &players[i]
    s := &pl.client
    switch a[1] {
    case "join":
        info: [512]byte
        name := fmt.bprintf(info[:],"\\name\\unit%d\\rate\\25000\\snaps\\20\\model\\sarge\\color1\\4\\color2\\5\\cl_anonymous\\0\\handicap\\100",i)
        pl.generation += 1
        peer := s.peer
        assert(cl.begin(s,peer,name,u16(13000+i),12345+i32(i)+pl.generation*100,now))
        pl.target,pl.fire,pl.paused,pl.last,pl.forward = -1,false,false,0,0
    case "leave": cl.disconnect(s,"left")
    case "pause": pl.paused = true
    case "cmd": assert(cl.queue(s,line[len(a[0])+5:]))
    case "flag": take_flag(s,a[2])
    case "move": pl.forward = int(c.integer(a[2]))
    case "fire":
        pl.target = int(c.integer(a[2]))
        pl.fire = pl.target != -1
    }
}

receive :: proc(pl: ^Player,from: net.Address,data: []byte,now: int) {
    s := &pl.client
    i := pl.index
    seq,state := s.server_seq,s.state
    ok := cl.packet(s,from,data,now)
    if s.state != state do fmt.printf("state %d %v\n",i,s.state)
    if s.reason.n != 0 {
        fmt.printf("reason %d %s\n",i,strings.trim_space(strings.trim_prefix(cl.text(&s.reason),"print")))
        s.reason.n = 0
    }
    if !ok do return
    for j := seq+1; j<=s.server_seq; j+=1 {
        text := cl.text(&s.incoming[j&63])
        if strings.has_prefix(text,"print ") || strings.has_prefix(text,"chat ") || strings.has_prefix(text,"map_restart") {
            fmt.printf("event %d %s\n",i,strings.trim_space(text))
        }
    }
    if s.state == .Primed && (state != .Primed || s.latest == nil) {
        map_name := cl.field(s.config[0],"mapname")
        path: [128]byte
        bsp := fmt.bprintf(path[:],"maps/%s.bsp",map_name)
        for file in ([]string{"vm/cgame.qvm","vm/ui.qvm",bsp}) {
            f,found := files.open(s.fs,file)
            assert(found)
            files.close(&f)
        }
        assert(cl.send_pure(s))
        fmt.printf("map %d %s %d\n",i,map_name,s.id)
    }
    if s.latest==nil || s.latest.seq==pl.last || s.state!=.Active do return
    snap := s.latest
    pl.last = snap.seq
    ps := &snap.ps
    fmt.printf("snap %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d\n",
        i,snap.seq,snap.time,s.id,s.number,s.seq,s.ack,s.server_seq,ps.pm_type,ps.stats[0],ps.persistant[0],
        ps.persistant[1],ps.persistant[3],ps.persistant[8],ps.ammo[2],i32(ps.origin.x),i32(ps.origin.y),i32(ps.origin.z),
        c.integer(s.config[5]),c.integer(s.config[6]),c.integer(s.config[7]),c.integer(s.config[8]),c.integer(s.config[23]),ps.persistant[14])
}

update :: proc(players: []Player,pl: ^Player,now: int) {
    s := &pl.client
    if s.state == .Offline do return
    cl.tick(s,now)
    buf: [16385]byte
    for {
        from,data,ok := net.receive(&pl.socket,buf[:])
        if !ok do break
        receive(pl,from,data,now)
    }
    if pl.paused || now<pl.next || s.state<.Connected do return
    pl.next = now+25
    if s.state>=.Primed {
        user := p.Command{serverTime=1,weapon=2,forwardmove=i8(pl.forward),buttons=i32(pl.fire)}
        if s.latest != nil {
            ps := &s.latest.ps
            user.serverTime = s.latest.time+25
            if pl.target>=0 {
                other := players[pl.target].client.latest
                if other!=nil {
                    d := other.ps.origin-ps.origin
                    d.z -= f32(ps.viewheight)-8
                    pitch := math.atan2(-d.z,math.sqrt(d.x*d.x+d.y*d.y))
                    yaw := math.atan2(d.y,d.x)
                    user.angles[0] = i32(pitch*f32(32768/math.PI))-ps.delta_angles[0]
                    user.angles[1] = i32(yaw*f32(32768/math.PI))-ps.delta_angles[1]
                }
            }
        }
        cl.push(s,user)
    }
    assert(cl.write_packet(s))
}

main :: proc() {
    peer,valid := net.parse("127.0.0.1",int(c.integer(os.args[2])))
    assert(valid)
    local := peer
    local.port = 0
    fs: files.System
    errors: core.Errors
    files.init(&fs,&errors,"")
    defer files.destroy(&fs)
    assert(files.add_game(&fs,os.args[1],"baseq3")==.None)
    players := make([]Player,int(c.integer(os.args[3])))
    defer delete(players)
    for &pl,i in players {
        assert(net.open(&pl.socket,local))
        pl.index = i
        pl.client.host,pl.client.send,pl.client.fs,pl.client.peer = &pl,send,&fs,peer
    }
    defer { for &pl in players do net.close(&pl.socket) }
    start := time.tick_now()
    line: [1024]byte
    used := 0
    fmt.println("ready")
    for {
        now := int(time.tick_since(start)/time.Millisecond)
        fd := posix.pollfd{events={.IN}}
        if posix.poll(&fd,1,0)>0 {
            buf: [4096]byte
            n := posix.read(0,raw_data(buf[:]),len(buf))
            if n<=0 do break
            for b in buf[:n] {
                if b=='\n' { command(players,string(line[:used]),now); used=0 }
                else { line[used]=b; used+=1 }
            }
        }
        for &pl in players do update(players,&pl,now)
        time.sleep(4*time.Millisecond)
    }
}

// Find the bases in the installed level, without saving map data in fixtures.
take_flag :: proc(s: ^cl.Client,color: string) {
    buf: [256]byte
    path := fmt.bprintf(buf[:],"maps/%s.bsp",cl.field(s.config[0],"mapname"))
    file,found := files.open(s.fs,path)
    assert(found)
    defer files.close(&file)
    data,err := files.read(s.fs,&file)
    assert(err==.None)
    defer delete(data)
    world: cm.World
    assert(cm.load(&world,data[:],s.fs.errors)==.None)
    defer cm.destroy(&world)
    rest := world.entities
    target := color=="red" ? "team_CTF_redflag" : "team_CTF_blueflag"
    for {
        token,ok := server.token(&rest)
        assert(ok && token=="{")
        kind,origin: string
        for {
            key,valid := server.token(&rest)
            assert(valid)
            if key=="}" do break
            value,exists := server.token(&rest)
            assert(exists)
            if key=="classname" do kind=value
            if key=="origin" do origin=value
        }
        if c.same(kind,target) {
            assert(origin!="" && cl.queue(s,fmt.bprintf(buf[:],"setviewpos %s 0",origin)))
            return
        }
    }
}
