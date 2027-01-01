// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:time"
import "../../../src/core"
import "../../../src/own"
import "../../../src/own/move"
import "../../../src/play"
import "../../../src/render"

FAST :: 90*32.0 // 90 m/s
SECONDS :: 30 // unless the command names others
LONGEST :: 1000.0/60 // ms, for 99 pictures of 100

// Where a picture's time went. Waiting: for the card, beyond the time it says it worked. Record: also handing over.
Part :: enum { Cells, View, Upload, Record, Card, Waiting }
Parts :: struct { n:int, total:f64, ms:[Part]f64, sent:int }

// A place of the world, counted from where the centre is now. In 64 bits, since the centre may be 22 km away.
here :: proc(v:^own.Valley,x,y,z:f64)->move.Vec {
    size:=f64(v.ground.size)
    return {f32(x-f64(v.ground.centre.x)*size),f32(y-f64(v.ground.centre.y)*size),f32(z)}
}

held_on_card :: proc(p:^play.Program)->(n:int) {
    for page in p.display.gpu.level.cells.pages do if page.buffer.handle!=0 do n+=page.size
    return
}

// So far along the path's points, and which way it goes there. `leg` is where the last answer was, as the drive never turns back.
along :: proc(path:[]View,leg:^int,begun:^f64,far:f64)->(at:[3]f64,yaw:f32,there:bool) {
    for ;leg^<len(path)-1;leg^+=1 {
        a,b:=path[leg^].eye,path[leg^+1].eye
        way:=[3]f64{f64(b.x)-f64(a.x),f64(b.y)-f64(a.y),f64(b.z)-f64(a.z)}
        long:=math.sqrt(way.x*way.x+way.y*way.y)
        if far<=begun^+long && long>0 {
            return {f64(a.x),f64(a.y),f64(a.z)}+way*((far-begun^)/long),f32(math.to_degrees(math.atan2(way.y,way.x))),true
        }
        begun^+=long
    }
    return
}

// A world in areas whose centre moves, such as ../wide.odin: how long the start takes, a drive at 90 m/s along its path in real
// time, and the same picture in two places 22 km apart, if the world is that wide.
stress :: proc(p:^play.Program,views:[]View,loaded:f64,seconds:int)->core.Kind {
    s:=&p.own.session
    v:=s.valley
    path:[dynamic]View
    defer delete(path)
    for one in views do if one.name=="path" do append(&path,one)
    if v==nil || v.step==0 || len(path)<2 { fmt.eprintln("not a wide world"); os.exit(2) }
    start_gpu(p,true) or_return
    leg,begun:=0,0.0
    at,yaw,there:=along(path[:],&leg,&begun,0)
    if !there { fmt.eprintln("the path has no length"); os.exit(2) }
    from:=time.tick_now()
    s.player=move.State{pos=here(v,at.x,at.y,at.z+24)}
    own.move_cells(s,&p.engine.errors) or_return
    for own.hold(s) {
        _=picture(p,{eye=s.player.pos+{0,0,26},yaw=yaw},true) or_return
        own.move_cells(s,&p.engine.errors) or_return
    }
    ground:=milliseconds(from)
    settle(p) or_return
    fmt.printf("%s: map %.0f ms, then ground at the start after %.0f ms and all in reach after %.0f ms\n",s.path,loaded,ground,milliseconds(from))

    whole,card,cells:[dynamic]f64
    parts:[dynamic]Parts
    defer { delete(whole); delete(card); delete(cells); delete(parts) }
    waits,falls,torn,late,near,on_card,copies,n:=0,0,0,0,0,0,0,0
    begin:=time.tick_now()
    for ;n<seconds*RATE;n+=1 {
        at,yaw,there=along(path[:],&leg,&begun,f64(n)*FAST/RATE)
        if !there do break
        sin,cos:=math.sincos(math.to_radians(yaw))
        s.player.pos,s.player.velocity=here(v,at.x,at.y,at.z+24),{FAST*cos,FAST*sin,0}
        from=time.tick_now()
        own.move_cells(s,&p.engine.errors) or_return
        took:=milliseconds(from)
        append(&cells,took)
        if own.hold(s) do waits+=1
        space:=own.collision(&s.space)
        if space.trace(space.data,s.player.pos,s.player.pos-{0,0,16},{-15,-15,-24},{15,15,32}).fraction==1 do falls+=1
        if torn_cells(v)>0 do torn+=1
        t:=picture(p,{eye=s.player.pos+{0,0,26},yaw=yaw},true) or_return
        s.player.pos=here(v,at.x,at.y,at.z+24)
        copies=max(copies,int(p.display.scene.scene.tally[.Things].drawn))
        append(&whole,t[.Total]+took)
        append(&card,t[.Gpu])
        gpu:=&p.display.gpu
        upload:=time.duration_milliseconds(gpu.level.cells.took)
        waiting:=time.duration_milliseconds(gpu.waited)-t[.Gpu]
        append(&parts,Parts{n,t[.Total]+took,{.Cells=took,.View=t[.Walk]+t[.Picture],.Upload=upload,
            .Record=t[.Submit]-upload-waiting,.Card=t[.Gpu],.Waiting=waiting},gpu.level.cells.last_bytes})
        near,on_card=max(near,v.report.bytes),max(on_card,held_on_card(p))
        free_all(context.temp_allocator)
        due:=time.Duration(n+1)*time.Second/RATE
        if left:=due-time.tick_since(begin);left>0 { time.accurate_sleep(left) } else { late+=1 }
    }
    fmt.printf("drive: %d pictures, %.1f km at 90 m/s; %d waits, %d without ground, %d with a hole or two pieces in one place, %d late\n",
        n,f64(n)*90/RATE/1000,waits,falls,torn,late)
    slice.sort_by(parts[:],proc(a,b:Parts)->bool { return a.total>b.total })
    for one in parts[:min(5,len(parts))] {
        fmt.printf("long: picture %4d  %6.2f ms =",one.n,one.total)
        for ms,part in one.ms do fmt.printf("  %v %.2f",part,ms)
        fmt.printf("  (%d KB sent)\n",one.sent>>10)
    }
    if copies>0 do fmt.println("copies in a picture, at most:",copies)
    percentiles("cells, main thread",cells[:])
    percentiles("graphics card",card[:])
    percentiles("whole picture",whole[:])
    fmt.printf("MB at most: cells in memory %.1f and on the card %.0f; program at the end %.1f, ever %.1f\n",
        megabytes(near),megabytes(on_card),megabytes(int(tracker.current_memory_allocated)),megabytes(int(tracker.peak_memory_allocated)))
    ok:=waits==0 && falls==0 && torn==0 && near<=128<<20+(maker!=nil ? 64*maker.keeps : 0) && on_card<=256<<20 && (len(whole)==0 || whole[(99*len(whole)-1)/100]<=LONGEST)
    fmt.println(ok ? "stress: passed" : "stress: FAILED")
    if !ok do os.exit(1)
    return .None
}

// What one sees at the beginning of the path while the far ground still comes: a picture 1, 3 and 6 s after the player may move.
first_seconds :: proc(p:^play.Program,views:[]View,folder:string)->core.Kind {
    s:=&p.own.session
    v:=s.valley
    k:=0
    for k<len(views) && views[k].name!="path" do k+=1
    if v==nil || v.step==0 || k==len(views) { fmt.eprintln("not a wide world with a path"); os.exit(2) }
    start_gpu(p,false) or_return
    one:=views[k]
    saved,begun:=0,false
    moments:=[3]int{1,3,6}
    from:=time.tick_now()
    for saved<3 {
        // The centre may move with the first call.
        s.player=move.State{pos=here(v,f64(one.eye.x),f64(one.eye.y),f64(one.eye.z)+24)}
        own.move_cells(s,&p.engine.errors) or_return
        if !begun && own.hold(s) { time.sleep(time.Millisecond); from=time.tick_now() }
        else do begun=true
        s.player=move.State{pos=here(v,f64(one.eye.x),f64(one.eye.y),f64(one.eye.z)+24)}
        _=picture(p,{eye=s.player.pos+{0,0,26},yaw=one.yaw},false) or_return
        _=render.game_frame(&p.display.gpu,&p.display.scene) or_return
        free_all(context.temp_allocator)
        after:=moments[saved]
        if !begun || milliseconds(from)<f64(after)*1000 do continue
        render.save_png(&p.display.gpu,fmt.tprintf("%s/%s_%ds.png",folder,s.path,after)) or_return
        fmt.printf("after %d s: %d areas there, %d cells and areas on their way\n",after,len(v.live),v.report.waiting)
        saved+=1
    }
    return .None
}

// The cell 40 across and up from the middle, and the same 22 areas back: what lies around them is the same file.
twins :: proc(p:^play.Program)->core.Kind {
    s:=&p.own.session
    v:=s.valley
    if v==nil || v.step==0 || v.ground.count.x<352 { fmt.eprintln("only for a world 352 cells wide"); os.exit(2) }
    start_gpu(p,false) or_return
    size:=f64(v.ground.size)
    first:=make([][4]byte,WIDTH*HEIGHT)
    defer delete(first)
    different,worst:=0,0
    for k in 0..<16 {
        for far in 0..<2 {
            cell:=f64(far==0 ? 40 : -136)
            // To the middle of the cell first, so that the centre is the same cell for both.
            s.player=move.State{pos=here(v,(cell+0.5)*size,(cell+0.5)*size,24)}
            own.move_cells(s,&p.engine.errors) or_return
            inside:=[2]f64{0.1+0.05*f64(k),0.5}
            s.player.pos=here(v,(cell+inside.x)*size,(cell+inside.y)*size,24)
            s.yaw=f32(k)*22.5
            settle(p) or_return
            eye:=s.player.pos+{0,0,26.3}
            _=picture(p,{eye=eye,yaw=s.yaw,pitch=f32(k%4)*3},false) or_return
            _=render.game_frame(&p.display.gpu,&p.display.scene) or_return
            now:=(cast([^][4]byte)p.display.gpu.target.readback.mapped)[:WIDTH*HEIGHT]
            if far==0 { copy(first,now); continue }
            dots:=0
            for d,i in now do dots+=int(d!=first[i])
            different+=int(dots>0)
            worst=max(worst,dots)
            if k==0 || dots>0 do render.save_png(&p.display.gpu,fmt.tprintf("%s/twin_%d.png",os.args[2],k)) or_return
        }
        free_all(context.temp_allocator)
    }
    way:=176*size/32000
    fmt.printf("twins: 16 pairs of pictures %.0f km apart, %d differ, at most %d dots\n",way*math.sqrt(f64(2)),different,worst)
    if different>0 do os.exit(1)
    return .None
}
