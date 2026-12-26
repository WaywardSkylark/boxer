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

Brush :: struct { index:int, entity:api.Entity }
Space :: struct { world:^w.World, brushes:[]Brush }

trace :: proc(data:rawptr,start,end,mins,maxs:move.Vec)->move.Hit {
    space:=cast(^Space)data
    mask :: 0x2010001 // solid, player clip, body
    t:=w.trace(space.world,start,end,{mins,maxs},0,mask)
    for b in space.brushes {
        test:=w.transformed_trace(space.world,start,end,{mins,maxs},b.index,mask,b.entity.origin,{})
        if test.allsolid || test.fraction<t.fraction do t=test
    }
    return {t.fraction,t.endpos,t.plane.normal,t.allsolid,t.surface_flags&2!=0}
}

contents :: proc(data:rawptr,point:move.Vec)->i32 {
    space:=cast(^Space)data
    bits:=w.point_contents(space.world,point)
    for b in space.brushes do bits|=w.point_contents(space.world,point-b.entity.origin,b.index)
    return bits
}

collision :: proc(space:^Space)->move.Space { return {space,trace,contents} }

start :: proc(s:^Session,world:^w.World,r:^api.Calls,errors:^core.Errors)->core.Kind {
    src:=world.entities
    found:=false
    for ms.token(&src).kind==.Open {
        class,model:string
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
            case "origin": origin=ms.triple(v.text)
            case "angle": yaw,_=strconv.parse_f32(v.text)
            case "angles":
                a:=ms.triple(v.text)
                pitch,yaw=a.x,a.y
            }
        }
        if !found && (class=="info_player_start" || class=="info_player_deathmatch") {
            s.player=move.State{pos=origin}
            s.yaw,s.pitch=yaw,pitch
            found=true
        }
        if strings.has_prefix(model,"*") && !strings.has_prefix(class,"trigger_") {
            index,valid:=strconv.parse_int(model[1:])
            if !valid || index<1 || index>=len(world.models) do continue
            e:=api.Entity{origin=origin,old_origin=origin,axis=move.axes(0,0),shader_rgba={255,255,255,255}}
            if r.register_model!=nil do e.model=r.register_model(r.data,model) or_return
            append(&s.models,Brush{index,e})
        }
    }
    if !found do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: the map has no player start.",s.path))
    s.space={world,s.models[:]}
    page(s,.Walk)
    return .None
}

tick :: proc(s:^Session,h:^sh.Shell,now:i32,elapsed:int) {
    if s.page!=.Walk || h.catcher!=0 do return
    ms:=clamp(elapsed,0,200)
    s.time+=i32(ms)
    cmd:=sh.create_command(h,now,i32(ms),s.time)
    pitch:=clamp(i16(cmd.angles.x),-16000,16000)
    s.pitch=f32(pitch)*(360.0/65536)
    s.yaw=f32(i16(cmd.angles.y))*(360.0/65536)
    if pitch!=i16(cmd.angles.x) do h.angles.x=s.pitch
    input:=move.Input{ms=ms,yaw=s.yaw,pitch=s.pitch,noclip=s.noclip,
        axes={f32(cmd.forwardmove),f32(cmd.rightmove),f32(cmd.upmove)}}
    s.player=move.advance(s.player,input,collision(&s.space))
}

view :: proc(s:^Session,r:^api.Calls,cfg:^api.Config,h:^sh.Shell)->core.Kind {
    if r.render_scene==nil || cfg.width<=0 || cfg.height<=0 do return .None
    r.clear_scene(r.data) or_return
    for &b in s.models do r.add_entity(r.data,&b.entity) or_return
    fov:=clamp(sh.value(h,"cg_fov"),60,130)
    def:=api.Refdef{width=cfg.width,height=cfg.height,time=s.time,
        view_origin=s.player.pos+move.Vec{0,0,move.eye(s.player)},view_axis=move.axes(s.yaw,s.pitch),
        fov_x=fov,fov_y=math.atan(math.tan(fov*(math.PI/360))*f32(cfg.height)/f32(cfg.width))*(360/math.PI)}
    return r.render_scene(r.data,&def)
}
