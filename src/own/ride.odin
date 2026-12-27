// SPDX-License-Identifier: GPL-2.0-or-later
package own

import c "../console"
import "../core"
import "core:math"
import "core:math/linalg"
import "core:mem"
import "core:slice"
import "core:strings"
import "../lib/cells"
import "../lib/ecs"
import "../lib/physics"
import "../protocol"
import "../render/api"
import sh "../shell"
import "../things"
import "../walker"
import "move"

// The machine that walks, in a map in cells, and the player on it. It goes in the steps of the things, on the same ground, and
// knows nothing of the player but the sticks. While someone rides, the walk stands still and the player's place is the rider's.
Ride_Kind :: enum { Hare, Loader, Finch, Mule }
Ride :: struct {
    kind:Ride_Kind,
    oil:walker.Hydraulic,
    hydraulics:walker.Hydraulic_Def,
    design:walker.Design,
    machine:walker.Machine,
    here:bool, // its bodies are in the world
    kept:[]byte, // or they are here, while the ground under it may be gone
    home:move.Vec, // it is put near there when it has never been in the world, or fell out of it
    yaw:f32,
    safe:[2]Stance, // where it last stood or walked upright, the newer one first: after a fall it goes back to the older
    safe_for:int, // steps since the newer one

    on:bool, // the player is on it
    down:bool, // it fell and only lies there, until it is set up
    lying:int, // steps since then
    wish:walker.Wish,
    bend:f64, // radians the triggers turned the heading during this picture
    turns:bool, // it was asked to look where the player looks, and doesn't yet
    requested:Ride_Kind,
    primed:bool, // the pump has filled the store at least once
    tucked:bool, // wait for both legs to extend before starting a walk
    lift:f64, // ram extension requested, metres
    plan:int, // one-based room selection after the machines
    pressed,called:bool, // the buttons, since the last picture
    refused:i32, // milliseconds to go on saying that there is no room

    was,now:[walker.BODIES+1]physics.Place, // before the last step and after it: pictures show something in between
    seat:move.Vec, // what the camera follows, without the sway of the steps
    // What it did in the steps since the last picture, in order. Sounds need all of them, gauges the newest.
    steps:[MOST_STEPS]walker.Report,
    count:int,
    report:walker.Report, // the newest
    gauges:Gauge_State,
    view:api.Refdef, // the camera of the newest picture, also when nobody rides: for sounds
}

// Keep the entire drive by value so that copying a moment never shares
// a machine with the live world.
@(private)
ride_machine :: proc(r:^Ride)->^walker.Machine {
    if r.kind==.Loader do return &r.oil.body
    return &r.machine
}

Stance :: struct { at:move.Vec, yaw:f32, known:bool }

MACHINE :: 1<<61 // number of its first body, and joint. No cell has such a room
RODS :: 0.5 // metres they are out when it is set up
NEAR_IT :: 3*things.METRE // from here the button is for the machine
LEAD :: 60 // degrees the view may be ahead of the machine
FAR_OFF :: 8192 // the ground is there for twice this
SAFE :: 60 // steps from one stance to the next: a fall begins about a second before it shows
BUMP :: 100*METRE // of momentum, in kg and units: a walking player gives the machine no more, and it stands that from every side
MOVING :: 0.3*METRE // units a second: slower than this a seat only sways
METRE :: things.METRE

ride_button :: proc(s:^Session) {
    if s.page==.Walk && s.space.things!=nil && s.space.things.ride!=nil do s.space.things.ride.pressed=true
}

// Request a gear. The shaft handles the clutch and shift time on its next step.
shift_button :: proc(s:^Session) {
    if s.page!=.Walk || s.space.things==nil do return
    r:=s.space.things.ride
    if r==nil || !r.on do return
    n:=min(r.design.shaft.usable,walker.GEARS)
    if n<=0 do return
    m:=ride_machine(r)
    m.order.gear=(m.order.gear+1)%n
}

// Only for testing: the machine comes to the player, new and upright, from wherever it is.
call_button :: proc(s:^Session,name:string="")->bool {
    if s.page!=.Walk || s.space.things==nil do return false
    r:=ensure_ride(s)
    if r==nil || r.on do return false
    kind:=r.kind
    p:=&s.space.things.plans
    index:=0
    switch name {
    case "": index=r.plan
    case "hare": kind=.Hare
    case "loader": kind=.Loader
    case "finch": kind=.Finch
    case "mule": kind=.Mule
    case "next":
        if r.plan>0 || r.kind==.Mule {
            if r.plan<len(p.names) do index=r.plan+1
            else do kind=.Hare
        } else {
            kind=Ride_Kind(int(r.kind)+1)
        }
    case:
        for item,i in p.names do if c.same(name,item) { index=i+1; break }
        if index==0 do return false
    }
    r.plan=index
    r.called,r.requested=true,kind
    return true
}

@(private)
drop_ride :: proc(r:^^Ride) {
    if r^==nil do return
    delete(r^.kept)
    free(r^)
    r^=nil
}

// All of it, for going back to a moment: plain values and one block of bytes. Bodies are found by number, so none is in it. Not
// ok without memory.
@(private)
copy_ride :: proc(from:^Ride)->(to:^Ride,ok:bool) {
    if from==nil do return nil,true
    oops:mem.Allocator_Error
    to,oops=new_clone(from^)
    if oops!=nil do return nil,false
    to.kept=nil
    if len(from.kept)==0 do return to,true
    to.kept,oops=slice.clone(from.kept)
    if oops!=nil { free(to); return nil,false }
    return to,true
}

@(private="file")
ensure_ride :: proc(s:^Session)->^Ride {
    o:=s.space.things
    if o.ride==nil {
        o.valley=s.valley
        ahead:=move.axes(s.yaw,0)
        o.ride=new_clone(Ride{design=walker.HARE,home=s.player.pos+ahead[0]*(6*METRE)+ahead[1]*(1.5*METRE),yaw=s.yaw})
        if o.ride==nil do return nil
    }
    return o.ride
}

// Before the walk. True when the player rides: then there is none.
@(private)
ride :: proc(s:^Session,h:^sh.Shell,cmd:protocol.Command,ms:int)->bool {
    o:=s.space.things
    if o==nil || o.world==nil do return false
    r:=ensure_ride(s)
    if r==nil do return false
    if r.plan>0 {
        p:=&o.plans
        if r.called {
            why:=place_plan(s,h,r.plan-1)
            delete(p.notice)
            p.notice,p.until=strings.clone(why),s.time+2000
            if why=="" do p.until=0
        } else if r.pressed && p.live!=nil {
            follow_plan(s,h,!following(s))
        }
        r.called,r.pressed=false,false
        if following(s) do steer_plan(s,h,cmd,ms)
        return false
    }
    if r.called do follow_plan(s,h,false)
    if s.valley!=nil && s.valley.room!=nil && !r.called && !r.here do return false
    r.refused=max(r.refused-i32(ms),0)
    // A direct call replaces even a distant save. Initial placement would clear the pending request.
    if !r.called do there_or_not(s,r)
    pressed,called:=r.pressed,r.called
    r.pressed,r.called=false,false
    r.wish={}
    r.lift=0
    ride_machine(r).helper.pace=pace_help(&h.console)
    if called && !r.on {
        set_up(s,r,s.player.pos+move.axes(s.yaw,0)[0]*(2.5*METRE),r.requested,s.yaw) // near enough to get on
    } else if pressed && r.here && !s.noclip {
        switch {
        case r.on: get_off(s,r)
        case length2(s.player.pos-middle_of(r))>NEAR_IT:
        case r.down:
            back:=r.safe[1]
            if back.known { set_up(s,r,back.at,r.kind,back.yaw) }
            else { set_up(s,r,middle_of(r),r.kind,r.yaw) }
        case: get_on(s,h,r)
        }
    }
    if r.on && r.down do get_off(s,r)
    if !r.on do return false

    s.noclip=false
    r.wish.move={clamp(f64(cmd.forwardmove)/127,-1,1),clamp(-f64(cmd.rightmove)/127,-1,1)}
    r.wish.side=h.triggers
    if h.buttons[.Sideleft].active do r.wish.side[0]=1
    if h.buttons[.Sideright].active do r.wish.side[1]=1
    // The first part of the stick walks, the rest runs.
    WALKS :: 0.6
    if r.kind==.Hare {
        forward:=r.wish.move.x
        r.wish.run=max(forward-WALKS,0)/(1-WALKS)
        if forward>0 do r.wish.move.x=min(forward/WALKS,1)
    }
    if r.kind==.Loader && cmd.upmove<0 do r.lift=r.hydraulics.stroke
    r.wish.load=clamp(f64(cmd.upmove)/127,0,1)
    look(s,h,r)
    r.bend=0
    o.grab=nil
    if after(o,&s.player,{ms=ms,noclip=true},s)!=.None do s.valley.broken=true
    if !r.here { r.on=false; return true }
    // Follow only the part steered with the feet. The rider can
    // still look around, with the same lead over the machine.
    if r.bend!=0 {
        angle:=f32(math.to_degrees(r.bend))
        s.yaw+=angle
        h.angles.y+=angle
    }
    sit(s,r,ms)
    return true
}

// Turning to where the player looks. The view goes ahead, as far as LEAD, and the machine follows: so the picture is as steady as
// the player's hand, and stick and mouse are the same.
@(private="file")
look :: proc(s:^Session,h:^sh.Shell,r:^Ride) {
    START,ENOUGH :: 8,2 // degrees. In between it stays as it is, or it would tread in place for every glance
    SLOWS :: 0.7 // of what it could: it must not swing past
    // shortcut: half of what the gait allows, because at more it falls in about 1 of 15 turns while it slows down. All of it when the gait can.
    PULL :: 0.25
    to:=r.report.ahead
    // Its nose swings with each step, the wished heading doesn't.
    m:=ride_machine(r)
    if m.gait.walks do to.xy=m.gait.heading
    nose:=f32(math.to_degrees(math.atan2(to.y,to.x)))
    off:=math.remainder(s.yaw-nose,360)
    if abs(off)>LEAD {
        back:=clamp(off,-LEAD,LEAD)-off
        s.yaw+=back
        h.angles.y+=back
        off+=back
    }
    if abs(off)>START do r.turns=true
    if abs(off)<ENOUGH do r.turns=false
    if !r.turns && !(m.gait.walks && r.wish.move!=0) do return
    g:=r.design.gait
    most:=walker.turns_at_most(m,&r.design) // what a full stick asks for
    allowed:=most if m.run.runs else min(g.turning,PULL/max(abs(m.gait.speed.x),0.1))
    gaining:=g.gaining
    if r.design.placed.high>0 && !m.gait.walks {
        most,allowed=r.design.placed.turning,r.design.placed.turning
        gaining=r.design.placed.gaining
    }
    if most<=0 do return
    remaining:=f64(math.to_radians(abs(off)))
    // A small correction must not cross the heading in a single tick.
    // Alternating at the acceleration limit keeps a released foot turning.
    fast:=min(math.sqrt(2*SLOWS*gaining*remaining),remaining*things.STEPS_A_SECOND)
    r.wish.look.x=math.copy_sign(min(fast,allowed)/most,f64(off))
}

@(private="file")
get_on :: proc(s:^Session,h:^sh.Shell,r:^Ride) {
    r.on,r.turns,r.gauges=true,false,{}
    // It looks where the machine looks.
    yaw:=f32(math.to_degrees(math.atan2(r.report.ahead.y,r.report.ahead.x)))
    h.angles.y+=yaw-s.yaw
    s.yaw=yaw
    // From behind a little down on it, so that its feet and the ground before them are in the picture.
    if sh.enabled(h,"cg_thirdPerson") do s.pitch,h.angles.x=14,14
    r.seat=between(r,0,0).at
    sit(s,r,0)
}

// The rider's place, for the cells, the camera and what comes after.
@(private="file")
sit :: proc(s:^Session,r:^Ride,ms:int) {
    SMOOTH,SMOOTH_UP :: 250,400 // milliseconds
    p:=between(r,0,s.space.things.left)
    way:=p.at-r.seat
    r.seat.xy+=way.xy*(f32(ms)/f32(ms+SMOOTH))
    r.seat.z+=way.z*(f32(ms)/f32(ms+SMOOTH_UP))
    s.player={pos=p.at,velocity={f32(r.report.speed.x),f32(r.report.speed.y),f32(r.report.speed.z)}*METRE}
}

// Beside it, never inside something and not through a wall, with the speed of the seat. On the ground, or as high as the seat was when
// it moved. When there is no such place the player stays on.
@(private="file")
get_off :: proc(s:^Session,r:^Ride) {
    o:=s.space.things
    alone:=s.space
    alone.things=nil
    yaw:=math.to_degrees(math.atan2(r.report.ahead.y,r.report.ahead.x))
    axis:=move.axes(f32(yaw),0)
    from:=middle_of(r)
    for far in ([3]f32{1.3,2.1,3}) do for dir in ([8]move.Vec{axis[1],-axis[1],-axis[0],axis[0],axis[1]-axis[0],-axis[1]-axis[0],axis[1]+axis[0],-axis[1]+axis[0]}) {
        to:=from+move.unit(dir)*(far*METRE)
        if t:=trace(&alone,from,to,{-4,-4,-4},{4,4,4});t.solid || t.fraction<1 do continue
        up:=trace(&alone,to,to+{0,0,METRE},{-4,-4,-4},{4,4,4})
        above:=up.end-{0,0,32}
        if trace(&s.space,above,above,{-15,-15,-24},{15,15,32}).solid do continue
        t:=trace(&s.space,above,above-{0,0,4*METRE},{-15,-15,-24},{15,15,32})
        if t.solid || t.fraction==1 || t.normal.z<0.7 do continue
        // Not on a part of the machine either.
        hit,met:=physics.sweep(&o.world.bodies,physics.Box{{15,15,28}},{at=t.end+{0,0,4},turn=1},{0,0,-1})
        if met && mine(o,hit.body) do continue
        s.player={pos=t.end}
        chassis,_:=physics.find(&o.world.bodies,MACHINE)
        if seat,speed:=speed_on(o,chassis,{0,0,f32(r.design.chassis[1].middle.z)*METRE});move.length(speed)>MOVING {
            high:=trace(&s.space,t.end,{t.end.x,t.end.y,max(seat.z,t.end.z)},{-15,-15,-24},{15,15,32})
            if !high.solid do s.player.pos=high.end
            s.player.velocity=speed
            s.player.knocked=loose_for(move.length(speed))
        }
        o.struck.apart=true
        r.on=false
        return
    }
    r.refused=2000
}

// A new one, upright and with everything full, looking to r.yaw, at the free place nearest to `at`.
@(private="file")
set_up :: proc(s:^Session,r:^Ride,at:move.Vec,kind:Ride_Kind,yaw:f32)->bool {
    o:=s.space.things
    home:=r.home
    alone:=s.space
    alone.things=nil
    // Where it lies it isn't in its own way.
    room :: proc(s:^Session,alone:^Space,at:move.Vec)->(ground:move.Vec,ok:bool) {
        t:=trace(alone,at+{0,0,METRE},at-{0,0,6*METRE},{-16,-16,0},{16,16,8})
        if t.solid || t.fraction==1 || t.normal.z<0.95 || length2(t.end-s.player.pos)<1.8*METRE do return
        // From above the feet: the ground needn't be flat.
        middle:=t.end+{0,0,1.8*METRE}
        if wall:=trace(alone,middle,middle,{-42,-42,-44},{42,42,44});wall.solid do return
        found:[32]physics.Handle
        n:=physics.overlap(&s.space.things.world.bodies,physics.Box{{42,42,44}},{middle,1},found[:])
        if n>len(found) do return
        for f in found[:n] do if !mine(s.space.things,f) do return
        return t.end,true
    }
    where_to:move.Vec
    found:=false
    search: for far in ([4]f32{0,1.5,3,5}) do for k in 0..<8 {
        axis:=move.axes(f32(k)*45,0)
        where_to,found=room(s,&alone,at+axis[0]*(far*METRE))
        if found do break search
    }
    if !found { r.refused=2000; return false }
    if r.here {
        has:Ride_Handles
        physics.remove_part(&o.world.bodies,ride_handles(r,&o.world.bodies,&has))
    }
    delete(r.kept)
    r^={kind=kind,home=home,yaw=yaw}
    rod:=f64(RODS)
    switch kind {
    case .Hare: r.design=walker.HARE
    case .Loader:
        r.hydraulics=walker.loader(true)
        r.design=r.hydraulics.frame
    case .Finch: r.design=walker.FINCH
    case .Mule: r.design=walker.MULE
    }
    if .Knee in r.design.has do rod=r.design.stands-r.design.ankle
    up:=f32(walker.height_over_ground(&r.design,rod))*METRE
    turn:=linalg.quaternion_angle_axis_f32(math.to_radians(r.yaw),{0,0,1})
    place:=physics.Place{where_to+{0,0,up},turn}
    if kind==.Loader {
        if walker.build_loader(&r.oil,&o.world.bodies,&r.hydraulics,MACHINE,place,METRE)!=.None do return false
    } else if walker.build(&r.machine,&o.world.bodies,&r.design,MACHINE,place,METRE,rod)!=.None do return false
    r.here=true
    places(o,r,&r.now)
    r.was=r.now
    r.report.at=metres(r.now[0].at)
    ahead:=linalg.quaternion128_mul_vector3(turn,[3]f32{1,0,0})
    r.report.ahead={f64(ahead.x),f64(ahead.y),0}
    return true
}

// The ram body follows the reserved leg numbers, even for a short leg chain.
Ride_Handles :: [walker.BODIES+1]physics.Handle

@(private="file")
ride_handles :: proc(r:^Ride,w:^physics.World,has:^Ride_Handles)->[]physics.Handle {
    n:=walker.bodies(ride_machine(r))
    for &p,i in has[:n] do p,_=physics.find(w,MACHINE+u64(i))
    if r.oil.lift!=0 {
        has[n],_=physics.find(w,r.oil.lift)
        n+=1
    }
    return has[:n]
}

// Its ground comes and goes with the player. Far off it is only a save, and goes on from that.
@(private="file")
there_or_not :: proc(s:^Session,r:^Ride) {
    o:=s.space.things
    bodies:=&o.world.bodies
    if r.on do return
    if r.here {
        far:=length2(middle_of(r)-s.player.pos)
        lost:=r.now[0].at.z<o.world.def.floor
        if far<FAR_OFF*1.2 && !lost do return
        has:Ride_Handles
        parts:=ride_handles(r,bodies,&has)
        if !lost {
            data,err:=physics.save_part(bodies,parts)
            if err!=.None do return
            r.kept=data
        }
        physics.remove_part(bodies,parts)
        r.here=false
        return
    }
    at:=r.kept!=nil ? middle_of(r) : r.home
    if length2(at-s.player.pos)>FAR_OFF do return
    if _,ground:=physics.ray(bodies,at+{0,0,METRE},{0,0,-8*METRE});!ground do return
    if r.kept==nil {
        set_up(s,r,r.home,r.kind,r.yaw)
        r.refused=0
        return
    }
    if _,err:=physics.load_part(bodies,r.kept);err!=.None do return
    delete(r.kept)
    r.kept,r.here=nil,true
}

// ---- In the steps of the things

ride_settings :: proc(con:^c.Console)->core.Kind {
    v:=c.get(con,"cg_ridePace","1",c.ARCHIVE) or_return
    c.check_range(con,v,0,2,true)
    c.describe(v,"Goes slower where the machine can't hold its speed: 0 off, 1 only says so, 2 on")
    return .None
}
@(private)
pace_help :: proc(con:^c.Console)->walker.Help {
    v:=c.find(con,"cg_ridePace")
    return v==nil ? .Warn : walker.Help(v.integer)
}

@(private)
ride_before :: proc(o:^Things) {
    r:=o.ride
    if r==nil || !r.here do return
    DT :: 1.0/things.STEPS_A_SECOND
    m,w,d:=ride_machine(r),&o.world.bodies,&r.design
    if r.kind==.Loader {
        if r.down {
            for i in 0..=walker.joints(m) {
                number:=i==walker.joints(m) ? r.oil.lift : MACHINE+u64(i)
                if drive,ok:=physics.drive_of(w,number);ok {
                    drive.motor={}
                    physics.set_drive(w,number,drive)
                }
            }
            return
        }
        // Keep balancing on the soles even without a rider. Only hold
        // joint angles while priming or folding and extending both legs.
        crouch:=r.wish.load>0 && r.wish.move==0 && r.wish.look.x==0
        if !m.gait.walks && (!r.primed || r.tucked || crouch) {
            length:=math.lerp(d.stands,d.reach.x,r.wish.load)
            if r.wish.load>0 do r.tucked=true
            else if r.tucked && r.report.at.z-min(r.report.feet[0].at.z,r.report.feet[1].at.z)>d.stands+0.08 do r.tucked=false
            if walker.before_hydraulic(&r.oil,w,&r.hydraulics,length,r.lift,DT,METRE)!=.None do r.down=true
        } else if walker.walk_oil(&r.oil,w,&r.hydraulics,r.wish,r.lift,DT,METRE)!=.None do r.down=true
        else if r.on do r.bend+=m.assist.turn*DT
        return
    }
    poses:[walker.LEGS]walker.Pose
    if !r.down {
        poses=walker.steer(m,w,d,r.wish,DT,METRE)
        if r.on do r.bend+=m.assist.turn*DT
    }
    else do for &p in poses do p={free=m.has,order={lock=true}} // no motor does anything
    if walker.before(m,w,d,&poses,DT,METRE)!=.None do r.down=true
}

@(private)
ride_after :: proc(o:^Things) {
    r:=o.ride
    if r==nil || !r.here do return
    DT :: 1.0/things.STEPS_A_SECOND
    if r.kind==.Loader {
        if !r.down && !walker.after_hydraulic(&r.oil,&o.world.bodies,&r.hydraulics,DT,METRE) do r.down=true
    } else do walker.after(&r.machine,&o.world.bodies,&r.design,DT,METRE)
    walker.look(&r.report,ride_machine(r),&o.world.bodies,&r.design,grip_of,o,DT,METRE)
    if r.kind==.Loader {
        r.report.flow=walker.flow_reading(&r.oil,&r.hydraulics)
        if r.report.flow.reserve>=1 do r.primed=true
    }
    if r.count<len(r.steps) {
        r.steps[r.count]=r.report
        r.count+=1
    }
    r.was=r.now
    places(o,r,&r.now)
    // Also when it sits on the ground with its legs folded away.
    low:=min(0.7,r.design.placed.low) if r.design.placed.high>0 else 0.7 // metres from the hips to the lower foot
    if r.report.fallen || r.report.at.z-min(r.report.feet[0].at.z,r.report.feet[1].at.z)<low do r.down=true
    r.lying=r.down ? r.lying+1 : 0
    r.safe_for+=1
    if !r.down && r.report.up.z>0.97 && r.safe_for>=SAFE {
        ahead:=r.report.ahead
        r.safe={{r.now[0].at,f32(math.to_degrees(math.atan2(ahead.y,ahead.x))),true},r.safe[0]}
        r.safe_for=0
    }
}

// The friction of what a foot stands on.
@(private)
grip_of :: proc(data:rawptr,on:u64)->f64 {
    o:=cast(^Things)data
    room,number:=u32(on>>32),u32(on)
    if number==0 {
        if o.valley==nil do return 0.8
        e,_:=entry_of(o.valley,cells.cell_of(room))
        return e!=nil && e.things!=nil ? f64(e.things.friction) : 0.8
    }
    thing,found:=ecs.find(&o.world.objects,{room,number})
    if !found do return 0.2 // the player
    kind,_:=ecs.get(&o.world.objects,thing,o.world.thing)
    return f64(things.CATALOGUE[kind.number].shapes[0].friction)
}

// ---- Places

// How much a walking player there may give, 0 is no limit. It could be knocked over nearer than its feet can be.
@(private)
machine_near :: proc(o:^Things,at:move.Vec)->f32 {
    return o.ride!=nil && o.ride.here && length2(at-middle_of(o.ride))<2.5*METRE ? BUMP : 0
}

// Whether a player there is inside it.
@(private)
in_machine :: proc(o:^Things,at:move.Vec)->bool {
    found:[32]physics.Handle
    n:=physics.overlap(&o.world.bodies,physics.Box{PLAYER_HALF},{at+PLAYER_RAISED,1},found[:],o.player)
    for body in found[:min(n,len(found))] do if mine(o,body) do return true
    return false
}

@(private="file")
places :: proc(o:^Things,r:^Ride,out:^[walker.BODIES+1]physics.Place) {
    for &p,i in out[:walker.bodies(ride_machine(r))] {
        body,_:=physics.find(&o.world.bodies,MACHINE+u64(i))
        p,_=physics.place_of(&o.world.bodies,body)
    }
    if r.oil.lift!=0 {
        lift,_:=physics.find(&o.world.bodies,r.oil.lift)
        out[walker.BODIES],_=physics.place_of(&o.world.bodies,lift)
    }
}

// Where a body is in this picture: a step behind, and even, whatever time a picture takes.
@(private)
between :: proc(r:^Ride,body,left:int)->physics.Place {
    part:=clamp(f32(left)/1000,0,1)
    a,b:=r.was[body],r.now[body]
    return {math.lerp(a.at,b.at,part),linalg.quaternion_nlerp(a.turn,linalg.dot(a.turn,b.turn)<0 ? -b.turn : b.turn,part)}
}

@(private="file")
middle_of :: proc(r:^Ride)->move.Vec { return r.now[0].at }
@(private)
mine :: proc(o:^Things,body:physics.Handle)->bool {
    number,_:=physics.number_of(&o.world.bodies,body)
    return number>=MACHINE && number<=MACHINE+walker.BODIES
}
@(private="file")
length2 :: proc(v:move.Vec)->f32 { return math.sqrt(v.x*v.x+v.y*v.y) }
@(private="file")
metres :: proc(v:move.Vec)->[3]f64 { return {f64(v.x),f64(v.y),f64(v.z)}/METRE }
