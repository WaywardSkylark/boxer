// SPDX-License-Identifier: GPL-2.0-or-later
// Derived from be_aas_reach.c, Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:math"
import "core:strconv"

best_link :: proc(w: ^Navigation,ids: []int) -> int {
    for id in ids {
        if w.settings[id].flags&5!=0 do return id
    }
    return len(ids)>0 ? ids[0] : 0
}

best_area :: proc(lib: ^Library,origin,mins,maxs: Vec) -> (int,Vec) {
    w := &lib.nav
    search: for z in 0..<5 {
        for r in 0..<5 {
            for x in -1..=1 {
                for y in -1..=1 {
                    p := origin+Vec{f32(4*r*x),f32(4*r*y),f32(4*z)}
                    id := point_area(w,p)
                    if id==0 do continue
                    start := p+Vec{0,0,0.25}
                    t := trace_client(lib,start,p-Vec{0,0,50},CROUCH)
                    if t.startsolid do return id,start
                    if a:=point_area(w,t.endpos); a!=0 do return a,t.endpos
                    break search
                }
            }
        }
    }
    lo,hi := presence_box(CROUCH)
    areas := box_list(w,origin+mins-hi,origin+maxs-lo)
    #reverse for id in areas {
        if w.settings[id].flags&5!=0 do return id,origin
    }
    return len(areas)>0 ? areas[len(areas)-1] : 0,origin
}

cross :: proc(a,b: Vec) -> Vec { return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x} }

face_area :: proc(w: ^Navigation,f: Face) -> f32 {
    first := w.edge_index[f.first_edge]
    v := w.vertices[w.edges[abs(first)][int(first<0)]]
    sum := f32(0)
    for index in w.edge_index[f.first_edge+1:f.first_edge+f.num_edges-1] {
        e := w.edges[abs(index)]
        sum += 0.5*length(cross(w.vertices[e[0]]-v,w.vertices[e[1]]-v))
    }
    return sum
}

area_volume :: proc(w: ^Navigation,id: int) -> f32 {
    if id<=0 || id>=len(w.areas) do return 0
    a := w.areas[id]
    if a.num_faces==0 do return 0
    f := w.faces[abs(w.face_index[a.first_face])]
    corner := w.vertices[w.edges[abs(w.edge_index[f.first_edge])][0]]
    volume := f32(0)
    for index in w.face_index[a.first_face:a.first_face+a.num_faces] {
        face := w.faces[abs(index)]
        p := w.planes[face.plane~i32(int(face.back)!=id)]
        volume += (p.dist-dot(corner,p.normal))*face_area(w,face)
    }
    return volume/3
}

pad_goal :: proc(lib: ^Library,origin,mins,maxs: Vec) -> int {
    if lib.imports.model_bounds==nil do return 0
    w := &lib.nav
    g := physics(lib).gravity
    if g<=0 do return 0
    for i in 1..<len(w.bsp.entities) {
        kind,_ := bsp_key(w,i,"classname")
        if kind!="trigger_push" do continue
        model,_ := bsp_key(w,i,"model")
        if len(model)<2 do continue
        id,parsed := strconv.parse_int(model[1:])
        if !parsed do continue
        lo,hi,valid := lib.imports.model_bounds(lib.host,id,{})
        if !valid do continue
        center := (lo+hi)*0.5
        trace := trace_client(lib,center+Vec{0,0,64},center,CROUCH)
        start := trace.startsolid ? center : trace.endpos+Vec{0,0,0.125}
        target,has := bsp_key(w,i,"target")
        if !has do continue
        for j in 1..<len(w.bsp.entities) {
            name,found := bsp_key(w,j,"targetname")
            if !found || name!=target do continue
            end,ok := bsp_vector(w,j,"origin")
            if !ok || end.z<=center.z do break
            time := f32(math.sqrt(f64(end.z-center.z)/(0.5*f64(g))))
            vel := end-center
            dist := normalize(&vel)
            vel *= (dist/time)*1.1
            vel.z = time*g
            move,good := predict_move(lib,{entity= -1,origin=start,velocity=vel,presence=NORMAL,frames=30,
                                         dt=0.1,events=2048,mins=origin+mins,maxs=origin+maxs})
            if !good || move.frames>=30 do break
            low,high := presence_box(CROUCH)
            best,size := 0,f32(0)
            #reverse for area in box_list(w,lo-high,hi-low) {
                if w.settings[area].contents&128==0 do continue
                if v:=area_volume(w,area); v>=size do best,size = area,v
            }
            if best!=0 do return best
            break
        }
    }
    return 0
}

weapon_jump :: proc(lib: ^Library,origin: Vec) -> f32 {
    z := physics(lib).jump
    if lib.imports.trace==nil do return z
    forward := Vec{math.cos(f32(math.PI/2)),0,-1}
    start := origin+Vec{forward.x*8,-8,-8}
    hit := lib.imports.trace(lib.host,start,{},{},start+500*forward,-1,1,1)
    points := max(0,120-0.5*length(hit.endpos-origin-Vec{0,0,4}))*0.5
    dir := origin-hit.endpos
    normalize(&dir)
    return z+dir.z*8*points
}
