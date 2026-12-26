// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import la "core:math/linalg"
import "core:time"
import "../../../src/core"
import "../../../src/lib/physics"
import "../../../src/play"
import "../../../src/render"
import "../../../src/render/api"
import ms "../../../src/render/mapscene"
import "../../../src/own/move"
import w "../../../src/world"

// Each camera sees part of the same 100 by 100 grid. Shuffle model
// assignments by a coprime stride, keeping all places in model order.
towers :: proc(p:^play.Program,name:string,views:[]View,folder:string,instanced:bool)->core.Kind {
    play.begin_level(p) or_return
    g:=&p.display.scene
    ms.load_world(g,fmt.tprintf("maps/%s.bsp",name)) or_return
    g.scene.reverse_depth=true
    s:=&g.scene
    photos:=folder!=""
    total:=photos ? 384 : 10000
    places:=make([]physics.Place,total)
    defer delete(places)
    models:[8]api.Handle
    groups:=make([]ms.Copies,len(models))
    defer delete(groups)
    for &id,i in models {
        id=ms.register_model(g,fmt.tprintf("models/tower%d.md3",i)) or_return
        if id<=0 || g.models[id-1].levels.count!=2 do return play.fail(p,"Run the valley model generator first")
        if instanced && !ms.prepare_copies(g,id) do return play.fail(p,"Tower material not supported")
        groups[i]={id,i*(total/8),total/8}
    }
    play.end_level(p) or_return
    for &place,i in places {
        n:=i*3571%total
        x,y:=f32(n%100)*640-31680,f32(n/100)*640-31680
        if photos {
            x= -3600+f32(n%24)*140
            y= -5274+f32(n/24)*140
        }
        hit:=w.trace(&g.bsp,{x,y,20000},{x,y,-20000},{},0,1)
        if hit.fraction==1 do return play.fail(p,"No valley ground beneath test grid")
        a:=f32(n)*0.017
        place={at=hit.endpos,turn=quaternion(x=f32(0),y=f32(0),z=math.sin(a),w=math.cos(a))}
    }
    // Only the control needs larger per-picture arrays. Keep the
    // production entity limit and the ordinary entity submission path.
    if !instanced {
        reserve(&g.entities,total)
        reserve(&s.batches,cap(s.batches)+2*total)
    }
    start_gpu(p,!photos) or_return
    checksum:=u64(14695981039346656037)
    for v in views[:3] {
        ref:=api.Refdef{view_origin=v.eye,view_axis=move.axes(v.yaw,v.pitch),width=WIDTH,height=HEIGHT,fov_x=90,fov_y=58.7155}
        ms.begin_frame(g,0)
        ms.render_scene(g,&ref) or_return
        world_draws:=len(s.batches)
        rows:[REPEATS][Phase]f64
        draws,tris:=0,0
        samples:=photos ? 1 : REPEATS
        warm:=photos ? 0 : 10
        for step in 0..<warm+samples {
            from:=time.tick_now()
            ms.begin_frame(g,0)
            if instanced {
                if !ms.draw_copies(g,places,groups[:]) do return play.fail(p,"Bad tower list")
            } else {
                for place,i in places {
                    e:=api.Entity{kind=.Model,model=models[i/(total/8)],origin=place.at,
                        axis=transmute(api.Axes)la.matrix3_from_quaternion_f32(place.turn)}
                    ms.add_entity(g,&e) or_return
                }
            }
            ms.render_scene(g,&ref) or_return
            cpu:=milliseconds(from)
            _=render.game_frame(&p.display.gpu,g) or_return
            elapsed:=milliseconds(from)
            if s.dropped!=0 do return play.fail(p,"Dropped test geometry")
            if step>=warm {
                rows[step-warm][.Picture]=cpu
                rows[step-warm][.Total]=elapsed
                now:=triangles(p)
                for d in s.copies.draws do now+=int(d.part.count/3)*int(d.count)
                batches:=len(s.batches)+len(s.copies.draws)
                if step>warm && (draws!=batches || tris!=now) do return play.fail(p,"Unstable draw list")
                draws,tris=batches,now
            }
            free_all(context.temp_allocator)
        }
        // Each fixture has two surfaces in both levels. The ordinary path
        // emits one batch per surface, even when the materials agree.
        model_draws:=len(s.batches)+len(s.copies.draws)-world_draws
        visible:=instanced ? len(s.copies.poses) : model_draws/2
        if visible==0 || (instanced && model_draws>2*len(models)) do return play.fail(p,"Unexpected copy count")
        checksum=(checksum~u64(visible))*1099511628211
        checksum=(checksum~u64(tris))*1099511628211
        fmt.printf("%s: %d visible, %d model draws, dropped %d\n",v.name,visible,model_draws,s.dropped)
        if photos {
            render.save_png(&p.display.gpu,fmt.tprintf("%s/%s.png",folder,v.name)) or_return
        } else {
            report(v.name,rows[:],draws,tris,true)
        }
    }
    fmt.printf("visibility and triangle checksum %x\n",checksum)
    return .None
}
