// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:math"
import "../core"
import c "../console"

Bounds :: [2]Vec

// Collision callbacks use a borrowed map. Trace results use the guest ABI.
// An empty table denotes an empty test world with unrestricted visibility.
World :: struct {
    data: rawptr,
    entities: string,
    model_count: int,
    model_bounds: proc(w: rawptr,model: int) -> Bounds,
    temp_model: proc(w: rawptr,b: Bounds,capsule: bool) -> int,
    point_leaf: proc(w: rawptr,p: Vec) -> int,
    leaf: proc(w: rawptr,i: int) -> (cluster,area: i32),
    box_leafnums: proc(w: rawptr,b: Bounds,out: []i32) -> (count,last: int,overflow: bool),
    cluster_pvs: proc(w: rawptr,cluster: int) -> []byte,
    areas_connected: proc(w: rawptr,a,b: int,e: ^core.Errors) -> (bool,core.Kind),
    adjust_portal: proc(w: rawptr,a,b: int,open: bool,e: ^core.Errors) -> core.Kind,
    write_area_bits: proc(w: rawptr,bits: []byte,a: int) -> int,
    point_contents: proc(w: rawptr,p: Vec,model: int) -> i32,
    transformed_contents: proc(w: rawptr,p: Vec,model: int,origin,angles: Vec) -> i32,
    trace: proc(w: rawptr,start,end: Vec,size: Bounds,model: int,mask: i32,capsule: bool) -> Trace,
    transformed_trace: proc(w: rawptr,start,end: Vec,size: Bounds,model: int,mask: i32,origin,angles: Vec,capsule: bool) -> Trace,
}

Link :: struct {
    sector,prev,next: i32,
    areas: [2]i32,
    clusters: [16]i32,
    count: int,
    last: i32,
}

// SV_AreaEntities visits the straddlers first, then the positive and
// negative subtrees. Number the 31 sectors in that order. A matching
// entity cannot be in a subtree that the reference query would prune.
sector_index :: proc(g: ^Game,ent: ^Shared) -> int {
    w := &g.world
    if w.model_bounds == nil || w.model_count == 0 do return 0
    bounds := w.model_bounds(w.data,0)
    lo,hi := bounds[0],bounds[1]
    node := 0
    for depth in 0..<4 {
        axis := hi.x-lo.x > hi.y-lo.y ? 0 : 1
        split := (lo[axis]+hi[axis])*0.5
        if ent.absmin[axis] > split {
            node += 1
            lo[axis] = split
        } else if ent.absmax[axis] < split {
            node += 16>>uint(depth)
            hi[axis] = split
        } else { break }
    }
    return node
}

// One-based indices keep zero-initialized links empty, including slot 0.
unlink_sector :: proc(g: ^Game,l: ^Link) {
    if l.sector == 0 do return
    if l.prev == 0 { g.heads[l.sector-1] = l.next }
    else { g.links[l.prev-1].next = l.next }
    if l.next != 0 do g.links[l.next-1].prev = l.prev
    l.sector,l.prev,l.next = 0,0,0
}

area_entities :: proc(g: ^Game,lo,hi: Vec,out: []i32) -> int {
    count := 0
    for head in g.heads {
        for n := head; n != 0; n = g.links[n-1].next {
            if count == len(out) do return count
            if int(n)<=g.count && touching(shared(g,int(n-1)),lo,hi) {
                out[count] = n-1
                count += 1
            }
        }
    }
    return count
}

extent :: proc(x: f32) -> i32 {
    if !(x > 1) do return 1
    return i32(min(x,255))
}

link_entity :: proc(g: ^Game,ent: ^Shared) {
    w := &g.world
    ent.linked = 0
    ent.state.solid = 0
    if ent.brush != 0 {
        ent.state.solid = 0xffffff
    } else if ent.contents & 0x2000001 != 0 {
        ent.state.solid = extent(ent.maxs[0]) | extent(-ent.mins[2])<<8 | extent(ent.maxs[2]+32)<<16
    }
    lo,hi := ent.mins,ent.maxs
    if ent.brush != 0 && ent.angles != (Vec{}) {
        r2: f32
        for i in 0..<3 {
            v := max(abs(lo[i]),abs(hi[i]))
            r2 += v*v
        }
        r := math.sqrt(r2)
        lo,hi = {-r,-r,-r},{r,r,r}
    }
    ent.absmin,ent.absmax = ent.origin+lo-1,ent.origin+hi+1
    l := &g.links[ent.state.number]
    unlink_sector(g,l)
    l^ = Link{areas={-1,-1},last=-1}
    if w.box_leafnums != nil {
        leaves: [128]i32
        count,last,overflow := w.box_leafnums(w.data,{ent.absmin,ent.absmax},leaves[:])
        if count == 0 do return
        for leaf in leaves[:count] {
            cluster,area := w.leaf(w.data,int(leaf))
            if area != -1 {
                if l.areas[0] == -1 { l.areas[0] = area }
                else if area != l.areas[0] { l.areas[1] = area }
            }
            if cluster == -1 do continue
            if l.count < len(l.clusters) {
                l.clusters[l.count] = cluster
                l.count += 1
            } else { overflow = true }
        }
        if overflow && last >= 0 do l.last,_ = w.leaf(w.data,last)
    }
    sector := sector_index(g,ent)
    l.sector,l.next = i32(sector+1),g.heads[sector]
    if l.next != 0 do g.links[l.next-1].prev = ent.state.number+1
    g.heads[sector] = ent.state.number+1
    ent.links += 1
    ent.linked = 1
}

set_model :: proc(s: ^Server,g: ^Game,ent: ^Shared,name: string) -> core.Kind {
    w := &g.world
    if len(name)<2 || name[0]!='*' do return bad(s,"expected inline model")
    index := c.integer(name[1:])
    if index < 1 || int(index) >= w.model_count || w.model_bounds == nil do return bad(s,"bad inline model")
    b := w.model_bounds(w.data,int(index))
    ent.state.modelindex,ent.mins,ent.maxs = index,b[0],b[1]
    ent.brush,ent.contents = 1,-1
    link_entity(g,ent)
    return .None
}

clip_model :: proc(s: ^Server,w: ^World,ent: ^Shared) -> (int,core.Kind) {
    if ent.brush == 0 {
        return w.temp_model(w.data,{ent.mins,ent.maxs},ent.flags&0x400 != 0),.None
    }
    index := int(ent.state.modelindex)
    if index < 1 || index >= w.model_count do return 0,bad(s,"invalid brush index")
    return index,.None
}

touching :: proc(ent: ^Shared,lo,hi: Vec) -> bool {
    if ent.linked == 0 do return false
    for i in 0..<3 {
        if ent.absmin[i] > hi[i] || ent.absmax[i] < lo[i] do return false
    }
    return true
}

trace :: proc(s: ^Server,g: ^Game,start,end: Vec,size: Bounds,skip,mask: i32,capsule: bool) -> (result: Trace, err: core.Kind) {
    w := &g.world
    if w.trace == nil do return {fraction=1,end=end,entity=1023},.None
    result = w.trace(w.data,start,end,size,0,mask,capsule)
    result.entity = result.fraction != 1 ? 1022 : 1023
    if result.fraction == 0 do return result,.None
    lo,hi: Vec
    for i in 0..<3 {
        lo[i] = min(start[i],end[i])+size[0][i]-1
        hi[i] = max(start[i],end[i])+size[1][i]+1
    }
    owner: i32 = -1
    if skip >= 0 && int(skip) < g.count && skip != 1023 {
        owner = shared(g,int(skip)).owner
        if owner == 1023 do owner = -1
    }
    list: [1024]i32 = ---
    count := area_entities(g,lo,hi,list[:])
    for i in list[:count] {
        if result.allsolid != 0 do break
        ent := shared(g,int(i))
        if mask&ent.contents == 0 do continue
        if skip != 1023 && (i == skip || ent.owner == skip || ent.owner == owner) do continue
        model := clip_model(s,w,ent) or_return
        angles := ent.angles
        if ent.brush == 0 do angles = {}
        hit := w.transformed_trace(w.data,start,end,size,model,mask,ent.origin,angles,capsule)
        if hit.allsolid != 0 { result.allsolid = 1 }
        else if hit.startsolid != 0 { result.startsolid = 1 }
        if hit.fraction < result.fraction {
            hit.startsolid |= result.startsolid
            hit.entity = i
            result = hit
        }
    }
    return result,.None
}

point_contents :: proc(s: ^Server,g: ^Game,v: Vec,skip: i32) -> (bits: i32, err: core.Kind) {
    w := &g.world
    if w.point_contents == nil do return 0,.None
    bits = w.point_contents(w.data,v,0)
    for i in 0..<g.count {
        ent := shared(g,i)
        if i32(i) == skip || !touching(ent,v,v) do continue
        model := clip_model(s,w,ent) or_return
        bits |= w.transformed_contents(w.data,v,model,ent.origin,ent.angles)
    }
    return bits,.None
}

connected :: proc(s: ^Server,w: ^World,a,b: i32) -> (bool,core.Kind) {
    if w.areas_connected == nil do return true,.None
    if a < 0 || b < 0 do return false,.None
    return w.areas_connected(w.data,int(a),int(b),&s.engine.errors)
}

pvs_bit :: proc(bits: []byte,cluster: i32) -> bool {
    return cluster >= 0 && int(cluster) < len(bits)*8 && bits[cluster>>3] & (1<<uint(cluster&7)) != 0
}

in_pvs :: proc(s: ^Server,w: ^World,u,v: Vec,ignore_portals: bool) -> (bool,core.Kind) {
    if w.point_leaf == nil do return true,.None
    a,area := w.leaf(w.data,w.point_leaf(w.data,u))
    b,other := w.leaf(w.data,w.point_leaf(w.data,v))
    if !pvs_bit(w.cluster_pvs(w.data,int(a)),b) do return false,.None
    if ignore_portals do return true,.None
    return connected(s,w,area,other)
}

visible_link :: proc(s: ^Server,w: ^World,l: ^Link,area: i32,bits: []byte) -> (ok: bool,err: core.Kind) {
    if l.count == 0 do return false,.None
    same := connected(s,w,area,l.areas[0]) or_return
    if !same {
        second := connected(s,w,area,l.areas[1]) or_return
        if !second do return false,.None
    }
    for cluster in l.clusters[:l.count] {
        if pvs_bit(bits,cluster) do return true,.None
    }
    for i := l.clusters[l.count-1]+1; i <= l.last && int(i)<len(bits)*8; i += 1 {
        if pvs_bit(bits,i) do return true,.None
    }
    return false,.None
}

visible_entities :: proc(s: ^Server,g: ^Game,f: ^Snapshot) -> core.Kind {
    w := &g.world
    client := f.ps.clientNum
    if client < 0 || client >= 1024 do return bad(s,"invalid snapshot client")
    // Visit each portal at most once. Emit in entity order after merging views.
    seen: [1024]bool
    seen[client] = true
    eyes: [1024]Vec
    eyes[0] = f.ps.origin
    eyes[0][2] += f32(f.ps.viewheight)
    count := 1
    for view := 0; view<count; view += 1 {
        eye := eyes[view]
        bits: []byte
        area: i32
        if w.point_leaf != nil {
            cluster,a := w.leaf(w.data,w.point_leaf(w.data,eye))
            area = a
            bits = w.cluster_pvs(w.data,int(cluster))
            f.area_count = w.write_area_bits(w.data,f.areas[:],int(area))
            if f.area_count < 0 || f.area_count > len(f.areas) do return bad(s,"invalid area count")
        }
        for i in 0..<min(g.count,1023) {
            if seen[i] do continue
            ent := shared(g,i)
            flags := ent.flags
            if ent.linked == 0 || flags&1 != 0 do continue
            if flags&0x100 != 0 && ent.single != client do continue
            if flags&0x800 != 0 && ent.single == client do continue
            if flags&2 != 0 && (client>=32 || ent.single & (1<<uint(client)) == 0) do continue
            if flags&0x20 != 0 { seen[i] = true; continue }
            if w.point_leaf != nil {
                visible := visible_link(s,w,&g.links[i],area,bits) or_return
                if !visible do continue
            }
            seen[i] = true
            if flags&0x40 != 0 {
                d := ent.state.origin-eye
                limit := f32(ent.state.generic1)
                if limit != 0 && d[0]*d[0]+d[1]*d[1]+d[2]*d[2] > limit*limit do continue
                eyes[count] = ent.state.origin2
                count += 1
            }
        }
    }
    for &b in f.areas[:f.area_count] do b = ~b
    for i in 0..<min(g.count,1023) {
        if !seen[i] || i32(i) == client do continue
        ent := shared(g,i)
        ent.state.number = i32(i)
        f.entities[f.count] = ent.state
        f.count += 1
        if f.count == len(f.entities) do break
    }
    return .None
}
