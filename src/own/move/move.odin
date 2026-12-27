// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from id Software's bg_pmove.c. Copyright (C) 1999-2005 Id Software, Inc.
package move

import "core:math"

State :: struct {
    pos,velocity:Vec,
    crouch,jump_held,grounded:bool,
    water,water_jump,landing:int,
    knocked:int, // milliseconds without footing: no friction on the ground, and steering as in the air
}
Input :: struct {
    ms:int,
    // Local forward, right and up commands in [-127,127].
    axes:Vec,
    yaw,pitch:f32,
    noclip:bool,
}
Hit :: struct { fraction:f32, end,normal:Vec, solid,slick:bool }
Space :: struct {
    data:rawptr,
    trace:proc(data:rawptr,start,end,mins,maxs:Vec)->Hit,
    contents:proc(data:rawptr,point:Vec)->i32,
}
Frame :: struct {
    space:Space,
    dt:f32,
    normal:Vec,
    plane,slick:bool,
    top,previous_z:f32,
}

eye :: proc(s:State)->f32 { return s.crouch ? 12 : 26 }
sweep :: proc(f:^Frame,a,b:Vec)->Hit {
    return f.space.trace(f.space.data,a,b,{-15,-15,-24},{15,15,f.top})
}

water :: proc(f:^Frame,s:State)->int {
    if f.space.contents==nil do return 0
    for z,i in ([3]f32{-23,(eye(s)-24)/2,eye(s)}) {
        if f.space.contents(f.space.data,s.pos+Vec{0,0,z})&56==0 do return i
    }
    return 3
}

ground :: proc(f:^Frame,s:^State) {
    t:=sweep(f,s.pos,s.pos-Vec{0,0,0.25})
    f.plane=!t.solid && t.fraction<1 && !(s.velocity.z>0 && dot(s.velocity,t.normal)>10)
    was_grounded:=s.grounded
    s.grounded=f.plane && t.normal.z>=0.7
    f.normal,f.slick=t.normal,t.slick
    if s.grounded {
        s.water_jump=0
        if !was_grounded && f.previous_z< -200 do s.landing=250
    }
}

accelerate :: proc(s:^State,wish:Vec,speed,rate,dt:f32) {
    dir:=unit(wish)
    add:=speed-dot(s.velocity,dir)
    if add>0 do s.velocity+=dir*min(add,rate*dt*speed)
}

axes :: proc(yaw,pitch:f32)->[3]Vec {
    y,p:=f64(f32(f64(yaw)*(math.PI/180))),f64(f32(f64(pitch)*(math.PI/180)))
    sy,cy,sp,cp:=f32(math.sin(y)),f32(math.cos(y)),f32(math.sin(p)),f32(math.cos(p))
    return {{cp*cy,cp*sy,-sp},{-sy,cy,0},{sp*cy,sp*sy,cp}}
}

single :: proc(s:^State,cmd:Input,space:Space) {
    dt:=f32(f64(cmd.ms)*0.001)
    f:=Frame{space=space,dt=dt,top=32,previous_z=s.velocity.z}
    view:=axes(cmd.yaw,cmd.pitch)
    forward,right:=view[0],-view[1]
    a:=cmd.axes
    if a.z<10 do s.jump_held=false
    if !cmd.noclip {
        s.water=water(&f,s^)
        if a.z<0 { s.crouch=true }
        else if s.crouch { s.crouch=sweep(&f,s.pos,s.pos).solid }
        if s.crouch do f.top=16
        ground(&f,s)
        s.water_jump=max(0,s.water_jump-cmd.ms)
        s.landing=max(0,s.landing-cmd.ms)
        s.knocked=max(0,s.knocked-cmd.ms)
        if s.water_jump==0 && s.landing==0 && s.water==2 {
            dir:=unit({forward.x,forward.y,0})
            ledge:=s.pos+dir*30+Vec{0,0,4}
            if space.contents(space.data,ledge)&1!=0 && space.contents(space.data,ledge+Vec{0,0,16})==0 {
                s.velocity=forward*200
                s.velocity.z=350
                s.water_jump=2000
            }
        }
        if s.water_jump>0 {
            step_slide(&f,s,true)
            s.velocity.z-=800*dt
            if s.velocity.z<0 do s.water_jump=0
            ground(&f,s)
            s.water=water(&f,s^)
            return
        }
        if s.water<=1 && s.grounded && a.z>=10 {
            if s.jump_held { a.z=0 }
            else {
                s.grounded,f.plane,s.jump_held=false,false,true
                s.velocity.z=270
            }
        }
    }
    scale:f32
    if total:=length(a); total>0 do scale=f32(f64(320*max(abs(a.x),abs(a.y),abs(a.z)))/(127*f64(total)))
    v:=s.velocity
    if s.grounded && !cmd.noclip do v.z=0
    speed:=length(v)
    if speed<1 {
        s.velocity.x,s.velocity.y=0,0
        if cmd.noclip do s.velocity.z=0
    } else {
        drop:f32
        if cmd.noclip { drop=max(speed,100)*9*dt }
        else {
            if s.water<=1 && s.grounded && !f.slick && s.knocked==0 do drop=max(speed,100)*6*dt
            drop+=speed*f32(s.water)*dt
        }
        s.velocity*=max(speed-drop,0)/speed
    }
    if cmd.noclip {
        wish:=forward*a.x+right*a.y+Vec{0,0,a.z}
        accelerate(s,wish,length(wish)*scale,10,dt)
        s.pos+=s.velocity*dt
        return
    }
    if s.water>1 {
        wish:=forward*scale*a.x+right*scale*a.y
        wish.z+=scale*a.z
        if scale==0 do wish.z= -60
        accelerate(s,wish,min(length(wish),160),4,dt)
        if f.plane && dot(s.velocity,f.normal)<0 do s.velocity=unit(clip(s.velocity,f.normal))*length(s.velocity)
        slide(&f,s,false)
    } else {
        forward.z=0
        if s.grounded { forward,right=clip(forward,f.normal),clip(right,f.normal) }
        wish:=unit(forward)*a.x+unit(right)*a.y
        cap:=length(wish)*scale
        if s.grounded {
            if s.crouch do cap=min(cap,80)
            if s.water>0 do cap=min(cap,320*f32(1-0.5*f64(f32(s.water)/3)))
            accelerate(s,wish,cap,f.slick || s.knocked>0 ? 1 : 10,dt)
            if f.slick || s.knocked>0 do s.velocity.z-=800*dt
            // Without footing the ground takes the fall, or landing would make them faster.
            s.velocity=s.knocked>0 ? clip(s.velocity,f.normal) : unit(clip(s.velocity,f.normal))*length(s.velocity)
            if s.velocity.x!=0 || s.velocity.y!=0 do step_slide(&f,s,false)
        } else {
            accelerate(s,wish,cap,1,dt)
            if f.plane do s.velocity=clip(s.velocity,f.normal)
            step_slide(&f,s,true)
        }
    }
    ground(&f,s)
    s.water=water(&f,s^)
}

// The caller supplies the whole input interval. Split long frames as Pmove does.
advance :: proc(state:State,input:Input,space:Space)->State {
    s,cmd:=state,input
    left:=min(input.ms,1000)
    for left>0 {
        cmd.ms=min(left,66)
        left-=cmd.ms
        single(&s,cmd,space)
        for &x in s.velocity {
            lo:=math.floor(x)
            x=x-lo==0.5 ? lo+f32(i32(lo)&1) : math.round(x)
        }
        if s.jump_held do cmd.axes.z=20
    }
    return s
}
