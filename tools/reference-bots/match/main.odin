// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:time"
import "core:c/libc"
import "core:strconv"
import s "../../../src/server"
import c "../../../src/console"
import "../../../src/core"
import "../../../src/files"

log :: proc(host: rawptr,text: string) { fmt.print(text) }

run :: proc(e: ^core.Engine,root: string,seconds: int) -> core.Kind {
    e.dedicated = true
    core.start(e,64<<20) or_return
    fs: files.System
    files.init(&fs,&e.errors,"",731)
    fs.dedicated = true
    defer files.destroy(&fs)
    files.add_game(&fs,root,"baseq3") or_return
    srv := new(s.Server)
    defer free(srv)
    s.init(srv,e,&fs,8) or_return
    defer s.destroy(srv)
    defer s.shutdown(srv)
    srv.log = log
    s.dedicated(srv) or_return
    srv.clock = 1234
    for key in ([]string{"g_log","fraglimit","timelimit","g_warmup","g_doWarmup"}) {
        _,err := c.set(&srv.console,key,key=="g_log" ? "" : "0",.Engine)
        if err!=.None do return err
    }
    second := len(os.args)==5 && os.args[4]=="q3dm17"
    c.execute_line(&srv.console,second ? "map q3dm17" : "map q3dm1") or_return
    if srv.bots==nil || len(srv.bots.lib.nav.areas)==0 do return s.bad(srv,"no AAS")
    for cmd in ([]string{"addbot sarge 4","addbot visor 4","addbot major 4","addbot grunt 4"}) {
        c.execute_line(&srv.console,cmd) or_return
    }
    first := srv.level.time
    start := time.tick_now()
    cpu := libc.clock()
    moved,fired,received: [4]int
    old: [4]s.Vec
    for frame in 1..=seconds*20 {
        s.step(srv,nil,50) or_return
        for i in 0..<4 {
            cl := &srv.clients[i]
            if !cl.bot || cl.state!=.Active do return s.bad(srv,"missing bot")
            ps := s.player(srv.program,i)
            if old[i]!=ps.origin do moved[i]+=1
            old[i] = ps.origin
            if cl.last.buttons&1!=0 do fired[i]+=1
            if cl.last.serverTime>0 do received[i]+=1
            if frame==1 || frame%1200==0 {
                fmt.printf("sample %d %d %d %d %d %d %.1f %.1f %.1f\n",srv.level.time-first,i,ps.persistant[0],
                    moved[i],fired[i],received[i],ps.origin.x,ps.origin.y,ps.origin.z)
            }
            if seconds==300 {
                u := cl.last
                fmt.println("input",frame,i,u.serverTime,u.angles[0],u.angles[1],u.buttons,u.weapon,u.forwardmove,u.rightmove,u.upmove)
            }
        }
        if frame%1200==0 || frame==seconds*20 {
            fmt.println("elapsed",srv.level.time-first,"ms, moved",moved,"attack",fired,"inputs",received)
            s.status(srv)
        }
    }
    fmt.println("port cpu seconds",f64(libc.clock()-cpu)/f64(libc.CLOCKS_PER_SEC))
    fmt.println("wall seconds",time.duration_seconds(time.tick_since(start)))
    if int(srv.level.time-first)!=seconds*1000 do return s.bad(srv,"unexpected match duration")
    for i in 0..<4 {
        if moved[i]<2 || received[i]==0 do return s.bad(srv,"inactive bot")
    }
    if seconds>=300 && fired[0]+fired[1]+fired[2]+fired[3]==0 do return s.bad(srv,"no combat")
    if seconds>=10 && !second {
        for cmd in ([]string{"map_restart 0","map q3dm17"}) {
            c.execute_line(&srv.console,cmd) or_return
            frames := cmd=="map q3dm17" && seconds>=300 ? 6000 : 20
            attacks: [4]int
            for _ in 0..<frames {
                s.step(srv,nil,50) or_return
                for cl,i in srv.clients[:4] {
                    if !cl.bot || cl.state!=.Active do return s.bad(srv,"lost bot after map load")
                    if cl.last.buttons&1!=0 do attacks[i]+=1
                }
            }
            if frames==6000 {
                fmt.println("q3dm17 attack frames",attacks)
                for n in attacks {
                    if n==0 do return s.bad(srv,"no combat on q3dm17")
                }
            }
            for cl in srv.clients[:4] {
                if !cl.bot || cl.state!=.Active || cl.last.serverTime==0 do return s.bad(srv,"bot lost on restart")
            }
        }
        c.execute_line(&srv.console,"kick allbots") or_return
        for cl in srv.clients {
            if cl.state!=.Free do return s.bad(srv,"bot slot retained")
        }
        c.execute_line(&srv.console,"addbot sarge 4") or_return
        if !srv.clients[0].bot do return s.bad(srv,"bot slot not reused")
        fmt.println("restart, map change and slot reuse passed")
    }
    return .None
}

main :: proc() {
    if len(os.args)<3 || len(os.args)>5 do os.exit(2)
    if len(os.args)==5 && os.args[4]!="q3dm1" && os.args[4]!="q3dm17" do os.exit(2)
    seconds,ok := strconv.parse_int(os.args[2])
    if !ok || seconds<1 do os.exit(2)
    if len(os.args)>=4 && os.args[3]=="timed" {
        e: core.Engine
        err := run(&e,os.args[1],seconds)
        if err!=.None do fmt.eprintln(string(e.errors.message[:e.errors.length]))
        core.destroy(&e)
        if err!=.None do os.exit(1)
        return
    }
    tracker: mem.Tracking_Allocator
    original := context.allocator
    mem.tracking_allocator_init(&tracker,original)
    context.allocator = mem.tracking_allocator(&tracker)
    e: core.Engine
    err := run(&e,os.args[1],seconds)
    if err!=.None do fmt.eprintln(string(e.errors.message[:e.errors.length]))
    core.destroy(&e)
    context.allocator = original
    leaks := len(tracker.allocation_map)
    fmt.println("outstanding allocations",leaks)
    n := 0
    for _,entry in tracker.allocation_map {
        if n>=5 do break
        fmt.eprintln(entry.size,entry.location)
        n += 1
    }
    mem.tracking_allocator_destroy(&tracker)
    if err!=.None || leaks!=0 do os.exit(1)
}
