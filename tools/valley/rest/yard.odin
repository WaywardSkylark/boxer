// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "../../../src/lib/physics"
import "../../../src/own"
import "../../../src/own/move"
import "../../../src/things"

check_yard :: proc(world:^things.World,k:^Walk,name:string) {
    bytes,err:=os.read_entire_file(fmt.tprintf("%s.starts",name),context.allocator)
    if err!=nil do stop("starts",err)
    text:=string(bytes[:])
    count:=0
    k.things.world=world
    space:=move.Space{k,trace,contents}
    for line in strings.split_lines_iterator(&text) {
        f:=strings.fields(line)
        if len(f)==0 do continue
        if len(f)!=6 do stop("bad start",line)
        p:move.Vec
        for &x,i in p {
            n,ok:=strconv.parse_f64(f[i+1])
            if !ok do stop("bad coordinate",line)
            x=f32(n)
        }
        // Full 2.6 x 1.5 x 3 metre envelope, with a unit above the floor.
        centre:=p+{0,0,49}
        half:=move.Vec{42,24,48}
        t:=own.trace_cells(&k.cells,centre,centre-{0,0,2},-half,half,MASK)
        hit,met:=physics.sweep(&world.bodies,physics.Box{half},{at=centre,turn=1},{0,0,-2})
        if !met || hit.part<=0 || t.startsolid || t.fraction==1 do stop("blocked or floating",line,t.fraction,hit.part)
        // Use the ordinary player controller on the approach to each station.
        // At the strip cross both material boundaries, and climb the first ramp.
        state:=move.State{pos=p+{0,0,24.125},grounded=true}
        distance:=f32(6*32)
        if f[0]=="strip" do distance=2*k.cells.size
        if f[0]=="terraces" do distance=20*32
        for _ in 0..<1000 {
            state=move.advance(state,{ms=16,axes={127,0,0}},space)
            if state.pos.x>=p.x+distance do break
        }
        if state.pos.x<p.x+distance || state.pos.z<p.z || (f[0]=="terraces" && state.pos.z<2*32+24) {
            stop("walk stopped short",line,state.pos)
        }
        count+=1
    }
    if count!=6 do stop("missing start")
    fmt.println(count,"starts and approaches clear")

    // The same sliding block at 6 m/s must stop progressively later.
    previous:f32
    for i in 0..<3 {
        at:=move.Vec{320+f32(i)*k.cells.size,768,8.125}
        shapes:=[1]physics.Shape{{solid=physics.Box{{32,16,8}},place={turn=1},density=1,friction=0.8}}
        h,bad:=physics.create(&world.bodies,{number=1<<60,kind=.Free,gravity=1,place={at=at,turn=1},speed={192,0,0},shapes=shapes[:]})
        if bad!=.None do stop("slider",bad)
        for _ in 0..<3*things.STEPS_A_SECOND do if things.step(world)!=.None do stop("step")
        p,_:=physics.place_of(&world.bodies,h)
        d:=p.at.x-at.x
        fmt.printf("strip %d stopped after %.3f m\n",i,d/32)
        speed,_,_:=physics.motion_of(&world.bodies,h)
        if d<=previous || p.at.z<7 || move.length(speed)>1 do stop("grip or ground",i,p)
        previous=d
        physics.remove(&world.bodies,h)
    }
    walls(world,k,true)
}
