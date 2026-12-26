// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import "../../../src/core"
import "../../../src/lib/ecs"
import "../../../src/own"
import "../../../src/own/move"
import "../../../src/play"

SPEED :: 30*32.0 // 30 m/s
RATE :: 60
LIMIT :: 2.0 // ms of the main thread for cells, 99th percentile

// The place on the road after so many units, and the way it goes there.
on_road :: proc(path:[]move.Vec,distance:f32)->(at,way:move.Vec,ok:bool) {
    rest:=distance
    for i in 1..<len(path) {
        d:=path[i]-path[i-1]
        length:=math.sqrt(d.x*d.x+d.y*d.y)
        if rest<=length do return path[i-1]+d*(rest/length),d*(1/length),true
        rest-=length
    }
    return path[len(path)-1],{},false
}

percentiles :: proc(name:string,values:[]f64) {
    if len(values)==0 do return
    slice.sort(values)
    n:=len(values)
    fmt.printf("%-28s %6d  median %.3f  99th %.3f  worst %.3f ms\n",name,n,values[n/2],values[(99*n-1)/100],values[n-1])
}

// Along the road at 30 m/s and 60 pictures a second in real time, the player's box pushed along just
// above the ground. Fails when a picture had no ground, or when cells took too long on the main thread,
// and with drawing when a cell was not shown as exactly one of its two pieces.
drive :: proc(p:^play.Program,views:[]View,seconds:int,cold,draw:bool)->core.Kind {
    s:=&p.own.session
    if s.valley==nil {
        fmt.eprintln("not a map in cells")
        os.exit(2)
    }
    path:[dynamic]move.Vec
    defer delete(path)
    for v in views do if v.name=="path" do append(&path,v.eye)
    errors:=&p.engine.errors
    folder:=fmt.tprintf("%s/base/maps/%s",os.args[1],s.path)
    if cold {
        // Every cell there is now goes, and then the files leave the system's memory.
        own.stop_cells(s)
        list,err:=os.read_all_directory_by_path(folder,context.allocator)
        defer os.file_info_slice_delete(list,context.allocator)
        count:=0
        for f in list do if strings.has_suffix(f.name,".bsp") && forget(f.fullpath) do count+=1
        if err!=nil || count<len(list) || count==0 {
            fmt.eprintln("cold: only on Linux, and only with the cells as files of their own")
            os.exit(2)
        }
        own.start_cells(s,&p.fs,errors,false,&p.display.scene,&p.display.gpu) or_return
        fmt.printf("cold: %d files\n",count)
    }

    s.player=move.State{pos=path[0]+{0,0,20}}
    from:=time.tick_now()
    own.move_cells(s,errors) or_return
    for own.hold(s) {
        if draw { _=picture(p,{eye=path[0]+{0,0,46}},true) or_return } else { time.sleep(time.Millisecond) }
        own.move_cells(s,errors) or_return
    }
    fmt.printf("start: ground after %.0f ms",milliseconds(from))
    settle(p,draw) or_return
    fmt.printf(", all %d cells after %.0f ms, %.1f MB\n",s.valley.report.ready,milliseconds(from),megabytes(s.valley.report.bytes))

    quiet,busy,walks,pictures,gpu,whole,steps:[dynamic]f64
    defer { delete(quiet); delete(busy); delete(walks); delete(pictures); delete(gpu); delete(whole); delete(steps) }
    late,no_ground,changes,most,torn:=0,0,0,0,0
    begin:=time.tick_now()
    k:=0
    for ;k<seconds*RATE;k+=1 {
        at,way,ok:=on_road(path[:],f32(k)*SPEED/RATE)
        if !ok do break
        s.player.pos,s.player.velocity=at+{0,0,30},way*SPEED
        from=time.tick_now()
        own.move_cells(s,errors) or_return
        took:=milliseconds(from)
        // Ready counts only after everything it does.
        if len(s.valley.report.changes)>0 { append(&busy,took); changes+=len(s.valley.report.changes) } else { append(&quiet,took) }
        most=max(most,s.valley.report.bytes)
        if !own.hold(s) {
            from=time.tick_now()
            space:=own.collision(&s.space)
            under:=space.trace(space.data,s.player.pos,s.player.pos-{0,0,120},{-15,-15,-24},{15,15,32})
            _=move.advance(s.player,{ms=16,yaw=math.atan2(way.y,way.x)*(180/math.PI),axes={127,0,0}},space)
            append(&walks,milliseconds(from))
            if s.space.things!=nil {
                from=time.tick_now()
                if own.after(s.space.things,&s.player,{ms=16})!=.None do s.valley.broken=true
                append(&steps,milliseconds(from))
            }
            if under.fraction==1 do no_ground+=1
        }
        if draw {
            for &e in s.valley.entries do if e.near.on==e.far.on { torn+=1; break }
            t:=picture(p,{eye=s.player.pos+{0,0,26},yaw=math.atan2(way.y,way.x)*(180/math.PI)},true) or_return
            append(&pictures,t[.Picture]+t[.Submit])
            append(&gpu,t[.Gpu])
            append(&whole,t[.Total]+took)
        }
        free_all(context.temp_allocator)
        due:=time.Duration(k+1)*time.Second/RATE
        if left:=due-time.tick_since(begin);left>0 { time.accurate_sleep(left) } else { late+=1 }
    }
    fmt.printf("drive: %d pictures, %.1f km, %d changes of cells, at most %.1f MB; %d waiting for ground, %d without ground, %d with a hole or two pieces in one place, %d late\n",
        k,f64(k)*30/RATE/1000,changes,megabytes(most),s.valley.held,no_ground,torn,late)
    all:=slice.concatenate([][]f64{quiet[:],busy[:]})
    defer delete(all)
    percentiles("cells, every picture",all)
    percentiles("cells, nothing changed",quiet[:])
    percentiles("cells, some changed",busy[:])
    percentiles("walk",walks[:])
    percentiles("things",steps[:])
    percentiles("drawing, main thread",pictures[:])
    percentiles("drawing, graphics card",gpu[:])
    percentiles("everything in a picture",whole[:])
    reads,loads:[dynamic]f64
    defer { delete(reads); delete(loads) }
    for e in s.valley.entries do if e.loads>0 {
        append(&reads,time.duration_milliseconds(e.read))
        append(&loads,time.duration_milliseconds(e.took))
    }
    percentiles("reading one file",reads[:])
    percentiles("reading, checking, building",loads[:])

    // Memory: five times to the end of the first 2 km and back, waiting for all cells at each stop.
    bytes,program,card:[5]int
    for round in 0..<5 {
        for step in 0..=40 {
            at,_,_:=on_road(path[:],f32(step<=20 ? step : 40-step)*3200)
            s.player.pos,s.player.velocity=at+{0,0,30},{}
            settle(p,draw) or_return
        }
        free_all(context.temp_allocator)
        // What is on its way out goes in steps, a few in each picture.
        for _ in 0..<200 do own.move_cells(s,errors) or_return
        for page in p.display.gpu.level.cells.pages do card[round]+=page.size
        bytes[round],program[round]=s.valley.report.bytes,int(tracker.current_memory_allocated)
    }
    fmt.println("MB after each of five times there and back: cells, program, graphics card")
    for k in 0..<5 do fmt.printf("  %.1f  %.1f  %.0f\n",megabytes(bytes[k]),megabytes(program[k]),megabytes(card[k]))
    slice.sort(all)
    lost:=0
    if s.space.things!=nil {
        lost=s.space.things.world.lost
        fmt.printf("things: %d loaded, %d lost\n",len(ecs.owners(&s.space.things.world.objects,s.space.things.world.place)),lost)
    }
    ok:=s.valley.held==0 && no_ground==0 && torn==0 && lost==0 && !s.valley.broken && changes>0 && all[(99*len(all)-1)/100]<=LIMIT &&
        bytes[4]<=bytes[0] && program[4]<=program[0]+64<<10 && card[4]<=card[0]
    fmt.println(ok ? "drive: passed" : "drive: FAILED")
    if !ok do os.exit(1)
    return .None
}
