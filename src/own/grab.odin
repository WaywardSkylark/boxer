// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math"
import "core:math/linalg"
import c "../console"
import "../core"
import "../lib/physics"
import "../render/api"
import sh "../shell"
import "../things"
import "../walker"
import "move"

// Distance and speed in world units. Only a live hold owns a handle.
Grab_State :: struct {
    body:physics.Handle,
    turn:quaternion128,
    ahead:move.Vec,
    distance,limit,force,speed,throw:f32,
    blocked:int,
}

grab_settings :: proc(con:^c.Console)->core.Kind {
    for setting in ([]struct{name,value:string, high:f32}{
        {"cg_grabMass","300",3000}, // kg that the spring can support
        {"cg_grabForce","12000",60000}, // N
        {"cg_grabSpeed","10",20}, // m/s
        {"cg_grabThrow","800",4000}, // N s
        {"cg_grabPush","800",4000}, // N s at the muzzle
    }) {
        v:=c.get(con,setting.name,setting.value,c.ARCHIVE) or_return
        c.check_range(con,v,1,setting.high,false)
    }
    return .None
}

@(private="file")
shorten :: proc(v:move.Vec,limit:f32)->move.Vec {
    if n:=move.length(v); n>limit do return v*(limit/n)
    return v
}

@(private="file")
supported_by :: proc(o:^Things,b:physics.Handle)->bool {
    return o.under!=0 && (o.under==b || (mine(o,b) && mine(o,o.under)))
}

GRAB_REACH :: 20*METRE
PUSH_WAIT :: 300

@(private="file")
throw_limit :: proc(mass,impulse:f32)->f32 {
    return min(impulse,20*METRE*mass)
}

@(private="file")
shove :: proc(s:^Session,eye,ahead:move.Vec,impulse:f32) {
    o:=s.space.things
    s.cue=1 // click, unless the push takes
    if o==nil || o.world==nil do return
    w:=&o.world.bodies
    hit,ok:=physics.ray(w,eye,ahead*GRAB_REACH,o.player)
    if !ok || hit.part>=1 || supported_by(o,hit.body) do return
    mass,_,found:=physics.mass_of(w,hit.body)
    if !found || mass<=0 do return
    if s.space.world!=nil {
        wall:=brush_trace(&s.space,eye,hit.at,{},{},1)
        if wall.solid || wall.fraction<1 do return
    }
    // Hit the part under the crosshair, including a limb. Falloff follows
    // the speed cap so that even a light object gets less at long range.
    blow:=ahead*(throw_limit(mass,impulse)*(1-hit.part))
    if physics.push(w,hit.body,blow,hit.at)!=.None do return
    things.pushed(o.world,hit.body)
    recoil:=blow/PLAYER_MASS
    // Braced feet pass nine tenths of the reaction into the floor.
    if s.player.grounded && s.player.knocked==0 do recoil*=0.1
    s.player.velocity-=recoil
    s.hand.push_wait=PUSH_WAIT
    s.cue=3
}

@(private="file")
take_hold :: proc(o:^Things,g:^Grab_State,eye,ahead:move.Vec) {
    w:=&o.world.bodies
    hit,ok:=physics.ray(w,eye,ahead*GRAB_REACH,o.player)
    if !ok || supported_by(o,hit.body) do return
    b:=hit.body
    // Pull the frame, never a light link through its hinges.
    if mine(o,b) do b,_=physics.find(w,MACHINE)
    mass,_,_:=physics.mass_of(w,b)
    if mass<=0 do return
    p,_:=physics.place_of(w,b)
    g.body,g.turn,g.distance=b,p.turn,3*METRE
    if mine(o,b) && linalg.quaternion128_mul_vector3(p.turn,move.Vec{0,0,1}).z<0.5 {
        forward:=linalg.quaternion128_mul_vector3(p.turn,move.Vec{1,0,0})
        g.turn=linalg.quaternion_angle_axis_f32(math.atan2(forward.y,forward.x),{0,0,1})
    }
}

@(private="file")
visible_grip :: proc(o:^Things,b:physics.Handle,eye,centre:move.Vec)->bool {
    if supported_by(o,b) || move.length(centre-eye)>22*METRE do return false
    hit,met:=physics.ray(&o.world.bodies,eye,centre-eye,o.player)
    return !met || hit.body==b || (mine(o,b) && mine(o,hit.body))
}

grab :: proc(s:^Session,h:^sh.Shell,ms:int) {
    g,o:=&s.hand.grab,s.space.things
    s.hand.push_wait=max(0,s.hand.push_wait-ms)
    if o!=nil do o.grab=g
    if s.hand.tool!=.Grab || s.noclip {
        g^={}
        return
    }
    eye:=s.player.pos+move.Vec{0,0,move.eye(s.player)}
    ahead:=move.axes(s.yaw,s.pitch)[0]
    if o==nil || o.world==nil {
        g^={}
    } else if s.hand.second {
        if g.body!=0 { g^={}; return }
        take_hold(o,g,eye,ahead)
    }
    if g.body==0 {
        if s.hand.fire && s.hand.push_wait==0 do shove(s,eye,ahead,sh.value(h,"cg_grabPush")*METRE)
        return
    }
    g.ahead=ahead
    g.distance=clamp(g.distance+f32(s.hand.range_step)*(0.5*METRE),1.5*METRE,GRAB_REACH)
    g.limit=sh.value(h,"cg_grabMass")
    g.force=sh.value(h,"cg_grabForce")*METRE
    g.speed=sh.value(h,"cg_grabSpeed")*METRE
    g.throw=sh.value(h,"cg_grabThrow")*METRE
    if s.hand.fire {
        w:=&o.world.bodies
        mass,centre,ok:=physics.mass_of(w,g.body)
        if ok && visible_grip(o,g.body,eye,centre) {
            physics.push(w,g.body,ahead*throw_limit(mass,g.throw),centre)
        }
        g^={}
    }
}

// Called once per physics step, even when several fall in one picture.
grab_step :: proc(o:^Things,s:^move.State) {
    g:=o.grab
    if g==nil || g.body==0 do return
    b,w:=g.body,&o.world.bodies
    mass,centre,ok:=physics.mass_of(w,b)
    eye:=s.pos+move.Vec{0,0,move.eye(s^)}
    if !ok || !visible_grip(o,b,eye,centre) { g^={}; return }
    delta:=eye+g.ahead*g.distance-centre
    speed,spin,_:=physics.motion_of(w,b)
    // The centre may still be in sight when an edge has caught on a wall.
    // Let a glancing touch slide along it. Release a sustained obstruction.
    blocked:=false
    contacts:[16]physics.Touching
    n:=physics.touching(w,b,contacts[:])
    for p in contacts[:min(n,len(contacts))] {
        if p.other==o.player && p.normal.z< -0.5 { g^={}; return }
        if p.gap<=0.01*METRE && move.dot(delta,p.normal)< -0.25*METRE && move.dot(speed,p.normal)> -0.25*METRE do blocked=true
    }
    g.blocked=blocked ? g.blocked+1 : 0
    if g.blocked>=things.STEPS_A_SECOND/4 { g^={}; return }

    weight:=mass
    if mine(o,b) {
        // Include the hanging legs and any load on the ram.
        for i in 1..=walker.BODIES {
            if part,found:=physics.find(w,MACHINE+u64(i)); found {
                m,_,_:=physics.mass_of(w,part)
                weight+=m
            }
        }
    }
    // Damped spring with a speed limit on pursuit. A heavy load can be
    // unweighted and dragged, but never given its full weight upwards.
    follow:=shorten(delta*6,g.speed)
    // One weight impulse precedes four gravity updates. Remove the mean
    // excess speed (3/4, 2/4, 1/4, 0) so the centre stays at the aim point.
    follow.z-=9.8*METRE*things.STEP*(3.0/8.0)
    force:=(follow-speed)*(20*mass)
    force.z+=9.8*METRE*weight
    if weight>g.limit do force.z=min(force.z,g.limit*9.8*METRE)
    force=shorten(force,min(g.force,45*METRE*weight))
    p,_:=physics.place_of(w,b)
    q:=g.turn*conj(p.turn)
    if q.w<0 do q= -q
    // Angular spring in world axes, limited acceleration, no pose writes.
    target:=shorten(move.Vec{q.x,q.y,q.z}*16,5)
    correction:=shorten((target-spin)*20,50)*things.STEP
    physics.set_motion(w,b,speed,spin+correction)
    physics.push(w,b,force*things.STEP,centre)
}

draw_grab :: proc(s:^Session,r:^api.Calls)->core.Kind {
    g,o:=&s.hand.grab,s.space.things
    if g.body==0 || o==nil || o.world==nil || r.add_polys==nil do return .None
    _,end,ok:=physics.mass_of(&o.world.bodies,g.body)
    if !ok do return .None
    axis:=move.axes(s.yaw,s.pitch)
    eye:=s.player.pos+move.Vec{0,0,move.eye(s.player)}
    start:=eye+axis[0]*16-axis[1]*7-axis[2]*6
    side:=move.unit(linalg.cross(end-start,eye-start))*0.35
    tint:=[4]byte{90,225,255,255}
    verts:=[4]api.Poly_Vertex{
        {start-side,{0,0},tint},{end-side,{1,0},tint},
        {end+side,{1,1},tint},{start+side,{0,1},tint},
    }
    return r.add_polys(r.data,s.solid,4,verts[:])
}
