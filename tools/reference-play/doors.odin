// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import c "../../src/console"
import "../../src/core"
import "../../src/play"
import sv "../../src/server"

// Count only submitted world triangles exclusive to the far room. A face
// linked into both rooms is legitimately drawn even with the door shut.
far_faces :: proc(p:^play.Program,areas:[]byte)->int {
    s:=&p.display.scene.scene
    n:=0
    for head in s.heads {
        for i:=head;i>=0;i=s.faces[i].next {
            if areas[i]==1 && s.w.surfaces[i].indices>0 do n+=1
        }
    }
    return n
}

door_state :: proc(p:^play.Program,areas:[]byte,open:bool)->core.Kind {
    snap,s,w:=p.client.latest,&p.display.scene.scene,&p.server.bsp
    if snap==nil || snap.area_count==0 do return play.fail(p,"Missing door snapshot")
    faces:=far_faces(p,areas)
    count:=w.portals[3*w.areas+1]
    fmt.eprintln("Eye base",snap.ps.origin,"cluster",s.cluster,"links",count,
        "snapshot",snap.areas[0],"scene",s.area_mask[0],"area 1 faces",faces)
    if count!=i32(open) || (snap.areas[0]&2==0)!=open || s.area_mask[0]!=snap.areas[0] ||
       (faces>0)!=open {
        return play.fail(p,"Door, snapshot and drawn room disagree")
    }
    return .None
}

// Position the local player only. The game VM runs the trigger, mover,
// collision and portal calls, and cgame draws the received snapshots.
stand :: proc(p:^play.Program,x,y:f32,frames:int)->core.Kind {
    ps:=sv.player(p.server.program,0)
    p.shell.angles={0,90,0}
    ps.origin={x,y,75}
    ps.velocity,ps.delta_angles={},{}
    for _ in 0..<frames do play.frame(p,50) or_return
    return .None
}

doors :: proc(p:^play.Program)->core.Kind {
    play.display(p,false) or_return
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1","+set","net_port","0",
        "+set","g_log","","+set","s_initsound","0","+safe","+devmap","q3dm8"}
    play.init(p,args,os.args[2],{}) or_return
    for _ in 0..<80 {
        play.frame(p,50) or_return
        if p.client.state==.Active do break
    }
    if p.client.state!=.Active do return play.fail(p,"Not active")
    w:=p.display.scene.scene.w
    areas:=make([]byte,len(w.surfaces))
    defer delete(areas)
    for leaf in w.leaves {
        for id in w.leaf_surfaces[leaf.first_surface:leaf.first_surface+leaf.surfaces] {
            areas[id]|=leaf.area==1 ? 1 : 2
        }
    }
    play.record(p,"doors") or_return
    for door in ([][2]f32{{1440,760},{640,384}}) {
        stand(p,door.x,door.y-200,22) or_return
        door_state(p,areas,false) or_return
        stand(p,door.x,door.y-72,10) or_return
        door_state(p,areas,true) or_return
        stand(p,door.x,door.y-200,28) or_return
        door_state(p,areas,true) or_return
        cluster:=p.display.scene.scene.cluster
        for _ in 0..<30 do play.frame(p,50) or_return
        door_state(p,areas,false) or_return
        if p.display.scene.scene.cluster!=cluster do return play.fail(p,"View moved during closure")
    }
    play.stop_record(p)
    stand(p,640,312,10) or_return
    door_state(p,areas,true) or_return
    c.add(&p.shell.console,"map_restart 0\n")
    for _ in 0..<6 do play.frame(p,50) or_return
    stand(p,640,184,22) or_return
    door_state(p,areas,false) or_return

    c.add(&p.shell.console,"set timedemo 1\ndemo doors\n")
    changes:=0
    for _ in 0..<400 {
        play.frame(p,50) or_return
        if !p.client.playback do break
        if p.client.state!=.Active || p.client.latest==nil do continue
        s:=&p.display.scene.scene
        if s.w==nil || s.stamp==0 do continue
        open:=s.area_mask[0]&2==0
        if open==(changes%2==1) || (p.client.latest.areas[0]&2==0)!=open do continue
        if (far_faces(p,areas)>0)==open do changes+=1
    }
    fmt.eprintln("Recorded door transitions",changes)
    if changes!=4 || p.client.demo_status!=.End do return play.fail(p,"Door demo failed")
    return .None
}
