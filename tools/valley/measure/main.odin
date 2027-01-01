// SPDX-License-Identifier: GPL-2.0-or-later
// Loads a map in the program itself, without a window, and measures the pictures a camera list asks
// for, or walks the map to check it. See ../README.md.
package main

import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import c "../../../src/console"
import "../../../src/core"
import "../../../src/own"
import "../../../src/own/move"
import "../../../src/play"
import "../../../src/render"
import w "../../../src/world"

WIDTH,HEIGHT :: 1600,900
REPEATS :: 60

View :: struct { name:string, eye:move.Vec, pitch,yaw:f32 }
Phase :: enum { Walk, Picture, Submit, Gpu, Total }

milliseconds :: proc(from:time.Tick)->f64 { return time.duration_milliseconds(time.tick_since(from)) }

read_views :: proc(path:string)->(views:[dynamic]View) {
    data,err:=os.read_entire_file(path,context.allocator)
    if err!=nil {
        fmt.eprintln("cannot read",path,err)
        os.exit(1)
    }
    defer delete(data)
    text:=string(data)
    for line in strings.split_lines_iterator(&text) {
        parts:=strings.fields(line)
        defer delete(parts)
        if len(parts)!=6 do continue
        v:=View{name=strings.clone(parts[0])}
        numbers:[5]f32
        for &x,i in numbers do x,_=strconv.parse_f32(parts[i+1])
        v.eye,v.pitch,v.yaw={numbers[0],numbers[1],numbers[2]},numbers[3],numbers[4]
        append(&views,v)
    }
    return
}

start_gpu :: proc(p:^play.Program,timed:bool)->core.Kind {
    d:=p.display
    gpu:=&d.gpu
    gamma:=gpu.gamma
    render.start(gpu,&p.engine.errors,nil,false,false,d.textures) or_return
    render.set_gamma(gpu,gamma)
    render.attach_map(gpu,&d.scene.scene,&p.fs) or_return
    render.resize(gpu,{WIDTH,HEIGHT}) or_return
    render.sync_video(gpu,&d.scene) or_return
    // A timed picture is drawn but not copied back, so it can't be saved.
    return timed ? render.time_offscreen(gpu) : .None
}

// One picture as the walk makes it. The steps are timed apart; a picture without a window waits for
// the graphics processor, so Submit is the rest of that call.
picture :: proc(p:^play.Program,v:View,gpu:bool)->(t:[Phase]f64,kind:core.Kind) {
    s:=&p.own.session
    s.player=move.State{pos=v.eye-{0,0,26},grounded=true}
    s.pitch,s.yaw=v.pitch,v.yaw
    from:=time.tick_now()
    _=move.advance(s.player,move.Input{ms=16,yaw=v.yaw,axes={127,0,0}},own.collision(&s.space))
    t[.Walk]=milliseconds(from)
    p.real+=16
    from=time.tick_now()
    play.begin_frame(p) or_return
    own.view(s,&p.modules.media.render,&p.modules.media.config,&p.shell) or_return
    t[.Picture]=milliseconds(from)
    if gpu {
        from=time.tick_now()
        _=render.game_frame(&p.display.gpu,&p.display.scene) or_return
        whole:=milliseconds(from)
        t[.Gpu]=render.gpu_ms(&p.display.gpu) or_return
        t[.Submit]=whole-t[.Gpu]
    }
    for phase in Phase do if phase!=.Total do t[.Total]+=t[phase]
    return
}

triangles :: proc(p:^play.Program)->(count:int) {
    for b in p.display.scene.scene.batches do count+=int(b.count)/3
    return
}

report :: proc(name:string,rows:[][Phase]f64,draws,tris:int,picture_only:=false) {
    fmt.printf("%-9s %5d draws %8d triangles",name,draws,tris)
    values:=make([]f64,len(rows))
    defer delete(values)
    for phase in Phase {
        if picture_only && phase!=.Picture && phase!=.Total do continue
        for row,i in rows do values[i]=row[phase]
        slice.sort(values)
        n:=len(values)
        fmt.printf("  %v %.2f/%.2f",phase,(values[(n-1)/2]+values[n/2])/2,values[(99*n-1)/100])
    }
    fmt.println()
}

// Cells shown as none or both of their pieces.
torn_cells :: proc(v:^own.Valley)->(n:int) {
    // An area that has just come, far away, is drawn once the graphics card has its far ground.
    for a in v.live do if !a.gone && render.cell_ready(v.paint.gpu,a.far.handle) do for &e,k in a.entries do if e.bytes>0 {
        near,far:=own.pieces_shown(a,k)
        if near==far do n+=1
    }
    return
}

// Loaded cells that aren't on the graphics card yet.
waiting_cells :: proc(v:^own.Valley)->(n:int) {
    for a in v.live do for &e in a.entries do if e.near.mesh.parts!=nil && e.near.shown==0 do n+=1
    return
}

// Pictures until every cell in reach is there and drawn. Nothing to wait for in a map of one piece.
settle :: proc(p:^play.Program,draw:=true)->core.Kind {
    s:=&p.own.session
    if s.valley==nil do return .None
    from:=time.tick_now()
    for milliseconds(from)<20000 {
        own.move_cells(s,&p.engine.errors) or_return
        coming:=s.valley.report.missing+s.valley.report.waiting
        if draw do coming+=torn_cells(s.valley)+waiting_cells(s.valley)
        if coming==0 do return .None
        if !draw { time.sleep(time.Millisecond); continue }
        play.begin_frame(p) or_return
        own.view(s,&p.modules.media.render,&p.modules.media.config,&p.shell) or_return
        _=render.game_frame(&p.display.gpu,&p.display.scene) or_return
    }
    fmt.eprintln("cells: not all there after 20 s")
    os.exit(1)
}

save :: proc(p:^play.Program,views:[]View,folder:string)->core.Kind {
    for v,i in views {
        if v.name=="path" || (i>0 && views[i-1].name==v.name && i+1<len(views) && views[i+1].name==v.name) do continue
        s:=&p.own.session
        at:=v.eye
        // The centre may have moved since the last one.
        if s.valley!=nil do at=here(s.valley,f64(at.x),f64(at.y),f64(at.z))
        s.player=move.State{pos=at-{0,0,26}}
        s.pitch,s.yaw=v.pitch,v.yaw
        settle(p) or_return
        play.begin_frame(p) or_return
        own.view(s,&p.modules.media.render,&p.modules.media.config,&p.shell) or_return
        _=render.game_frame(&p.display.gpu,&p.display.scene) or_return
        render.save_png(&p.display.gpu,fmt.tprintf("%s/%s_%s_%d.png",folder,s.path,v.name,i)) or_return
    }
    return .None
}

measure :: proc(p:^play.Program,views:[]View,gpu:bool)->core.Kind {
    checksum:u64=14695981039346656037
    mix :: proc(sum:^u64,x:int) { sum^=(sum^~u64(x))*1099511628211 }
    fmt.println("milliseconds, median/99th percentile")
    for i:=0;i<len(views); {
        last:=i+1
        for last<len(views) && views[last].name==views[i].name do last+=1
        group:=views[i:last]
        i=last
        if group[0].name=="path" do continue
        for _ in 0..<10 do picture(p,group[0],gpu) or_return
        count:=len(group)==1 ? REPEATS : len(group)
        rows:=make([][Phase]f64,count)
        defer delete(rows)
        draws,most:=0,0
        for &row,k in rows {
            row=picture(p,group[k%len(group)],gpu) or_return
            draws=max(draws,len(p.display.scene.scene.batches))
            most=max(most,triangles(p))
            mix(&checksum,len(p.display.scene.scene.batches))
            mix(&checksum,triangles(p))
            free_all(context.temp_allocator)
        }
        report(group[0].name,rows,draws,most)
    }
    fmt.printf("checksum %x, dropped %d\n",checksum,p.display.scene.scene.dropped)
    return .None
}

// The ground you see must be the ground you stand on, and the whole road must be walkable.
check :: proc(p:^play.Program,views:[]View)->bool {
    s:=&p.own.session
    space:=own.collision(&s.space)
    world:=&p.display.scene.bsp
    cells,covered,wrong:=0,0,0
    for surface in world.surfaces[:world.models[0].surfaces] {
        points:=world.vertices[surface.first_vertex:][:surface.vertices]
        ids:=world.indices[surface.first_index:][:surface.indices]
        for k:=0;k<len(ids);k+=3 {
            a,b,d:=points[ids[k]].xyz,points[ids[k+1]].xyz,points[ids[k+2]].xyz
            u,v:=b-a,d-a
            // Half a ground cell, seen from above.
            if u.x*v.y-u.y*v.x!= -128*128 || w.name(world.shaders[surface.shader].name[:])=="textures/odinray_test_move/mat6_water" do continue
            cells+=1
            middle:=(a+b+d)/3
            t:=w.trace(world,middle+{0,0,4},middle-{0,0,4},{},0,1)
            // Something standing on the spot is no error.
            if t.startsolid && !t.allsolid do t=w.trace(world,middle+{0,0,0.5},middle-{0,0,4},{},0,1)
            if t.startsolid { covered+=1; continue }
            if t.fraction==1 || abs(t.endpos.z-middle.z)>0.3 do wrong+=1
        }
    }
    fmt.printf("ground: %d triangles, %d under something else, %d without the same ground to stand on\n",cells,covered,wrong)

    state:=s.player
    for _ in 0..<60 do state=move.advance(state,{ms=16},space)
    fmt.println("start: standing",state.grounded,state.pos)
    ok:=wrong==0 && cells>0 && state.grounded

    first:=true
    steps:=0
    for v in views {
        if v.name!="path" do continue
        if first { state=move.State{pos=v.eye+{0,0,40}}; first=false }
        limit:=steps+20000
        for steps<limit {
            d:=v.eye-state.pos
            if d.x*d.x+d.y*d.y<32*32 do break
            yaw:=math.atan2(d.y,d.x)*(180/math.PI)
            state=move.advance(state,{ms=16,yaw=yaw,axes={127,0,0}},space)
            steps+=1
            if state.pos.z<v.eye.z-4000 do limit=steps
        }
        if steps>=limit {
            fmt.println("road: stuck at",state.pos,"on the way to",v.eye)
            return false
        }
    }
    fmt.printf("road: walked to the end in %.0f s\n",f64(steps)*0.016)
    return ok && !first
}

megabytes :: proc(bytes:int)->f64 { return f64(bytes)/(1<<20) }
size :: proc(s:[]$T)->int { return len(s)*size_of(T) }

run :: proc(p:^play.Program)->core.Kind {
    root,home,name,mode:=os.args[1],os.args[2],os.args[3],os.args[4]
    play.display(p,false) or_return
    play.set_pixels(p.display,WIDTH,HEIGHT)
    play.init(p,{"+set","fs_basepath",root,"+set","s_initsound","0","+set","r_fullscreen","0","+set","r_mode","-1",
        "+set","r_customwidth","1600","+set","r_customheight","900"},home,{}) or_return
    if mode=="entities" || mode=="copies" {
        views:=read_views(fmt.tprintf("%s/base/maps/%s.cameras",root,name))
        defer delete(views)
        defer {for v in views do delete(v.name)}
        if len(views)<3 do return play.fail(p,"Missing test cameras")
        folder:=len(os.args)==6 ? os.args[5] : ""
        return towers(p,name,views[:],folder,mode=="copies")
    }
    from:=time.tick_now()
    c.execute_line(&p.shell.console,fmt.tprintf("devmap %s",name)) or_return
    play.frame(p,16) or_return
    if !p.own.walking {
        fmt.println("not loaded:",p.own.session.message)
        return .None
    }
    loaded:=milliseconds(from)
    views:=read_views(fmt.tprintf("%s/base/maps/%s.cameras",root,name))
    defer delete(views)
    defer {for v in views do delete(v.name)}
    if mode=="cells" do return cell_check(p,os.args[5])
    if mode=="check" {
        if !check(p,views[:]) do os.exit(1)
        return .None
    }
    if mode=="pictures" {
        start_gpu(p,false) or_return
        return save(p,views[:],os.args[5])
    }
    if mode=="things" {
        start_gpu(p,false) or_return
        for v in views do if v.name=="path" do return photos(p,v.eye,os.args[5])
        return play.fail(p,"No road in the camera list")
    }
    if mode=="cull" {
        start_gpu(p,false) or_return
        return cull(p,views[:])
    }
    if mode=="twins" do return twins(p)
    if mode=="first" do return first_seconds(p,views[:],os.args[5])
    if mode=="stress" {
        seconds:=SECONDS
        if len(os.args)==6 do seconds=strconv.parse_int(os.args[5]) or_else 0
        if seconds<1 { fmt.eprintln("stress: how many seconds?"); os.exit(2) }
        return stress(p,views[:],loaded,seconds)
    }
    if strings.has_prefix(mode,"cost") {
        start_gpu(p,true) or_return
        return cost(p,views[:],mode=="cost-all")
    }
    if strings.has_prefix(mode,"drive") {
        draw:=mode=="drive-draw" || mode=="drive-draw-cold"
        if draw do start_gpu(p,true) or_return
        return drive(p,views[:],mode=="drive-all" ? 1000 : 40,strings.has_suffix(mode,"cold"),draw)
    }
    if p.own.session.valley!=nil do return play.fail(p,"This map is streamed, and cpu and gpu time only a map in one piece. Use stress, or cost for its path")
    gpu:=mode=="gpu"
    if gpu do start_gpu(p,true) or_return
    first:=milliseconds(from)
    world,scene:=&p.display.scene.bsp,&p.display.scene.scene
    from=time.tick_now()
    again:w.World
    w.load(&again,world.data,&p.engine.errors) or_return
    fmt.printf("%s: load %.0f ms, with the graphics processor's part %.0f ms; of it reading and checking the map %.0f ms\n",
        name,loaded,first,milliseconds(from))
    w.destroy(&again)
    fmt.printf("MB: map file %.1f; collision in it %.1f and beside it %.1f; vertices kept for drawing %.1f; room for one picture %.1f\n",
        megabytes(len(world.data)),
        megabytes(size(world.sides)+len(world.brushes)*size_of(w.Disk_Brush)+size(world.leaf_brushes)+len(world.planes)*size_of(w.Disk_Plane)),
        megabytes(size(world.brushes)+size(world.planes)),
        megabytes(cap(scene.vertices)*size_of(scene.vertices[0])),
        megabytes(cap(scene.output)*size_of(scene.output[0])+cap(scene.indices)*4+cap(scene.scratch)*size_of(scene.scratch[0])))
    measure(p,views[:],gpu) or_return
    if gpu do fmt.println("graphics processor:",string(cstring(&p.display.gpu.properties.deviceName[0])))
    fmt.printf("MB: allocated at most %.0f\n",megabytes(int(tracker.peak_memory_allocated)))
    return .None
}

tracker:mem.Tracking_Allocator
maker:^own.Maker // for a world made on the way: a game's own tool imports this one, sets it and calls main

main :: proc() {
    ok:=false
    if len(os.args)==5 do ok=os.args[4]=="copies" || os.args[4]=="entities" || os.args[4]=="check" || os.args[4]=="cull" || os.args[4]=="stress" || os.args[4]=="twins" || os.args[4]=="cost" || os.args[4]=="cost-all" || os.args[4]=="cpu" || os.args[4]=="gpu" ||
        os.args[4]=="drive" || os.args[4]=="drive-all" || os.args[4]=="drive-cold" ||
        os.args[4]=="drive-draw" || os.args[4]=="drive-draw-cold"
    if len(os.args)==6 do ok=os.args[4]=="copies" || os.args[4]=="entities" || os.args[4]=="pictures" || os.args[4]=="cells" || os.args[4]=="things" || os.args[4]=="first" || os.args[4]=="stress"
    if !ok {
        fmt.eprintln("usage: measure ROOT HOME MAP check|cull|stress|twins|cost|cost-all|cpu|gpu|drive|drive-all|drive-cold|drive-draw|drive-draw-cold\n       measure ROOT HOME MAP pictures|cells|things|first FOLDER\n       measure ROOT HOME MAP entities|copies [FOLDER]\n       measure ROOT HOME MAP stress [SECONDS]")
        os.exit(2)
    }
    original:=context.allocator
    mem.tracking_allocator_init(&tracker,context.allocator)
    context.allocator=mem.tracking_allocator(&tracker)
    p:=new(play.Program)
    p.game.maker=maker
    result:=run(p)
    if result!=.None {
        for e in ([2]^core.Errors{&p.engine.errors,&p.local.errors}) do fmt.eprintln(result,string(e.message[:e.length]))
    }
    play.destroy(p)
    free(p)
    context.allocator=original
    for _,a in tracker.allocation_map do fmt.eprintln("unreleased",a.location)
    clean:=len(tracker.allocation_map)==0
    mem.tracking_allocator_destroy(&tracker)
    if result!=.None || !clean do os.exit(1)
}
