// SPDX-License-Identifier: GPL-2.0-or-later
// Derived from be_ai_move.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:math"
import "core:strconv"
import "core:strings"

Brush :: enum { Unknown, Platform, Bob, Door, Static }

map_brushes :: proc(lib: ^Library) {
    w := &lib.nav
    lib.ai.brushes = {}
    for e in 1..<len(w.bsp.entities) {
        model,_ := bsp_key(w,e,"model")
        if len(model)<2 || model[0]!='*' do continue
        id,ok := strconv.parse_int(model[1:],10)
        if !ok || id<=0 || id>=len(lib.ai.brushes) do continue
        name,_ := bsp_key(w,e,"classname")
        switch {
        case strings.equal_fold(name,"func_plat"): lib.ai.brushes[id] = .Platform
        case strings.equal_fold(name,"func_bobbing"): lib.ai.brushes[id] = .Bob
        case strings.equal_fold(name,"func_door"): lib.ai.brushes[id] = .Door
        case strings.equal_fold(name,"func_static"): lib.ai.brushes[id] = .Static
        }
    }
}

Move_Init :: struct {
    origin,velocity,offset: Vec,
    entity,client: int,
    think: f32,
    presence: i32,
    view: Vec,
    flags: int,
}
Spot :: struct { origin: Vec, radius: f32, kind: int }
Move_State :: struct {
    using init: Move_Init,
    last: Vec,
    area,previous,goal,reach,jump: int,
    deadline,hook_distance,hook_time: f32,
    avoid,tries: int,
    until: f32,
    spots: [32]Spot,
    count: int,
}
Move_Result :: struct {
    failure,kind,blocked,entity,travel,flags,weapon: i32,
    dir,view: Vec,
}
init_move :: proc(ms: ^Move_State,v: Move_Init) {
    mask :: 2|16|32|64|512
    old := ms.flags
    ms.init = v
    ms.flags = old&~mask | v.flags&mask
}
avoid_spot :: proc(ms: ^Move_State,s: Spot) {
    if s.kind==0 do ms.count = 0
    else if ms.count<len(ms.spots) {
        ms.spots[ms.count] = s
        ms.count += 1
    }
}
reset_avoid :: proc(ms: ^Move_State,last := false) {
    if last {
        ms.until = 0
        ms.tries = max(ms.tries-1,0)
    } else {
        ms.avoid,ms.tries,ms.until = 0,0,0
    }
}
near_segment :: proc(s: Spot,a,b: Vec) -> bool {
    delta,p := b-a,s.origin-a
    scale := dot(delta,delta)
    if scale==0 do return false
    v := p-delta*clamp(dot(p,delta)/scale,0,1)
    return dot(v,v)<s.radius*s.radius && dot(v,v)<dot(p,p)
}
avoided :: proc(spot: Spot,p: Vec,r: Reach) -> bool {
    if near_segment(spot,p,r.start) do return true
    switch r.travel&TRAVEL_MASK {
    case 5,7,10,11,12,13,14,18,19:
        // The original leaves squareddist at its first segment value.
        delta := r.start-p
        v := spot.origin-p
        if k:=dot(delta,delta); k>0 do v -= delta*clamp(dot(v,delta)/k,0,1)
        return dot(v,v)<spot.radius*spot.radius && length(spot.origin-r.start)>length(v)
    }
    return near_segment(spot,r.start,r.end)
}
goal_reach :: proc(w: ^Navigation,ms: ^Move_State,p: Vec,area,last,goal,flags: int,res: ^Move_Result=nil) -> int {
    if area<=0 || area>=len(w.settings) || goal<=0 || goal>=len(w.settings) do return 0
    allowed := flags
    if (w.settings[area].contents|w.settings[goal].contents)&256!=0 do allowed |= TFL_DONOTENTER
    best,cost := 0,0
    links: for i:=next_reach(w,area,0); i!=0; i=next_reach(w,area,i) {
        if ms.avoid==i && ms.until>=w.time && ms.tries>4 do continue
        r := w.reaches[i]
        a := int(r.area)
        if ms.goal==goal && a==last do continue
        if (travel_flag(r.travel)|contents_flags(w.settings[a])) & ~allowed!=0 do continue
        t,_ := route(w,a,&r.end,goal,allowed)
        if t==0 do continue
        if res!=nil {
            for s in ms.spots[:ms.count] {
                if avoided(s,p,r) {
                    res.flags |= 256
                    continue links
                }
            }
        }
        t += int(r.time)
        if cost==0 || t<cost do best,cost = i,t
    }
    return best
}
view_target :: proc(w: ^Navigation,ms: ^Move_State,g: Goal,flags: int,ahead: f32) -> (Vec,bool) {
    p,last,id,left := ms.origin,ms.previous,ms.reach,ahead
    for _ in 0..<len(w.areas) {
        if id<=0 || id>=len(w.reaches) || left<=0 do break
        r := w.reaches[id]
        kind := r.travel&TRAVEL_MASK
        d := r.start-p
        left -= normalize(&d)
        if left<=0 do return r.start+d*left,true
        if kind==10 || kind==12 || kind==13 do return r.start,true
        if kind!=18 && kind!=11 && kind!=19 {
            d = r.end-r.start
            left -= normalize(&d)
            if left<=0 do return r.end+d*left,true
        }
        p = r.end
        if int(r.area)==g.area {
            d = g.origin-p
            n := normalize(&d)
            return p+d*min(left,n),true
        }
        id = goal_reach(w,ms,p,int(r.area),last,g.area,flags)
        last = int(r.area)
    }
    return {},false
}
visible_position :: proc(lib: ^Library,p: Vec,area: int,g: Goal,flags: int) -> (Vec,bool) {
    ms := Move_State{goal=g.area}
    a,last,start := area,area,p
    for _ in 0..<20 {
        if a==g.area do break
        id := goal_reach(&lib.nav,&ms,start,a,last,g.area,flags)
        if id==0 do break
        r := lib.nav.reaches[id]
        if world_trace(lib,g.origin,{},{},r.start,g.entity,0x10001).fraction>=1 do return r.start,true
        if int(r.area)==g.area || world_trace(lib,g.origin,{},{},r.end,g.entity,0x10001).fraction>=1 do return r.end,true
        last,a,start = a,int(r.area),r.end
    }
    return {},false
}
flat :: proc(v: Vec) -> Vec { return {v.x,v.y,0} }
angles :: proc(dir: Vec) -> Vec {
    yaw,pitch: f32
    if dir.x==0 && dir.y==0 do pitch = dir.z>0 ? 90 : 270
    else {
        yaw = f32(math.atan2(f64(dir.y),f64(dir.x))*180/math.PI)
        if yaw<0 do yaw += 360
        pitch = f32(math.atan2(f64(dir.z),f64(length(flat(dir))))*180/math.PI)
        if pitch<0 do pitch += 360
    }
    return {-pitch,yaw,0}
}

gap :: proc(lib: ^Library,p,dir: Vec,entity: int) -> f32 {
    ph := steer_physics(lib)
    t := trace_client(lib,p,p-Vec{0,0,60},CROUCH,entity)
    if t.fraction>=1 do return 1
    z := t.endpos.z+1
    for i:=8; i<=100; i+=8 {
        a := p+dir*f32(i)
        a.z = z+24
        t = trace_client(lib,a,a-Vec{0,0,48+ph.barrier},CROUCH,entity)
        if t.startsolid do continue
        if t.endpos.z<z-ph.step-8 {
            if point_contents(lib,t.endpos-Vec{0,0,20})&32!=0 do break
            return f32(i)
        }
        z = t.endpos.z
    }
    return 0
}
barrier :: proc(lib: ^Library,ms: ^Move_State,dir: Vec,speed: f32) -> bool {
    ph := steer_physics(lib)
    p := ms.origin
    t := trace_client(lib,p,p+Vec{0,0,ph.barrier},NORMAL,ms.entity)
    if t.startsolid || t.endpos.z-p.z<ph.step do return false
    t = trace_client(lib,t.endpos,t.endpos+dir*(ms.think*speed*0.5),NORMAL,ms.entity)
    if t.startsolid do return false
    end := t.endpos
    end.z = p.z
    t = trace_client(lib,t.endpos,end,NORMAL,ms.entity)
    return !t.startsolid && t.fraction<1 && t.endpos.z-p.z>=ph.step
}
move_direction :: proc(lib: ^Library,ms: ^Move_State,direction: Vec,speed: f32,kind: int) -> bool {
    bi := input(lib,ms.client)
    if bi==nil do return false
    dir := direction
    if swimming(lib,ms.origin) {
        normalize(&dir)
        move_input(bi,dir,speed)
        return true
    }
    // The game flag can still be clear within the AAS ground probe range.
    if grounded(lib,ms.origin,ms.presence,ms.entity) do ms.flags |= 2
    if ms.flags&2==0 {
        if ms.flags&1!=0 && ms.velocity.z<50 do move_input(bi,dir,speed)
        return true
    }
    dir.z = 0
    normalize(&dir)
    if barrier(lib,ms,dir,speed) {
        action(bi,JUMP)
        move_input(bi,dir,speed)
        ms.flags |= 1
        return true
    }
    ms.flags = ms.flags&~1
    req := Move_Request{entity=ms.entity,origin=ms.origin+Vec{0,0,0.5},velocity=ms.velocity,command=dir*speed,
        ground=true,presence=i32(kind&6==2 ? CROUCH : NORMAL),frames=2,command_frames=2,dt=0.1,events=60}
    jump := kind&4!=0 || gap(lib,ms.origin,dir,ms.entity)>0
    if jump {
        req.command.z,req.frames,req.command_frames,req.events = 400,30,1,61
    }
    move,ok := predict_move(lib,req)
    if !ok || (jump && move.frames>=30) || move.event&56!=0 do return false
    if move.event&1!=0 {
        v := move.velocity
        normalize(&v)
        if gap(lib,move.end,v,ms.entity)>0 || gap(lib,move.end,dir,ms.entity)>0 do return false
    }
    if length(flat(move.end-ms.origin))<speed*ms.think*0.5 do return false
    if jump do action(bi,JUMP)
    if kind&2!=0 do action(bi,CROUCH_ACTION)
    move_input(bi,dir,speed)
    return true
}

blocked :: proc(lib: ^Library,ms: ^Move_State,dir: Vec,res: ^Move_Result) {
    lo,hi := presence_box(ms.presence)
    if abs(dir.z)<0.7 {
        lo.z += steer_physics(lib).step
        hi.z -= 10
    }
    t := world_trace(lib,ms.origin,lo,hi,ms.origin+dir*3,ms.entity,0x2010001)
    if !t.startsolid && t.entity>=0 && t.entity<1022 {
        res.blocked,res.entity = 1,i32(t.entity)
    } else if !reachable(&lib.nav,ms.area) {
        lo,hi = presence_box(ms.presence)
        t = world_trace(lib,ms.origin,lo,hi,ms.origin-Vec{0,0,3},ms.entity,0x10001)
        if !t.startsolid && t.entity>=0 && t.entity<1022 {
            res.blocked,res.entity = 1,i32(t.entity)
            res.flags |= 32
        }
    }
}
air_control :: proc(lib: ^Library,ms: ^Move_State,end: Vec) -> (Vec,f32) {
    // The reference scales with double literals and rounds on assignment.
    // Even a tiny vertical remainder makes the game include pitch in movement.
    p := ms.origin
    v: Vec
    for x,i in ms.velocity do v[i] = f32(f64(x)*0.1)
    gravity := f64(steer_physics(lib).gravity)*0.01
    for _ in 0..<50 {
        v.z = f32(f64(v.z)-gravity)
        if v.z<0 && p.z+v.z<end.z {
            p += v*((end.z-p.z)/v.z)
            d := end-p
            n := normalize(&d)
            return d,400-(400-13*min(n,32))
        }
        p += v
    }
    d := flat(end-ms.origin)
    normalize(&d)
    return d,400
}

takeoff :: proc(lib: ^Library,ms: ^Move_State,r: Reach,bi: ^Input) -> (Vec,f32) {
    back := flat(jump_run_start(lib,r)-r.start)
    normalize(&back)
    start := r.start
    for i:=10; i<=80; i+=10 {
        next := r.start+back*f32(i)
        if point_area(&lib.nav,next+Vec{0,0,2})!=ms.area do break
        start = next
    }
    a,b := flat(ms.origin-r.start),flat(ms.origin-start)
    d1,d2 := normalize(&a),normalize(&b)
    if dot(a,b)< -0.8 || d2<5 {
        dir := flat(r.end-ms.origin)
        normalize(&dir)
        if d1<24 do action(bi,JUMP)
        else if d1<32 do action(bi,DELAYED_JUMP)
        ms.jump = ms.reach
        return dir,600
    }
    return -b,400-(400-5*min(d2,80))
}

steer_physics :: proc(lib: ^Library) -> Physics {
    return Physics{step=variable(lib,"sv_step","18").value,barrier=variable(lib,"sv_maxbarrier","32").value,
        gravity=variable(lib,"sv_gravity","800").value}
}

mover_geometry :: proc(lib:^Library,r:Reach) -> (center:Vec,height:f32,ok:bool) {
    model := int(r.face&65535)
    origin,found := mover_origin(&lib.nav,model)
    if !found || lib.imports.model_bounds==nil do return
    lo,hi,valid := lib.imports.model_bounds(lib.host,model,{})
    return origin+(lo+hi)*0.5,hi.z-lo.z,valid
}

bob_axis :: proc(r:Reach) -> int {
    return r.face>>16&1!=0 ? 0 : r.face>>16&2!=0 ? 1 : 2
}

// BotFinishTravel_Elevator and BotFinishTravel_FuncBobbing.
finish_ride :: proc(lib:^Library,ms:^Move_State,r:Reach,bi:^Input,res:^Move_Result) {
    center,_,ok := mover_geometry(lib,r)
    if !ok {res.failure=1; return}
    bottom := center
    bottom.z = r.start.z
    dir := bottom-ms.origin
    exit := r.end-ms.origin
    if r.travel&TRAVEL_MASK==11 {
        if abs(exit.z)<=abs(dir.z) do dir=exit
        normalize(&dir)
        move_input(bi,dir,300)
        return
    }
    axis := bob_axis(r)
    delta := center[axis]-f32(i16(r.edge))
    if abs(delta)<16 {
        // id uses the distance to the exit for speed, but sends the
        // platform's remaining signed displacement as the direction.
        if ms.flags&4==0 do exit.z=0
        else do res.flags|=2
        speed := 360-(360-6*min(normalize(&exit),60))
        res.dir[axis]=delta
        if speed>5 do move_input(bi,res.dir,speed)
        return
    }
    if ms.flags&4==0 do dir.z=0
    dist := normalize(&dir)
    if dist>5 {
        res.dir=dir
        move_input(bi,dir,400-(400-4*min(dist,100)))
    }
}

ride :: proc(lib: ^Library,ms: ^Move_State,r: Reach,res: ^Move_Result) -> (Vec,f32) {
    center,height,ok := mover_geometry(lib,r)
    if !ok {
        res.failure = 1
        return {},0
    }
    bob := r.travel&TRAVEL_MASK==19
    dist := length(r.end-ms.origin)
    // Bobbing platforms pack their axis and two signed endpoints in the reach.
    axis := bob_axis(r)
    at_end := abs(center[axis]-f32(i16(r.edge)))<24
    waiting := bob ? abs(center[axis]-f32(r.edge>>16))>16 : center.z+height*0.5>=r.start.z
    if res.flags&(64|128)!=0 {
        if (!bob && abs(ms.origin.z-r.end.z)<steer_physics(lib).barrier) || (bob && at_end) {
            d := flat(r.end-ms.origin)
            normalize(&d)
            return d,400
        }
        d := flat(center-ms.origin)
        n := normalize(&d)
        if n<=10 do return {},0
        return d,4*min(n,100)
    }
    if dist<64 {
        ms.deadline = 0
        return r.end-ms.origin,6*min(dist,60)
    }
    d := r.start-ms.origin
    if ms.flags&4==0 do d.z = 0
    n := normalize(&d)
    if waiting {
        res.kind = bob ? 2 : 1
        res.flags |= 4
        return d,6*min(n,60)
    }
    other := flat(center-ms.origin)
    m := normalize(&other)
    if n<20 || m<n || dot(d,other)<0 do return other,6*min(m,60)
    return d,6*min(n,60)
}

travel :: proc(lib: ^Library,ms: ^Move_State,r: Reach,bi: ^Input,res: ^Move_Result,air: bool) {
    res.travel = r.travel
    kind := r.travel&TRAVEL_MASK
    p := ms.origin
    dir := flat(r.start-p)
    n := normalize(&dir)
    speed := f32(400)
    if air {
        switch kind {
        case 3,10: return
        case 4:
            if ms.velocity.z<250 {
                res.dir = flat(r.end-p)
                normalize(&res.dir)
                blocked(lib,ms,res.dir,res)
                move_input(bi,res.dir,400)
            }
            return
        case 9:
            if ms.flags&16!=0 || point_contents(lib,p-Vec{0,0,32})&56==0 do return
            dir = r.end-p
            dir.x = f32(f64(dir.x)+crandom(lib)*10)
            dir.y = f32(f64(dir.y)+crandom(lib)*10)
            dir.z = f32(f64(dir.z)+70+crandom(lib)*10)
            move_input(bi,dir,400)
            res.view,res.dir = angles(dir),dir
            res.flags |= 1
            return
        case 11,19:
            finish_ride(lib,ms,r,bi,res)
            return
        case 5:
            if ms.jump==0 do return
            dir = flat(r.end-p)
            dist := normalize(&dir)
            v := flat(r.end-r.start)
            normalize(&v)
            if dot(dir,v)< -0.5 && dist<24 do return
            res.dir = dir
            move_input(bi,dir,400)
            return
        case 7,12,13,18:
            if (kind==12 || kind==13) && ms.jump==0 do return
            end := r.end
            if kind==7 {
                blocked(lib,ms,r.end-p,res)
                v := flat(r.end-p)
                if normalize(&v)>16 do end += 16*v
            }
            dir,speed = air_control(lib,ms,end)
            if kind==18 do blocked(lib,ms,dir,res)
            move_input(bi,dir,speed)
            res.dir = dir
            return
        }
    }
    switch kind {
    case 2:
        blocked(lib,ms,dir,res)
        if n<10 {
            dir = flat(r.end-p)
            n = normalize(&dir)
        }
        if lib.nav.settings[r.area].presence&NORMAL==0 && n<20 do action(bi,CROUCH_ACTION)
        dist := gap(lib,p,dir,ms.entity)
        if ms.flags&512!=0 {
            action(bi,WALK)
            speed = dist>0 ? 200-(180-dist) : 200
        } else if dist>0 do speed = 400-(360-2*dist)
    case 3:
        dir = flat(r.end-p)
        normalize(&dir)
        blocked(lib,ms,dir,res)
        action(bi,CROUCH_ACTION)
    case 4:
        blocked(lib,ms,dir,res)
        if n<9 {
            res.dir = dir
            action(bi,JUMP)
            return
        }
        speed = 360-(360-6*min(n,60))
    case 5: dir,speed = takeoff(lib,ms,r,bi)
    case 6:
        dir = r.end-p
        normalize(&dir)
        res.view,res.dir = angles(dir*Vec{1,1,3}),dir
        res.flags |= 1
        move_input(bi,{},0)
        action(bi,FORWARD)
        return
    case 7:
        d := r.start-p
        normalize(&d)
        blocked(lib,ms,d,res)
        short := length(flat(r.end-r.start))<20
        if n<48 {
            dir = flat(r.end-p)
            normalize(&dir)
            if short do speed = 100
            else if v,ok:=jump_speed(lib,0,r.start,r.end); ok do speed = v
        } else if short do speed = 400-(256-4*min(n,64))
        blocked(lib,ms,dir,res)
    case 8:
        dir = r.start-p
        normalize(&dir)
        blocked(lib,ms,dir,res)
        res.view = angles(dir)
        res.flags |= 2
    case 9:
        dir = r.end-p
        if length(flat(dir))<40 do action(bi,MOVE_UP)
        dir.z = f32(f64(dir.z)+15+crandom(lib)*40)
        normalize(&dir)
        action(bi,FORWARD)
        res.flags |= 1
        res.view,res.dir = angles(dir),dir
        return
    case 10:
        if ms.flags&32!=0 do return
        if ms.flags&4!=0 {
            dir = r.start-p
            n = normalize(&dir)
            res.flags |= 2
        }
        blocked(lib,ms,dir,res)
        if n<30 do speed = 200
    case 11,19:
        dir,speed = ride(lib,ms,r,res)
        if speed==0 do return
        if ms.flags&4!=0 do res.flags |= 2
        else if barrier(lib,ms,dir,50) do action(bi,JUMP)
    case 12,13:
        view := angles(dir)
        view.x = 90
        if n<5 && aimed(view,ms.view,5) {
            dir = flat(r.end-p)
            normalize(&dir)
            action(bi,JUMP)
            action(bi,ATTACK)
            ms.jump = ms.reach
        } else do speed = 400-(400-5*min(n,80))
        res.view = angles(dir)
        res.view.x = 90
        bi.view = res.view
        res.flags |= 8|16
        res.weapon = i32(variable(lib,"weapindex_rocketlauncher","5").value)
        if kind==13 do res.weapon = i32(variable(lib,"weapindex_bfg10k","9").value)
        bi.weapon = res.weapon
    case 14:
        grapple(lib,ms,r,bi,res)
        return
    case 18:
        blocked(lib,ms,dir,res)
    case: res.failure = 1; return
    }
    res.dir = dir
    move_input(bi,dir,speed)
}

move_goal :: proc(lib: ^Library,ms: ^Move_State,g: Goal,flags: int,prior: ^Move_Result=nil) -> (res: Move_Result) {
    w,bi := &lib.nav,input(lib,ms.client)
    if bi==nil || g.area<=0 || g.area>=len(w.settings) {
        res.failure = 1
        return
    }
    ms.flags = ms.flags&~(4|8)
    if grounded(lib,ms.origin,ms.presence,ms.entity) do ms.flags |= 2
    if swimming(lib,ms.origin) do ms.flags |= 4
    if against_ladder(w,ms.origin) do ms.flags |= 8
    if ms.reach<0 || ms.reach>=len(w.reaches) do ms.reach = 0
    if (ms.reach==0 || w.reaches[ms.reach].travel&TRAVEL_MASK!=14) && (ms.flags&128!=0 || ms.hook_time!=0) {
        if variable(lib,"offhandgrapple","0").value!=0 do command(lib,ms.client,variable(lib,"cmd_grappleoff","grappleoff").text)
        ms.flags = ms.flags&~128
        ms.hook_time = 0
    }
    air := ms.flags&14==0
    if !air {
        ms.area = fuzzy_area(w,ms.origin)
        if ms.area==0 {
            res.failure,res.blocked,res.kind = 1,1,8
            return
        }
        if ms.area==g.area {
            d := g.origin-ms.origin
            res.travel = 2
            if ms.flags&4==0 do d.z = 0
            else do res.travel = 8
            dist := normalize(&d)
            speed := 400-(400-4*min(dist,100))
            blocked(lib,ms,d,&res)
            move_input(bi,d,speed<10 ? 0 : speed)
            res.dir = d
            if res.travel==8 {
                res.flags |= 2
                res.view = angles(d)
            }
            ms.reach,ms.previous,ms.goal,ms.last = 0,0,g.area,ms.origin
            return
        }
        if ms.flags&2!=0 {
            lo,hi := presence_box(ms.presence)
            t := world_trace(lib,ms.origin,lo,hi,ms.origin-Vec{0,0,3},ms.entity,0x10001)
            if !t.startsolid && t.entity>=0 && t.entity<min(len(w.entities),1022) {
                model := w.entities[t.entity].model
                brush: Brush
                if model>=0 && model<len(lib.ai.brushes) do brush = lib.ai.brushes[model]
                standing := (brush==.Static || brush==.Door) && reachable(w,ms.area)
                if brush==.Platform || brush==.Bob {
                    id := ms.reach
                    if id==0 || int(w.reaches[id].face&65535)!=model || w.reaches[id].travel&TRAVEL_MASK!=(brush==.Platform ? 11 : 19) {
                        id = next_model_reach(w,model,0)
                    }
                    if id!=0 {
                        ms.reach,ms.deadline = id,w.time+5
                        res.flags |= brush==.Platform ? 128 : 64
                        standing = true
                    }
                }
                if !standing {
                    res.blocked,res.entity,res.flags = 1,i32(t.entity),32
                    return
                }
            }
        }
        if ms.reach!=0 {
            r := w.reaches[ms.reach]
            kind := r.travel&TRAVEL_MASK
            if travel_flag(r.travel)&flags==0 || ms.deadline<w.time do ms.reach = 0
            else if kind==14 && ms.flags&256!=0 do ms.reach = 0
            else if kind==11 || kind==19 {
                if int(r.area)==ms.area do ms.reach = 0
            } else if kind!=14 && (ms.goal!=g.area || ms.previous!=ms.area) do ms.reach = 0
        }
        if ms.reach==0 {
            id := goal_reach(w,ms,ms.origin,ms.area,ms.previous,g.area,flags,&res)
            ms.jump,ms.reach = 0,id
            ms.flags = ms.flags&~(128|256)
            if id!=0 {
                timeout := 5
                switch w.reaches[id].travel&TRAVEL_MASK {
                case 6,12,13: timeout = 6
                case 11,18,19: timeout = 10
                case 14: timeout = 8
                }
                ms.deadline = w.time+f32(timeout)
                if ms.avoid==id || ms.until<w.time {
                    ms.tries = ms.until>w.time ? ms.tries+1 : 1
                    ms.avoid,ms.until = id,w.time+6
                }
            }
        }
        ms.goal,ms.previous = g.area,ms.area
        if ms.reach==0 do res.failure = 1
    } else {
        ids: [16]int
        n := trace_areas(w,ms.origin,ms.origin-ms.velocity*(2*ms.think),ids[:])
        pads: #reverse for a in ids[:n] {
            if w.settings[a].contents&128==0 do continue
            for id:=next_reach(w,a,0); id!=0; id=next_reach(w,a,id) {
                if w.reaches[id].travel&TRAVEL_MASK==18 {
                    ms.reach,ms.previous = id,a
                    break pads
                }
            }
        }
    }
    if ms.reach!=0 do travel(lib,ms,w.reaches[ms.reach],bi,&res,air)
    // BotMoveToGoal resets only the six status fields when there is no
    // airborne travel routine. The game can use its incoming direction to aim.
    if air && prior!=nil {
        kind := res.travel & TRAVEL_MASK
        if ms.reach==0 || kind==3 || kind==10 {
            res.weapon,res.dir,res.view = prior.weapon,prior.dir,prior.view
        }
    }
    if res.blocked!=0 do ms.deadline -= 10*ms.think
    ms.last = ms.origin
    return
}

aimed :: proc(a,b: Vec,epsilon: f32) -> bool {
    for i in 0..<2 {
        d := a[i]-b[i]
        d -= 360*math.floor((d+180)/360)
        if abs(d)>=epsilon do return false
    }
    return true
}
grapple :: proc(lib: ^Library,ms: ^Move_State,r: Reach,bi: ^Input,res: ^Move_Result) {
    offhand := variable(lib,"offhandgrapple","0").value!=0
    hook := int(variable(lib,"weapindex_grapple","10").value)
    if !offhand {
        res.weapon = i32(hook)
        res.flags |= 16
    }
    if ms.flags&128!=0 {
        pulling := ms.flags&64!=0
        seen := pulling
        missile := int(variable(lib,"entitytypemissile","3").value)
        if !seen {
            for e in lib.nav.entities {
                if e.valid && e.kind==missile && e.weapon==hook {
                    seen = true
                    break
                }
            }
        }
        d := length(flat(r.end-ms.origin))
        stop := false
        if seen && d<48 do stop = ms.hook_distance-d<1
        else if !seen || (pulling && d>ms.hook_distance-2) do stop = ms.hook_time<lib.nav.time-0.4
        else do ms.hook_time = lib.nav.time
        if stop {
            if offhand do command(lib,ms.client,variable(lib,"cmd_grappleoff","grappleoff").text)
            ms.flags = ms.flags&~128|256
            ms.deadline = 0
            return
        }
        if !offhand do action(bi,ATTACK)
        ms.hook_distance = d
        return
    }
    ms.hook_time = lib.nav.time
    dir := r.start-ms.origin
    if ms.flags&4==0 do dir.z = 0
    n := normalize(&dir)
    eye := ms.origin+ms.offset
    res.view = angles(r.end-eye)
    res.flags |= 1
    if n<5 && aimed(res.view,ms.view,2) {
        t := world_trace(lib,eye,{},{},r.end,ms.entity,1)
        if length(t.endpos-r.end)>16 {
            res.failure = 1
            return
        }
        if offhand do command(lib,ms.client,variable(lib,"cmd_grappleon","grappleon").text)
        else do action(bi,ATTACK)
        ms.flags |= 128
        ms.hook_distance = 999999
    } else {
        blocked(lib,ms,dir,res)
        move_input(bi,dir,n<70 ? 300-(300-4*n) : 400)
        res.dir = dir
    }
}
