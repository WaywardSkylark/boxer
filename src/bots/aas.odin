// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package bots

// Little-endian aasfile.h records. Signed edge and face references select
// orientation. Negative node children are area numbers, zero is solid.
Vec :: [3]f32
Box :: struct { presence, flags: i32, mins, maxs: Vec }
Plane :: struct { normal: Vec, dist: f32, kind: i32 }
Edge :: [2]i32
Face :: struct { plane, flags, num_edges, first_edge, front, back: i32 }
Area :: struct { number, num_faces, first_face: i32, mins, maxs, center: Vec }
Settings :: struct {
    contents, flags, presence, cluster, local, num_reach, first_reach: i32,
}
Reach :: struct {
    area, face, edge: i32,
    start, end: Vec,
    travel: i32,
    time: u16,
}
Node :: struct { plane: i32, children: [2]i32 }
Portal :: struct { area: i32, clusters, local: [2]i32 }
Cluster :: struct { num_areas, num_reach, num_portals, first_portal: i32 }
Lump :: struct { offset, size: i32 }
Header :: struct { magic: [4]byte, version, checksum: i32, lumps: [14]Lump }

#assert(size_of(Header)==124 && size_of(Reach)==44 && size_of(Area)==48)
#assert(ODIN_ENDIAN == .Little)

Navigation :: struct {
    routing: Routing,
    data: []byte,
    checksum: i32,
    boxes: []Box,
    vertices: []Vec,
    planes: []Plane,
    edges: []Edge,
    edge_index: []i32,
    faces: []Face,
    face_index: []i32,
    areas: []Area,
    settings: []Settings,
    reaches: []Reach,
    nodes: []Node,
    portals: []Portal,
    portal_index: []i32,
    clusters: []Cluster,

    bsp: BSP,
    entities: []Entity,
    linked: [][dynamic]int,
    links: int,
    seen: []bool,
    scratch: [dynamic]int,
    frame: int,
    time: f32,
}

unload :: proc(w: ^Navigation) {
    free_routing(&w.routing)
    for e in w.entities do delete(e.areas)
    for list in w.linked do delete(list)
    delete(w.entities)
    delete(w.linked)
    delete(w.seen)
    delete(w.scratch)
    free_bsp(&w.bsp)
    delete(w.data)
    w^ = {}
}

decode_header :: proc(h: ^Header) {
    if h.version==5 {
        bytes := (cast([^]byte)h)[8:size_of(Header)]
        for &b,i in bytes do b ~= byte(i*119)
    }
}

view :: proc(b: []byte,$T: typeid) -> []T {
    if len(b)==0 do return nil
    return (cast([^]T)raw_data(b))[:len(b)/size_of(T)]
}

// The caller supplies the actual BSP checksum. Publish only after checking
// the entire file and parsing the matching BSP entity string.
load_aas :: proc(lib: ^Library,data: []byte,checksum: i32,entity_text := "",max_entities := 1024) -> string {
    if len(data)<size_of(Header) || len(data)>128<<20 do return "AAS size"
    if max_entities<1 || max_entities>4096 do return "entity limit"
    h: Header
    copy((cast([^]byte)&h)[:size_of(Header)],data[:size_of(Header)])
    if string(h.magic[:])!="EAAS" || (h.version!=4 && h.version!=5) do return "AAS header"
    decode_header(&h)
    if h.checksum!=checksum do return "BSP checksum"
    widths := [14]int{32,12,20,8,4,24,4,48,28,44,12,20,4,16}
    for l,i in h.lumps {
        a,n := int(l.offset),int(l.size)
        if a<0 || n<0 || a>len(data) || n>len(data)-a || n%widths[i]!=0 do return "AAS lump extent"
        if n==0 do continue
        if a<size_of(Header) || a%4!=0 do return "AAS lump alignment"
        for p in h.lumps[:i] {
            if p.size>0 && a<int(p.offset)+int(p.size) && int(p.offset)<a+n do return "overlapping AAS lumps"
        }
    }
    w: Navigation
    committed := false
    defer if !committed do unload(&w)
    w.data = make([]byte,len(data))
    copy(w.data,data)
    w.checksum = checksum
    b: [14][]byte
    for l,i in h.lumps do b[i] = w.data[l.offset:l.offset+l.size]
    w.boxes = view(b[0],Box)
    w.vertices = view(b[1],Vec)
    w.planes = view(b[2],Plane)
    w.edges = view(b[3],Edge)
    w.edge_index = view(b[4],i32)
    w.faces = view(b[5],Face)
    w.face_index = view(b[6],i32)
    w.areas = view(b[7],Area)
    w.settings = view(b[8],Settings)
    w.reaches = view(b[9],Reach)
    w.nodes = view(b[10],Node)
    w.portals = view(b[11],Portal)
    w.portal_index = view(b[12],i32)
    w.clusters = view(b[13],Cluster)
    if err:=validate(&w); err!="" do return err
    if !parse_bsp(&w.bsp,entity_text) do return "BSP entity text"
    w.entities = make([]Entity,max_entities)
    w.linked = make([][dynamic]int,len(w.areas))
    w.seen = make([]bool,len(w.areas))
    unload(&lib.nav)
    lib.nav = w
    clear(&lib.ai.level)
    lib.ai.initial_items = 0
    map_brushes(lib)
    committed = true
    return ""
}

valid :: proc(i: i32,n: int) -> bool { return i>=0 && int(i)<n }
span :: proc(first,count: i32,n: int) -> bool {
    return first>=0 && count>=0 && int(first)+int(count)<=n
}
finite :: proc(v: Vec) -> bool {
    for x in v {
        if !(abs(x)<=1e10) do return false
    }
    return true
}
bounds :: proc(lo,hi: Vec) -> bool {
    if !finite(lo) || !finite(hi) do return false
    for x,i in lo {
        if x>hi[i] do return false
    }
    return true
}

// mpteam8 has 350 internal nodes on its deepest path. Traversal can
// keep one pending sibling per level in addition to the current node.
TREE_DEPTH :: 512

// One path to each internal node. Sharing an area leaf is normal.
tree :: proc(w: ^Navigation,seen: []bool,id: i32,depth: int) -> bool {
    if id<=0 do return -int(id)<len(w.areas)
    if depth>=TREE_DEPTH || !valid(id,len(seen)) || seen[id] do return false
    seen[id] = true
    n := w.nodes[id]
    if !valid(n.plane,len(w.planes)) do return false
    for c in n.children {
        if !tree(w,seen,c,depth+1) do return false
    }
    return true
}

validate :: proc(w: ^Navigation) -> string {
    na := len(w.areas)
    if na<2 || na>65536 || na!=len(w.settings) || len(w.nodes)<2 do return "AAS counts"
    if len(w.reaches)>65536 do return "AAS reach count"
    if len(w.planes)<2 || len(w.planes)%2!=0 do return "AAS plane pairs"
    for b in w.boxes {
        if !bounds(b.mins,b.maxs) do return "AAS box"
    }
    for v in w.vertices {
        if !finite(v) do return "AAS vertex"
    }
    for p in w.planes {
        if !finite(p.normal) || !(abs(p.dist)<=1e10) || !valid(p.kind,6) do return "AAS plane"
    }
    for e,i in w.edges {
        if i==0 do continue
        for v in e {
            if !valid(v,len(w.vertices)) do return "AAS vertex reference"
        }
    }
    for e in w.edge_index {
        if e==0 || abs(int(e))>=len(w.edges) do return "AAS edge reference"
    }
    for f,i in w.faces {
        if i==0 do continue
        if !valid(f.plane,len(w.planes)) || !span(f.first_edge,f.num_edges,len(w.edge_index)) ||
           f.num_edges<3 || !valid(f.front,na) || !valid(f.back,na) {
            return "AAS face"
        }
    }
    for f in w.face_index {
        if f==0 || abs(int(f))>=len(w.faces) do return "AAS face reference"
    }
    for a,i in w.areas {
        if int(a.number)!=i || !span(a.first_face,a.num_faces,len(w.face_index)) ||
           !bounds(a.mins,a.maxs) || !finite(a.center) {
            return "AAS area"
        }
    }
    seen := make([]bool,len(w.nodes))
    defer delete(seen)
    if !tree(w,seen,1,0) do return "AAS tree"
    for used in seen[1:] {
        if !used do return "orphan AAS node"
    }
    for r,i in w.reaches {
        if i==0 do continue
        kind := r.travel & 0xffffff
        if r.area<=0 || !valid(r.area,na) || !finite(r.start) || !finite(r.end) ||
           kind<1 || kind>19 || r.travel & ~i32(0x3ffffff)!=0 {
            return "AAS reachability"
        }
        // Elevators, jump pads and func_bobbing encode model, velocity
        // or endpoint data here instead of geometry references.
        if kind!=11 && kind!=18 && kind!=19 {
            if r.face!=0 && abs(int(r.face))>=len(w.faces) do return "AAS reach face"
            if r.edge!=0 && abs(int(r.edge))>=len(w.edges) do return "AAS reach edge"
        }
    }
    return validate_clusters(w)
}

validate_clusters :: proc(w: ^Navigation) -> string {
    np,nc := len(w.portals),len(w.clusters)
    if np>len(w.areas) || nc>len(w.areas) do return "AAS cluster counts"
    // A reach belongs to exactly one area. Check disjointness before
    // routing can build reverse links or allocate per-area travel tables.
    used := make([]bool,len(w.reaches))
    defer delete(used)
    // Cluster-local area numbers become indices into compact routing
    // tables. Each slot has one owner, including both sides of a portal.
    base := make([]int,nc)
    defer delete(base)
    total := 0
    for c,i in w.clusters {
        if !span(c.first_portal,c.num_portals,len(w.portal_index)) || !span(0,c.num_areas,len(w.areas)) ||
           !span(0,c.num_reach,int(c.num_areas)) {
            return "AAS cluster"
        }
        base[i] = total
        total += int(c.num_areas)
        if total>len(w.areas)+np do return "AAS cluster area counts"
    }
    slots := make([]bool,total)
    defer delete(slots)
    claim :: proc(w: ^Navigation,base: []int,slots: []bool,id,local: i32,reachable: bool) -> bool {
        if id<=0 || !valid(id,len(w.clusters)) do return false
        c := w.clusters[id]
        if !valid(local,int(c.num_areas)) || (local<c.num_reach)!=reachable do return false
        n := base[id]+int(local)
        if slots[n] do return false
        slots[n] = true
        return true
    }
    for s,i in w.settings {
        if !span(s.first_reach,s.num_reach,len(w.reaches)) || s.num_reach>0 && s.first_reach==0 {
            return "AAS reach span"
        }
        if i>0 && s.presence!=NORMAL && s.presence!=CROUCH && s.presence!=NORMAL|CROUCH do return "AAS presence"
        for j in s.first_reach..<s.first_reach+s.num_reach {
            if used[j] do return "shared AAS reach"
            used[j] = true
        }
        if s.cluster<0 {
            p := -int(s.cluster)
            if p>=np || s.local!=0 || int(w.portals[p].area)!=i do return "AAS portal area"
        } else if s.cluster>0 {
            if !claim(w,base,slots,s.cluster,s.local,s.num_reach>0) do return "AAS cluster area"
        } else if s.local!=0 do return "AAS unclustered area"
    }
    for present,i in used {
        if i>0 && !present do return "orphan AAS reach"
    }
    for p,i in w.portals {
        if i==0 do continue
        if p.area<=0 || !valid(p.area,len(w.areas)) || int(w.settings[p.area].cluster)!= -i do return "AAS portal"
        for c,j in p.clusters {
            if !claim(w,base,slots,c,p.local[j],w.settings[p.area].num_reach>0) do return "AAS portal cluster"
        }
    }
    for occupied in slots {
        if !occupied do return "unused AAS cluster area"
    }
    if len(w.portal_index)!=2*max(np-1,0) do return "AAS portal count"
    indices := make([]bool,len(w.portal_index))
    defer delete(indices)
    sides := make([]u8,np)
    visits := 0
    defer delete(sides)
    for c,i in w.clusters {
        visits += int(c.num_portals)
        if visits>len(w.portal_index) do return "AAS portal spans"
        for j in c.first_portal..<c.first_portal+c.num_portals {
            if indices[j] do return "shared AAS portal index"
            indices[j] = true
            id := w.portal_index[j]
            if id<=0 || !valid(id,np) do return "AAS portal index"
            pair := w.portals[id].clusters
            if int(pair[0])!=i && int(pair[1])!=i do return "AAS cluster membership"
            bit := u8(1)<<uint(int(pair[1])==i)
            if sides[id]&bit!=0 do return "duplicate AAS portal side"
            sides[id] |= bit
        }
    }
    if visits!=len(w.portal_index) do return "AAS missing portal side"
    return ""
}
