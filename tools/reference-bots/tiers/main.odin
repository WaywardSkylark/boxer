// SPDX-License-Identifier: GPL-2.0-or-later
// Headless local client, server and stock single-player modules.
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "../../../src/play"
import "../../../src/core"
import c "../../../src/console"
import sh "../../../src/shell"
import sv "../../../src/server"

Arena :: struct { name: string, limit, opponents: int }
arenas := [?]Arena{
    {"q3dm1",10,1},{"q3dm2",10,1},{"q3dm3",15,2},{"q3tourney1",10,1},
    {"q3dm4",20,3},{"q3dm5",15,2},{"q3dm6",20,5},{"q3tourney2",10,1},
}

resource :: proc(_:rawptr,_:string)->(i32,core.Kind) { return 1,.None }

sample :: proc(t:^mem.Tracking_Allocator,name:string,ms,score:int) {
    fmt.println("memory",name,ms,score,t.current_memory_allocated,len(t.allocation_map),t.peak_memory_allocated)
}

match :: proc(p:^play.Program,t:^mem.Tracking_Allocator,a:Arena)->core.Kind {
    con,s := &p.shell.console,&p.server
    buf:[64]byte
    c.execute_line(con,fmt.bprintf(buf[:],"spmap %s",a.name)) or_return
    for _ in 0..<120 {
        play.frame(p,50) or_return
        if p.client.state==.Active && s.game!=nil do break
    }
    if p.client.state!=.Active || s.game==nil || sv.number(s,"g_gametype")!=2 ||
       sv.number(s,"fraglimit")!=a.limit || sv.number(s,"bot_pause")!=0 {
        fmt.eprintln(a.name,sv.value(s,"mapname"),sv.number(s,"fraglimit"),p.client.state)
        return play.fail(p,"Unexpected single-player settings")
    }
    start:=s.level.time
    next:=0
    moved,fired:[64]int
    old:[64]sv.Vec
    c.add(con,"+forward\n")
    for frame in 0..<36000 {
        // Keep the local player exploring instead of waiting in a remote spawn.
        if frame%83==0 do c.add(con,"+right\n")
        if frame%83==16 do c.add(con,"-right\n")
        if frame%47==0 do c.add(con,"+moveup\n")
        if frame%47==4 do c.add(con,"-moveup\n")
        // A periodic press fires or respawns the local player through normal input.
        if frame%20==0 do c.add(con,"+attack\n")
        if frame%20==10 do c.add(con,"-attack\n")
        play.frame(p,50) or_return
        if s.game==nil || p.client.state!=.Active do return play.fail(p,"Lost match")
        ms:=int(s.level.time-start)
        best,active,steps,shots:=0,0,0,0
        for &cl,i in s.clients {
            if cl.state!=.Active do continue
            ps:=sv.player(s.program,i)
            best=max(best,int(ps.persistant[0]))
            if !cl.bot do continue
            if old[i]!=ps.origin do moved[i]+=1
            old[i]=ps.origin
            if cl.last.buttons&1!=0 do fired[i]+=1
            steps+=moved[i]
            shots+=fired[i]
            if moved[i]>10 && fired[i]>0 do active+=1
        }
        if ms>=next {
            sample(t,a.name,ms,best)
            fmt.println("activity",steps,shots,"hunks",
                p.engine.hunk.ends[0].permanent+p.engine.hunk.ends[1].permanent,
                p.local.hunk.ends[0].permanent+p.local.hunk.ends[1].permanent)
            next+=30000
        }
        if s.level.config[22]=="1" {
            sample(t,a.name,ms,best)
            fmt.println("finish",a.name,ms,best,active)
            if best<a.limit || active!=a.opponents do return play.fail(p,"Incomplete play")
            for name in ([]string{"-forward","-moveup","-right","-attack"}) {
                c.execute_line(con,name) or_return
            }
            c.execute_line(con,"disconnect") or_return
            return .None
        }
    }
    return play.fail(p,"Match exceeded 30 minutes")
}

run :: proc(p:^play.Program,t:^mem.Tracking_Allocator)->core.Kind {
    dir:=strings.concatenate({os.args[2],"/baseq3"})
    defer delete(dir)
    if !play.prepare_home(dir) do return play.fail(p,"Missing temporary home")
    fixture:=strings.concatenate({dir,"/q3key"})
    defer delete(fixture)
    f,err:=os.open(fixture,{.Write,.Create,.Excl})
    if err!=nil do return play.fail(p,"Use a fresh temporary home")
    os.close(f)
    media:=sh.Media{config={width=640,height=480,window_aspect=640.0/480},
        render={register_model=resource,register_skin=resource,register_shader=resource,register_shader_no_mip=resource},
        observe=proc(_:rawptr,_:^sh.Media_Call)->i32 {return 0}}
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1","+set","net_port","0",
        "+set","g_log","","+set","s_initsound","0","+set","g_spSkill","3","+set","com_introplayed","1"}
    play.init(p,args,os.args[2],media) or_return
    play.frame(p,50) or_return
    for i in 0..<(len(os.args)==3 ? len(arenas) : len(os.args)-3) {
        a:Arena
        if len(os.args)==3 {
            a=arenas[i]
        } else {
            for candidate in arenas {
                if os.args[3+i]==candidate.name do a=candidate
            }
            if a.name=="" do return play.fail(p,"Unknown arena")
        }
        match(p,t,a) or_return
        sample(t,"disconnected",0,0)
        // Account for the strings and settings retained across map changes.
        settings,count:=0,0
        for v in p.shell.console.slots {
            if v==nil do continue
            settings+=size_of(c.Var)+len(v.name)+len(v.value)+len(v.initial)+len(v.pending)+len(v.description)
            count+=1
        }
        fmt.println("settings",count,settings)
    }
    return .None
}

main :: proc() {
    if len(os.args)<3 do os.exit(2)
    tracker:mem.Tracking_Allocator
    original:=context.allocator
    mem.tracking_allocator_init(&tracker,original)
    context.allocator=mem.tracking_allocator(&tracker)
    p:=new(play.Program)
    ok:=run(p,&tracker)==.None
    if !ok {
        for err in ([2]^core.Errors{&p.engine.errors,&p.local.errors}) {
            fmt.eprintln(err.pending,string(err.message[:err.length]))
        }
    }
    play.destroy(p)
    free(p)
    context.allocator=original
    leaks:=len(tracker.allocation_map)
    bad:=len(tracker.bad_free_array)
    fmt.println("outstanding",leaks,"bad_frees",bad,"peak",tracker.peak_memory_allocated)
    for _,entry in tracker.allocation_map do fmt.eprintln("unreleased",entry.size,entry.location)
    mem.tracking_allocator_destroy(&tracker)
    if !ok || leaks!=0 || bad!=0 do os.exit(1)
}
