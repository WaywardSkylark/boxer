// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "../core"
import "../lib/ecs"
import "../lib/physics"
import "../render/api"
import ms "../render/mapscene"
import "../things"
import "move"

// What is drawn of the things: all places in one list, grouped by model. The renderer borrows it for one picture.
Things_Look :: struct {
    game:^ms.Game, // nil without a picture
    models:[things.MOST]api.Handle, // 0: this kind has none, and isn't drawn
    machine_part:api.Handle,
    places:[dynamic]ms.Instance,
    groups:[dynamic]ms.Copies,
}

// Before the level is complete. A kind without a usable model stays invisible, and the console says so.
@(private)
start_look :: proc(l:^Things_Look,game:^ms.Game,lists:^things.Lists)->core.Kind {
    l.game=game
    for e,i in lists.things {
        // New ones get rising handles, which is the order draw_copies wants.
        id:=ms.register_model(game,fmt.tprintf("models/things/%s.md3",e.name)) or_return
        if id>0 && ms.prepare_copies(game,id) do l.models[i]=id
        if l.models[i]!=0 && e.kind!=.Fixed do game.scene.daylight.moving[id]=true
    }
    l.machine_part=ms.register_model(game,"models/machines/part.md3") or_return
    part:=l.machine_part
    if part==0 do part=l.models[0]
    if part!=0 && ms.prepare_copies(game,part) do game.scene.daylight.part=part
    ms.prepare_sun(&game.scene)
    return .None
}

// Where everything is now. Between two steps a thing goes on as fast as it was in the last one, or it would stutter: the
// pictures don't come in step. Not what the player stands on, because they are only carried in steps too.
list_things :: proc(o:^Things,l:^Things_Look) {
    resize(&l.places,0)
    resize(&l.groups,0)
    if o.world==nil do return
    w:=o.world
    kinds:=w.def.lists.things
    all,of:=ecs.values(&w.objects,w.thing),ecs.owners(&w.objects,w.thing)
    counts,next:[things.MOST]int
    for t in all do if l.models[t.number]!=0 do counts[t.number]+=1
    total:=0
    for id,i in l.models[:len(kinds)] do if id!=0 {
        next[i]=total
        append(&l.groups,ms.Copies{id,total,counts[i]})
        total+=counts[i]
    }
    resize(&l.places,total)
    since:=f32(o.left)/(1000*things.STEPS_A_SECOND)
    // All three parts usually enter and leave together. Check their owners in
    // case a saved world loaded them in a different order.
    places,po:=ecs.values(&w.objects,w.place),ecs.owners(&w.objects,w.place)
    bodies,bo:=ecs.values(&w.objects,w.body),ecs.owners(&w.objects,w.body)
    for t,k in all {
        if l.models[t.number]==0 do continue
        p:things.Place
        if k<len(po) && po[k]==of[k] {
            p=places[k]
        } else {
            place,_:=ecs.get(&w.objects,of[k],w.place)
            p=place^
        }
        if since!=0 && kinds[t.number].kind!=.Fixed {
            body:^things.Body
            if k<len(bo) && bo[k]==of[k] {
                body=&bodies[k]
            } else {
                body,_=ecs.get(&w.objects,of[k],w.body)
            }
            if body!=nil && !body.still && body.handle!=o.under {
                speed,_,_:=physics.motion_of(&w.bodies,body.handle)
                p.at+=speed*since
                // Only sleeping loose bodies can stay cached. Lifts can start and
                // stop without appearing in the moved list on their last step.
                if kinds[t.number].kind==.Free && speed=={} {
                    body.still=physics.asleep(&w.bodies,body.handle)
                }
            }
        }
        l.places[next[t.number]]=p
        next[t.number]+=1
    }
}

// The things and the copies in the cells as seen from a place. Between clear_scene and render_scene, for a game that draws its own view too.
draw_copies :: proc(s:^Session,eye:move.Vec) {
    v:=s.valley
    if v==nil || v.look.game==nil do return
    list_things(&v.things,&v.look)
    list_copies(v,eye)
    // A refusal is in the console, once for each reason.
    _=ms.draw_copies(v.look.game,v.look.places[:],v.look.groups[:])
}
