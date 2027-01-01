// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math"
import "core:math/linalg"
import "../core"
import "../lib/physics"
import "../render/api"
import sh "../shell"
import "../walker"
import "move"

@(private)
riding :: proc(s:^Session)->bool { return s.space.things!=nil && s.space.things.ride!=nil && s.space.things.ride.on }

// From behind and above, nearer when a wall is in the way, or from the rider's place.
@(private)
ride_eye :: proc(s:^Session,h:^sh.Shell,axis:[3]move.Vec)->move.Vec {
    UP,HEAD :: 0.3*METRE,1.45*METRE
    r:=s.space.things.ride
    if !sh.enabled(h,"cg_thirdPerson") {
        if r.kind==.Hare do return r.seat+{0,0,HEAD}
        // Keep the eye inside the moving cab, even when the roof dips.
        p:=between(r,0,s.space.things.left)
        rider:=r.design.chassis[1]
        return p.at+linalg.quaternion128_mul_vector3(p.turn,api.Vec{0,0,f32(rider.middle.z+rider.half.z*0.6)*METRE})
    }
    alone:=s.space
    alone.things=nil
    from:=s.player.pos
    t:=trace(&alone,from,r.seat+{0,0,UP},{-5,-5,-5},{5,5,5})
    // A fallen chassis and the smoothed seat can both be under the street.
    // Find the first clear box above the chassis and trace back to the
    // surface before pulling the camera behind it. Stay below low roofs.
    for lift:=f32(8);t.solid && lift<=2*METRE;lift+=8 {
        t=trace(&alone,from+{0,0,lift},from,{-5,-5,-5},{5,5,5})
    }
    if t.solid do return from
    b:=trace(&alone,t.end,t.end-axis[0]*(sh.value(h,"cg_rideRange")*METRE),{-5,-5,-5},{5,5,5})
    return b.solid ? t.end : b.end
}

// Both the machine part and the older crate span 32 units on each axis.
@(private)
draw_ride :: proc(s:^Session,r:^api.Calls,inside:bool)->core.Kind {
    o:=s.space.things
    if o==nil || o.ride==nil || !o.ride.here || s.valley==nil do return .None
    part:=s.valley.look.machine_part
    if part==0 do part=s.valley.look.models[0]
    if part==0 do return .None
    box :: proc(r:^api.Calls,model:api.Handle,p:physics.Place,b:walker.Block,middle:bool,hidden:=false)->core.Kind {
        SIZE :: 16
        e:=api.Entity{model=model,shader_rgba={255,255,255,255},non_normalized_axes=1,origin=p.at}
        if hidden do e.renderfx|=api.RF_THIRD_PERSON
        for &a,i in e.axis {
            v:[3]f32
            v[i]=1
            v=linalg.quaternion128_mul_vector3(p.turn,v)
            if middle do e.origin+=v*(f32(b.middle[i])*METRE)
            a=v*(f32(b.half[i])*METRE/SIZE)
        }
        e.old_origin,e.lighting_origin=e.origin,e.origin
        return r.add_entity(r.data,&e)
    }
    m:=o.ride
    game:=s.valley.look.game
    cast_inside:=inside && game!=nil && game.scene.daylight.mode==2 && game.scene.daylight.part==part
    machine:=ride_machine(m)
    for i in 0..<walker.bodies(machine) {
        p:=between(m,i,o.left)
        if i>0 && walker.part_of(machine,i)==.Lower {
            // The rod that slides out of the upper leg.
            above:=between(m,i-1,o.left).at
            way:=above-p.at
            box(r,part,{(above+p.at)/2,p.turn},{half={0.025,0.025,f64(move.length(way)/2/METRE)}},false) or_return
        }
        if i>0 {
            limb:=walker.part_of(machine,i)
            b:=m.design.parts[limb]
            if limb==.Foot do foot_mark(s,p,b.half)
            if limb==.Foot && m.design.toes!={} {
                for toe in m.design.toes {
                    root:=api.Vec{-f32(b.middle.x),0,0}
                    span:=api.Vec{f32(toe.x),f32(toe.y),0}
                    tip:=p.at+linalg.quaternion128_mul_vector3(p.turn,(root+span)*METRE)
                    mid:=p.at+linalg.quaternion128_mul_vector3(p.turn,(root+span/2)*METRE)
                    sn,cs:=math.sincos(math.atan2(span.y,span.x)/2)
                    turn:=p.turn*quaternion(x=f32(0),y=f32(0),z=sn,w=cs)
                    thin:=b.half.z*0.6
                    box(r,part,{mid,turn},{half={f64(move.length(span))/2,thin,thin}},false) or_return
                    box(r,part,{tip,turn},{half={b.half.z,b.half.z,b.half.z}},false) or_return
                }
            } else {
                box(r,part,p,b,false) or_return
            }
            continue
        }
        if m.kind==.Loader {
            a:=walker.loader_blocks(&m.hydraulics)
            for b,k in a.frame[:a.fixed] {
                if inside && k==1 && !cast_inside do continue
                box(r,part,p,b,true,inside && k==1) or_return
            }
            if m.oil.lift!=0 {
                lift:=between(m,walker.BODIES,o.left)
                for b in a.load[:a.moving] do box(r,part,lift,b,true) or_return
            }
            continue
        }
        box(r,part,p,m.design.chassis[0],true) or_return
        if !inside || cast_inside do box(r,part,p,m.design.chassis[1],true,inside) or_return // the rider
    }
    return .None
}

// Over everything else, after draw.
draw_ride_text :: proc(d:Canvas,h:^sh.Shell)->core.Kind {
    s:=d.s
    if d.r.draw_stretch_pic==nil || d.scale<=0 || s.page!=.Walk || s.space.things==nil || s.space.things.ride==nil do return .None
    r:=s.space.things.ride
    if !r.here || r.plan>0 do return .None
    if r.on {
        if r.kind==.Loader {
            draw_flow(d,h,r.report.flow) or_return
        } else {
            shaft:^walker.Shaft
            if r.design.shaft.watts>0 do shaft=&ride_machine(r).shaft
            draw_gauges(d,h,&r.report,&r.gauges,r.kind==.Finch || shaft!=nil,shaft,r.design.shaft.fuel) or_return
        }
    }
    label:=""
    way:=s.player.pos-r.now[0].at
    switch {
    case r.refused>0: label="No room here"
    case r.on: return .None
    case way.x*way.x+way.y*way.y>NEAR_IT*NEAR_IT || s.noclip: return .None
    case: label=r.down ? "E / X   Set it up" : "E / X   Get on"
    }
    SIZE :: 26
    return text(d,640-f32(len(label))*SIZE/4,600,SIZE,label)
}

// Match the sky disc's arc in haze.glsl. Tint is a property of the place.
@(private)
daylight :: proc(s:^Session,h:^sh.Shell) {
    v:=s.valley
    if v==nil || v.look.game==nil do return
    scene:=&v.look.game.scene
    a:=&scene.daylight
    // Only a world with things has its buffers on the graphics card.
    if !a.enabled do return
    a.mode=clamp(int(sh.value(h,"r_sun")),0,2)
    if a.mode==0 do return
    a.centre=s.player.pos
    a.count=0
    a.width=20*METRE
    t:=scene.air.dusk
    arc:=t+t*(1-t)*0.85
    a.direction=linalg.normalize(api.Vec{0.45,-0.54,0.71}*(1-arc)+api.Vec{0.81,-0.57,0.083}*arc)
    a.warmth=api.Vec{0.74,0.67,0.51}*(1-t)+api.Vec{0.8,0.41,0.22}*t
    a.sky=api.Vec{0.56,0.55,0.74}*(1-t)+api.Vec{0.39,0.33,0.55}*t
    a.ground=api.Vec{0.32,0.39,0.28}*(1-t)+api.Vec{0.23,0.19,0.29}*t
    a.shade={0.53,0.52,0.70}
    a.covered=false
    m:=v.things.ride
    if following(s) || m!=nil && m.here {
        if following(s) do a.centre=plan_centre(&v.things)
        else do a.centre=between(m,0,v.things.left).at
        // A roof above the cab blocks the local beam. Fixed buildings
        // aren't in the moving depth pass.
        t0:=ask(&s.space,a.centre,a.centre+a.direction*(12*METRE),{},{},1)
        a.covered=t0.fraction<1 && t0.surface_flags&4==0
    }
}

@(private)
// A mark lives on a support plane, not in screen space. Water blocks
// the trace too, otherwise a shallow stream would darken the riverbed.
foot_mark :: proc(s:^Session, p:physics.Place, half:[3]f64) {
    v:=s.valley
    if v==nil || v.look.game==nil do return
    a:=&v.look.game.scene.daylight
    if a.mode==0 || a.count>=len(a.feet) || s.space.world==nil do return
    here:=p.at
    t:=ask(&s.space,here+{0,0,4},here-{0,0,(f32(half.z)+0.18)*METRE},{},{},1|32)
    if t.fraction>=1 || t.startsolid || t.contents&32!=0 || t.plane.normal.z<0.45 do return
    n:=t.plane.normal
    forward:=linalg.quaternion128_mul_vector3(p.turn,api.Vec{1,0,0})
    across:=linalg.cross(n,forward)
    if linalg.length(across)<0.2 do return
    y:=linalg.normalize(across)
    x:=linalg.cross(y,n)
    separation:=linalg.dot(n,here-t.endpos)-f32(half.z)*METRE
    strength:=clamp(1-separation/(0.15*METRE),0,1)
    if strength<=0 do return
    long:=(f32(half.x)+0.15)*METRE
    wide:=(f32(half.y)+0.12)*METRE
    a.feet[a.count]={
        {t.endpos.x,t.endpos.y,t.endpos.z,strength},
        {n.x,n.y,n.z,1/wide},
        {x.x,x.y,x.z,1/long},
    }
    a.count+=1
}
