// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:mem"
import "core:slice"
import "../lib/cells"
import "../lib/physics"
import "../things"
import w "../world"
import "move"

// What the walk has to do with the things of a map in cells: they stop the player, carry them and get pushed. The
// walk itself knows nothing of it. Without a thing near, every trace gives exactly what it gave before.
Things :: struct {
    world:^things.World, // nil in a map without cells
    player:physics.Handle, // follows the walk, so that crates don't fall through the player
    under:physics.Handle, // the thing the player stands on
    under_at:move.Vec, // and where it was then
    left:int, // of the time, in 1/60000 s
    ride:^Ride, // the machine, from the first walk on
    valley:^Valley, // for the ground under it
}

PLAYER :: 1 // the number of the player's body. Room 0, so no thing has it
PUSH_FORCE :: 400_000 // moves a crate of one metre well, two of them on one another slowly
PUSH_SPEED :: 120 // units a second
MOST_STEPS :: 4 // for one picture. What is more is left out: the things get slower for a moment

// The nearest of what a trace has found already and the things. The ground is in the physics world too, but the trace ends
// 1/8 unit before it, so on the way that is left there is none.
trace_things :: proc(o:^Things,start,end,mins,maxs:move.Vec,found:move.Hit)->move.Hit {
    if o==nil || o.world==nil || found.solid do return found
    way:=found.end-start
    hit,met:=physics.sweep(&o.world.bodies,physics.Box{(maxs-mins)/2},{at=start+(mins+maxs)/2,turn=1},way,o.player)
    if !met || hit.triangle>=0 do return found
    if hit.depth>0 {
        // A crate was pushed into the player, or a lift rose into them: they may get out, but no deeper.
        if start==end {
            t:=found
            t.solid=hit.depth>1
            return t
        }
        // Along its side counts as out, or the walk would hang on a crate that leans a little.
        if move.dot(way,hit.normal)>=(hit.depth<1 ? -0.1*move.length(way) : 0) do return found
        return {end=start,normal=hit.normal}
    }
    // 1/8 unit before it, as before the map. The walk counts on that when it steps down beside something.
    part:=max(hit.part+0.125/min(move.dot(way,hit.normal),-0.001),0)
    return {fraction=found.fraction*part,end=start+way*part,normal=hit.normal}
}

// Before the walk: the player goes along with what they stand on.
carry :: proc(o:^Things,s:^move.State,space:move.Space) {
    if o.world==nil || o.under==0 do return
    place,ok:=physics.place_of(&o.world.bodies,o.under)
    way:=place.at-o.under_at
    o.under_at=place.at
    if !ok || way=={} || move.length(way)>4*things.METRE do return
    t:=space.trace(space.data,s.pos,s.pos+way,{-15,-15,-24},{15,15,top(s)})
    if !t.solid do s.pos=t.end
}

let_go :: proc(o:^Things) {
    drop_ride(&o.ride)
    if o.world==nil do return
    things.destroy(o.world)
    free(o.world)
    o^={}
}

// After the walk: pushes what is in the way, then the things get their time.
after :: proc(o:^Things,s:^move.State,input:move.Input)->things.Error {
    if o.world==nil do return .None
    bodies:=&o.world.bodies
    // A body that goes wherever the walk goes would knock the machine over. The walk still stops at it.
    beside:=at_machine(o,s.pos)
    if (input.noclip || beside) && o.player!=0 {
        physics.remove(bodies,o.player)
        o.player=0
    }
    if input.noclip {
        o.under=0
    } else {
        if o.player==0 && !beside {
            // A little smaller than the player: touching is the walk's affair.
            shapes:=[1]physics.Shape{{solid=physics.Box{{14,14,25}},place={at={0,0,3},turn=1},friction=0.2}}
            oops:physics.Error
            o.player,oops=physics.create(bodies,{number=PLAYER,kind=.Driven,place={at=s.pos,turn=1},shapes=shapes[:]})
            if oops!=.None do return .Out_Of_Memory
        }
        push(o,s,input)
    }

    stand(o,s) // before it moves on
    o.left+=input.ms*things.STEPS_A_SECOND
    steps:=o.left/1000
    o.left%=1000
    if steps>MOST_STEPS do steps,o.left=MOST_STEPS,0
    for i in 0..<steps {
        if o.player!=0 {
            place,_:=physics.place_of(bodies,o.player)
            way:=s.pos-place.at
            // Faster than 45 metres a second is no walk but a jump to another place, and must not sweep things along.
            if move.length(way)>0.75*things.METRE*f32(steps-i) {
                physics.set_place(bodies,o.player,{s.pos,1})
                way=0
            }
            physics.set_motion(bodies,o.player,way/(f32(steps-i)*things.STEP),0)
        }
        ride_before(o)
        things.step(o.world) or_return
        ride_after(o)
    }
    return .None
}

@(private)
top :: proc(s:^move.State)->f32 { return s.crouch ? 16 : 32 }

@(private)
stand :: proc(o:^Things,s:^move.State) {
    o.under=0
    if !s.grounded do return
    lo,hi:=move.Vec{-15,-15,-24},move.Vec{15,15,top(s)}
    hit,met:=physics.sweep(&o.world.bodies,physics.Box{(hi-lo)/2},{at=s.pos+(lo+hi)/2,turn=1},{0,0,-0.25},o.player)
    if !met || hit.triangle>=0 || hit.normal.z<0.7 do return
    place,_:=physics.place_of(&o.world.bodies,hit.body)
    o.under,o.under_at=hit.body,place.at
}

@(private)
push :: proc(o:^Things,s:^move.State,input:move.Input) {
    view:=move.axes(input.yaw,0)
    dir:=move.unit(view[0]*input.axes.x-view[1]*input.axes.y)
    if dir=={} do return
    bodies:=&o.world.bodies
    lo,hi:=move.Vec{-15,-15,-24},move.Vec{15,15,top(s)}
    hit,met:=physics.sweep(bodies,physics.Box{(hi-lo)/2},{at=s.pos+(lo+hi)/2,turn=1},dir,o.player)
    if !met || hit.triangle>=0 || move.dot(dir,hit.normal)>-0.5 || mine(o,hit.body) do return // the machine would fall
    mass,centre,_:=physics.mass_of(bodies,hit.body)
    speed,_,_:=physics.motion_of(bodies,hit.body)
    lack:=PUSH_SPEED-move.dot(speed,dir)
    if mass==0 || lack<=0 do return // a post or a lift, or fast enough
    // At half its height, or it falls over.
    physics.push(bodies,hit.body,dir*min(mass*lack,PUSH_FORCE*f32(input.ms)/1000),{hit.at.x,hit.at.y,centre.z})
    things.pushed(o.world,hit.body)
}

// What a cell brings along for its things. All of it is in the block it was loaded to.
Cell_Things :: struct { ground:physics.Ground, starts:[]things.Start, friction:f32 }

// One fixed mesh shape per cell. The first surface of the solid model
// names its contact material. Other maps keep the original coefficient.
ground_friction :: proc(name:string)->f32 {
    switch name {
    case "textures/ground/gravel": return 0.5
    case "textures/ground/wet_earth": return 0.25
    }
    return 0.8
}

// How many bytes things_load needs, from the counts in the cells' list: triangles of the second and the third model, and
// things in the text.
things_room :: proc(ground,rim,count:int)->int {
    return 4096+(ground+rim)*136+count*size_of(things.Start)
}

// And for a while.
things_temp :: proc(ground,rim,count:int)->int {
    return 64<<10+(ground+rim)*320+count*3*size_of(things.Start)
}

// Everything of a cell that things.enter wants. Any thread. Nil with a reason when the cell can't be used.
things_load :: proc(world:^w.World,cell:cells.Cell,size:f32,allocator:=context.allocator,temp:=context.temp_allocator)->(c:^Cell_Things,reason:string) {
    context.temp_allocator=temp
    oops:mem.Allocator_Error
    c,oops=new(Cell_Things,allocator)
    if oops!=nil do return nil,"no memory for its things"
    bad:physics.Error
    c.ground,bad=ground_of(world,allocator)
    if bad!=.None do return nil,bad==.Out_Of_Memory ? "no memory for its ground" : "its ground can't be used"
    solid:=world.models[1]
    if solid.surfaces==0 do return nil,"empty ground"
    material:=&world.shaders[world.surfaces[solid.first_surface].shader]
    c.friction=ground_friction(w.name(material.name[:]))
    // First in temporary memory, because the list grows.
    starts,_,wrong:=things.parse(world.entities,cell,size,temp)
    #partial switch wrong {
    case .None:
    case .No_Number:return nil,"a thing has no number"
    case .Number_Twice:return nil,"two things have the same number"
    case .Unknown_Thing:return nil,"it has a thing nobody knows"
    case .Outside:return nil,"a thing lies outside the cell"
    case .Out_Of_Memory:return nil,"no memory for its things"
    case:return nil,"the text of a thing is damaged"
    }
    c.starts,oops=slice.clone(starts,allocator)
    if oops!=nil do return nil,"no memory for its things"
    return c,""
}

// The ground of a cell for physics, from its second model, the ground's triangles, and its third, those beyond the border. Any
// thread. `allocator` keeps it, the rest is temporary. The caller has checked the map, as world.load does.
ground_of :: proc(world:^w.World,allocator:=context.allocator)->(ground:physics.Ground,err:physics.Error) {
    if len(world.models)<3 do return {},.Bad_Value
    corners,indices:=0,0
    for m in world.models[1:3] do for s in world.surfaces[m.first_surface:][:m.surfaces] {
        corners+=int(s.vertices)
        indices+=int(s.indices)
    }
    points,e1:=make([dynamic][3]f32,0,corners,context.temp_allocator)
    triangles,e2:=make([dynamic][3]u32,0,indices/3,context.temp_allocator)
    known,e3:=make(map[[3]f32]u32,corners,context.temp_allocator) // physics wants shared corners to be one
    if e1!=nil || e2!=nil || e3!=nil do return {},.Out_Of_Memory
    solid:int
    for m,i in world.models[1:3] {
        for s in world.surfaces[m.first_surface:][:m.surfaces] {
            corners:=world.vertices[s.first_vertex:][:s.vertices]
            indices:=world.indices[s.first_index:][:s.indices]
            for at:=0;at+2<len(indices);at+=3 {
                t:[3]u32
                for &c,k in t {
                    p:=corners[indices[at+k]].xyz
                    number,there:=known[p]
                    if !there {
                        number=u32(len(points))
                        known[p]=number
                        append(&points,p)
                    }
                    c=number
                }
                append(&triangles,t.xzy) // a map has them the other way round
            }
        }
        if i==0 do solid=len(triangles)
    }
    return physics.make_ground(points[:],triangles[:],solid,allocator)
}
