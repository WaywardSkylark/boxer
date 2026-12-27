// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:testing"
import "core:math/linalg"
import c "../console"
import "../core"
import "../lib/physics"
import sh "../shell"
import "../things"
import "move"

@(private="file")
Bench :: struct {
    world:things.World,
    o:Things,
    s:Session,
    h:sh.Shell,
    errors:core.Errors,
}

@(private="file")
start_grab :: proc(t:^testing.T)->^Bench {
    b:=new(Bench)
    b.o.world=&b.world
    b.s.space.things=&b.o
    b.s.hand.tool=.Grab
    b.s.player.pos.z= -move.eye(b.s.player)
    c.init(&b.h.console,&b.errors)
    testing.expect(t,grab_settings(&b.h.console)==.None)
    testing.expect(t,physics.init(&b.world.bodies,{metre=METRE,gravity={0,0,-9.8*METRE}})==.None)
    return b
}

@(private="file")
finish_grab :: proc(b:^Bench) {
    c.destroy(&b.h.console)
    physics.destroy(&b.world.bodies)
    free(b)
}

@(private="file")
block :: proc(t:^testing.T,b:^Bench,number:u64,x,mass:f32)->physics.Handle {
    shapes:=[1]physics.Shape{{place=physics.HERE,solid=physics.Box{{16,16,16}},density=mass/(32*32*32),friction=0.8}}
    id,e:=physics.create(&b.world.bodies,{number=number,kind=mass==0 ? .Fixed : .Free,place={{x*METRE,0,0},1},gravity=1,shapes=shapes[:]})
    testing.expect_value(t,e,physics.Error.None)
    return id
}

@(private="file")
press :: proc(b:^Bench,fire:=false,second:=false,wheel:=0) {
    b.s.hand.fire,b.s.hand.second,b.s.hand.range_step=fire,second,wheel
    grab(&b.s,&b.h,16)
}

@(private="file")
advance_grab :: proc(t:^testing.T,b:^Bench,n:int) {
    for _ in 0..<n {
        grab_step(&b.o,&b.s.player)
        testing.expect_value(t,physics.step(&b.world.bodies,things.STEP),physics.Error.None)
    }
}

@(test)
grab_and_throw :: proc(t:^testing.T) {
    for mass in ([2]f32{40,160}) {
        b:=start_grab(t)
        defer finish_grab(b)
        w:=&b.world.bodies
        id:=block(t,b,5,10,mass)
        press(b,second=true)
        testing.expect(t,b.s.hand.grab.body==id)
        physics.push(w,id,{0,mass*12,0},{10*METRE+12,0,0})
        advance_grab(t,b,120)
        p,_:=physics.place_of(w,id)
        testing.expectf(t,move.length(p.at-move.Vec{3*METRE,0,0})<0.1 && abs(p.turn.w)>0.999, "held at %v",p)
        press(b,wheel=2)
        advance_grab(t,b,90)
        _,centre,_:=physics.mass_of(w,id)
        testing.expect(t,abs(centre.x-4*METRE)<0.1)
        press(b,fire=true)
        v,_,_:=physics.motion_of(w,id)
        testing.expect(t,b.s.hand.grab.body==0 && abs(v.x/METRE-800/mass)<0.01)
    }
}

@(test)
grab_obstruction :: proc(t:^testing.T) {
    b:=start_grab(t)
    defer finish_grab(b)
    w:=&b.world.bodies
    id:=block(t,b,5,3,40)
    b.o.under=id
    press(b,second=true)
    testing.expect(t,b.s.hand.grab.body==0)
    b.o.under=0
    press(b,second=true)
    b.o.under=id
    grab_step(&b.o,&b.s.player)
    testing.expect(t,b.s.hand.grab.body==0)
    b.o.under=0
    press(b,second=true)
    testing.expect(t,b.s.hand.grab.body==id)
    press(b,second=true)
    v,_,_:=physics.motion_of(w,id)
    testing.expect(t,b.s.hand.grab.body==0 && v=={})
    wall:=block(t,b,6,5,0)
    press(b,second=true)
    press(b,wheel=10)
    for _ in 0..<60 {
        advance_grab(t,b,1)
        p,_:=physics.place_of(w,id)
        testing.expect(t,p.at.x<=4*METRE+0.5)
    }
    testing.expect(t,b.s.hand.grab.body==0)
    physics.remove(w,id)
    far:=block(t,b,7,8,40)
    press(b,second=true)
    testing.expect(t,b.s.hand.grab.body==0)
    physics.remove(w,wall)
    press(b,second=true)
    testing.expect(t,b.s.hand.grab.body==far)
    physics.remove(w,far)
    block(t,b,8,21,40)
    grab_step(&b.o,&b.s.player)
    press(b,second=true)
    testing.expect(t,b.s.hand.grab.body==0)
}

@(test)
grab_weight :: proc(t:^testing.T) {
    b:=start_grab(t)
    defer finish_grab(b)
    id:=block(t,b,7,5,400)
    press(b,second=true)
    advance_grab(t,b,10)
    v,_,_:=physics.motion_of(&b.world.bodies,id)
    testing.expect(t,v.x<0 && v.z<0)
    testing.expect(t,c.set_number(&b.h.console,"cg_grabMass",1000)==.None)
    press(b)
    advance_grab(t,b,120)
    p,_:=physics.place_of(&b.world.bodies,id)
    testing.expectf(t,move.length(p.at-move.Vec{3*METRE,0,0})<0.1, "held at %v",p)
    b.s.hand.tool=.Launcher
    press(b)
    testing.expect(t,b.s.hand.grab.body==0)
}

// A fallen frame is the exception to keeping the original orientation.
// Lift it upright with the spring, without jumping it to a new pose.
@(test)
grab_frame :: proc(t:^testing.T) {
    b:=start_grab(t)
    defer finish_grab(b)
    w:=&b.world.bodies
    id:=block(t,b,MACHINE,4,600)
    testing.expect(t,physics.set_place(w,id,{{4*METRE,0,0},linalg.quaternion_angle_axis_f32(1.5707963,{1,0,0})})==.None)
    testing.expect(t,c.set_number(&b.h.console,"cg_grabMass",1000)==.None)
    press(b,second=true)
    advance_grab(t,b,1)
    p,_:=physics.place_of(w,id)
    testing.expect(t,abs(p.turn.w)<0.8)
    advance_grab(t,b,120)
    p,_=physics.place_of(w,id)
    testing.expectf(t,abs(p.turn.w)>0.999 && move.length(p.at-move.Vec{3*METRE,0,0})<0.1, "held at %v",p)
}
