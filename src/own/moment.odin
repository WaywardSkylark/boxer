// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "../core"
import "../lib/cells"
import "../lib/physics"
import "../things"
import "move"

// A saved moment of the walk, to try the same thing again as often as wanted: the player with their view, and in a map in cells
// all things and bodies. The same input afterwards gives the same bits, as far as LOADED. Not in it: s.time, so that
// materials go on moving evenly.
// An earlier run to watch beside the new one would be a list of inputs or places from here on. Not made.
Moment :: struct {
    saved:bool,
    world:things.Moment,
    player:move.State,
    pitch,yaw:f32,
    noclip:bool,
    figure:Figure,
    left:int,
    under:u64, // the number of what the player stood on, 0 for the ground
    under_at:move.Vec,
    struck:Struck,
    plan:^Planned,
    supports:[]u64,
    ride:^Ride, // the machine, a copy
}

forget_moment :: proc(m:^Moment) {
    things.forget_moment(&m.world)
    drop_plan(m.plan)
    delete(m.supports)
    drop_ride(&m.ride)
    m^={}
}

// Why it didn't work, or "". Then an older moment is still there.
save_moment :: proc(s:^Session)->string {
    m:=&s.moment
    if o:=s.space.things; o!=nil {
        ride,ok:=copy_ride(o.ride)
        if !ok do return "no memory for it"
        plan,copied:=copy_plan(o.plans.live)
        if !copied { drop_ride(&ride); return "no memory for it" }
        supports:[]u64
        if plan!=nil {
            supports=make([]u64,len(plan.m.feet))
            for foot,i in plan.m.feet do supports[i],_=physics.number_of(&o.world.bodies,foot.on)
        }
        // A cell this near stays for the next KEPT-LOADED units of the way. One further off could go at the next step.
        if things.save_moment(o.world,&m.world,s.player.pos,LOADED)!=.None {
            drop_plan(plan)
            delete(supports)
            drop_ride(&ride)
            return "no memory for it"
        }
        drop_plan(m.plan)
        delete(m.supports)
        m.plan,m.supports=plan,supports
        drop_ride(&m.ride)
        m.ride=ride
        m.left,m.under_at,m.struck=o.left,o.under_at,o.struck
        m.under,_=physics.number_of(&o.world.bodies,o.under)
    }
    m.saved=true
    m.player,m.pitch,m.yaw,m.noclip,m.figure=s.player,s.pitch,s.yaw,s.noclip,s.figure
    return ""
}

// The caller turns the view. `why` as above, and nothing has changed then. After an error the map can't go on.
go_back :: proc(s:^Session,errors:^core.Errors)->(why:string,kind:core.Kind) {
    m:=&s.moment
    if !m.saved do return "no moment is saved",.None
    if o:=s.space.things; o!=nil {
        list,oops:=make([dynamic]things.Here,0,len(s.valley.live)*AREA*AREA)
        defer delete(list)
        if oops!=nil do return "no memory for it",.None
        // By place, since the order of the live ones is that of their coming.
        for a in s.valley.ground.areas do if a!=nil do for &e,k in a.entries {
            if a.worlds[k]==nil || e.things==nil do continue
            append(&list,things.Here{cell_of(s.valley,a,k),e.things.ground,e.things.starts,e.things.friction})
        }
        ride,ok:=copy_ride(m.ride)
        if !ok do return "no memory for it",.None
        defer drop_ride(&ride)
        plan,copied:=copy_plan(m.plan)
        if !copied do return "no memory for it",.None
        defer drop_plan(plan)
        under,_:=physics.number_of(&o.world.bodies,o.under)
        err:=things.go_back(o.world,&m.world,list[:])
        if err==.Damaged {
            s.valley.broken=true
            return "",move_cells(s,errors)
        }
        if err==.None {
            under,o.left,o.under_at,o.struck=m.under,m.left,m.under_at,m.struck
            o.ride,ride=ride,o.ride
            o.plans.live,plan=plan,o.plans.live
            o.plans.until=0
            if live:=o.plans.live; live!=nil {
                for &foot,i in live.m.feet do foot.on,_=physics.find(&o.world.bodies,m.supports[i])
            }
        }
        o.player,_=physics.find(&o.world.bodies,PLAYER)
        o.under,_=physics.find(&o.world.bodies,under)
        if err==.Not_Ready do return "you are too far from it, its ground is no longer loaded",.None
        if err!=.None do return "no memory for it",.None
    }
    s.player,s.pitch,s.yaw,s.noclip,s.figure=m.player,m.pitch,m.yaw,m.noclip,m.figure
    s.hand,s.launcher={mounted=riding(s) || following(s)},{}
    if o:=s.space.things; o!=nil do o.grab=nil
    if s.valley==nil do return
    // The grid tells only what changes, and it doesn't know what was active in the moment.
    move_cells(s,errors) or_return
    if o:=s.space.things; o!=nil do for a in s.valley.ground.areas do if a!=nil do for k in 0..<AREA*AREA {
        cell:=cell_of(s.valley,a,k)
        things.set_active(o.world,cell,s.valley.room!=nil || cells.state(&s.valley.grid,cell)==.Active)
    }
    return
}

@(private="file")
cell_of :: proc(v:^Valley,a:^Area,k:int)->cells.Cell {
    at:=v.ground.from+a.first+{k%AREA,k/AREA}
    return {i32(at.x),i32(at.y)}
}
