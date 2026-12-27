// SPDX-License-Identifier: GPL-2.0-or-later
// Flight and knockback adapted from id Software's g_missile.c, g_weapon.c
// and g_combat.c (Quake III Arena, Copyright 1999-2005 Id Software, Inc.).
package own

import "../lib/physics"
import "../things"
import "move"

REFIRE :: 800
LIFE :: 15000
RADIUS :: 120
Rocket :: struct { at,dir:move.Vec, left:int }
Burst :: struct { at:move.Vec, left:int }
Launcher :: struct {
    shots:[1+LIFE/REFIRE]Rocket,
    bursts:[8]Burst,
    next,wait:int,
}

// Work from the closest point on the player's box. Knockback comes
// before the self damage reduction in the original. There is no damage here.
blast_player :: proc(p:^move.State,at:move.Vec) {
    closest:=p.pos
    for &x,i in closest {
        lo,hi:=move.Vec{-15,-15,-24},move.Vec{15,15,top(p)}
        x+=clamp(at[i]-x,lo[i],hi[i])
    }
    knock:=int(100*(1-move.length(closest-at)/RADIUS))
    if knock<=0 do return
    p.velocity+=move.unit(p.pos-at+{0,0,24})*f32(5*knock)
    if p.knocked==0 do p.knocked=clamp(2*knock,50,200)
}

// shortcut: sweep a point at each step against the current poses. A
// crossing entirely between steps would need relative motion in the query.
flight :: proc(space:^Space,a,b:move.Vec)->move.Hit {
    hit:=move.Hit{fraction=1,end=b}
    if space.world!=nil do hit=brush_trace(space,a,b,{},{},1)
    if o:=space.things; o!=nil && o.world!=nil {
        t,met:=physics.ray(&o.world.bodies,a,b-a,o.player)
        if met && t.part<hit.fraction do return {t.part,t.at,t.normal,false,false}
    }
    return hit
}

blast :: proc(s:^Session,at:move.Vec,mounted:bool) {
    l:=&s.launcher
    l.bursts[l.next]={at,260}
    l.next=(l.next+1)%len(l.bursts)
    s.cue=4
    if !mounted && !s.noclip && move.length(s.player.pos-at)<RADIUS+40 {
        line:=flight(&s.space,at,s.player.pos)
        if !line.solid && line.fraction==1 do blast_player(&s.player,at)
    }
    o:=s.space.things
    if o==nil || o.world==nil do return
    w:=&o.world.bodies
    bodies:[128]physics.Handle
    n:=physics.overlap(w,physics.Sphere{RADIUS},{at=at,turn=1},bodies[:],o.player)
    for b in bodies[:min(len(bodies),n)] {
        mass,centre,ok:=physics.mass_of(w,b)
        if !ok || mass<=0 do continue
        // shortcut: the first surface towards the centre stands in for
        // the nearest point on an arbitrary body. Earlier hits shield it.
        hit,met:=physics.ray(w,at,centre-at,o.player)
        if !met || hit.body!=b do continue
        if s.space.world!=nil {
            line:=brush_trace(&s.space,at,hit.at,{},{},1)
            if line.solid || line.fraction<1 do continue
        }
        scale:=1-move.length(hit.at-at)/RADIUS
        if scale<=0 do continue
        impulse:=move.unit(centre-at+{0,0,24})*(scale*min(800,30*mass)*things.METRE)
        physics.push(w,b,impulse,hit.at)
        things.pushed(o.world,b)
    }
}

fly :: proc(s:^Session,ms:int,mounted:bool) {
    for &shot in s.launcher.shots {
        if shot.left<=0 do continue
        distance:=0.9*f32(min(ms,shot.left))
        // Trace the muzzle and 50 ms head start too, even looking down.
        if shot.left==LIFE do distance+=14+45
        hit:=flight(&s.space,shot.at,shot.at+shot.dir*distance)
        shot.left-=ms
        shot.at=hit.end
        if hit.fraction<1 || hit.solid || shot.left<=0 {
            shot.left=0
            blast(s,shot.at+hit.normal*0.25,mounted)
        }
    }
}

rockets :: proc(s:^Session,ms:int,mounted:bool) {
    l:=&s.launcher
    for &b in l.bursts do b.left=max(0,b.left-ms)
    l.wait=max(0,l.wait-ms)
    if !mounted && s.hand.held && s.hand.tool==.Launcher && l.wait==0 && ms>0 {
        for &shot in l.shots {
            if shot.left>0 do continue
            shot={s.player.pos+move.Vec{0,0,move.eye(s.player)},move.axes(s.yaw,s.pitch)[0],LIFE}
            l.wait=REFIRE
            s.cue=3
            break
        }
    }
    if s.space.things==nil do fly(s,ms,mounted)
}
