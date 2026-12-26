// SPDX-License-Identifier: GPL-2.0-or-later
// Exercise the dedicated server without sleeping, a socket or a human client.
package main

import "core:fmt"
import "core:os"
import "core:time"
import "core:strconv"
import "core:c/libc"
import win "core:sys/windows"
import s "../../../src/server"
import c "../../../src/console"
import "../../../src/core"
import "../../../src/files"

cpu_ns :: proc() -> i64 {
    when ODIN_OS==.Windows {
        a,b,k,u:win.FILETIME
        if !win.GetProcessTimes(win.GetCurrentProcess(),&a,&b,&k,&u) do panic("GetProcessTimes")
        return 100*((i64(k.dwHighDateTime)+i64(u.dwHighDateTime))<<32+i64(k.dwLowDateTime)+i64(u.dwLowDateTime))
    } else {
        return i64(libc.clock())*(1_000_000_000/libc.CLOCKS_PER_SEC)
    }
}

tick :: proc(srv:^s.Server) -> core.Kind {
    free_all(context.temp_allocator)
    return s.step(srv,nil,50)
}

run :: proc(e:^core.Engine, root:string, bots:int) -> core.Kind {
    start:=time.tick_now()
    e.dedicated=true
    core.start(e,64<<20) or_return
    fs:files.System
    files.init(&fs,&e.errors,"",731)
    fs.dedicated=true
    defer files.destroy(&fs)
    files.add_game(&fs,root,"baseq3") or_return
    srv:=new(s.Server)
    defer free(srv)
    s.init(srv,e,&fs,24) or_return
    defer s.destroy(srv)
    defer s.shutdown(srv)
    s.dedicated(srv) or_return
    srv.clock=1234
    for key in ([]string{"g_log","fraglimit","timelimit","g_warmup","g_doWarmup"}) {
        c.set(&srv.console,key,key=="g_log" ? "" : "0",.Engine) or_return
    }
    c.execute_line(&srv.console,"map q3dm17") or_return
    load:=time.tick_since(start)
    names:=[8]string{"sarge","visor","major","grunt","bones","doom","keel","anarki"}
    for batch in 0..<bots/8 {
        for name in names do c.execute_line(&srv.console,fmt.tprintf("addbot %s 4",name)) or_return
        for _ in 0..<30 do tick(srv) or_return
    }
    for _ in 0..<40 do tick(srv) or_return
    srv.log=proc(_:rawptr,msg:string){fmt.print(msg)}
    c.execute_line(&srv.console,"status") or_return
    srv.log=nil
    checksum:=u64(1234)
    blocks:[30]i64
    for &block in blocks {
        start_time:=srv.level.time
        cpu:=cpu_ns()
        for _ in 0..<20 do tick(srv) or_return
        block=cpu_ns()-cpu
        if srv.level.time-start_time!=1000 do return s.bad(srv,"tick count changed")
        active:=0
        for &cl,i in srv.clients {
            if !cl.bot || cl.state!=.Active do continue
            active+=1
            ps:=s.player(srv.program,i)
            for v in ps.origin do checksum=(checksum~u64(transmute(u32)v))*1099511628211
            checksum=(checksum~u64(u32(ps.persistant[0])))*1099511628211
        }
        if active!=bots do return s.bad(srv,"wrong active bot count")
        checksum=(checksum~u64(srv.level.time))*1099511628211
    }
    fmt.printf("BENCH SERVER %d %d %d %d\n",srv.program.seed,bots,i64(load),checksum)
    for ns in blocks do fmt.printf("BENCH CPU %d\n",ns)
    return .None
}

main :: proc() {
    if len(os.args)!=3 do os.exit(2)
    bots,ok:=strconv.parse_int(os.args[2])
    if !ok || bots<0 || bots>24 || bots%8!=0 do os.exit(2)
    e:core.Engine
    err:=run(&e,os.args[1],bots)
    if err!=.None do fmt.eprintln(string(e.errors.message[:e.errors.length]))
    core.destroy(&e)
    if err!=.None do os.exit(1)
}
