// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math"
import "../core"
import "../render/api"
import "move"

// The player from outside: a Quake III player model of three parts, each on a tag of the one before.
FIGURE :: "models/players/rabbit/"
Part :: enum { Lower, Upper, Head }

// Frames as in the model's animation.cfg, ten a second.
Clip :: struct { first,count:i32, once:bool }
LEGS := [enum { Creep, Walk, Run, Back, Swim, Jump, Jump_Back, Idle, Crouch }]Clip{
    .Creep={45,10,false},.Walk={55,10,false},.Run={65,6,false},.Back={71,6,false},.Swim={77,10,false},
    .Jump={87,6,true},.Jump_Back={98,6,true},.Idle={109,20,false},.Crouch={129,10,false},
}
TORSO :: Clip{107,20,false}

Pose :: struct { clip:Clip, old,frame,index:i32, part:f32 }
Figure :: struct {
    models:[Part]api.Handle, // 0: no model of the player
    legs,torso:Pose,
    yaw:f32,                 // of the legs
    turning:bool,
}

// On to the next frames. A new clip starts from the frame that was shown last.
play :: proc(p:^Pose,clip:Clip,frames:f32) {
    if p.clip=={} do p^={clip=clip,old=clip.first,frame=clip.first}
    p.part+=abs(frames)
    for p.part>=1 {
        p.part-=1
        p.old=p.frame
        if p.clip!=clip do p.clip,p.index=clip,0
        else if clip.once do p.index=min(p.index+1,clip.count-1)
        else do p.index=(p.index+(frames<0 ? clip.count-1 : 1))%clip.count
        p.frame=clip.first+p.index
    }
}

animate :: proc(f:^Figure,player:^move.State,yaw:f32,noclip:bool,ms:int) {
    seconds:=f32(ms)/1000
    v:=player.velocity
    axis:=move.axes(yaw,0)
    ahead,left:=move.dot(v,axis[0]),move.dot(v,axis[1])
    speed:=math.sqrt(v.x*v.x+v.y*v.y)
    moving,back:=speed>20,ahead< -1
    clip,rate:=LEGS[.Idle],f32(1)
    // The feet keep up with the ground: a run is drawn for 320 units a second, a walk for 160.
    switch {
    case noclip || player.water>1: clip=LEGS[.Swim]
    case !player.grounded: clip=back ? LEGS[.Jump_Back] : LEGS[.Jump]
    case player.crouch: clip,rate=moving ? LEGS[.Creep] : LEGS[.Crouch],moving ? clamp(speed/80,0.5,2) : 1
    case moving && speed<220: clip,rate=LEGS[.Walk],clamp(speed/160,0.5,2)
    case moving: clip,rate=back ? LEGS[.Back] : LEGS[.Run],clamp(speed/320,0.5,2)
    }
    if back && (clip==LEGS[.Walk] || clip==LEGS[.Creep]) do rate= -rate
    play(&f.legs,clip,rate*10*seconds)
    play(&f.torso,TORSO,10*seconds)

    // The legs go where the player goes, up to 45 degrees off. Standing, they stay until the view has turned far enough.
    wish:=yaw
    if moving do wish+=clamp((back ? math.atan2(-left,-ahead) : math.atan2(left,ahead))*(180/math.PI),-45,45)
    off:=math.remainder(wish-f.yaw,360)
    if moving || abs(off)>45 do f.turning=true
    if f.turning do f.yaw+=off*min(10*seconds,1)
    if !moving && abs(off)<2 do f.turning=false
}

// What `e` is when it sits on a tag of `parent`, turned by its own axes.
on_tag :: proc(e,parent:^api.Entity,tag:api.Orientation) {
    turned:=proc(v:move.Vec,by:api.Axes)->move.Vec { return v.x*by[0]+v.y*by[1]+v.z*by[2] }
    e.origin=parent.origin+turned(tag.origin,parent.axis)
    e.old_origin=e.origin
    for &a in e.axis do a=turned(turned(a,tag.axis),parent.axis)
}

draw_figure :: proc(s:^Session,r:^api.Calls)->core.Kind {
    f:=&s.figure
    for m in f.models do if m==0 do return .None
    parts:[Part]api.Entity
    for &e,p in parts {
        pose:=p==.Lower ? &f.legs : &f.torso
        e={model=f.models[p],frame=pose.frame,old_frame=pose.old,backlerp=1-pose.part,
            renderfx=api.RF_MINLIGHT|api.RF_LIGHTING_ORIGIN,lighting_origin=s.player.pos,shader_rgba={255,255,255,255}}
    }
    // The body bends half as far as the view, the head does the rest.
    bend:=clamp(s.pitch*0.5,-30,30)
    parts[.Lower].origin,parts[.Lower].old_origin=s.player.pos,s.player.pos
    parts[.Lower].axis=move.axes(f.yaw,0)
    parts[.Upper].axis=move.axes(s.yaw-f.yaw,bend)
    parts[.Head].axis=move.axes(0,clamp(s.pitch,-80,80)-bend)
    for name,i in ([2]string{"tag_torso","tag_head"}) {
        parent,e:=&parts[Part(i)],&parts[Part(i+1)]
        tag:api.Orientation
        found:=r.lerp_tag(r.data,&tag,parent.model,parent.old_frame,parent.frame,1-parent.backlerp,name) or_return
        if !found do return .None
        on_tag(e,parent,tag)
    }
    for &e in parts do r.add_entity(r.data,&e) or_return
    return .None
}
