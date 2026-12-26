// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:math"

NORMAL :: 2
CROUCH :: 4
presence_box :: proc(presence: i32) -> (Vec,Vec) {
    return {-15,-15,-24},{15,15,presence==NORMAL ? 32 : 8}
}

dot :: proc(a,b: Vec) -> f32 { return a.x*b.x+a.y*b.y+a.z*b.z }
length :: proc(v: Vec) -> f32 { return math.sqrt(dot(v,v)) }

point_area :: proc(w: ^Navigation,p: Vec) -> int {
    if len(w.nodes)==0 || !finite(p) do return 0
    i := i32(1)
    for i>0 {
        n := w.nodes[i]
        plane := w.planes[n.plane]
        i = n.children[int(dot(p,plane.normal)<=plane.dist)]
    }
    return -int(i)
}

area_info :: proc(w: ^Navigation,id: int) -> (Area,Settings,bool) {
    if id<=0 || id>=len(w.areas) do return {},{},false
    return w.areas[id],w.settings[id],true
}

point_presence :: proc(w: ^Navigation,p: Vec) -> i32 {
    id := point_area(w,p)
    if id==0 do return 1 // PRESENCE_NONE
    return w.settings[id].presence
}

reach_index :: proc(w: ^Navigation,id: int) -> int {
    if id<=0 || id>=len(w.settings) || w.settings[id].num_reach==0 do return 0
    s := w.settings[id]
    c,local := s.cluster,s.local
    if c<0 {
        // Keep the portal index until both fields have been read.
        p := w.portals[-c]
        c,local = p.clusters[0],p.local[0]
    }
    if c==0 do return 0
    index := int(local)
    for cluster in w.clusters[:c] do index += int(cluster.num_reach)
    return index
}

// The C traversal pushes front then back, inserting each first visit at
// the head. Save the visits in scratch and read them in reverse order.
box_list :: proc(w: ^Navigation,lo,hi: Vec) -> []int {
    clear(&w.scratch)
    if len(w.nodes)==0 || !bounds(lo,hi) do return nil
    stack: [TREE_DEPTH+1]i32 = ---
    stack[0] = 1
    top := 1
    for top>0 {
        top -= 1
        i := stack[top]
        if i==0 do continue
        if i<0 {
            if !w.seen[-i] {
                w.seen[-i] = true
                append(&w.scratch,-int(i))
            }
            continue
        }
        node := w.nodes[i]
        p := w.planes[node.plane]
        front,back := hi,lo
        for x,j in p.normal {
            if x<0 do front[j],back[j] = lo[j],hi[j]
        }
        if dot(p.normal,front)>=p.dist {
            stack[top] = node.children[0]
            top += 1
        }
        if dot(p.normal,back)<p.dist {
            stack[top] = node.children[1]
            top += 1
        }
    }
    for id in w.scratch do w.seen[id] = false
    return w.scratch[:]
}

bbox_areas :: proc(w: ^Navigation,lo,hi: Vec,out: []int) -> int {
    if len(out)==0 do return 0
    n := 0
    #reverse for id in box_list(w,lo,hi) {
        out[n] = id
        n += 1
        if n==len(out) do break
    }
    return n
}

Trace :: struct {
    startsolid: bool,
    fraction: f32,
    endpos: Vec,
    entity, last_area, area, plane: int,
}
Segment :: struct { a,b: Vec, node, plane: i32 }
Walk :: struct { stack: [TREE_DEPTH]Segment, top: int }

begin_walk :: proc(w: ^Navigation,walk: ^Walk,a,b: Vec) -> bool {
    if len(w.nodes)==0 || !finite(a) || !finite(b) do return false
    walk.stack[0] = Segment{a,b,1,0}
    walk.top = 1
    return true
}

// Area enumeration puts points on the plane behind it. Client traces put
// them in front and move crossing points by TRACEPLANE_EPSILON.
leaf :: proc(w: ^Navigation,walk: ^Walk,client: bool) -> (Segment,bool) {
    for walk.top>0 {
        walk.top -= 1
        seg := walk.stack[walk.top]
        for seg.node>0 {
            n := w.nodes[seg.node]
            p := w.planes[n.plane]
            a := dot(seg.a,p.normal)-p.dist
            b := dot(seg.b,p.normal)-p.dist
            if client ? a>=0 && b>=0 : a>0 && b>0 {
                seg.node = n.children[0]
                continue
            }
            if client ? a<0 && b<0 : a<=0 && b<=0 {
                seg.node = n.children[1]
                continue
            }
            frac := clamp(a/(a-b),0,1)
            if client {
                frac = f32((f64(a)+(a<0 ? 0.125 : -0.125))/f64(a-b))
                if frac<0 do frac = 0.001
                else if frac>1 do frac = 0.999
            }
            mid := seg.a+(seg.b-seg.a)*frac
            side := int(a<0)
            walk.stack[walk.top] = Segment{mid,seg.b,n.children[1-side],n.plane}
            walk.top += 1
            seg.b,seg.node = mid,n.children[side]
        }
        return seg,true
    }
    return {},false
}

trace_areas :: proc(w: ^Navigation,a,b: Vec,areas: []int,points: []Vec=nil) -> int {
    walk: Walk = ---
    if len(areas)==0 || !begin_walk(w,&walk,a,b) do return 0
    count := 0
    areas[0] = 0
    for count<len(areas) {
        s,ok := leaf(w,&walk,false)
        if !ok do break
        if s.node==0 do continue
        areas[count] = -int(s.node)
        if count<len(points) do points[count] = s.a
        count += 1
    }
    return count
}

trace_client :: proc(lib: ^Library,start,end: Vec,presence: i32,pass := -1) -> Trace {
    w := &lib.nav
    walk: Walk = ---
    if !begin_walk(w,&walk,start,end) do return {}
    result: Trace
    delta := end-start
    for {
        seg,ok := leaf(w,&walk,true)
        if !ok {
            result.fraction,result.endpos = 1,end
            return result
        }
        id := -int(seg.node)
        if id==0 || w.settings[id].presence & presence==0 {
            result.startsolid = seg.a==start
            result.endpos,result.area,result.plane = seg.a,id,int(seg.plane)
            squared := dot(delta,delta)
            if !result.startsolid && squared>0 {
                inv := 1/math.sqrt(squared)
                direction := delta*inv
                // VectorNormalize returns squared length times its inverse root.
                result.fraction = length(seg.a-start)/(squared*inv)
                for x,j in direction do result.endpos[j] = f32(f64(seg.a[j])-0.125*f64(x))
                if dot(direction,w.planes[seg.plane].normal)>0 do result.plane ~= 1
            }
            return result
        }
        if pass>=0 && lib.imports.trace!=nil {
            mins,maxs := presence_box(presence)
            best := Hit{fraction=1}
            #reverse for ent in w.linked[id] {
                if ent==pass do continue
                hit := lib.imports.trace(lib.host,seg.a,mins,maxs,seg.b,ent,pass,0x10001)
                if hit.fraction<best.fraction do best = hit
            }
            if best.fraction<1 {
                result.startsolid,result.entity,result.endpos = best.startsolid,best.entity,best.endpos
                if !best.startsolid && length(delta)>0 do result.fraction = length(best.endpos-start)/length(delta)
                return result
            }
        }
        result.last_area = id
    }
}

inside_face :: proc(w: ^Navigation,id: int,normal,point: Vec,epsilon := f32(0.01)) -> bool {
    if id<=0 || id>=len(w.faces) do return false
    f := w.faces[id]
    for index in w.edge_index[f.first_edge:f.first_edge+f.num_edges] {
        edge := w.edges[abs(index)]
        side := int(index<0)
        origin := w.vertices[edge[side]]
        v := w.vertices[edge[1-side]]-origin
        cross := Vec{v.y*normal.z-v.z*normal.y,v.z*normal.x-v.x*normal.z,v.x*normal.y-v.y*normal.x}
        if dot(point-origin,cross)< -epsilon do return false
    }
    return true
}

ground_face :: proc(w: ^Navigation,id: int,point: Vec) -> int {
    if id<=0 || id>=len(w.areas) do return 0
    a := w.areas[id]
    for index in w.face_index[a.first_face:a.first_face+a.num_faces] {
        i := abs(int(index))
        face := w.faces[i]
        if face.flags&4==0 do continue
        up := Vec{0,0,w.planes[face.plane].normal.z<0 ? -1 : 1}
        if inside_face(w,i,up,point) do return i
    }
    return 0
}

trace_end_face :: proc(w: ^Navigation,t: Trace) -> int {
    if t.startsolid || t.last_area<=0 || t.last_area>=len(w.areas) do return 0
    a := w.areas[t.last_area]
    for index in w.face_index[a.first_face:a.first_face+a.num_faces] {
        i := abs(int(index))
        plane := int(w.faces[i].plane)
        if plane/2==t.plane/2 && inside_face(w,i,w.planes[plane].normal,t.endpos) do return i
    }
    return 0
}

// The botlib entry point also accepts a nil origin to size the caller's table.
point_reach_index :: proc(w: ^Navigation,point: ^Vec) -> int {
    if point!=nil do return reach_index(w,point_area(w,point^))
    total := 0
    for c in w.clusters do total += int(c.num_reach)
    return total
}
