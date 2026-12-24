// SPDX-License-Identifier: GPL-2.0-or-later
// Derived from ioquake3 be_aas_move.c, Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:math"

Physics :: struct {
    friction, stop, gravity, water_friction, water_gravity: f32,
    max_velocity, walk, crouch, swim, accel, air_accel, swim_accel: f32,
    step, steepness, barrier, jump: f32,
}

physics :: proc(lib: ^Library) -> Physics {
    p := &lib.physics
    if !lib.physics_ready {
        p^ = {
            variable(lib,"phys_friction","6").value,variable(lib,"phys_stopspeed","100").value,
            variable(lib,"phys_gravity","800").value,variable(lib,"phys_waterfriction","1").value,
            variable(lib,"phys_watergravity","400").value,variable(lib,"phys_maxvelocity","320").value,
            variable(lib,"phys_maxwalkvelocity","320").value,variable(lib,"phys_maxcrouchvelocity","100").value,
            variable(lib,"phys_maxswimvelocity","150").value,variable(lib,"phys_walkaccelerate","10").value,
            variable(lib,"phys_airaccelerate","1").value,variable(lib,"phys_swimaccelerate","4").value,
            variable(lib,"phys_maxstep","19").value,variable(lib,"phys_maxsteepness","0.7").value,
            variable(lib,"phys_maxbarrier","33").value,variable(lib,"phys_jumpvel","270").value,
        }
        lib.physics_ready = true
    }
    return p^
}

normalize :: proc(v: ^Vec) -> f32 {
    squared := dot(v^,v^)
    if squared==0 do return 0
    inv := 1/math.sqrt(squared)
    v^ *= inv
    return squared*inv
}

point_contents :: proc(lib: ^Library,p: Vec) -> int {
    if lib.imports.contents==nil do return 0
    return lib.imports.contents(lib.host,p)
}

swimming :: proc(lib: ^Library,p: Vec) -> bool {
    return point_contents(lib,p-Vec{0,0,2})&56!=0
}

grounded :: proc(lib: ^Library,p: Vec,presence: i32,pass := -1) -> bool {
    if len(lib.nav.planes)==0 do return false
    t := trace_client(lib,p,p-Vec{0,0,10},presence,pass)
    return !t.startsolid && t.fraction<1 && p.z-t.endpos.z<=10 &&
           lib.nav.planes[t.plane].normal.z>=physics(lib).steepness
}

against_ladder :: proc(w: ^Navigation,p: Vec) -> bool {
    id := 0
    offsets := [?]Vec{{},{1,0,0},{1,1,0},{-1,1,0},{-1,-1,0}}
    for d in offsets {
        id = point_area(w,p+d)
        if id!=0 do break
    }
    if id==0 || w.settings[id].flags&2==0 || w.settings[id].presence&NORMAL==0 do return false
    a := w.areas[id]
    for index in w.face_index[a.first_face:a.first_face+a.num_faces] {
        face := w.faces[abs(index)]
        if face.flags&2==0 do continue
        plane := w.planes[face.plane~i32(index<0)]
        if abs(dot(plane.normal,p)-plane.dist)<3 && inside_face(w,abs(int(index)),w.planes[face.plane].normal,p,0.1) do return true
    }
    return false
}

Move_Request :: struct {
    entity: int,
    origin, velocity, command: Vec,
    presence: i32,
    ground: bool,
    command_frames, frames: int,
    dt: f32,
    events, stop_area: int,
    mins,maxs: Vec,
}
Prediction :: struct {
    end,velocity: Vec,
    area: int,
    trace: Trace,
    presence: i32,
    event,contents: int,
    time: f32,
    frames: int,
}

clip_box :: proc(t: ^Trace,a: Vec,presence: i32,mins,maxs: Vec) -> bool {
    low,high := presence_box(presence)
    lo,hi := mins-high,maxs-low
    b := t.endpos
    t.fraction = 1
    for i in 0..<3 {
        if a[i]<lo[i] && b[i]<lo[i] || a[i]>hi[i] && b[i]>hi[i] do return false
    }
    d := b-a
    for i in 0..<3 {
        plane := d[i]>0 ? lo[i] : hi[i]
        front,back := a[i]-plane,b[i]-plane
        if front==back do continue
        frac := front/(front-back)
        mid := a+d*frac
        j,k := (i+1)%3,(i+2)%3
        if mid[j]>lo[j] && mid[j]<hi[j] && mid[k]>lo[k] && mid[k]<hi[k] {
            t^ = Trace{fraction=frac,endpos=mid}
            return true
        }
    }
    return false
}

predict_move :: proc(lib: ^Library,req: Move_Request) -> (Prediction,bool) {
    w := &lib.nav
    if len(w.nodes)==0 || req.frames<0 || req.frames>4096 || !finite(req.origin) ||
       !finite(req.command) || !finite(req.velocity) || !(abs(req.dt)<=60) {
        return {},false
    }
    f := physics(lib)
    dt := req.dt>0 ? req.dt : f32(0.1)
    inv := 1/dt
    if !(inv<1e10) do return {},false
    org := req.origin+Vec{0,0,0.25}
    vel := req.velocity*dt
    ground,presence,jump := req.ground,req.presence,-1
    stop := req.events
    finish :: proc(w: ^Navigation,p,v: Vec,presence: i32,dt: f32,n,event: int,t := Trace{},id := -1,contents := 0) -> (Prediction,bool) {
        a := id<0 ? point_area(w,p) : id
        speed := event==32 ? v : v*(1/dt)
        return Prediction{p,speed,a,t,presence,event,contents,f32(n)*dt,n},true
    }
    // The reference integrates displacement per frame. Its 0.1 gravity
    // multiplier stays fixed even when the prediction step changes.
    for n in 0..<req.frames {
        water := swimming(lib,org)
        gravity := f64(water ? f.water_gravity : f.gravity)*0.1*f64(dt)
        vel.z = f32(f64(vel.z)-gravity)
        if ground || water {
            friction := water ? f.water_friction : f.friction
            vel *= inv
            speed := math.sqrt(vel.x*vel.x+vel.y*vel.y)
            if speed>0 {
                scale := max(0,speed-dt*max(f.stop,speed)*friction)/speed
                vel.x *= scale
                vel.y *= scale
            }
            vel *= dt
        }
        crouch := false
        if n<req.command_frames {
            limit,accel := f.walk,f.air_accel
            wish := req.command
            if ground {
                if wish.z< -300 do crouch,limit = true,f.crouch
                if !water && wish.z>1 {
                    vel.z = f32(f64(f.jump*dt)-gravity+5)
                    jump = n
                } else do accel = f.accel
            }
            if water do limit,accel = f.swim,f.swim_accel
            else do wish.z = 0
            speed := min(normalize(&wish),limit)
            vel *= inv
            add := speed-dot(vel,wish)
            if add>0 do vel += min(add,accel*dt*speed)*wish
            vel *= dt
        }
        if crouch do presence = CROUCH
        else if presence==CROUCH && point_presence(w,org)&NORMAL!=0 do presence = NORMAL
        prev,left := org,vel
        t: Trace
        for j:=0; ; j+=1 {
            if j>=20 do return {},false
            end := org+left
            if !finite(end) do return {},false
            t = trace_client(lib,org,end,presence,req.entity)
            if stop&(512|128|256|4096)!=0 {
                ids: [20]int
                points: [20]Vec
                count := trace_areas(w,org,t.endpos,ids[:],points[:])
                for id,i in ids[:count] {
                    bits := w.settings[id].contents
                    event := 0
                    if stop&512!=0 && id==req.stop_area do event = 512
                    else if stop&128!=0 && n!=0 && bits&128!=0 do event = 128
                    else if stop&256!=0 && bits&64!=0 do event = 256
                    else if stop&4096!=0 && bits&8!=0 do event = 4096
                    if event!=0 do return finish(w,points[i],vel,presence,dt,n,event,t,id)
                }
            }
            if stop&2048!=0 && clip_box(&t,org,presence,req.mins,req.maxs) do return finish(w,t.endpos,vel,presence,dt,n,2048,t)
            org = t.endpos
            if t.fraction>=1 do break
            normal := w.planes[t.plane].normal
            if stop&1024!=0 && normal.z>f.steepness {
                p := org+Vec{0,0,0.5}
                if point_area(w,p)==req.stop_area do return finish(w,p,vel,presence,dt,n,1024,t)
            }
            if normal.z==0 && (jump<0 || n-jump>2) {
                below := org-0.25*normal
                step := trace_client(lib,below+Vec{0,0,f.step},below,presence,req.entity)
                if !step.startsolid && w.planes[step.plane].normal.z>f.steepness {
                    left = end-step.endpos
                    left.z,vel.z,org.z = 0,0,step.endpos.z
                    continue
                }
            }
            // C VectorMA expands its scale expression once per component.
            // In-place projection sees the already modified earlier components.
            for i in 0..<3 do left[i] -= dot(left,normal)*normal[i]
            old := vel.z
            for i in 0..<3 do vel[i] -= dot(vel,normal)*normal[i]
            if normal.z>f.steepness do ground = true
            if stop&32!=0 && !water {
                delta := f32(0)
                if ground do delta = vel.z-old
                else if old<0 && vel.z>old do delta = old
                delta *= 10
                if f32(f64(delta*delta)*0.0001)>40 do return finish(w,org,vel,presence,dt,n,32,t)
            }
        }
        if vel.z<=10 && stop&28!=0 {
            bits := point_contents(lib,org-Vec{0,0,22})
            id := point_area(w,org)
            c := w.settings[id].contents
            event := 0
            if bits&8!=0 || c&2!=0 do event |= 16
            if bits&16!=0 || c&4!=0 do event |= 8
            if bits&32!=0 || c&1!=0 do event |= 4
            if event&stop!=0 do return finish(w,org,vel,presence,dt,n,event&stop,{},id,bits)
        }
        ground = grounded(lib,org,presence,req.entity)
        if ground {
            if stop&1!=0 do return finish(w,org,vel,presence,dt,n,1,t)
        } else if stop&2!=0 {
            return finish(w,org,vel,presence,dt,n,2,t)
        } else if stop&64!=0 {
            end := org-Vec{0,0,48+f.barrier}
            gap := trace_client(lib,org,end,CROUCH)
            if !gap.startsolid && gap.endpos.z<org.z-f.step-1 && point_contents(lib,end)&32==0 do return finish(w,prev,vel,presence,dt,n,64,t)
        }
    }
    return finish(w,org,vel,presence,dt,req.frames,0)
}

jump_speed :: proc(lib: ^Library,z: f32,start,end: Vec) -> (f32,bool) {
    f := physics(lib)
    if f.gravity<=0 do return f.max_velocity,false
    time := z/f.gravity
    height := start.z+f32(0.5*f64(f.gravity)*f64(time)*f64(time))-end.z
    if height<0 do return f.max_velocity,false
    duration := time+f32(math.sqrt(f64(height)/(0.5*f64(f.gravity))))
    if duration<=0 do return f.max_velocity,false
    d := end-start
    speed := f32(math.sqrt(f64(d.x*d.x+d.y*d.y))/f64(duration))
    return min(speed,f.max_velocity),speed<=f.max_velocity
}

jump_run_start :: proc(lib: ^Library,r: Reach) -> Vec {
    dir := r.start-r.end
    dir.z = 0
    normalize(&dir)
    start := r.start+Vec{0,0,1}
    move,ok := predict_move(lib,{entity= -1,origin=start,presence=NORMAL,ground=true,command=dir*400,
                                frames=2,command_frames=1,dt=0.1,events=124})
    if !ok || move.event&56!=0 do return start
    return move.end
}
