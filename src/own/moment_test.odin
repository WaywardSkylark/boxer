// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:hash"
import "core:log"
import "core:testing"
import "core:time"
import "../core"
import "../lib/ecs"
import "../lib/physics"
import "../things"
import "../walker"
import "move"

// The machine walks among crates, the player pushes one and rides a lift, cells come: ten seconds, three times from the
// same moment.
@(test)
same_ten_seconds_again :: proc(t:^testing.T) {
    text :: `{ "classname" "thing" "what" "crate" "number" "1" "origin" "150 64 16" }
        { "classname" "thing" "what" "crate" "number" "2" "origin" "700 420 16" }
        { "classname" "thing" "what" "crate" "number" "3" "origin" "700 420 48" }
        { "classname" "thing" "what" "crate" "number" "4" "origin" "560 370 200" "settle" "1" }
        { "classname" "thing" "what" "lift" "number" "5" "origin" "1200 64 4" "to" "1200 64 200" "travel" "3" "loops" "1" }`
    r:=open_trial(t,"trial",text,"ground 2 rim 4 things 5")
    defer close_trial(r)
    s:=&r.s
    testing.expect_value(t,start_cells(s,&r.fs,&r.errors,true),core.Kind.None)
    until_ground(t,r)

    d:=walker.HARE
    machine:walker.Machine
    at:=physics.Place{at={300,400,f32(walker.height_over_ground(&d,0.5))*things.METRE},turn=1}
    testing.expect_value(t,walker.build(&machine,&s.valley.things.world.bodies,&d,1<<61,at,things.METRE,0.5),physics.Error.None)

    // One picture is one step here, so that the machine's control runs with each.
    STEP :: 1.0/things.STEPS_A_SECOND
    tick :: proc(t:^testing.T,r:^Trial,d:^walker.Design,m:^walker.Machine,stick,yaw:f32) {
        s,o:=&r.s,&r.s.valley.things
        bodies:=&o.world.bodies
        testing.expect_value(t,move_cells(s,&r.errors,0),core.Kind.None)
        testing.expect(t,!hold(s))
        poses:=walker.steer(m,bodies,d,{move={f64(stick),0}},STEP,things.METRE)
        testing.expect_value(t,walker.before(m,bodies,d,&poses,STEP,things.METRE),physics.Error.None)
        o.left=0
        input:=move.Input{ms=17,yaw=yaw,axes={127*stick,0,0}}
        s.yaw=yaw
        carry(o,&s.player,collision(&s.space))
        s.player=move.advance(s.player,input,collision(&s.space))
        testing.expect_value(t,after(o,&s.player,input),things.Error.None)
        walker.after(m,bodies,d,STEP,things.METRE)
    }
    bits :: proc(s:^Session)->u64 {
        w:=s.valley.things.world
        // Without the ground: which far cells are there differs from time to time.
        list:=make([dynamic]physics.Handle,context.temp_allocator)
        for h in physics.bodies(&w.bodies) {
            number,_:=physics.number_of(&w.bodies,h)
            if c,ok:=w.cells[u32(number>>32)];!ok || c.ground!=h do append(&list,h)
        }
        a,_:=physics.save_part(&w.bodies,list[:],context.temp_allocator)
        b,_:=ecs.save(&w.objects,context.temp_allocator)
        defer free_all(context.temp_allocator)
        return hash.fnv64a(a,hash.fnv64a(b))~w.clock
    }
    Seen :: struct { bits:u64, player:move.State, machine:walker.Machine }

    for _ in 0..<120 do tick(t,r,&d,&machine,1,0)
    none,_:=go_back(s,&r.errors)
    testing.expect(t,none!="")
    testing.expect_value(t,save_moment(s),"")
    kept:=machine
    first:=make([]Seen,600)
    defer delete(first)
    crates,begun:=0,s.player.pos
    for &seen,i in first {
        tick(t,r,&d,&machine,i<450 ? 1 : 0,0)
        seen={bits(s),s.player,machine}
        crates=max(crates,len(physics.moved(&s.valley.things.world.bodies)))
    }
    testing.expectf(t,move.length(s.player.pos-begun)>500 && crates>12,"%v moved, player at %v",crates,s.player.pos)
    for round in 0..<2 {
        // Away from there, so that other cells come and go.
        for _ in 0..<60+200*round do tick(t,r,&d,&machine,1,f32(180*round))
        s.player.pos+={1500*f32(round),0,0}
        for _ in 0..<30 do testing.expect_value(t,move_cells(s,&r.errors,0),core.Kind.None)
        start:=time.tick_now()
        why,kind:=go_back(s,&r.errors)
        log.infof("back in %.2f ms, %v cells",time.duration_milliseconds(time.tick_since(start)),s.valley.report.ready)
        testing.expect(t,why=="" && kind==.None)
        machine=kept
        for seen,i in first {
            tick(t,r,&d,&machine,i<450 ? 1 : 0,0)
            if s.player==seen.player && machine==seen.machine && bits(s)==seen.bits do continue
            testing.expectf(t,false,"round %v, step %v: player %v machine %v",round,i+1,s.player==seen.player,machine==seen.machine)
            return
        }
    }
    // So far that the ground of the moment has gone.
    here:=s.player
    s.player.pos={-20000,-20000,24}
    for _ in 0..<3000 do testing.expect_value(t,move_cells(s,&r.errors,0),core.Kind.None)
    before:=s.player
    why,_:=go_back(s,&r.errors)
    testing.expect(t,why!="" && s.player==before)
    s.player=here
}
