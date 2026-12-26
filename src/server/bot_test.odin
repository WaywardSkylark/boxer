// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:testing"
import "../core"
import "../vm"
import c "../console"
import net "../net"

@(test)
bot_slots :: proc(t: ^testing.T) {
    e: core.Engine
    s := new(Server)
    defer free(s)
    if !testing.expect(t,init(s,&e,nil,2)==.None) do return
    defer destroy(s)
    g := new(Game)
    defer free(g)
    g.runtime.engine = &e
    backing: [1024]i32
    mem := (cast([^]byte)&backing)[:size_of(backing)]
    m := vm.Module{runtime=&g.runtime,memory=mem,mask=len(mem)-1,user=s}
    s.game = g
    ents: [2]Shared
    g.entities = (cast([^]byte)&ents)[:size_of(ents)]
    g.count,g.stride = 2,size_of(Shared)
    s.clients[0] = Client{state=.Active,history=make([]Snapshot,32)}
    cap: Capture
    s.send,s.host = capture,&cap
    testing.expect(t,game_trap(&m,trap_args(34))== -1)
    bot_library(s)
    s.bots.ready = true
    testing.expect(t,game_trap(&m,trap_args(34))==1 && game_trap(&m,trap_args(34))== -1)
    cl := &s.clients[1]
    testing.expect(t,cl.bot && cl.state==.Active && ents[1].state.number==1)
    s.view = proc(s: ^Server,n: int,f: ^Snapshot) -> core.Kind {
        f.entities[0].number,f.count = 17,1
        return .None
    }
    testing.expect(t,send_snapshot(s,cl)==.None && cap.count==0)
    testing.expect(t,game_trap(&m,trap_args(209,1,0))==17 && game_trap(&m,trap_args(209,1,1))== -1)
    testing.expect(t,queue(cl,"test") && game_trap(&m,trap_args(210,1,4,8))==1)
    testing.expect(t,string(mem[4:8])=="test" && game_trap(&m,trap_args(210,1,4,8))==0)
    from,_ := net.parse("127.0.0.1:29000")
    buf: [1400]byte
    testing.expect(t,packet(s,from,net.packet(buf[:],"getstatus unit"))==.None && cap.count==1)
    game_trap(&m,trap_args(35,0))
    testing.expect(t,s.clients[0].state==.Active)
    testing.expect(t,c.execute_line(&s.console,"kick allbots")==.None)
    testing.expect(t,cl.state==.Free && s.clients[0].state==.Active)
    testing.expect(t,game_trap(&m,trap_args(34))==1 && cl.sequence==0)
}

@(test)
bot_guest_ranges :: proc(t: ^testing.T) {
    e: core.Engine
    s := new(Server)
    defer free(s)
    settings: c.Variables
    s.console.variables = &settings
    s.engine = &e
    defer stop_bots(s)
    rt := vm.Runtime{engine=&e}
    backing: [1024]i32
    mem := (cast([^]byte)&backing)[:size_of(backing)]
    m := vm.Module{runtime=&rt,memory=mem,mask=len(mem)-1,user=s}
    invalid := [?][16]i32{
        trap_args(207,0,4092),trap_args(301,4,16,32,-1),trap_args(308,4,16,32,0,0x7fffffff),
        trap_args(303,0,4092),trap_args(318,4092),trap_args(422,0,0,4092),
        trap_args(519,4092,0,16,4),trap_args(537,4,4092),trap_args(549,4092,0,0),
        trap_args(559,0,1,4092),trap_args(564,4,4092,4,8,12),
    }
    for args in invalid {
        e.errors = {}
        testing.expect(t,game_trap(&m,args)==0 && e.errors.pending==.Drop)
    }
}

@(test)
config_string_pads_guest_buffer :: proc(t: ^testing.T) {
    e: core.Engine
    s := new(Server)
    defer free(s)
    settings: c.Variables
    s.console.variables = &settings
    s.engine = &e
    rt := vm.Runtime{engine=&e}
    bytes: [32]byte
    m := vm.Module{runtime=&rt,memory=bytes[:],mask=len(bytes)-1,user=s}
    s.level.config[544] = "bot"
    for &v in bytes do v = 255
    game_trap(&m,trap_args(19,544,4,16))
    testing.expect(t,e.errors.pending==.None && string(bytes[4:7])=="bot")
    for v in bytes[7:20] do testing.expect(t,v==0)
    testing.expect(t,bytes[3]==255 && bytes[20]==255)
}
