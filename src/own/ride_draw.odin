// SPDX-License-Identifier: GPL-2.0-or-later
package own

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
    if !sh.enabled(h,"cg_thirdPerson") do return r.seat+{0,0,HEAD}
    alone:=s.space
    alone.things=nil
    from:=s.player.pos // the machine is there, so no wall
    t:=trace(&alone,from,r.seat+{0,0,UP},{-5,-5,-5},{5,5,5})
    if t.solid do return from
    b:=trace(&alone,t.end,t.end-axis[0]*(sh.value(h,"cg_rideRange")*METRE),{-5,-5,-5},{5,5,5})
    return b.solid ? t.end : b.end
}

// Plain boxes, as large as the bodies: the model of a crate, stretched.
@(private)
draw_ride :: proc(s:^Session,r:^api.Calls,inside:bool)->core.Kind {
    o:=s.space.things
    if o==nil || o.ride==nil || !o.ride.here || s.valley==nil do return .None
    crate:=s.valley.look.models[0]
    if crate==0 do return .None
    box :: proc(r:^api.Calls,model:api.Handle,p:physics.Place,b:walker.Block,middle:bool)->core.Kind {
        SIZE :: 16 // half a crate's
        e:=api.Entity{model=model,shader_rgba={255,255,255,255},non_normalized_axes=1,origin=p.at}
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
    for i in 0..<walker.BODIES {
        p:=between(m,i,o.left)
        if part:=walker.Part((i-1)%len(walker.Part)); i>0 && part==.Lower {
            // The rod that slides out of the upper leg.
            above:=between(m,i-1,o.left).at
            way:=above-p.at
            box(r,crate,{(above+p.at)/2,p.turn},{half={0.025,0.025,f64(move.length(way)/2/METRE)}},false) or_return
        }
        if i>0 { box(r,crate,p,m.design.parts[walker.Part((i-1)%len(walker.Part))],false) or_return; continue }
        box(r,crate,p,m.design.chassis[0],true) or_return
        if !inside do box(r,crate,p,m.design.chassis[1],true) or_return // the rider
    }
    return .None
}

// Over everything else, after draw.
draw_ride_text :: proc(d:Canvas,h:^sh.Shell)->core.Kind {
    s:=d.s
    if d.r.draw_stretch_pic==nil || d.scale<=0 || s.page!=.Walk || s.space.things==nil || s.space.things.ride==nil do return .None
    r:=s.space.things.ride
    if !r.here do return .None
    if r.on do draw_gauges(d,h,&r.report,&r.gauges) or_return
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
