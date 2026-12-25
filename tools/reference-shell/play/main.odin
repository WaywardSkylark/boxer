// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:strings"
import c "../../../src/console"
import "../../../src/client"
import "../../../src/core"
import "../../../src/files"
import s "../../../src/shell"

serial:i32
detail:strings.Builder

words :: proc(data:[]byte) {
    if len(data)==0 {
        strings.write_string(&detail," null")
        return
    }
    for i in 0..<len(data)/4 {
        word:=(cast(^u32)&data[i*4])^
        fmt.sbprintf(&detail," %08x",word)
    }
}

details :: proc(b:^s.Media_Call) {
    ui,a:=b.ui,b.args
    op:=a[0]
    fmt.sbprintf(&detail,"%s\t%d\t%d",ui ? "ui" : "cg",serial,op)
    if op==(ui ? 22 : 41) || op==(ui ? 25 : 44) || op==(ui ? 26 : 45) do words(b.spans[1])
    if op==(ui ? 29 : 48) do fmt.sbprintf(&detail," %d %d %d %08x %s",a[2],a[3],a[4],u32(a[5]),b.names[6])
    if op==(ui ? 56 : 47) do fmt.sbprintf(&detail," %d",a[1])
    if op==(ui ? 31 : 34) do fmt.sbprintf(&detail," %d",a[2])
    if op==(ui ? 63 : 35) do fmt.sbprintf(&detail," %s %s",b.names[1],b.names[2])
    if !ui {
        switch op {
        case 27: words(b.spans[2]); words(b.spans[3])
        case 30: fmt.sbprintf(&detail," %d",a[1])
        case 31,32,33,80:
            fmt.sbprintf(&detail," %d",a[1])
            words(b.spans[2])
            if op!=32 {
                words(b.spans[3])
                fmt.sbprintf(&detail," %d",a[4])
            }
        }
    }
    strings.write_byte(&detail,'\n')
}

record :: proc(_:rawptr,b:^s.Media_Call) -> i32 {
    details(b)
    op:=b.args[0]
    fmt.printf("%s\t%d\t%d",b.ui ? "ui" : "cg",serial,op)
    reg:=b.ui ? ((op>=18 && op<=20) || op==31) : (op==34 || (op>=37 && op<=39) || op==57)
    if reg || (!b.ui && op==36) do fmt.printf(" %s",b.names[1])
    if op==(b.ui ? 27 : 46) {
        for i in 1..=9 do fmt.printf(" %08x",u32(b.args[i]))
    }
    if op==(b.ui ? 32 : 29) do fmt.printf(" %d %d",b.args[1],b.args[2])
    fmt.println()
    return 0
}

resource :: proc(_:rawptr,_:string) -> (i32,core.Kind) {
    return 1,.None
}
sound :: proc(_:rawptr,b:^s.Media_Call) -> i32 {
    return i32(b.args[0]==(b.ui ? 31 : 34))
}

run :: proc(e:^core.Engine) -> core.Kind {
    core.start(e,64<<20) or_return
    fs:files.System
    files.init(&fs,&e.errors,"")
    defer files.destroy(&fs)
    files.add_game(&fs,os.args[1],"baseq3") or_return
    files.set_pure(&fs,nil)
    cl:=new(client.Client)
    defer free(cl)
    cl.fs=&fs
    h:=new(s.Shell)
    defer free(h)
    s.init(h,&e.errors) or_return
    defer s.destroy(h)
    h.connection=cl
    for pair in ([][2]string{{"name","UnnamedPlayer"},{"model","sarge"},{"headmodel","sarge"},
        {"team_model","james"},{"team_headmodel","*james"},{"com_introplayed","1"},
        {"sv_running","0"},{"com_protocol","71"},{"protocol","71"},{"com_buildScript","0"}}) {
        c.set(&h.console,pair[0],pair[1],.Engine) or_return
    }
    host:=new(s.Modules)
    defer free(host)
    media:=s.Media{observe=record,sound=sound,config={width=640,height=480,window_aspect=640.0/480},
        render={register_model=resource,register_skin=resource,register_shader=resource,register_shader_no_mip=resource}}
    s.attach(host,h,e,&fs,media)
    host.replay_clock=true // record.c substitutes the captured frame time for trap 2.
    host.server_name="sample.dm_71"
    defer s.shutdown(host)
    demo,de:=os.read_entire_file(os.args[2],context.allocator)
    assert(de==nil)
    defer delete(demo)
    schedule,se:=os.read_entire_file(os.args[3],context.allocator)
    assert(se==nil)
    defer delete(schedule)
    rest:=demo
    lines:=string(schedule)
    frames,refreshes:=0,0
    ui_done,cg_done:=false,false
    for line in strings.split_lines_iterator(&lines) {
        if line=="" do continue
        tmp:[12]string
        fields:=c.tokenize(line,tmp[:])
        assert(len(fields)==10)
        v:[10]i32
        for field,i in fields do v[i]=c.integer(field)
        serial=v[0]
        ui,op:=v[1]!=0,v[2]
        h.realtime,h.catcher,h.disconnected=v[7],int(v[8]),v[9]<=1
        if !ui && op==0 do client.play(cl)
        if cl.playback && (!ui || host.cg.started) {
            for cl.message<v[6] || cl.state==.Connected {
                status:=client.read_demo(cl,&rest)
                if status!=.Message do break
                if cl.latest!=nil && cl.latest.seq==cl.message do s.received_snapshot(host,cl.latest,h.realtime)
            }
        }
        if ui && op==0 do continue // start_ui checks the API immediately before UI_INIT
        if ui && op==1 {
            s.start_ui(host,v[3]!=0) or_return
            continue
        }
        if !ui && op==0 {
            s.system_info(h,cl) or_return
            if cl.message!=v[3] || host.last_command!=v[4] || cl.number!=v[5] do return core.raise_error(&e.errors,.Drop,"Mismatched cgame startup")
            s.start_cgame(host) or_return
            continue
        }
        if op==(ui ? 2 : 1) {
            s.stop_module(host,ui) or_return
            if ui { ui_done=true } else { cg_done=true }
            continue
        }
        if ui && op==5 do refreshes+=1
        if !ui && op==3 {
            frames+=1
            s.draw_frame(host,v[3],v[7],v[4]) or_return
            continue
        }
        if (ui && op==8) || (!ui && op==2) do continue
        mod:=ui ? &host.ui : &host.cg
        if !mod.started do return core.raise_error(&e.errors,.Drop,"Module not started")
        s.invoke(&mod.image,op,v[3],v[4],v[5]) or_return
    }
    fmt.eprintln("frames",frames,"refreshes",refreshes,"shutdown",cg_done,ui_done)
    if !cg_done || !ui_done || frames<2 || refreshes<1 do return core.raise_error(&e.errors,.Drop,"incomplete replay")
    return .None
}

main :: proc() {
    defer strings.builder_destroy(&detail)
    e:core.Engine
    err:=run(&e)
    if err!=.None do fmt.eprintln(string(e.errors.message[:e.errors.length]))
    core.destroy(&e)
    if err!=.None do os.exit(1)
    assert(os.write_entire_file(os.args[4],strings.to_string(detail))==nil)
}
