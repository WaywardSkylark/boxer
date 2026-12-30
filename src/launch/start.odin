// SPDX-License-Identifier: GPL-2.0-or-later
package launch

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import "core:sync"
import core "../core"
import c "../console"
import "../files"
import net "../net"
import sv "../server"
import "../play"

Terminal :: struct {
    line: [1024]byte,
    used: int,
    overflow: bool,
}

input :: proc(t: ^Terminal,con: ^c.Console) -> bool {
    buf: [4096]byte
    n := sv.read_input(buf[:])
    eof := n < 0
    if n < 0 { n = 1; buf[0] = '\n' } else if n == 0 { return true }
    for b in buf[:n] {
        if b == '\n' || b == '\r' {
            if t.overflow { fmt.println("Command too long") }
            else if t.used != 0 {
                t.line[t.used] = '\n'
                c.add(con,string(t.line[:t.used+1]))
            }
            t.used,t.overflow = 0,false
        } else if b == 8 { t.used = max(0,t.used-1) }
        else if t.used == len(t.line)-1 || b == 0 { t.overflow = true }
        else { t.line[t.used] = b; t.used += 1 }
    }
    return !eof
}

send :: proc(host: rawptr,to: net.Address,data: []byte) {
    net.send(cast(^net.Socket)host,to,data)
}
log :: proc(host: rawptr,text: string) { fmt.print(text) }

startup :: proc(s: ^sv.Server,args: []string, commands:bool) -> core.Kind {
    con := &s.console
    for i := 0; i<len(args); {
        cmd := args[i]
        i += 1
        first := i
        for i<len(args) && !strings.has_prefix(args[i],"+") do i += 1
        if c.same(cmd,"+set") && i-first >= 2 {
            v := strings.join(args[first+1:i]," ")
            defer delete(v)
            if var := c.find(con,args[first]); var != nil && var.flags&c.ROM != 0 do continue
            _,err := c.set(con,args[first],v,.Engine)
            if err != .None do return err
        } else if commands && strings.has_prefix(cmd,"+") && !c.same(cmd,"+safe") && !c.same(cmd,"+cvar_restart") {
            text := strings.join(args[first-1:i]," ")
            defer delete(text)
            c.add(con,text[1:])
            c.add(con,"\n")
        }
    }
    return .None
}

run :: proc(e: ^core.Engine,args: []string) -> core.Kind {
    e.dedicated = true
    core.start(e,64<<20) or_return
    s := new(sv.Server)
    defer free(s)
    fs: files.System
    defer files.destroy(&fs)
    sv.init(s,e,&fs,8) or_return
    defer sv.destroy(s)
    s.log = log
    sv.dedicated(s) or_return
    startup(s,args,false) or_return
    c.developer_commands(&s.console)
    base,home := sv.value(s,"fs_basepath"),sv.value(s,"fs_homepath")
    files.init(&fs,&e.errors,home)
    fs.console=&s.console
    fs.dedicated = true
    mod := sv.value(s,"fs_game")
    for game in ([2]string{"baseq3",mod}) {
        if game == "" do continue
        files.add_game(&fs,base,game) or_return
        if home != "" do files.add_game(&fs,home,game) or_return
    }
    // Shared startup scripts contain client-only key bindings.
    for name in ([]string{"bind","unbind","unbindall"}) {
        c.register(&s.console,name,proc(_: ^c.Console,_: []string)->core.Kind { return .None })
    }
    safe:=false
    for arg in args {
        if c.same(arg,"+safe") || c.same(arg,"+cvar_restart") do safe=true
    }
    for cfg in ([]string{"default.cfg",files.PROFILE_NAME,"autoexec.cfg"}) {
        if safe && cfg==files.PROFILE_NAME do continue
        if text,untrusted,ok:=sv.read_script(s,cfg); ok {
            s.console.untrusted=untrusted
            defer s.console.untrusted=false
            if !c.insert(&s.console,text) do return core.raise_error(&e.errors,.Drop,"Startup config too large")
            c.execute(&s.console) or_return
        }
        if e.errors.pending!=.None do return e.errors.pending
    }
    // Explicit settings win. Queue map and other commands only once.
    startup(s,args,true) or_return
    socket: net.Socket
    addr,ok := net.parse(sv.value(s,"net_ip"),sv.number(s,"net_port"))
    if !ok || !net.open(&socket,addr) do return core.raise_error(&e.errors,.Fatal,"Cannot bind UDP socket")
    defer net.close(&socket)
    s.host,s.send = &socket,send
    c.register(&s.console,"net_restart",proc(con:^c.Console,args:[]string)->core.Kind {
        server:=cast(^sv.Server)con.host
        return net.restart(cast(^net.Socket)server.host,con)
    })
    text: [96]byte
    sv.install_signal()
    defer sv.restore_signal()
    fmt.println("Listening on",net.format(socket.local,text[:]))
    terminal: Terminal
    start := time.tick_now()
    previous := 0
    stdin_active := true
    for !s.quit && sync.atomic_load(&sv.interrupted) == 0 {
        now := int(time.tick_since(start)/time.Millisecond)
        if stdin_active do stdin_active = input(&terminal,&s.console)
        err := sv.step(s,&socket,sv.simulation_msec(&s.console,now-previous,5000))
        previous = now
        if err != .None || e.errors.pending != .None {
            sv.shutdown(s)
            if core.finish_frame(e,now) == .Fatal do return .Fatal
            fmt.eprintln("Server dropped:",string(e.errors.message[:e.errors.length]))
        }
        if s.quit do break
        spent:=int(time.tick_since(start)/time.Millisecond)-now
        if delay:=sv.wait_msec(s,spent); delay>0 {
            // No map means step does not drain UDP. A queued datagram
            // would keep the socket readable and spin the idle server.
            if s.game==nil { time.sleep(time.Duration(delay)*time.Millisecond) }
            else { net.wait_readable(&socket,delay,stdin_active) }
        }
    }
    fmt.println("Shutting down")
    return sv.shutdown(s)
}

start :: proc(game:=play.Game{}) {
    if files.attached() && len(os.args)==2 && os.args[1]=="--licenses" {
        data,ok:=files.licenses()
        if !ok { fmt.eprintln(files.DAMAGED);os.exit(1) }
        defer delete(data)
        when ODIN_OS==.Windows { show_notices(data[:]) } else { fmt.print(string(data[:])) }
        return
    }
    if !play.dedicated(os.args[1:]) {
        if !play.run(os.args[1:],game) do os.exit(1)
        return
    }
    e: core.Engine
    err := run(&e,os.args[1:])
    if err != .None do fmt.eprintln(string(e.errors.message[:e.errors.length]))
    core.destroy(&e)
    if err != .None do os.exit(1)
}
