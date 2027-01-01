// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import "../core"
import "../render/api"
import ms "../render/mapscene"
import sh "../shell"
import w "../world"
import "move"

Brush :: struct { index:int, entity:api.Entity, bounds:w.Bounds }
Space :: struct { world:^w.World, brushes:[]Brush, cells:^Cells, things:^Things }

// Where an object can stop anything. The engine checks a curve's bounds only for a moving box, so
// an object with curves is always asked.
reach :: proc(world:^w.World,index:int,origin:move.Vec)->(b:w.Bounds) {
    m:=world.models[index]
    for patch in world.patches[m.first_surface:m.first_surface+m.surfaces] {
        if patch!=nil do return {min(f32),max(f32)}
    }
    b={max(f32),min(f32)}
    for br in world.brushes[m.first_brush:m.first_brush+m.brushes] {
        for i in 0..<3 {
            b[0][i]=min(b[0][i],br.bounds[0][i]+origin[i])
            b[1][i]=max(b[1][i],br.bounds[1][i]+origin[i])
        }
    }
    return
}

// One unit to spare covers the trace's own margin of 1/8 and rounding far from the middle.
// shortcut: still looks at every object's bounds, a grid when a map has many thousands.
near :: proc(b:^Brush,lo,hi:move.Vec)->bool {
    for i in 0..<3 do if hi[i]<b.bounds[0][i]-1 || lo[i]>b.bounds[1][i]+1 do return false
    return true
}

trace :: proc(data:rawptr,start,end,mins,maxs:move.Vec)->move.Hit {
    space:=cast(^Space)data
    mask :: 0x2010001 // solid, player clip, body
    t:=brush_trace(space,start,end,mins,maxs,mask)
    return trace_things(space.things,start,end,mins,maxs,t)
}

brush_trace :: proc(space:^Space,start,end,mins,maxs:move.Vec,mask:i32)->move.Hit {
    t:=ask(space,start,end,mins,maxs,mask)
    lo,hi:move.Vec
    for i in 0..<3 do lo[i],hi[i]=min(start[i],end[i])+mins[i],max(start[i],end[i])+maxs[i]
    for &b in space.brushes {
        if !near(&b,lo,hi) do continue
        test:=w.transformed_trace(space.world,start,end,{mins,maxs},b.index,mask,b.entity.origin,{})
        if test.allsolid || test.fraction<t.fraction do t=test
    }
    return {t.fraction,t.endpos,t.plane.normal,t.allsolid,t.surface_flags&2!=0}
}

contents :: proc(data:rawptr,point:move.Vec)->i32 {
    space:=cast(^Space)data
    bits:=space.cells!=nil ? contents_cells(space.cells,point) : w.point_contents(space.world,point)
    for &b in space.brushes do if near(&b,point,point) do bits|=w.point_contents(space.world,point-b.entity.origin,b.index)
    return bits
}

collision :: proc(space:^Space)->move.Space { return {space,trace,contents} }

// A map may have several starts, told apart by their "targetname". Without a wish, or when no start has that name, its first counts.
start :: proc(s:^Session,world:^w.World,r:^api.Calls,errors:^core.Errors,wanted:="")->core.Kind {
    s.hand,s.launcher={},{}
    src:=world.entities
    found:=false
    s.no_such_start=wanted!=""
    for ms.token(&src).kind==.Open {
        class,model,name:string
        origin:move.Vec
        yaw,pitch:f32
        for {
            k:=ms.token(&src)
            if k.kind!=.Word do break
            v:=ms.token(&src)
            if v.kind!=.Word do break
            switch k.text {
            case "classname": class=v.text
            case "model": model=v.text
            case "targetname": name=v.text
            case "origin": origin=ms.triple(v.text)
            case "angle": yaw,_=strconv.parse_f32(v.text)
            case "angles":
                a:=ms.triple(v.text)
                pitch,yaw=a.x,a.y
            }
        }
        this:=s.no_such_start && strings.equal_fold(name,wanted)
        if (!found || this) && (class=="info_player_start" || class=="info_player_deathmatch") {
            s.player=move.State{pos=origin}
            s.yaw,s.pitch=yaw,pitch
            found=true
            if this do s.no_such_start=false
        }
        if strings.has_prefix(model,"*") && !strings.has_prefix(class,"trigger_") {
            index,valid:=strconv.parse_int(model[1:])
            if !valid || index<1 || index>=len(world.models) do continue
            e:=api.Entity{origin=origin,old_origin=origin,axis=move.axes(0,0),shader_rgba={255,255,255,255}}
            if r.register_model!=nil do e.model=r.register_model(r.data,model) or_return
            append(&s.models,Brush{index,e,reach(world,index,origin)})
        }
    }
    if !found do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: the map has no player start.",s.path))
    s.space={world=world,brushes=s.models[:]}
    s.figure.yaw=s.yaw
    if r.register_model!=nil {
        for file,part in ([Part]string{.Lower="lower.md3",.Upper="upper.md3",.Head="head.md3"}) {
            s.figure.models[part]=r.register_model(r.data,strings.concatenate({FIGURE,file},context.temp_allocator)) or_return
        }
    }
    page(s,.Walk)
    return .None
}

tick :: proc(s:^Session,h:^sh.Shell,now:i32,elapsed:int) {
    if o:=s.space.things;o!=nil && o.ride!=nil do o.ride.count=0
    if s.page!=.Walk || h.catcher!=0 do return
    ms:=clamp(elapsed,0,200)
    s.time+=i32(ms)
    cmd:=sh.create_command(h,now,i32(ms),s.time)
    pitch:=clamp(i16(cmd.angles.x),-16000,16000)
    s.pitch=f32(pitch)*(360.0/65536)
    s.yaw=f32(i16(cmd.angles.y))*(360.0/65536)
    if pitch!=i16(cmd.angles.x) do h.angles.x=s.pitch
    if hold(s) do return
    mounted:=ride(s,h,cmd,ms)
    follows:=following(s)
    hand_input(s,h,cmd.buttons&1!=0,cmd.buttons&8!=0,mounted || follows)
    if mounted {
        s.hand.grab={}
        rockets(s,ms,true)
        return
    }
    if !follows do grab(s,h,ms)
    input:=move.Input{ms=ms,yaw=s.yaw,pitch=s.pitch,noclip=s.noclip,
        axes={f32(cmd.forwardmove),f32(cmd.rightmove),f32(cmd.upmove)}}
    if follows { input.axes={}; input.yaw=s.space.things.plans.live.yaw }
    things:=s.space.things
    if things!=nil do carry(things,&s.player,collision(&s.space))
    s.player=move.advance(s.player,input,collision(&s.space))
    rockets(s,ms,false)
    animate(&s.figure,&s.player,input.yaw,s.noclip,ms)
    if things!=nil && after(things,&s.player,input,s)!=.None do s.valley.broken=true
}

// Behind the head, and nearer when something is in the way.
behind :: proc(space:^Space,eye:move.Vec,axis:[3]move.Vec)->move.Vec {
    t:=trace(space,eye,eye-axis[0]*110+{0,0,14},{-5,-5,-5},{5,5,5})
    return t.solid ? eye : t.end
}

view :: proc(s:^Session,r:^api.Calls,cfg:^api.Config,h:^sh.Shell)->core.Kind {
    if r.render_scene==nil || cfg.width<=0 || cfg.height<=0 do return .None
    r.clear_scene(r.data) or_return
    for &b in s.models do r.add_entity(r.data,&b.entity) or_return
    draw_copies(s,s.player.pos)
    daylight(s,h)
    axis:=move.axes(s.yaw,s.pitch)
    eye:=s.player.pos+move.Vec{0,0,move.eye(s.player)}
    if following(s) {
        eye=plan_eye(s,axis)
        if move.length(eye-s.player.pos)>48 do draw_figure(s,r) or_return
    } else if riding(s) { eye=ride_eye(s,h,axis) }
    else if sh.enabled(h,"cg_thirdPerson") && s.space.world!=nil {
        head:=eye
        eye=behind(&s.space,head,axis)
        // From closer the camera would be inside it.
        if move.length(eye-head)>40 do draw_figure(s,r) or_return
    }
    draw_ride(s,r,riding(s) && !sh.enabled(h,"cg_thirdPerson")) or_return
    draw_plan(s,r) or_return
    draw_grab(s,r) or_return
    draw_rockets(s,r) or_return
    fov:=clamp(sh.value(h,"cg_fov"),60,130)
    def:=api.Refdef{width=cfg.width,height=cfg.height,time=s.time,
        view_origin=eye,view_axis=axis,
        fov_x=fov,fov_y=math.atan(math.tan(fov*(math.PI/360))*f32(cfg.height)/f32(cfg.width))*(360/math.PI)}
    if o:=s.space.things;o!=nil && o.ride!=nil do o.ride.view,o.ride.gauges.view=def,def
    return r.render_scene(r.data,&def)
}
