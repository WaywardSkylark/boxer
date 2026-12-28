// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strings"
import "../bodies"
import "../core"
import "../files"
import "../lib/physics"
import "../protocol"
import "../render/api"
import sh "../shell"
import "../things"
import "move"

// Only rooms with loose things. A plan supplies one physical trunk. The
// controller owns the feet, so the trunk is also what a tool can catch.
Plans :: struct {
    fs:^files.System,
    paint:api.Handle,
    names:[dynamic]string,
    live:^Planned,
    notice:string,
    until:i32,
}

Planned :: struct {
    source:^Plan_Source,
    m:bodies.Mover,
    wish:bodies.Wish,
    follows:bool,
    pitch,yaw:f32, // player's own view
    index:int,
}

// A saved moment shares only immutable data with the live controller.
Plan_Source :: struct { body:bodies.Body, refs:int }

@(private)
find_plans :: proc(p:^Plans,fs:^files.System) {
    p.fs=fs
    list:=files.list(fs,"bodies",".json5",true)
    defer files.free_list(list)
    for file in list {
        if len(file)<=6 || !files.safe_path(file) || strings.contains_any(file,"/\\;\" \n\r") do continue
        append(&p.names,strings.clone(file[:len(file)-6]))
    }
    slice.sort(p.names[:])
}

@(private)
free_plans :: proc(p:^Plans) {
    drop_plan(p.live)
    files.free_list(p.names)
    delete(p.notice)
    p^={}
}

@(private)
drop_plan :: proc(a:^Planned) {
    if a==nil do return
    a.source.refs-=1
    if a.source.refs==0 {
        bodies.destroy(&a.source.body)
        free(a.source)
    }
    delete(a.m.feet)
    delete(a.m.hands)
    delete(a.m.short)
    free(a)
}

@(private)
copy_plan :: proc(a:^Planned)->(b:^Planned,ok:bool) {
    if a==nil do return nil,true
    b=new_clone(a^)
    if b==nil do return nil,false
    b.source.refs+=1
    b.m.feet=slice.clone(a.m.feet)
    b.m.hands=slice.clone(a.m.hands)
    b.m.short=slice.clone(a.m.short)
    if b.m.feet==nil || b.m.short==nil || (b.m.hands==nil && len(a.m.hands)>0) { drop_plan(b); return nil,false }
    return b,true
}

@(private)
plan_point :: proc(at:[3]f64)->move.Vec { return {f32(at.x),f32(at.y),f32(at.z)}*METRE }

@(private)
following :: proc(s:^Session)->bool {
    o:=s.space.things
    return o!=nil && o.plans.live!=nil && o.plans.live.follows
}

@(private)
follow_plan :: proc(s:^Session,h:^sh.Shell,on:bool) {
    o:=s.space.things
    a:=o.plans.live
    if a==nil || a.follows==on do return
    a.follows=on
    a.wish={}
    if on {
        a.pitch,a.yaw=s.pitch,s.yaw
        s.pitch,s.yaw=12,f32(math.to_degrees(a.m.heading))
    } else {
        s.pitch,s.yaw=a.pitch,a.yaw
    }
    h.angles.xy={s.pitch,s.yaw}
    o.grab=nil
    s.hand.grab={}
}

// Start faces +X. Rotate the planted points too, keeping each hold
// in the local coordinates of the floor it landed on.
@(private)
face_plan :: proc(a:^Planned,w:^physics.World,yaw:f32) {
    m:=&a.m
    m.heading=math.to_radians(f64(yaw))
    body,_:=physics.find(w,m.first)
    place,_:=physics.place_of(w,body)
    place.turn=linalg.quaternion_angle_axis_f32(math.to_radians(yaw),{0,0,1})
    physics.set_place(w,body,place)
    for &foot in m.feet {
        at:=place.at+linalg.quaternion128_mul_vector3(place.turn,plan_point(foot.point))
        hit,found:=physics.ray(w,at+{0,0,0.2*METRE},{0,0,-METRE},body)
        foot.stands=found
        if !found do continue
        base,_:=physics.place_of(w,hit.body)
        foot.on=hit.body
        local:=linalg.quaternion128_mul_vector3(conj(base.turn),at-base.at)/METRE
        foot.hold={f64(local.x),f64(local.y),f64(local.z)}
    }
}

@(private)
place_plan :: proc(s:^Session,h:^sh.Shell,index:int)->string {
    o:=s.space.things
    p,w:=&o.plans,&o.world.bodies
    file,found:=files.open(p.fs,fmt.tprintf("bodies/%s.json5",p.names[index]))
    if !found do return "Plan not found"
    bytes,bad:=files.read(p.fs,&file)
    files.close(&file)
    defer delete(bytes)
    if bad!=.None do return "Cannot read plan"
    source:=new(Plan_Source)
    keep:=false
    defer if !keep { bodies.destroy(&source.body); free(source) }
    if problem:=bodies.read(&source.body,bytes[:]); problem.text!="" do return fmt.tprintf("%.80s",problem.text)

    yaw:=s.yaw
    if following(s) do yaw=p.live.yaw
    axis:=move.axes(yaw,0)
    space:=s.space
    space.things=nil
    first:=u64(2)
    old:physics.Handle
    if p.live!=nil {
        old,_=physics.find(w,p.live.m.first)
        if p.live.m.first==2 do first=3
    }
    ground:move.Vec
    clear:=false
    for shift in ([7]f32{0,2,-2,4,-4,6,-6}) {
        to:=s.player.pos+(axis[0]*4+axis[1]*shift)*METRE
        t:=trace(&space,to+{0,0,METRE},to-{0,0,5*METRE},{-14,-14,0},{14,14,8})
        if t.solid || t.fraction==1 || t.normal.z<0.99 do continue
        test:[1]physics.Handle
        if physics.overlap(w,physics.Box{{32,32,38}},{t.end+{0,0,39},1},test[:],old)>0 do continue
        ground,clear=t.end,true
        break
    }
    if !clear do return "No room here"
    a:=new(Planned)
    defer if !keep do free(a)
    a.index,a.source=index,source
    at:=ground/METRE
    problem:=bodies.start(&a.m,w,&source.body,first,{f64(at.x),f64(at.y),f64(at.z)},METRE)
    if problem.text!="" {
        if b,ok:=physics.find(w,first); ok do physics.remove(w,b)
        return fmt.tprintf("%.80s",problem.text)
    }
    source.refs=1
    a.m.feet=slice.clone(a.m.feet)
    a.m.hands=slice.clone(a.m.hands)
    a.m.short=slice.clone(a.m.short)
    a.m.grip=f64(s.valley.room.friction)
    face_plan(a,w,yaw)
    follow_plan(s,h,false)
    if old!=0 do physics.remove(w,old)
    drop_plan(p.live)
    p.live=a
    keep=true
    follow_plan(s,h,true)
    return ""
}

@(private)
steer_plan :: proc(s:^Session,h:^sh.Shell,cmd:protocol.Command,ms:int) {
    a:=s.space.things.plans.live
    turn:=clamp(-f32(cmd.rightmove)/127,-1,1)*f32(ms)*0.035
    h.angles.y+=turn
    s.yaw+=turn
    off:=math.remainder(math.to_radians(f64(s.yaw))-a.m.heading,math.TAU)
    a.wish.speed.x=clamp(f64(cmd.forwardmove)/127,-0.5,1)*a.source.body.plan.pace
    a.wish.turn=clamp(off*3,-0.65,0.65) if abs(off)>0.015 else 0
}

@(private)
plan_before :: proc(o:^Things) {
    a:=o.plans.live
    if a==nil do return
    w:=&o.world.bodies
    if o.grab!=nil && o.grab.body!=0 {
        if n,_:=physics.number_of(w,o.grab.body); n==a.m.first do a.m.fallen=true
    }
    bodies.step(&a.m,w,&a.source.body,a.wish,1.0/things.STEPS_A_SECOND,METRE)
}

@(private)
plan_after :: proc(o:^Things) {
    if a:=o.plans.live; a!=nil do bodies.after(&a.m,&o.world.bodies,METRE)
}

@(private)
plan_centre :: proc(o:^Things)->move.Vec {
    return plan_point(bodies.seen(&o.plans.live.m,&o.world.bodies,METRE).at)
}

@(private)
plan_eye :: proc(s:^Session,axis:[3]move.Vec)->move.Vec {
    o:=s.space.things
    a:=o.plans.live
    space:=s.space
    space.things=nil
    from:=plan_centre(o)
    from.z+=6
    back:=max(2.2,3*f32(a.m.tall))
    for leg in a.m.legs do back=max(back,3*abs(f32(leg.home.y)))
    to:=from-axis[0]*(METRE*min(back,7))
    return trace(&space,from,to,{-4,-4,-4},{4,4,4}).end
}

@(private)
draw_plan :: proc(s:^Session,r:^api.Calls)->core.Kind {
    o:=s.space.things
    if o==nil || o.plans.live==nil do return .None
    a:=o.plans.live
    model:=s.valley.look.machine_part
    if model==0 do model=s.valley.look.models[0]
    if model==0 do return .None
    b:=&a.source.body
    poses:=make([]bodies.Drawn,len(b.bones),context.temp_allocator)
    bodies.bones_now(&a.m,&o.world.bodies,b,poses,METRE)
    paints:=[3][4]byte{{255,188,91,255},{117,220,252,255},{190,246,143,255}}
    paint:=paints[a.index%len(paints)]
    for &bone,i in b.bones {
        p:=poses[i]
        e:=api.Entity{model=model,custom_shader=o.plans.paint,shader_rgba=paint,non_normalized_axes=1,origin=plan_point(p.middle)}
        if bone.root.y>0 do for &v in e.shader_rgba[:3] do v=byte(int(v)*3/4)
        e.old_origin,e.lighting_origin=e.origin,e.origin
        if bone.thick>0 {
            long:=plan_point(p.end-p.root)
            if move.length(long)<0.001 do continue
            z:=move.unit(long)
            x:=move.unit(linalg.cross(z,move.Vec{0,0,1} if abs(z.z)<0.95 else move.Vec{1,0,0}))
            width:=f32(bone.thick)*METRE/32
            e.axis={x*width,linalg.cross(z,x)*width,long/32}
        } else {
            for &axis,k in e.axis {
                axis=plan_point({p.turn[0,k],p.turn[1,k],p.turn[2,k]})*(f32(bone.half[k])/16)
            }
        }
        r.add_entity(r.data,&e) or_return
    }
    return .None
}

@(private)
plan_label :: proc(d:Canvas)->core.Kind {
    s:=d.s
    if s.space.things==nil do return .None
    p:=&s.space.things.plans
    label:string
    if s.time<p.until {
        label=p.notice
    } else if a:=p.live; a!=nil && a.follows {
        hint:=a.m.fallen ? "Down    R / Y  Set up" : "E / X  Back to player"
        label=fmt.tprintf("%s    %s",p.names[a.index],hint)
    }
    if label=="" do return .None
    return text(d,640-f32(len(label))*6,640,24,label)
}
