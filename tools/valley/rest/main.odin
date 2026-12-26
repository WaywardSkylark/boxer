// SPDX-License-Identifier: GPL-2.0-or-later
// Puts the ground and the things of a valley in cells into the physics world, lets everything fall into place, and walks
// up to each thing to push it. See ../README.md.
package main

import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import "../../../src/core"
import "../../../src/lib/cells"
import "../../../src/lib/ecs"
import "../../../src/lib/models/md3"
import "../../../src/lib/physics"
import "../../../src/own"
import "../../../src/own/move"
import "../../../src/things"
import w "../../../src/world"

MASK :: 0x2010001 // as own/walk.odin

stop :: proc(args:..any) -> ! {
    fmt.eprintln(..args)
    os.exit(1)
}

load :: proc(path:string)->^w.World {
    bytes,err:=os.read_entire_file(path,context.allocator)
    if err!=nil do stop("cannot read",path,err)
    defer delete(bytes)
    world:=new(w.World)
    errors:core.Errors
    if w.load(world,bytes,&errors)!=.None do stop(path,string(errors.message[:errors.length]))
    return world
}

Walk :: struct { cells:own.Cells, things:own.Things }
trace :: proc(data:rawptr,start,end,mins,maxs:move.Vec)->move.Hit {
    k:=cast(^Walk)data
    t:=own.trace_cells(&k.cells,start,end,mins,maxs,MASK)
    return own.trace_things(&k.things,start,end,mins,maxs,{t.fraction,t.endpos,t.plane.normal,t.allsolid,t.surface_flags&2!=0})
}
contents :: proc(data:rawptr,p:move.Vec)->i32 { return own.contents_cells(&(cast(^Walk)data).cells,p) }

main :: proc() {
    if len(os.args)!=3 do stop("usage: valley-rest FOLDER small|medium|large, FOLDER holds maps and models")
    folder,size:=os.args[1],os.args[2]
    name:=fmt.aprintf("%s/maps/valley_%s_cells",folder,size)
    text,err:=os.read_entire_file(strings.concatenate({name,".list"}),context.allocator)
    if err!=nil do stop("cannot read the list",err)
    // Every thing has a model as large as its body. A barrel's body has no size to ask for.
    for e in things.CATALOGUE {
        path:=fmt.tprintf("%s/models/things/%s.md3",folder,e.name)
        bytes,unread:=os.read_entire_file(path,context.allocator)
        if unread!=nil do stop("cannot read",path,unread)
        model,bad:=md3.read(bytes)
        if bad!="" do stop(path,bad)
        if box,ok:=e.shapes[0].solid.(physics.Box);ok && model.frames[0].bounds!={-box.half,box.half} do stop(path,"has another size than its body")
    }
    lines:=strings.split_lines(string(text))
    word:=strings.fields(lines[0])
    scratch:=make([]byte,8<<20)
    largest_room,largest_temp,most_used:=0,0,f64(0)
    number :: proc(s:string)->int {
        n,sign:=0,1
        for c in s { if c=='-' { sign= -1 } else { n=n*10+int(c-'0') } }
        return n*sign
    }
    side,from,count:=number(word[3]),number(word[5]),number(word[7])

    world:things.World
    low,high:=cells.Cell{i32(from),i32(from)},cells.Cell{i32(from+count-1),i32(from+count-1)}
    if e:=things.init(&world,{size=f32(side),low=low,high=high,floor=-8192,room=4000});e!=.None do stop("things",e)
    k:Walk
    k.cells={base=load(strings.concatenate({name,".bsp"})),size=f32(side),from=from,count=count,worlds=make([]^w.World,count*count)}
    grounds:[dynamic]f64
    triangles,total:=0,0
    for y in low.y..=high.y do for x in low.x..=high.x {
        cell:=load(fmt.tprintf("%s/%d_%d.bsp",name,x,y))
        k.cells.worlds[int(y-low.y)*count+int(x-low.x)]=cell
        start:=time.tick_now()
        // In a block of the size the list promises, as the program loads it.
        counts:=strings.fields(lines[1+int(y-low.y)*count+int(x-low.x)])
        if counts[12]!="ground" || counts[14]!="rim" || counts[16]!="things" do stop("the list has no counts for physics")
        room:=own.things_room(number(counts[13]),number(counts[15]),number(counts[17]))
        block:mem.Arena
        mem.arena_init(&block,make([]byte,room))
        temp:mem.Arena
        mem.arena_init(&temp,scratch)
        ready,reason:=own.things_load(cell,{x,y},f32(side),mem.arena_allocator(&block),mem.arena_allocator(&temp))
        append(&grounds,time.duration_milliseconds(time.tick_since(start)))
        if ready==nil do stop("cell",x,y,reason)
        largest_room,most_used,largest_temp=max(largest_room,room),max(most_used,f64(block.offset)/f64(room)),max(largest_temp,temp.peak_used)
        starts:=ready.starts
        if e:=things.enter(&world,{x,y},ready.ground,starts);e!=.None do stop("cell",x,y,e)
        if e:=things.set_active(&world,{x,y},true);e!=.None do stop("cell",x,y,e)
        total+=len(starts)
        for i in 0..<cell.models[1].surfaces do triangles+=int(cell.surfaces[cell.models[1].first_surface+i].indices)/3
        free_all(context.temp_allocator)
    }

    // Down, and still.
    for _ in 0..<20*things.STEPS_A_SECOND do if things.step(&world)!=.None do stop("step")
    awake,deepest,highest:=0,f32(0),f32(0)
    for object in ecs.owners(&world.objects,world.loose) {
        place,_:=ecs.get(&world.objects,object,world.place)
        body,_:=ecs.get(&world.objects,object,world.body)
        awake+=int(!physics.asleep(&world.bodies,body.handle))
        // What the walk stands on, against what physics lies on.
        t:=own.trace_cells(&k.cells,place.at+{0,0,64},place.at-{0,0,512},{},{},MASK)
        above:=place.at.z-t.endpos.z
        deepest,highest=min(deepest,above-10),max(highest,above)
    }
    loose:=len(ecs.owners(&world.objects,world.loose))
    slice.sort(grounds[:])
    fmt.printf("%v cells, %v ground triangles, %v things, %v of them loose; ground for physics: middle %.2f ms, most %.2f\n",
        count*count,triangles,total,loose,grounds[len(grounds)/2],grounds[len(grounds)-1])
    fmt.printf("in a cell's block at most %v bytes, up to %.0f%% of it used; temporary at most %v bytes\n",largest_room,most_used*100,largest_temp)
    fmt.printf("after 20 s: %v awake, %v lost, the middle of the highest %.1f over the walk's ground, of the lowest %.1f\n",awake,world.lost,highest,deepest+10)
    if world.lost>0 || deepest+10<10 do stop("something fell through the ground")

    // To every loose thing: the player stands beside it on the ground and walks at it, from up to four sides.
    k.things.world=&world
    space:=move.Space{&k,trace,contents}
    met:=0
    sideways:=[4][3]f32{{-70,0,0},{70,0,0},{0,-70,0},{0,70,0}}
    times:[dynamic]f64
    for object in ecs.owners(&world.objects,world.loose) {
        sides: for side in 0..<4 {
            p,_:=ecs.get(&world.objects,object,world.place)
            begun:=p.at
            beside:=begun+sideways[side]
            down:=trace(&k,beside+{0,0,150},beside-{0,0,300},{-15,-15,-24},{15,15,32})
            if down.solid || down.fraction==1 do continue
            s:=move.State{pos=down.end}
            k.things.under=0
            for _ in 0..<60 {
                way:=p.at-s.pos
                input:=move.Input{ms=16,axes={127,0,0},yaw=math.atan2(way.y,way.x)*180/math.PI}
                start:=time.tick_now()
                own.carry(&k.things,&s,space)
                s=move.advance(s,input,space)
                if own.after(&k.things,&s,input)!=.None do stop("step")
                append(&times,time.duration_milliseconds(time.tick_since(start)))
                if move.length(p.at-begun)>16 { met+=1; break sides }
            }
        }
    }
    slice.sort(times[:])
    fmt.printf("pushed %v of %v, %v lost; walk and things for 16 ms: middle %.3f ms, 99th %.3f\n",
        met,loose,world.lost,times[len(times)/2],times[len(times)*99/100])
    if world.lost>0 || met<loose*95/100 do stop("the walk and the things don't work together")
}
