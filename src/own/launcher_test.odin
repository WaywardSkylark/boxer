// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:os"
import "core:testing"
import "../core"
import "../files"
import "../lib/physics"
import sh "../shell"
import "../things"
import w "../world"
import "move"

@(test)
tool_edges :: proc(t:^testing.T) {
    s:=Session{page=.Walk}
    h:=new(sh.Shell)
    defer free(h)
    select_tool(&s,.Grab)
    testing.expect(t,reach_button(&s,-1))
    h.triggers={0.9,0.7}
    hand_input(&s,h,false,false,false)
    testing.expect(t,s.hand.fire && s.hand.second && s.hand.range_step== -1)
    hand_input(&s,h,false,false,false)
    testing.expect(t,!s.hand.fire && s.hand.held && !s.hand.second && s.hand.range_step==0)
    hand_input(&s,h,true,true,true)
    testing.expect(t,!s.hand.fire && !s.hand.held && !s.hand.second)
    h.triggers={}
    hand_input(&s,h,false,false,false)
    h.buttons[.Sideleft].pressed=true
    hand_input(&s,h,false,true,false)
    testing.expect(t,s.hand.fire && s.hand.second)
}

@(test)
rocket_flight :: proc(t:^testing.T) {
    s:=Session{hand={held=true}}
    rockets(&s,10,false)
    testing.expect(t,s.launcher.shots[0].at.x==68)
    for _ in 0..<79 do rockets(&s,10,false)
    testing.expect(t,s.launcher.shots[1].left==0)
    rockets(&s,10,false)
    testing.expect(t,s.launcher.shots[0].at.x==788 && s.launcher.shots[1].left>0)
    for distance,i in ([3]f32{0,60,120}) {
        p:=move.State{pos={0,0,24+distance}}
        blast_player(&p,{})
        testing.expect_value(t,p.velocity.z,f32(500-i*250))
        testing.expect_value(t,p.knocked,200-i*100)
    }
}

// Quake III 1.32, 10 ms commands. Gravity 800, jump 270, run 320.
// Without jump: 500^2/1600 high, 320*2*500/800 along. With jump the
// first 10 ms cost 8 u/s and lift the box 2.66 units (97 splash points).
@(test)
rocket_jump :: proc(t:^testing.T) {
    world:w.World
    errors:core.Errors
    testing.expect(t,w.load(&world,tiny({-2048,-2048,-64},{2048,2048,0}),&errors)==.None)
    defer w.destroy(&world)
    for jump in 0..<3 {
        s:=Session{space={world=&world},player={pos={0,0,24.125},velocity={320,0,0}},pitch=90,hand={held=true}}
        env:=collision(&s.space)
        if jump==2 {
            for i in 0..<20 do s.player=move.advance(s.player,{ms=10,axes={127,127,0},yaw=45+f32(i)*2},env)
        }
        if jump!=0 do s.player=move.advance(s.player,{ms=10,axes={0,0,127}},env)
        start:=s.player.pos
        rockets(&s,10,false)
        testing.expect(t,s.player.velocity.z>490 && s.player.knocked>=190)
        high:=f32(0)
        for _ in 0..<210 {
            s.player=move.advance(s.player,{ms=10},env)
            high=max(high,s.player.pos.z-24.125)
            if s.player.grounded do break
        }
        way:=s.player.pos-start
        way.z=0
        testing.expect(t,s.player.grounded && abs(high-(jump==0 ? 156.25 : 351.42))<3)
        if jump<2 do testing.expect(t,abs(move.length(way)-(jump==0 ? 400 : 598))<6)
        else do testing.expect(t,move.length(way)>600)
    }
}

@(test)
room_and_blast :: proc(t:^testing.T) {
    r:=new(Trial)
    r.root,_=os.make_directory_temp("","room-*",context.allocator)
    defer close_trial(r)
    testing.expect(t,os.make_directory_all(fmt.tprintf("%s/base/maps",r.root))==nil)
    text:=`{ "classname" "thing" "what" "pine" "number" "1" "origin" "256 200 16" }
           { "classname" "thing" "what" "steel" "number" "2" "origin" "144 200 16" }
           { "classname" "thing" "what" "case" "number" "3" "origin" "200 280 16" }`
    testing.expect(t,os.write_entire_file(fmt.tprintf("%s/base/maps/room.things",r.root),transmute([]byte)text)==nil)
    files.init(&r.fs,&r.errors,r.root)
    testing.expect(t,files.add_game(&r.fs,r.root,"base")==.None)
    testing.expect(t,w.load(&r.base,tiny({0,230,-64},{512,240,128}),&r.errors)==.None)
    s:=&r.s
    s.space.world=&r.base
    s.player.pos={200,280,24}
    testing.expect(t,start_cells(s,&r.fs,&r.errors)==.None && s.valley==nil)
    s.path="room"
    defer s.path=""
    if start_cells(s,&r.fs,&r.errors)!=.None || s.space.things==nil {
        testing.expect(t,false,"room failed")
        return
    }
    o:=s.space.things
    bodies:=&o.world.bodies
    handles:[3]physics.Handle
    for &h,i in handles do h,_=physics.find(bodies,things.number_of({0x80008000,u32(i+1)}))
    testing.expect_value(t,save_moment(s),"")
    blast(s,{200,200,16},false)
    testing.expect(t,s.player.velocity=={})
    light,spin,_:=physics.motion_of(bodies,handles[0])
    heavy,_,_:=physics.motion_of(bodies,handles[1])
    shielded,_,_:=physics.motion_of(bodies,handles[2])
    testing.expect(t,light.x> -heavy.x && heavy.x<0 && spin!={} && shielded=={})
    why,err:=go_back(s,&r.errors)
    testing.expect(t,why=="" && err==.None)
    b,_:=physics.find(bodies,things.number_of({0x80008000,1}))
    v,_,_:=physics.motion_of(bodies,b)
    testing.expect(t,v=={})
    physics.set_motion(bodies,b,{0,50,0},{})
    testing.expect(t,things.step(o.world)==.None)
    s.launcher.shots[0]={{200,200,16},{1,0,0},200}
    fly(s,100,false)
    testing.expect(t,s.launcher.shots[0].left==0 && abs(s.launcher.shots[0].at.x-240)<0.1)
    for mask in ([3]i32{0x10001,0x20001,0x40000001}) {
        r.base.brushes[0].contents=mask
        _,bad:=room_ground(&r.base)
        testing.expect(t,bad!=.None)
    }
}
