// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:os"
import "core:testing"
import "../bodies"
import c "../console"
import "../core"
import "../files"
import "../lib/physics"
import sh "../shell"
import w "../world"
import "move"

@(private="file")
plan_room :: proc(t:^testing.T)->(^Trial,^sh.Shell) {
    r:=new(Trial)
    r.root,_=os.make_directory_temp("","plans-*",context.allocator)
    root:=fmt.tprintf("%s/base",r.root)
    testing.expect(t,os.make_directory_all(fmt.tprintf("%s/maps",root))==nil)
    testing.expect(t,os.make_directory_all(fmt.tprintf("%s/bodies",root))==nil)
    text:=`{ "classname" "thing" "what" "pine" "number" "1" "origin" "840 400 16" }`
    testing.expect(t,os.write_entire_file(fmt.tprintf("%s/maps/room.things",root),transmute([]byte)text)==nil)
    data,err:=os.read_entire_file("assets/bodies/human.json5",context.temp_allocator)
    testing.expect(t,err==nil)
    testing.expect(t,os.write_entire_file(fmt.tprintf("%s/bodies/example.json5",root),data)==nil)
    files.init(&r.fs,&r.errors,r.root)
    testing.expect(t,files.add_game(&r.fs,r.root,"base")==.None)
    testing.expect(t,w.load(&r.base,tiny({0,0,-64},{2048,2048,0}),&r.errors)==.None)
    s:=&r.s
    s.space.world=&r.base
    s.page=.Walk
    s.player.pos={400,400,24.125}
    s.path="room"
    testing.expect(t,start_cells(s,&r.fs,&r.errors)==.None)
    s.path=""
    h:=new(sh.Shell)
    c.init(&h.console,&r.errors)
    c.get(&h.console,"cg_thirdPerson","1",0)
    return r,h
}

@(test)
plan_in_room :: proc(t:^testing.T) {
    r,h:=plan_room(t)
    defer ride_end(r,h)
    s:=&r.s
    o:=s.space.things
    world:=&o.world.bodies
    testing.expect(t,len(o.plans.names)==1 && call_button(s,"example"))
    ride_on(t,s,h,60)
    if !following(s) { testing.expectf(t,false,"call failed %s",o.plans.notice); return }
    a:=o.plans.live
    start:=bodies.seen(&a.m,world,METRE)
    testing.expect_value(t,save_moment(s),"")
    ride_on(t,s,h,120,127)
    walked:=bodies.seen(&a.m,world,METRE)
    testing.expectf(t,!walked.fallen && walked.at.x>start.at.x+0.5,"walk %v to %v",start,walked)
    ride_button(s)
    ride(s,h,{},0)
    testing.expect(t,!following(s))
    handle,_:=physics.find(world,a.m.first)
    _,centre,_:=physics.mass_of(world,handle)
    testing.expect(t,grab_settings(&h.console)==.None)
    s.player.pos=centre-move.Vec{48,0,move.eye(s.player)}
    s.hand={tool=.Grab,second=true}
    grab(s,h,16)
    testing.expect(t,s.hand.grab.body==handle)
    s.hand.second,s.hand.fire=false,true
    grab(s,h,16)
    thrown,_,_:=physics.motion_of(world,handle)
    testing.expect(t,s.hand.grab.body==0 && thrown.x>2*METRE)
    physics.set_motion(world,handle,{},{})
    blast(s,centre-{48,0,0},false)
    speed,_,_:=physics.motion_of(world,handle)
    testing.expect(t,speed.x>METRE*2)
    testing.expect(t,call_button(s))
    ride(s,h,{},0)
    testing.expect(t,following(s) && !o.plans.live.m.fallen)
    why,kind:=go_back(s,&r.errors)
    testing.expect(t,why=="" && kind==.None && following(s))
    ride_on(t,s,h,120,127)
    testing.expect_value(t,bodies.seen(&o.plans.live.m,world,METRE),walked)
}

// No extra world steps when a second controller is present.
@(test)
same_room_clock :: proc(t:^testing.T) {
    ends:[2]physics.Place
    for &last,i in ends {
        r,h:=plan_room(t)
        defer ride_end(r,h)
        s:=&r.s
        o:=s.space.things
        if i==1 {
            s.yaw=90
            testing.expect(t,call_button(s,"example"))
            ride(s,h,{},0)
            testing.expect(t,following(s))
            ride_button(s)
            ride(s,h,{},0)
            s.yaw=0
        }
        testing.expect(t,call_button(s,"hare"))
        ride_on(t,s,h,60)
        ride_on(t,s,h,1,button=true)
        ride_on(t,s,h,120,64)
        testing.expect(t,o.ride.on && !o.ride.down)
        last=o.ride.now[0]
    }
    testing.expect_value(t,ends[0],ends[1])
}
