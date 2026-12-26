// SPDX-License-Identifier: GPL-2.0-or-later
package bots

import "core:testing"

@(test)
routing :: proc(t: ^testing.T) {
    lib: Library
    defer shutdown(&lib)
    m := test_map(5)
    if !testing.expect(t,load_aas(&lib,map_bytes(&m),77)=="") do return
    w := &lib.nav
    // A pair of neighboring areas with directed links in both directions.
    links := [3]Reach{{},m.reaches[1],{1,1,2,{-1,0,0},{1,0,0},2,19}}
    w.reaches = links[:]
    w.settings[2].num_reach = 1
    w.clusters[2].num_reach = 2
    a := Vec{10,0,0}
    time,id := route(w,1,&a,2)
    testing.expect(t,time==13 && id==1)
    back,other := route(w,2,nil,1)
    testing.expect(t,back==20 && other==2)
    testing.expect(t,next_reach(w,1,0)==1 && next_reach(w,1,1)==0)
    testing.expect(t,area_time(w,2,{},{10,0,0})==13)
    testing.expect(t,travel_flag(0x3000013)==0x19000000)
    testing.expect(t,enable_area(w,2,0))
    blocked,_ := route(w,1,&a,2)
    testing.expect(t,blocked==0 && !enable_area(w,2,1))
    no_crouch,_ := route(w,1,&a,2,TFL_DEFAULT&~4)
    testing.expect(t,no_crouch==0)
    p,ok := predict_route(w,1,a,2,TFL_DEFAULT,0,0,2,0,4,0)
    testing.expect(t,ok && p.event==2 && p.area==1 && p.time==0)
    q,done := predict_route(w,1,a,2,TFL_DEFAULT,0,0,0,0,0,0)
    testing.expect(t,done && q.area==2 && q.time==12)
    alt: [2]Alternative
    testing.expect(t,alternatives(w,1,a,2,TFL_DEFAULT,1,alt[:])==1)
    for i in 0..<1030 {
        cost,link := route(w,1,&a,2,TFL_DEFAULT|(i<<12))
        if cost!=13 || link!=1 do testing.expect(t,false)
    }
    testing.expect(t,len(w.routing.cache)<=1024)
}

@(test)
movement :: proc(t: ^testing.T) {
    lib: Library
    defer shutdown(&lib)
    m := test_map(4)
    if !testing.expect(t,load_aas(&lib,map_bytes(&m),77)=="") do return
    req := Move_Request{entity= -1,presence=NORMAL,origin={10,0,0},command={0,0,400},ground=true,
                        command_frames=1,frames=1,dt=0.1}
    p,ok := predict_move(&lib,req)
    testing.expect(t,ok && p.velocity.z==240 && p.end.z==24.25)
    req.command,req.velocity,req.events = {0,0,-400},{-300,0,0},512
    req.stop_area,req.frames = 2,4
    q,hit := predict_move(&lib,req)
    testing.expect(t,hit && q.event==512 && q.area==2)
    req.frames = 5000
    _,invalid := predict_move(&lib,req)
    testing.expect(t,!invalid)
    speed,can_jump := jump_speed(&lib,270,{},{100,0,500})
    testing.expect(t,!can_jump && speed==320)
}

@(test)
walk_checks_ground_before_air_control :: proc(t: ^testing.T) {
    lib: Library
    defer shutdown(&lib)
    m := test_map(4)
    // Standing presence can use the top half. Only crouching fits below it.
    m.planes = {{{0,0,1},0,2},{{0,0,-1},0,2}}
    if !testing.expect(t,load_aas(&lib,map_bytes(&m),77)=="") do return
    for height in ([]f32{12,5}) {
        ms: Move_State
        ms.origin.z,ms.velocity.z,ms.presence,ms.think = height,-120,NORMAL,0.1
        _ = move_direction(&lib,&ms,{1,0,0},400,4)
        testing.expect(t,(ms.flags&2!=0)==(height==5))
    }
}

@(test)
air_control_vertical_remainder :: proc(t: ^testing.T) {
    lib: Library
    defer shutdown(&lib)
    ms: Move_State
    ms.origin,ms.velocity = {536.45575,-355.76953,71.49559},{18,-17,-657}
    dir,speed := air_control(&lib,&ms,{535,-350,24.25})
    testing.expect(t,dir.z<0 && abs(dir.z+5.197873e-7)<1e-11)
    testing.expect(t,abs(speed-95.40643)<0.0001)
}

@(test)
rocket_routes :: proc(t: ^testing.T) {
    lib: Library
    defer shutdown(&lib)
    m := test_map(5)
    if !testing.expect(t,load_aas(&lib,map_bytes(&m),77)=="") do return
    w := &lib.nav
    links := [3]Reach{{},m.reaches[1],{1,1,2,{-1,0,0},{1,0,0},12,19}}
    w.reaches = links[:]
    w.settings[1].cluster = 2
    w.settings[2].num_reach = 1
    w.clusters[2].num_reach = 2
    normal,_ := route(w,2,nil,1)
    route(w,1,nil,2)
    r := &w.routing
    testing.expect(t,normal==0 && r.count==2)
    warm_route(w)
    testing.expect(t,r.count==1)
    warm_route(w)
    before := len(r.cache)
    jump,link := route(w,2,nil,1,TFL_DEFAULT|TFL_ROCKETJUMP)
    testing.expect(t,r.count==0 && len(r.cache)==before && jump==20 && link==2)
    clear_routes(r)
    cold,other := route(w,2,nil,1,TFL_DEFAULT|TFL_ROCKETJUMP)
    testing.expect(t,cold==jump && other==link)
    route(w,1,nil,2)
    enable_area(w,2,0)
    warm_route(w)
    testing.expect(t,r.count==0 && len(r.cache)==0)
}
