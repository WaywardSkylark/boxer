// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "../../src/play"
import "../../src/files"
import "../../src/core"
import c "../../src/console"
import sh "../../src/shell"

stream:^os.File
calls,images:int
timing_line,write_warning:bool

save :: proc(ptr:rawptr,n:int) {
    wrote,err:=os.write_ptr(stream,ptr,n)
    assert(wrote==n && err==nil)
}
trace :: proc(p:^play.Program,data:[]byte) {
    x:=&p.client
    seq,flags:i32
    if x.latest!=nil do seq,flags=x.latest.seq,x.latest.flags
    header:=[?]i32{x.id,x.message,x.server_seq,x.seq,x.ack,x.feed,i32(x.cmd_num),seq,
        i32(x.waiting),i32(x.channel.qport),flags,i32(p.real),x.channel.challenge}
    save(&header,size_of(header))
    save(&x.cmds,size_of(x.cmds))
    save(&x.incoming[x.server_seq&63].bytes,1024)
    for i in x.ack+1..=x.seq do save(&x.outgoing[i&63].bytes,1024)
    states:=[?]int{1,3,4,5,7,8}
    fmt.printf("state\t%d\t%d\npacket\t%d\t",p.packets,states[x.state],p.packets)
    hex:[2800]byte
    digits:="0123456789abcdef"
    for b,i in data { hex[i*2]=digits[b>>4]; hex[i*2+1]=digits[b&15] }
    fmt.println(string(hex[:2*len(data)]))
}

resource :: proc(_:rawptr,_:string)->(i32,core.Kind){return 1,.None}

run :: proc(p:^play.Program)->core.Kind {
    // Shadow any installed key with an empty fixture in the isolated home.
    dir:=strings.concatenate({os.args[2],"/baseq3"})
    defer delete(dir)
    if !play.prepare_home(dir) do return play.fail(p,"Missing test home")
    fixture:=strings.concatenate({dir,"/q3key"})
    defer delete(fixture)
    if f,e:=os.open(fixture,{.Write,.Create,.Excl}); e==nil { os.close(f) } else if e!=os.General_Error.Exist { return play.fail(p,"Missing key fixture") }
    p.log=proc(msg:string){
        if strings.contains(msg," frames ") && strings.contains(msg," seconds ") &&
           strings.contains(msg," fps ") && strings.has_suffix(msg," ms\n") { timing_line=true }
        if strings.contains(msg,"Demo recording stopped") do write_warning=true
        fmt.eprint(msg)
    }
    if len(os.args)>4 && os.args[4]=="doors" do return doors(p)
    if len(os.args)>4 && os.args[4]=="scene" do play.display(p,false) or_return
    p.upload=proc(p: ^play.Program,slot:int,name:string,w,h:int,data:[]byte)->(i32,core.Kind) {
        assert(slot>=0 && slot<16 && w*h>0 && len(data)==4*w*h)
        images+=1
        if p.display!=nil do return play.video_frame(p,slot,name,w,h,data)
        return 1,.None
    }
    p.trace=trace
    media:=sh.Media{config={width=640,height=480,window_aspect=640.0/480},
        render={register_model=resource,register_skin=resource,register_shader=resource,register_shader_no_mip=resource},
        observe=proc(_:rawptr,_:^sh.Media_Call)->i32 {calls+=1; return 0}}
    if len(os.args)>4 && os.args[4]=="developer" { p.trace=nil; return developer(p,media) }
    if len(os.args)>4 && os.args[4]=="pad" do return pad_menu(p,media)
    if len(os.args)>4 && os.args[4]=="options" { p.trace=nil; return options_menu(p,media) }
    if len(os.args)>5 && os.args[4]=="padsetup" { p.trace=nil; return pad_setup_game(p,media,os.args[5]=="reload") }
    if len(os.args)>5 && os.args[4]=="audio" do return audio_settings(p,media)
    if len(os.args)>5 && os.args[4]=="modes" do return graphics_menu(p,media,os.args[5])
    if len(os.args)>5 && os.args[4]=="configs" do return configs(p,media)
    if len(os.args)>4 && os.args[4]=="campaign" { p.trace=nil; return campaign(p,media) }
    if len(os.args)>4 && os.args[4]=="mission" do return mission(p,media)
    if len(os.args)>4 && os.args[4]=="host" { p.trace=nil; return host_settings(p,media) }
    if len(os.args)>4 && os.args[4]=="bots" { p.trace=nil; return bots(p,media) }
    if len(os.args)>4 && os.args[4]=="full" { p.trace=nil; return full_arena(p,media) }
    if len(os.args)>5 && os.args[4]=="startup" do return startup(p,media)
    if len(os.args)>5 && os.args[4]=="legacy" {
        p.trace=nil
        return legacy(p,media,os.args[1],os.args[2],os.args[5])
    }
    if len(os.args)>6 && os.args[4]=="download" {
        p.trace=nil
        return download(p,media,os.args[1],os.args[2],os.args[5],os.args[6])
    }
    if len(os.args)>5 && os.args[4]=="remote" {
        p.trace=nil
        return remote(p,media,os.args[1],os.args[2],os.args[5])
    }
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_port","0","+set","net_ip","127.0.0.1",
        "+set","activeAction","set first_snapshot yes\n","+set","g_log","","+set","com_introplayed","1","+map","q3dm1"}
    play.init(p,args,os.args[2],media) or_return
    con:=&p.shell.console
    for _ in 0..<80 {
        play.frame(p,16) or_return
        if p.client.state==.Active do break
    }
    if !p.ready || p.client.state!=.Active do return play.fail(p,"No active client")
    c.add(con,"record loop\n+forward\n")
    repeats:=0
    for i in 0..<300 {
        seq,stamp,clock:=p.client.latest.seq,p.client.latest.time,p.clock.time
        if i==40 do c.add(con,"-forward\n")
        if i==120 do c.add(con,"map_restart 0\n")
        play.frame(p,16) or_return
        if p.client.state!=.Active do return play.fail(p,"Lost active client")
        // Drive the stock cgame through equal-time snapshots before restart.
        if i>0 && i<120 {
            snap:=p.client.latest
            if snap.seq!=seq+1 || snap.time<stamp || p.clock.time<clock || snap.flags&1!=0 {
                return play.fail(p,"Local snapshot gap, time reversal or rate delay")
            }
            if snap.time==stamp do repeats+=1
        }
        if i==0 && (play.get(p,"activeAction")!="" || play.get(p,"first_snapshot")!="yes") {
            return play.fail(p,"First snapshot action did not run and clear")
        }
    }
    if repeats==0 do return play.fail(p,"Missing equal-time snapshots")
    if p.audio.count==0 || p.audio.cursor<=0 do return play.fail(p,"No sound submitted")
    p.trace=nil
    path:=strings.concatenate({dir,"/demos/loop.dm_71"})
    defer delete(path)
    f,err:=os.open(path,{.Read})
    if err!=nil do return play.fail(p,"Missing live recording")
    size,stat_err:=os.file_size(f)
    os.close(f)
    if stat_err!=nil || size<=8 do return play.fail(p,"Demo was buffered until stoprecord")
    play.stop_record(p)
    play.record(p,"broken") or_return
    // Force the same sticky writer failure as a disk error, then deliver packets.
    large:=make([]byte,256*1024+1)
    defer delete(large)
    if p.demo_stream==nil || files.append_bytes(p.demo_stream,large) do return play.fail(p,"Writer failure setup")
    for _ in 0..<30 {
        play.frame(p,16) or_return
        if p.client.recording==nil do break
    }
    if !write_warning || p.client.state!=.Active || p.demo_stream!=nil || p.client.recording!=nil {
        return play.fail(p,"Demo failure did not stop only the recording")
    }
    c.add(con,"set cl_freezeDemo 1\ndemo loop\n")
    for _ in 0..<10 {
        play.frame(p,16) or_return
        if p.clock.active do break
    }
    stamp:=p.clock.time
    play.frame(p,80) or_return
    if !p.clock.active || p.clock.time!=stamp do return play.fail(p,"Frozen demo advanced")
    c.set(con,"nextdemo","set demo_finished yes",.Engine) or_return
    c.add(con,"set cl_freezeDemo 0\nset timedemo 1\n")
    for _ in 0..<500 {
        play.frame(p,16) or_return
        if !p.client.playback do break
    }
    fmt.eprintln("Packets",p.packets,"media calls",calls,"demo frames",p.played,p.client.demo_status)
    if !timing_line do return play.fail(p,"Missing timedemo results")
    if p.client.demo_status!=.End || p.played<80 || calls==0 do return play.fail(p,"Playback incomplete")
    play.frame(p,16) or_return
    if play.get(p,"demo_finished")!="yes" || play.get(p,"nextdemo")!="" do return play.fail(p,"Demo chain")
    c.add(con,"snd_restart\ncinematic idlogo.RoQ\n")
    for _ in 0..<500 {
        play.frame(p,50) or_return
        if p.fullscreen==0 do break
    }
    fmt.eprintln("Video uploads",images)
    if images<2 || p.fullscreen!=0 do return play.fail(p,"Movie playback incomplete")
    c.add(con,"quit\n")
    play.frame(p,16) or_return
    assert(p.quit)
    return .None
}

main :: proc() {
    tracker:mem.Tracking_Allocator
    original:=context.allocator
    mem.tracking_allocator_init(&tracker,original)
    context.allocator=mem.tracking_allocator(&tracker)
    file,e:=os.create(os.args[3])
    assert(e==nil)
    stream=file
    p:=new(play.Program)
    ok:=run(p)==.None
    if !ok {
        for err in ([2]^core.Errors{&p.engine.errors,&p.local.errors}) {
            fmt.eprintln(err.pending,string(err.message[:err.length]))
        }
    }
    play.destroy(p)
    free(p)
    os.close(file)
    context.allocator=original
    for _,entry in tracker.allocation_map {
        fmt.eprintln("unreleased",entry.size,entry.location)
        ok=false
    }
    mem.tracking_allocator_destroy(&tracker)
    if !ok do os.exit(1)
}
