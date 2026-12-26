// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "../../../src/core"
import "../../../src/lib/ecs"
import "../../../src/own"
import "../../../src/own/move"
import "../../../src/play"
import "../../../src/render"
import "../../../src/things"

// Four pictures from the player's eyes: a crate, the same one pushed, and a lift at two heights.
photos :: proc(p:^play.Program,start:move.Vec,folder:string)->core.Kind {
    s:=&p.own.session
    if s.space.things==nil do return play.fail(p,"No things in this map")
    world:=s.space.things.world
    // The nearest of its kind, and the walk stands on the ground beside it, on the side where the road comes from.
    beside :: proc(p:^play.Program,world:^things.World,from:move.Vec,kind:string,away:f32)->(object:ecs.Handle,err:core.Kind) {
        s:=&p.own.session
        s.player=move.State{pos=from+{0,0,40}}
        settle(p) or_return
        wanted,_:=things.find_entry(kind)
        best:=max(f32)
        for t,i in ecs.values(&world.objects,world.thing) {
            if t.number!=wanted do continue
            h:=ecs.owners(&world.objects,world.thing)[i]
            place,_:=ecs.get(&world.objects,h,world.place)
            if d:=move.length(place.at-from);d<best do best,object=d,h
        }
        if best==max(f32) do return {},play.fail(p,"None of this kind near")
        place,_:=ecs.get(&world.objects,object,world.place)
        way:=place.at-from
        way.z=0
        at:=place.at-move.unit(way)*away
        space:=own.collision(&s.space)
        down:=space.trace(space.data,at+{0,0,200},at-{0,0,400},{-15,-15,-24},{15,15,32})
        s.player=move.State{pos=down.end}
        settle(p) or_return
        return
    }
    steps :: proc(p:^play.Program,count:int,forward:f32)->core.Kind {
        s:=&p.own.session
        for _ in 0..<count {
            input:=move.Input{ms=16,yaw=s.yaw,axes={forward,0,0}}
            own.carry(s.space.things,&s.player,own.collision(&s.space))
            s.player=move.advance(s.player,input,own.collision(&s.space))
            if own.after(s.space.things,&s.player,input)!=.None do return play.fail(p,"Things stopped")
        }
        return .None
    }
    look_at :: proc(s:^own.Session,world:^things.World,object:ecs.Handle)->move.Vec {
        place,_:=ecs.get(&world.objects,object,world.place)
        way:=place.at-s.player.pos-{0,0,move.eye(s.player)}
        s.yaw=math.atan2(way.y,way.x)*(180/math.PI)
        s.pitch= -math.atan2(way.z,math.sqrt(way.x*way.x+way.y*way.y))*(180/math.PI)
        return place.at
    }
    shot :: proc(p:^play.Program,folder,name:string)->core.Kind {
        play.begin_frame(p) or_return
        own.view(&p.own.session,&p.modules.media.render,&p.modules.media.config,&p.shell) or_return
        _=render.game_frame(&p.display.gpu,&p.display.scene) or_return
        render.save_png(&p.display.gpu,fmt.tprintf("%s/%s.png",folder,name)) or_return
        return .None
    }

    crate:=beside(p,world,start,"crate",130) or_return
    steps(p,300,0) or_return
    before:=look_at(s,world,crate)
    shot(p,folder,"crate") or_return
    // Always towards it, or the walk slips off at a corner. Then back, to see it.
    for _ in 0..<120 {
        _=look_at(s,world,crate)
        steps(p,1,127) or_return
    }
    steps(p,25,-127) or_return
    after:=look_at(s,world,crate)
    shot(p,folder,"pushed") or_return
    fmt.println("the crate was at",before,"and is at",after)

    lift:=beside(p,world,start,"lift",260) or_return
    for name in ([2]string{"lift_1","lift_2"}) {
        steps(p,100,0) or_return
        fmt.println(name,"at",look_at(s,world,lift))
        shot(p,folder,name) or_return
    }
    fmt.printf("things: %d drawn in %d groups\n",len(s.valley.look.places),len(s.valley.look.groups))
    return .None
}
