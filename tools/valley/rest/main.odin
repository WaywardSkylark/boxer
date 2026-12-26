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

Thrown :: struct { from,speed,at,out:[3]f32 } // towards a face there

// Throws 300 to 600 of them, or all, and gives them two seconds. None may get into anything the walk knows, not for one step.
throw :: proc(world:^things.World,k:^Walk,all:[]Thrown,what:string) {
    Crate :: struct { handle:physics.Handle, using t:Thrown }
    list:[dynamic]Thrown
    defer delete(list)
    for i:=0;i<len(all);i+=max(1,len(all)/300) do append(&list,all[i])
    crates:[dynamic]Crate
    defer delete(crates)
    for t,i in list {
        if own.trace_cells(&k.cells,t.from,t.from,-18,18,MASK).startsolid do continue
        shapes:=[1]physics.Shape{{solid=physics.Box{16},place={turn=1},density=1,friction=0.5}}
        handle,err:=physics.create(&world.bodies,{number=1<<60+u64(i),kind=.Free,gravity=1,place={at=t.from,turn=1},speed=t.speed,shapes=shapes[:]})
        if err!=.None do stop("a crate to throw",err)
        append(&crates,Crate{handle,t})
    }
    for tick in 0..<2*things.STEPS_A_SECOND {
        if things.step(world)!=.None do stop("step")
        // The eight-unit core stays inside the crate at any orientation.
        // Test it against the independent walk brushes throughout flight.
        for c in crates {
            p,ok:=physics.place_of(&world.bodies,c.handle)
            if !ok || own.trace_cells(&k.cells,p.at,p.at,-8,8,MASK).startsolid do stop("crate inside",what,tick,c.t,p.at)
        }
    }
    for c in crates do physics.remove(&world.bodies,c.handle)
    fmt.printf("%v of %v crates thrown at %s with 300 units a second, none got inside\n",len(crates),len(list),what)
    if len(crates)*3<len(list) || len(crates)==0 do stop("too few places to throw from")
}

// Every upright face of a cell's ground, and every wall and post the walk knows, stops a thing where it stops the walk,
// and no thrown crate gets in.
walls :: proc(world:^things.World,k:^Walk,yard:=false) {
    Face :: struct { at,out:[3]f32 }
    faces:[dynamic]Face
    for cell in k.cells.worlds {
        m:=cell.models[1]
        for s in cell.surfaces[m.first_surface:][:m.surfaces] {
            corners,ids:=cell.vertices[s.first_vertex:][:s.vertices],cell.indices[s.first_index:][:s.indices]
            for i:=0;i<len(ids);i+=3 {
                a,b,c:=corners[ids[i]],corners[ids[i+1]],corners[ids[i+2]]
                if abs(a.normal.z)<0.01 do append(&faces,Face{(a.xyz+b.xyz+c.xyz)/3,a.normal})
            }
        }
    }
    // The walk's own blocks, so that one missing for things is noticed: the four sides near the top.
    blocks:=0
    trees,roofs:[dynamic]Thrown
    for cell,number in k.cells.worlds do for b in cell.brushes {
        if len(b.sides)==0 do continue
        material:=w.name(cell.shaders[b.sides[0].shader].name[:])
        // A block is in every cell it touches. These two count once, where their middle is.
        at:=(b.bounds[0]+b.bounds[1])/2
        home:=int(math.floor(at.x/k.cells.size))-k.cells.from+(int(math.floor(at.y/k.cells.size))-k.cells.from)*k.cells.count==number
        if material=="textures/boxer/metal" && home {
            // A roof. Down on both slopes, and up under the edges of both eaves, 20 units from the walls.
            for side in 0..<2 {
                edge:=b.bounds[side].y
                x:=(b.bounds[side].x+at.x)/2
                append(&roofs,Thrown{{x,(edge+at.y)/2,b.bounds[1].z+24},{0,0,-300},{x,(edge+at.y)/2,at.z},{0,0,1}})
                append(&roofs,Thrown{{at.x,edge,b.bounds[0].z-60},{0,0,300},{at.x,edge,b.bounds[0].z},{0,0,-1}})
            }
        }
        if material!="textures/boxer/wall" do continue
        size:=b.bounds[1]-b.bounds[0]
        // Trees are square and 14, 20 or 22 wide, posts and lamps 12 and 10.
        tree:=size.x==size.y && (size.x==14 || size.x==20 || size.x==22)
        if !tree do blocks+=1
        middle:=(b.bounds[0]+b.bounds[1])/2
        // Near the top, but a tree where a crate from the ground meets it.
        middle.z=tree ? b.bounds[0].z+48 : b.bounds[1].z-8
        turn:=len(trees)%4 // each tree from another side
        for axis in 0..<2 do for side in 0..<2 {
            f:=Face{at=middle}
            f.at[axis]=b.bounds[side][axis]
            f.out[axis]=f32(2*side-1)
            append(&faces,f)
            if tree && home && turn==axis*2+side do append(&trees,Thrown{f.at+f.out*48,f.out*-300,f.at,f.out})
        }
    }
    asked,open:=0,0
    good:[dynamic]Face
    SMALL :: 4.0
    for f in faces {
        from,way:=f.at+f.out*40,f.out*-60
        t:=own.trace_cells(&k.cells,from,from+way,-SMALL,SMALL,MASK)
        // Behind another wall, or the face of a step that lies under the ground.
        if t.startsolid || t.fraction*60<30 || t.fraction==1 do continue
        asked+=1
        hit,met:=physics.sweep(&world.bodies,physics.Box{SMALL},{at=from,turn=1},way)
        // A slope beside it can stop the walk a little earlier, but at the face itself things have to stop.
        if !met || hit.part*60>max(t.fraction*60+2,40-SMALL+0.5) {
            open+=1
            if open<=5 do fmt.println("open to things:",f.at,t.fraction*60,hit.part*60,met)
        } else { append(&good,f) }
    }
    fmt.printf("%v upright faces that stop the walk, %v of them don't stop things; %v walls and posts, %v trees and %v roofs among them\n",asked,open,blocks,len(trees),len(roofs)/4)
    if asked==0 || (!yard && blocks==0) || open>0 do stop("things get through walls")

    // The walk and things land on the same roof, and bump against the same one from below.
    for r in roofs {
        way:=r.speed*0.5
        a:=own.trace_cells(&k.cells,r.from,r.from+way,-SMALL,SMALL,MASK)
        b,met:=physics.sweep(&world.bodies,physics.Box{SMALL},{at=r.from,turn=1},way)
        if a.startsolid || a.fraction==1 do continue
        if !met || abs(b.part-a.fraction)*150>1 do stop("a roof isn't where the walk has it",r,a.fraction,b.part,met)
    }

    thrown:[dynamic]Thrown
    for f in good do append(&thrown,Thrown{f.at+f.out*48,f.out*-300,f.at,f.out})
    throw(world,k,thrown[:],"walls and posts")
    if yard do return
    if len(trees)==0 || len(roofs)==0 do stop("no trees or no roofs")
    throw(world,k,trees[:],"trees")
    throw(world,k,roofs[:],"roofs")
}

main :: proc() {
    if len(os.args)<3 do stop("usage: valley-rest FOLDER small|medium|large|yard [contacts], FOLDER holds maps and models")
    folder,size:=os.args[1],os.args[2]
    name:=fmt.aprintf("%s/maps/valley_%s_cells",folder,size)
    if size=="yard" do name=fmt.aprintf("%s/maps/yard",folder)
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
        // In a block of the size the list promises, as the program loads it.
        counts:=strings.fields(lines[1+int(y-low.y)*count+int(x-low.x)])
        if counts[12]!="ground" || counts[14]!="rim" || counts[16]!="things" do stop("the list has no counts for physics")
        room:=own.things_room(number(counts[13]),number(counts[15]),number(counts[17]))
        block:mem.Arena
        mem.arena_init(&block,make([]byte,room))
        temp:mem.Arena
        mem.arena_init(&temp,scratch)
        // The fastest of five, so that other programs don't count.
        ready:^own.Cell_Things
        reason:string
        fastest:=max(f64)
        for _ in 0..<5 {
            mem.arena_free_all(&block)
            mem.arena_free_all(&temp)
            start:=time.tick_now()
            ready,reason=own.things_load(cell,{x,y},f32(side),mem.arena_allocator(&block),mem.arena_allocator(&temp))
            fastest=min(fastest,time.duration_milliseconds(time.tick_since(start)))
        }
        append(&grounds,fastest)
        if ready==nil do stop("cell",x,y,reason)
        largest_room,most_used,largest_temp=max(largest_room,room),max(most_used,f64(block.offset)/f64(room)),max(largest_temp,temp.peak_used)
        starts:=ready.starts
        if e:=things.enter(&world,{x,y},ready.ground,starts,ready.friction);e!=.None do stop("cell",x,y,e)
        if e:=things.set_active(&world,{x,y},true);e!=.None do stop("cell",x,y,e)
        total+=len(starts)
        for i in 0..<cell.models[1].surfaces do triangles+=int(cell.surfaces[cell.models[1].first_surface+i].indices)/3
        free_all(context.temp_allocator)
    }

    if size=="yard" { check_yard(&world,&k,name); check_machine(&world,name); return }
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
    fmt.printf("%v cells, %v triangles for physics, %v things, %v of them loose; made in: middle %.2f ms, 99th %.2f, most %.2f\n",
        count*count,triangles,total,loose,grounds[len(grounds)/2],grounds[(99*len(grounds)-1)/100],grounds[len(grounds)-1])
    fmt.printf("in a cell's block at most %v bytes, up to %.0f%% of it used; temporary at most %v bytes\n",largest_room,most_used*100,largest_temp)
    fmt.printf("after 20 s: %v awake, %v lost, the middle of the highest %.1f over the walk's ground, of the lowest %.1f\n",awake,world.lost,highest,deepest+10)
    if world.lost>0 || deepest+10<10 do stop("something fell through the ground")

    walls(&world,&k)

    // To every loose thing: the player stands beside it on the ground and walks at it, from up to four sides.
    k.things.world=&world
    space:=move.Space{&k,trace,contents}
    met:=0
    sideways:=[4][3]f32{{-70,0,0},{70,0,0},{0,-70,0},{0,70,0}}
    times:[dynamic]f64
    for object in ecs.owners(&world.objects,world.loose) {
        sides: for direction in 0..<4 {
            p,_:=ecs.get(&world.objects,object,world.place)
            begun:=p.at
            beside:=begun+sideways[direction]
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
