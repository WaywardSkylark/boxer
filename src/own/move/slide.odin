// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from id Software's bg_slidemove.c and bg_pmove.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package move

import "core:math"

Vec :: [3]f32
dot :: proc(a,b:Vec)->f32 { return a.x*b.x+a.y*b.y+a.z*b.z }
length :: proc(v:Vec)->f32 { return math.sqrt(dot(v,v)) }
unit :: proc(v:Vec)->Vec {
    if d:=length(v); d>0 do return v*(1/d)
    return {}
}

clip :: proc(v,n:Vec)->Vec {
    d:=dot(v,n)
    return v-n*(d<0 ? d*1.001 : d/1.001)
}

slide :: proc(f:^Frame,s:^State,gravity:bool)->bool {
    final:=s.velocity
    primal:=s.velocity
    planes:[5]Vec
    count:=0
    if gravity {
        final.z-=800*f.dt
        primal.z=final.z
        s.velocity.z=(final.z+s.velocity.z)*0.5
        if f.plane do s.velocity=clip(s.velocity,f.normal)
    }
    if f.plane { planes[0]=f.normal; count=1 }
    planes[count]=unit(s.velocity)
    count+=1
    remaining:=f.dt
    hit:=false
    for _ in 0..<4 {
        t:=sweep(f,s.pos,s.pos+s.velocity*remaining)
        if t.solid { s.velocity.z=0; return true }
        if t.fraction>0 do s.pos=t.end
        if t.fraction==1 do break
        hit=true
        remaining-=remaining*t.fraction
        if count==len(planes) { s.velocity={}; return true }
        repeat:=false
        for n in planes[:count] {
            if dot(n,t.normal)>0.99 { s.velocity+=t.normal; repeat=true; break }
        }
        if repeat do continue
        planes[count]=t.normal
        count+=1
        for n,i in planes[:count] {
            if dot(s.velocity,n)>=0.1 do continue
            a,b:=clip(s.velocity,n),clip(final,n)
            for m,j in planes[:count] {
                if i==j || dot(a,m)>=0.1 do continue
                a,b=clip(a,m),clip(b,m)
                if dot(a,n)>=0 do continue
                // At a crease, only motion along the edge is possible.
                edge:=unit({n.y*m.z-n.z*m.y,n.z*m.x-n.x*m.z,n.x*m.y-n.y*m.x})
                a,b=edge*dot(edge,s.velocity),edge*dot(edge,final)
                for p,k in planes[:count] {
                    if k!=i && k!=j && dot(a,p)<0.1 { s.velocity={}; return true }
                }
            }
            s.velocity,final=a,b
            break
        }
    }
    if gravity do s.velocity=final
    if s.water_jump>0 || s.landing>0 do s.velocity=primal
    return hit
}

step_slide :: proc(f:^Frame,s:^State,gravity:bool) {
    start,v:=s.pos,s.velocity
    if !slide(f,s,gravity) do return
    rise:=Vec{0,0,18}
    below:=sweep(f,start,start-rise)
    if s.velocity.z>0 && (below.fraction==1 || below.normal.z<0.7) do return
    above:=sweep(f,start,start+rise)
    if above.solid do return
    rise.z=above.end.z-start.z
    flat_pos,flat_velocity:=s.pos,s.velocity
    s.pos,s.velocity=above.end,v
    slide(f,s,gravity)
    down:=sweep(f,s.pos,s.pos-rise)
    // Brushing a side on the way down cannot support a higher landing.
    // Use the same walkable slope as ground() and keep the first slide.
    if down.fraction<1 && down.end.z>start.z && down.normal.z<0.7 {
        s.pos,s.velocity=flat_pos,flat_velocity
        return
    }
    if !down.solid do s.pos=down.end
    if down.fraction<1 do s.velocity=clip(s.velocity,down.normal)
}
