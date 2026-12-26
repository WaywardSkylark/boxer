// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:testing"
import "core:strings"
import "core:fmt"
import "../core"
import net "../net"
import p "../protocol"
import c "../console"

@(private)
Capture :: struct {
    data: [p.MAX_MESSAGE]byte,
    n,count: int,
}
@(private)
capture :: proc(host: rawptr, to: net.Address, data: []byte) {
    cap := cast(^Capture)host
    cap.n = copy(cap.data[:],data)
    cap.count += 1
}

@(test)
lifecycle :: proc(t: ^testing.T) {
    e: core.Engine
    s := new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,2) == .None)
    defer destroy(s)
    cap: Capture
    s.send,s.host = capture,&cap
    _,err := c.set(&s.console,"sv_pure","0",.Engine)
    testing.expect(t,err == .None && begin_level(s,"arena",123,25) == .None)
    s.level.loading = false
    from,_ := net.parse("127.0.0.1:29000")
    buf: [1400]byte
    testing.expect(t,packet(s,from,net.packet(buf[:],"getchallenge 5 Quake3Arena")) == .None)
    token := s.challenges[0].token
    testing.expect(t,token != 0 && string(net.challenge_reply(buf[:],token,5)) == string(cap.data[:cap.n]))
    text: [512]byte
    info := fmt.bprintf(text[:],"\\protocol\\71\\challenge\\%d\\qport\\7\\name\\unit",token)
    testing.expect(t,connect(s,from,info) == .None)
    cl := &s.clients[0]
    testing.expect(t,cl.state == .Connected && cl.name == "unit" && cap.count == 2)
    testing.expect(t,connect(s,from,info) == .None && cap.count == 2)
    testing.expect(t,prime(s,cl) == .None && cl.state == .Primed)
    testing.expect(t,set_config(s,9,"changed") == .None && cl.pending[9])
    remote := p.Channel{client=true,outgoing=1,challenge=token,qport=7}
    data: [1400]byte
    m := p.Message{data=data[:]}
    p.write_bits(&m,123,32)
    p.write_bits(&m,1,32)
    p.write_bits(&m,0,32)
    p.write_bits(&m,4,8)
    p.write_bits(&m,1,32)
    p.write_string(&m,"userinfo \"\\name\\new\"")
    p.write_bits(&m,3,8)
    p.write_bits(&m,1,8)
    p.write_command(&m,25~1,{},p.Command{serverTime=50})
    p.write_bits(&m,5,8)
    d,status := p.transmit(&remote,data[:p.size(&m)],buf[:])
    testing.expect(t,status == .Complete)
    for i in 0..<len(d) {
        testing.expect(t,packet(s,from,d[:i]) == .None && cl.received == 0 && cl.channel.incoming == 0)
    }
    d[6] ~= 1
    testing.expect(t,packet(s,from,d) == .None && cl.state == .Primed)
    d[6] ~= 1
    testing.expect(t,packet(s,from,d) == .None && cl.state == .Active)
    testing.expect(t,cl.name == "new" && cl.received == 1 && cl.sequence == 1 && cl.last.serverTime == 50)
    testing.expect(t,packet(s,from,d) == .None && cl.sequence == 1)
    // Skip sequence 2, then deliver it after 3. Neither its address nor
    // its commands can replace those of the last accepted packet.
    late_buf: [1400]byte
    late,_ := p.transmit(&remote,data[:p.size(&m)],late_buf[:])
    current,_ := p.transmit(&remote,data[:p.size(&m)],buf[:])
    testing.expect(t,packet(s,from,current) == .None && cl.channel.incoming == 3)
    stale := from
    stale.port += 1
    testing.expect(t,packet(s,stale,late) == .None && cl.address == from && cl.channel.incoming == 3)
    testing.expect(t,frame(s,99) == .None && s.now == 50 && s.level.residual == 49)
    testing.expect(t,frame(s,1) == .None && s.now == 100)
    _,err = c.set(&s.console,"sv_timeout","1",.Engine)
    testing.expect(t,err == .None)
    for _ in 0..<27 do testing.expect(t,frame(s,50) == .None)
    testing.expect(t,cl.state == .Free)
    testing.expect(t,connect(s,from,info) == .None && cl.state == .Free)
    fresh := issue(s,from)
    info = fmt.bprintf(text[:],"\\protocol\\71\\challenge\\%d\\qport\\7\\name\\again",fresh)
    testing.expect(t,connect(s,from,info) == .None && cl.state == .Connected && cl.name == "again")
}

@(test)
remote_console :: proc(t: ^testing.T) {
    e: core.Engine
    s := new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,1) == .None)
    defer destroy(s)
    cap: Capture
    s.send,s.host = capture,&cap
    _,err := c.set(&s.console,"rconPassword","fixture",.Engine)
    testing.expect(t,err == .None)
    from,_ := net.parse("127.0.0.1:29000")
    buf: [512]byte
    testing.expect(t,packet(s,from,net.packet(buf[:],"rcon wrong set sv_hostname bad")) == .None)
    testing.expect(t,value(s,"sv_hostname") != "bad" && string(cap.data[4:cap.n]) == "print\nBad rconpassword.\n")
    testing.expect(t,packet(s,from,net.packet(buf[:],"rcon fixture set sv_hostname good")) == .None)
    testing.expect(t,value(s,"sv_hostname") == "good")
    // Remote text cannot open a listen server's microphone.
    c.get(&s.console,"secret","0",c.PROTECTED)
    c.get(&s.console,"dedicated","0",0)
    for want in ([]string{"0","1"}) {
        c.set(&s.console,"dedicated",want,.Engine)
        s.now += 1000
        testing.expect(t,packet(s,from,net.packet(buf[:],"rcon fixture secret 1")) == .None && value(s,"secret") == want)
    }
}

@(test)
map_commands :: proc(t: ^testing.T) {
    e: core.Engine
    s := new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,4) == .None)
    defer destroy(s)
    testing.expect(t,dedicated(s) == .None)
    testing.expect(t,begin_level(s,"arena",17,25) == .None)
    defer shutdown(s)
    s.program = new(Game)
    s.level.time = 250
    s.frame_number = 1
    con := &s.console
    testing.expect(t,c.execute_line(con,"map_restart") == .None)
    testing.expect(t,s.level.restart_at == 5250 && s.level.config[5] == "5250")
    testing.expect(t,c.execute_line(con,"map_restart 0") == .None && s.level.restart_at == 5250)
    s.level.time = 5250
    testing.expect(t,advance(s,0) == .None && string(con.queue[:con.used]) == "map_restart 0\n")
    con.used = 0
    cl := &s.clients[2]
    cl.state,cl.number,cl.gamestate = .Primed,2,1
    cl.channel.storage = cl.assembly[:]
    s.level.id = 101
    stale := Incoming{id=18,message=3}
    testing.expect(t,execute(s,cl,&stale) == .None && cl.gamestate == 1)
    testing.expect(t,c.execute_line(con,"set sv_maxclients 1") == .None && number(s,"sv_maxclients") == 4)
    testing.expect(t,apply_settings(s) == .None && len(s.clients) == 3)
    cl = &s.clients[2]
    testing.expect(t,cl.state == .Primed && raw_data(cl.channel.storage) == &cl.assembly[0])
    cl.state = .Connected
    testing.expect(t,begin_level(s,"next",111,3) == .None && cl.old_time == 5250 && s.level.first_id == 111)
    release_client(cl)
    testing.expect(t,c.execute_line(con,"killserver") == .None && s.program == nil)
}

@(test)
clock_rollover :: proc(t: ^testing.T) {
    e: core.Engine
    s := new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,1) == .None)
    defer destroy(s)
    testing.expect(t,dedicated(s) == .None)
    s.clock = CLOCK_LIMIT-1
    testing.expect(t,step(s,nil,20) == .None && s.clock == 0 && s.console.used == 0)
    testing.expect(t,begin_level(s,"arena",10,25) == .None)
    s.clock,s.serial = CLOCK_LIMIT-1,CLOCK_LIMIT-1
    s.now = 500
    s.limits.bad_password.last = 500
    s.challenges[0].token = 42
    // The wall clock can reach the limit before simulation time.
    s.clock += 50
    testing.expect(t,advance(s,50) == .None)
    testing.expect(t,s.now == 0 && s.serial == 0 && s.clock == 0)
    testing.expect(t,s.limits.bad_password.last == 0 && s.challenges[0].token == 0)
    testing.expect(t,string(s.console.queue[:s.console.used]) == "map \"arena\"\n")
}

@(test)
departure_order :: proc(t: ^testing.T) {
    e: core.Engine
    s := new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,2) == .None)
    defer destroy(s)
    for &cl,i in s.clients {
        cl.number,cl.state = i,.Active
        cl.history = make([]Snapshot,32)
        cl.channel.outgoing = 1
        queue(&cl,"pending")
    }
    s.event = proc(s: ^Server,event: Event,n: int) -> (result: i32,err: core.Kind) {
        if event != .Disconnect do return 0,.None
        drop(s,&s.clients[n],"nested") or_return
        return 0,command(s,-1,"game callback")
    }
    left,peer := &s.clients[0],&s.clients[1]
    left.name = "^2unit"
    testing.expect(t,drop(s,left,"was kicked") == .None)
    line := "print \"^2unit^7 was kicked\n\""
    testing.expect(t,left.state == .Zombie && left.sequence == 3 && left.reliable[1] == line)
    testing.expect(t,left.reliable[2] == "game callback" && left.reliable[3] == "disconnect \"was kicked\"")
    testing.expect(t,peer.sequence == 3 && peer.reliable[1] == "pending")
    testing.expect(t,peer.reliable[2] == line && peer.reliable[3] == "game callback")
}

@(test)
bot_clock :: proc(t: ^testing.T) {
    e: core.Engine
    s := new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,2)==.None)
    defer destroy(s)
    testing.expect(t,dedicated(s)==.None)
    s.bots = new(Bot_Server)
    defer { free(s.bots); s.bots=nil }
    s.bots.ready = true
    stamp := -1
    s.host = &stamp
    s.event = proc(s: ^Server,kind: Event,n: int) -> (i32,core.Kind) {
        if kind==.Bot_Frame do (cast(^int)s.host)^ = n
        return 0,.None
    }
    s.level.time = 1000
    testing.expect(t,advance(s,8)==.None && stamp==1000)
    _,err := c.set(&s.console,"dedicated","0",.Engine)
    testing.expect(t,err==.None)
    testing.expect(t,advance(s,8)==.None && stamp==1016)
    testing.expect(t,advance(s,40)==.None && stamp==1056)
    testing.expect(t,advance(s,8)==.None && stamp==1064)
    testing.expect(t,bot_frame(s)==.None && stamp==1050)
}

@(test)
protected_roots :: proc(t:^testing.T) {
    e: core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,1)
    defer destroy(s)
    dedicated(s)
    for key in ([]string{"fs_basepath","fs_homepath"}) {
        c.set(&s.console,key,"startup",.Engine)
        _,err:=c.set(&s.console,key,"guest",.Restricted)
        testing.expect(t,err==.Drop && value(s,key)=="startup")
        e.errors={}
    }
}

@(test)
public_players :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,3)
    defer destroy(s)
    cap:Capture
    s.send,s.host=capture,&cap
    c.set(&s.console,"sv_privateClients","1",.Engine)
    for &cl,i in s.clients {
        cl.state=.Active
        cl.history=make([]Snapshot,32)
        cl.bot=i!=0
    }
    buf:[256]byte
    for n in 0..<2 {
        query(s,{},net.packet(buf[:],"getinfo test"))
        wire:=string(cap.data[:cap.n])
        info:=wire[strings.index_byte(wire,10)+1:]
        testing.expect(t,field(info,"clients")=="2" && c.integer(field(info,"g_humanplayers"))==i32(n))
        s.clients[2].bot=false
    }
}

@(test)
delivery_limits :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,1)
    defer destroy(s)
    cl:=&s.clients[0]
    cl.state=.Active
    cl.history=make([]Snapshot,32)
    cl.rate,cl.interval=1000,50
    cl.sequence=1
    cl.channel.outgoing=1
    cl.reliable[1]=strings.repeat("x",800)
    for host,i in ([]string{"localhost","192.168.1.8","192.168.1.8","203.0.113.1","203.0.113.1"}) {
        cl.address,_=net.parse(host)
        if i==2 do c.set(&s.console,"sv_lanForceRate","0",.Engine)
        if i==3 do c.set(&s.console,"sv_minRate","90000",.Engine)
        if i==4 {
            c.set(&s.console,"sv_minRate","0",.Engine)
            c.set(&s.console,"sv_maxRate","1000",.Engine)
            cl.rate=90000
        }
        testing.expect(t,send_snapshot(s,cl)==.None)
        testing.expect(t,(cl.next_snapshot>50)==(i==2 || i==4))
    }
    client_command(s,cl,"userinfo \"\\snaps\\100\"")
    testing.expect(t,cl.interval==50)
}

@(test)
tick_deadline :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,1)
    defer destroy(s)
    s.game=s
    defer s.game=nil
    s.level.residual=47
    testing.expect(t,wait_msec(s,1)==2 && wait_msec(s,4)==0)
    c.set(&s.console,"sv_fps","40",.Engine)
    s.level.residual=0
    testing.expect(t,wait_msec(s,0)==25)
    c.add(&s.console,"wait 20\nstatus\n")
    c.execute(&s.console)
    testing.expect(t,wait_msec(s,0)==25)
}

@(test)
lost_connect_reply :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,1)==.None)
    defer destroy(s)
    cap:Capture
    s.host,s.send=&cap,capture
    s.event=proc(s:^Server,k:Event,n:int)->(i32,core.Kind) {
        if k==.Connect do s.serial+=1
        return 0,.None
    }
    addr,_:=net.parse("127.0.0.1:29000")
    token:=issue(s,addr)
    buf,reply:[128]byte
    info:=fmt.bprintf(buf[:],"\\protocol\\71\\challenge\\%d\\qport\\7\\name\\unit",token)
    testing.expect(t,connect(s,addr,info)==.None)
    joins:=s.serial
    s.now+=3100
    testing.expect(t,connect(s,addr,info)==.None && cap.count==2 && s.serial==joins)
    testing.expect(t,string(cap.data[:cap.n])==string(net.connect_reply(reply[:],token)))
    testing.expect(t,connect(s,addr,info)==.None && cap.count==2)
    s.now+=3100
    s.clients[0].state=.Primed
    testing.expect(t,connect(s,addr,info)==.None && s.clients[0].state==.Primed)
    testing.expect(t,string(cap.data[:cap.n])!=string(net.connect_reply(reply[:],token)))
}

@(test)
local_commands :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,1)==.None)
    defer destroy(s)
    s.event=proc(s:^Server,k:Event,n:int)->(i32,core.Kind) {
        if k==.Command do s.serial+=1
        return 0,.None
    }
    // Only the in-process player is exempt, including on a listen server.
    for host,i in ([]string{"localhost","127.0.0.1:29999"}) {
        addr,_:=net.parse(host)
        cl:=&s.clients[0]
        cl^=Client{state=.Active,address=addr}
        s.serial=0
        testing.expect(t,client_command(s,cl,"say hello")==.None)
        s.now+=200
        testing.expect(t,client_command(s,cl,"team red")==.None)
        testing.expect(t,s.serial==2-i32(i))
        s.now+=1000
        testing.expect(t,client_command(s,cl,"team blue")==.None && s.serial==3-i32(i))
    }
}

@(test)
fragment_pacing :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,1)==.None)
    defer destroy(s)
    cap:Capture
    s.host,s.send=&cap,capture
    cl:=&s.clients[0]
    cl.address,_=net.parse("203.0.113.1")
    cl.state,cl.channel.outgoing,cl.rate=.Primed,1,3000
    data:[2*p.FRAGMENT]byte
    data[p.FRAGMENT]=42
    m:=p.Message{data=data[:],bit=len(data)*8,oob=true}
    transmit(s,cl,&m)
    testing.expect(t,cap.count==1 && cap.n==1312 && cl.fragment_due==446)
    data[p.FRAGMENT]=0
    testing.expect(t,advance(s,400)==.None && cap.count==1)
    testing.expect(t,advance(s,50)==.None && cap.count==2 && cap.data[12]==42)
    testing.expect(t,advance(s,450)==.None && cap.count==3 && cap.n==12)
    testing.expect(t,cl.channel.outgoing==2 && cl.fragments==nil && cl.next_snapshot==913)
    transmit(s,cl,&m)
    cancel_fragments(cl)
    testing.expect(t,cl.channel.outgoing==3 && cl.channel.sent==0 && cl.fragments==nil)
    cl.address={}
    transmit(s,cl,&m)
    testing.expect(t,cap.count==7 && cl.channel.outgoing==4 && cl.fragments==nil)
}

@(test)
lan_ping_limits :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,2)==.None)
    defer destroy(s)
    c.set(&s.console,"sv_minPing","80",.Engine)
    c.set(&s.console,"sv_maxPing","100",.Engine)
    for host,i in ([]string{"203.0.113.1","203.0.113.2","127.0.0.1","192.168.1.2"}) {
        addr,_:=net.parse(host)
        buf:[128]byte
        info:=fmt.bprintf(buf[:],"\\protocol\\71\\challenge\\%d\\qport\\7\\name\\unit",issue(s,addr))
        if i%2==1 do s.now+=110
        testing.expect(t,connect(s,addr,info)==.None)
        if i<2 { testing.expect(t,s.clients[0].state==.Free) }
        else { testing.expect(t,s.clients[i-2].state==.Connected) }
    }
}

@(test)
only_host_can_reclaim_bot_arena :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,2)==.None)
    defer destroy(s)
    a,b:=&s.clients[0],&s.clients[1]
    addr,_:=net.parse("127.0.0.1")
    a.state,a.address=.Active,addr
    b.state,b.bot,b.number=.Active,true,1
    host:="\\protocol\\71\\qport\\8\\name\\host"
    testing.expect(t,connect(s,{},host)==.None && b.bot && a.state==.Active)
    a.bot=true
    buf:[128]byte
    info:=fmt.bprintf(buf[:],"\\protocol\\71\\challenge\\%d\\qport\\7\\name\\unit",issue(s,addr))
    testing.expect(t,connect(s,addr,info)==.None && a.bot && b.bot)
    testing.expect(t,connect(s,{},host)==.None && a.bot && !b.bot && b.state==.Connected)
}

@(test)
local_snapshot_cadence :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,2)==.None)
    defer destroy(s)
    for &cl in s.clients {
        cl.state=.Active
        cl.history=make([]Snapshot,32)
        cl.interval,cl.rate=50,25000
        cl.channel.outgoing=1
    }
    s.clients[1].address,_=net.parse("192.168.1.8")
    for i in 1..=10 {
        testing.expect(t,advance(s,10)==.None)
        testing.expect(t,s.clients[0].channel.outgoing==i32(i+1) && !s.clients[0].delayed)
        testing.expect(t,s.clients[1].channel.outgoing==i32(2+i/5))
        testing.expect(t,s.level.time==i32(i/5*50))
    }
}

@(test)
simulation_tick :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,1)
    defer destroy(s)
    for scale,i in ([]string{"0.5","0","2"}) {
        c.set(&s.console,"timescale",scale,.Engine)
        testing.expect(t,frame_msec(s)==50)
        expected:=[3]int{4,8,16}
        testing.expect(t,simulation_msec(&s.console,8,200)==expected[i])
    }
    for scale,i in ([]string{"nan","inf","-inf","-1","1e30"}) {
        c.set(&s.console,"timescale",scale,.Engine)
        for limit in ([2]int{200,5000}) {
            expect:=i==1 || i==4 ? limit : 1
            testing.expect(t,simulation_msec(&s.console,8,limit)==expect)
        }
    }
    c.set(&s.console,"fixedtime","6",.Engine)
    sock:net.Socket
    testing.expect(t,step(s,&sock,simulation_msec(&s.console,8,5000))==.None && s.clock==6)
    testing.expect(t,step(s,nil,6)==.None && s.clock==12)
    c.set(&s.console,"fixedtime","0",.Engine)
    c.set(&s.console,"timescale","0.5",.Engine)
    testing.expect(t,step(s,&sock,simulation_msec(&s.console,8,5000))==.None && s.clock==16)
    ticks:int
    s.host=&ticks
    s.event=proc(s:^Server,event:Event,n:int)->(i32,core.Kind) {
        if event==.Frame do (cast(^int)s.host)^+=1
        return 0,.None
    }
    for _ in 0..<250 {
        testing.expect(t,advance(s,simulation_msec(&s.console,8,200))==.None)
    }
    testing.expect(t,ticks==20 && s.level.time==1000)
    cl:=&s.clients[0]
    cl.address,_=net.parse("192.168.1.5")
    cl.state,cl.interval,cl.channel.outgoing=.Active,50,1
    cl.history=make([]Snapshot,32)
    testing.expect(t,send_snapshot(s,cl)==.None && cl.next_snapshot==s.now+50)
}

@(test)
long_status :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,16)
    defer destroy(s)
    cap:Capture
    s.send,s.host=capture,&cap
    for &cl,i in s.clients {
        cl.state=.Active
        cl.name=i==15 ? "final_slot" : "player"
    }
    c.set(&s.console,"rconPassword","fixture",.Engine)
    from,_:=net.parse("127.0.0.1:29000")
    buf:[512]byte
    testing.expect(t,packet(s,from,net.packet(buf[:],"rcon fixture status"))==.None)
    testing.expect(t,cap.count>=2 && strings.contains(string(cap.data[:cap.n]),"final_slot"))
}

@(test)
live_browser_score :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,1)
    defer destroy(s)
    cap:Capture
    s.send,s.host=capture,&cap
    cl:=&s.clients[0]
    cl.state,cl.name=.Active,"player"
    cl.history=make([]Snapshot,32)
    g:=new(Game)
    defer free(g)
    s.program=g
    ps:p.Player
    ps.persistant[0]=17
    g.players,g.player_stride=(cast(^[size_of(ps)]byte)&ps)[:],size_of(ps)
    buf:[256]byte
    query(s,{},net.packet(buf[:],"getstatus test"))
    testing.expect(t,strings.contains(string(cap.data[:cap.n]),"\n17 0 \"player\""))
}

@(test)
legacy_connect :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,1)==.None)
    defer destroy(s)
    cap:Capture
    s.send,s.host=capture,&cap
    peer,_:=net.parse("127.0.0.1")
    buf:[128]byte
    query(s,peer,net.packet(buf[:],"getchallenge"))
    token:=s.challenges[0].token
    testing.expect(t,token!=0)
    info:=fmt.bprintf(buf[:],"\\protocol\\68\\challenge\\%d\\qport\\11\\name\\player",token)
    c.set(&s.console,"com_legacyprotocol","0",.Engine)
    testing.expect(t,connect(s,peer,info)==.None && s.clients[0].state==.Free)
    c.set(&s.console,"com_legacyprotocol","68",.Engine)
    testing.expect(t,connect(s,peer,info)==.None && s.clients[0].channel.legacy)
}

@(test)
private_skirmish :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,1)
    defer destroy(s)
    cap:Capture
    s.send,s.host=capture,&cap
    buf:[256]byte
    c.set(&s.console,"g_gametype","5",.Engine)
    c.set(&s.console,"ui_singlePlayerActive","1",.Engine)
    for cmd in ([]string{"getstatus test","getinfo test","getchallenge 1 Quake3Arena"}) {
        query(s,{},net.packet(buf[:],cmd))
        testing.expect(t,cap.n==0)
    }
    c.set(&s.console,"ui_singlePlayerActive","0",.Engine)
    query(s,{},net.packet(buf[:],"getstatus test"))
    testing.expect(t,cap.n>0)
}

@(test)
skirmish_team_before_first_move :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,1)
    defer destroy(s)
    team_commands:=0
    s.host=&team_commands
    s.event=proc(s:^Server,event:Event,n:int)->(i32,core.Kind) {
        if event==.Command && n==0 && len(s.args)==2 && s.args[0]=="team" && s.args[1]=="Red" {
            (cast(^int)s.host)^+=1
        }
        return 0,.None
    }
    cl:=&s.clients[0]
    cl.state=.Connected
    client_command(s,cl,"team Red")
    testing.expect(t,team_commands==0)
    cl.state=.Primed
    client_command(s,cl,"team Red")
    testing.expect(t,team_commands==1)
}

@(test)
remote_primed_commands :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,1)==.None)
    defer destroy(s)
    testing.expect(t,begin_level(s,"arena",123,25)==.None)
    s.level.loading=false
    from,_:=net.parse("192.0.2.1:29000")
    token:=issue(s,from)
    text:[256]byte
    info:=fmt.bprintf(text[:],"\\protocol\\71\\challenge\\%d\\qport\\7\\name\\unit",token)
    testing.expect(t,connect(s,from,info)==.None)
    cl:=&s.clients[0]
    testing.expect(t,prime(s,cl)==.None && cl.state==.Primed && cl.address.address!=nil)
    commands:=0
    s.host=&commands
    s.event=proc(s:^Server,kind:Event,n:int)->(i32,core.Kind) {
        if kind==.Command && s.clients[n].state==.Primed && len(s.args)==2 &&
           s.args[0]=="team" && s.args[1]=="Red" {
            (cast(^int)s.host)^+=1
        }
        return 0,.None
    }
    remote:=p.Channel{client=true,outgoing=1,challenge=token,qport=7}
    // The first game command arrives before movement. Flood protection
    // still acknowledges the second command without passing it to the game.
    for now,i in ([3]int{0,999,1000}) {
        s.now=now
        data,buf:[1400]byte
        m:=p.Message{data=data[:]}
        p.write_bits(&m,s.level.id,32)
        p.write_bits(&m,cl.gamestate,32)
        p.write_bits(&m,0,32)
        p.write_bits(&m,4,8)
        p.write_bits(&m,i32(i+1),32)
        p.write_string(&m,"team Red")
        p.write_bits(&m,5,8)
        d,status:=p.transmit(&remote,data[:p.size(&m)],buf[:])
        testing.expect(t,status==.Complete && packet(s,from,d)==.None)
        testing.expect(t,cl.received==i32(i+1))
        testing.expect(t,commands==(i==2 ? 2 : 1))
    }
}
