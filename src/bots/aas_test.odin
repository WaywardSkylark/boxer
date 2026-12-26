// SPDX-License-Identifier: GPL-2.0-or-later
package bots

import "core:testing"

Test_Map :: struct {
    header: Header,
    boxes: [2]Box,
    vertices: [3]Vec,
    planes: [2]Plane,
    edges: [4]Edge,
    edge_index: [3]i32,
    faces: [2]Face,
    face_index: [2]i32,
    areas: [3]Area,
    settings: [3]Settings,
    reaches: [2]Reach,
    nodes: [2]Node,
    portals: [2]Portal,
    portal_index: [2]i32,
    clusters: [3]Cluster,
}

map_bytes :: proc(m: ^Test_Map) -> []byte {
    return (cast([^]byte)m)[:size_of(Test_Map)]
}

test_map :: proc(version: i32) -> Test_Map {
    m: Test_Map
    m.header = Header{magic={'E','A','A','S'},version=version,checksum=77}
    sizes := [14]int{
        size_of(m.boxes),size_of(m.vertices),size_of(m.planes),size_of(m.edges),
        size_of(m.edge_index),size_of(m.faces),size_of(m.face_index),size_of(m.areas),
        size_of(m.settings),size_of(m.reaches),size_of(m.nodes),size_of(m.portals),
        size_of(m.portal_index),size_of(m.clusters),
    }
    offset := size_of(Header)
    for n,i in sizes {
        m.header.lumps[i] = {i32(offset),i32(n)}
        offset += n
    }
    decode_header(&m.header)
    m.boxes[0].presence,m.boxes[1].presence = NORMAL,CROUCH
    m.boxes[0].mins,m.boxes[0].maxs = presence_box(NORMAL)
    m.boxes[1].mins,m.boxes[1].maxs = presence_box(CROUCH)
    m.planes = {{{1,0,0},0,0},{{-1,0,0},0,0}}
    m.nodes[1] = {0,{-1,-2}}
    m.vertices = {{0,-5,-5},{0,0,5},{0,5,-5}}
    m.edges = {{},{0,1},{2,1},{2,0}}
    m.edge_index = {1,-2,3}
    m.faces[1] = {0,0,3,0,1,2}
    m.face_index = {1,-1}
    m.areas[1] = {1,1,0,{0,-20,-20},{20,20,20},{10,0,0}}
    m.areas[2] = {2,1,1,{-20,-20,-20},{0,20,20},{-10,0,0}}
    m.settings[1] = {8,1,6,-1,0,1,1}
    m.settings[2] = {0,1,4,2,1,0,2}
    m.reaches[1] = {2,1,-2,{1,0,0},{-1,0,0},3,10}
    m.portals[1] = {1,{1,2},{0,0}}
    m.portal_index = {1,1}
    m.clusters[1] = {1,1,1,0}
    m.clusters[2] = {2,1,1,1}
    return m
}

@(test)
navigation :: proc(t: ^testing.T) {
    lib: Library
    defer shutdown(&lib)
    w := &lib.nav
    for v in 4..=5 {
        m := test_map(i32(v))
        problem := load_aas(&lib,map_bytes(&m),77)
        testing.expect(t,problem=="",problem)
        if problem!="" do return
        m.nodes[1] = {}
        a,b := Vec{10,0,0},Vec{-10,0,0}
        testing.expect(t,point_area(w,a)==1 && point_area(w,{})==2)
        ids: [2]int
        pts: [2]Vec
        testing.expect(t,trace_areas(w,a,b,ids[:],pts[:])==2 && ids=={1,2} && pts[1]==Vec{})
        testing.expect(t,bbox_areas(w,b,a,ids[:])==2 && ids=={1,2})
        testing.expect(t,bbox_areas(w,b,a,ids[:1])==1 && ids[0]==1)
        testing.expect(t,trace_areas(w,b,a,nil)==0 && bbox_areas(w,b,a,nil)==0)
        hit := trace_client(&lib,a,b,NORMAL)
        testing.expect(t,hit.area==2 && hit.last_area==1 && hit.endpos.x==0.25 && hit.fraction==0.49375)
        testing.expect(t,trace_end_face(w,hit)==1 && trace_client(&lib,b,a,NORMAL).startsolid)
        testing.expect(t,trace_client(&lib,a,b,CROUCH).fraction==1)
        testing.expect(t,reach_index(w,1)==0 && reach_index(w,2)==0)
        testing.expect(t,point_reach_index(w,nil)==2 && point_reach_index(w,&a)==0)
    }
}

@(test)
damaged_navigation :: proc(t: ^testing.T) {
    lib: Library
    defer shutdown(&lib)
    good := test_map(4)
    data := map_bytes(&good)
    testing.expect(t,load_aas(&lib,data,77)=="")
    for i in 0..<len(data) do testing.expect(t,load_aas(&lib,data[:i],77)!="")
    testing.expect(t,load_aas(&lib,data,78)!="")
    for _,i in good.header.lumps {
        m := good
        m.header.lumps[i].offset = max(i32)
        testing.expect(t,load_aas(&lib,map_bytes(&m),77)!="")
        m = good
        m.header.lumps[i].size -= 1
        testing.expect(t,load_aas(&lib,map_bytes(&m),77)!="")
    }
    for i in 0..<29 {
        m := good
        switch i {
        case 0: m.header.version = 3
        case 1: m.header.lumps[1].offset = m.header.lumps[0].offset
        case 2: m.edges[1][1] = 3
        case 3: m.edge_index[2] = min(i32)
        case 4: m.faces[1].first_edge = max(i32)
        case 5: m.face_index[1] = -2
        case 6: m.areas[2].first_face = -1
        case 7: m.nodes[1].children[1] = 1
        case 8: m.nodes[1].children[0] = min(i32)
        case 9: m.settings[2].cluster = min(i32)
        case 10: m.settings[1].num_reach = max(i32)
        case 11: m.reaches[1].area = 3
        case 12: m.reaches[1].edge = -4
        case 13: m.portal_index[0] = 2
        case 14: m.portals[1].local[0] = 1
        case 15: m.clusters[2].first_portal = max(i32)
        case 16: m.clusters[1].num_reach = 2
        case 17: m.planes[0].dist = transmute(f32)u32(0x7fc00000)
        case 18: m.vertices[0].x = transmute(f32)u32(0x7f800000)
        case 19: m.nodes[1].plane = 2
        case 20: m.areas[1].mins.x = 99
        case 21: m.boxes[1].maxs.z = -90
        case 22: m.faces[1].front = 4
        case 23: m.reaches[1].travel = 99
        case 24: m.portals[1].clusters[1] = -1
        case 25: m.clusters[2].first_portal = 0
        case 26: m.clusters[2].num_areas = 3
        case 27: m.settings[2].local = 0
        case 28: m.settings[1].num_reach = 0
        }
        testing.expect(t,load_aas(&lib,map_bytes(&m),77)!="")
    }
    testing.expect(t,point_area(&lib.nav,{1,0,0})==1)
}

test_collision :: proc(host: rawptr,start,mins,maxs,end: Vec,entity,pass,mask: int) -> Hit {
    return Hit{fraction=0.5,endpos=(start+end)*0.5,entity=entity}
}

test_bounds :: proc(host: rawptr,model: int,angles: Vec) -> (Vec,Vec,bool) {
    return {-1,-1,-1},{1,1,1},model==7
}

@(test)
entity_links :: proc(t: ^testing.T) {
    lib: Library
    defer shutdown(&lib)
    lib.imports.trace = test_collision
    lib.imports.model_bounds = test_bounds
    m := test_map(5)
    data := map_bytes(&m)
    text := "{\"key\" \"first\" \"key\" \"last\" \"origin\" \"-2 3.5 4\" \"n\" \"-7\"}"
    testing.expect(t,load_aas(&lib,data,77,text,8)=="")
    w := &lib.nav
    value,ok := bsp_key(w,1,"key")
    p,has_p := bsp_vector(w,1,"origin")
    n,has_n := bsp_int(w,1,"n")
    testing.expect(t,ok && value=="last" && has_p && p==Vec{-2,3.5,4} && has_n && n== -7)
    testing.expect(t,load_aas(&lib,data,77,"{\"key\"} ")!="")
    start_frame(&lib,1)
    e := Entity_State{kind=4,solid=3,model=7}
    testing.expect(t,update_entity(&lib,3,&e) && w.links==2)
    testing.expect(t,!update_entity(&lib,8,&e) && next_entity(w,0)==3)
    a,b := Vec{10,0,0},Vec{5,0,0}
    testing.expect(t,trace_client(&lib,a,b,NORMAL,3).fraction==1)
    hit := trace_client(&lib,a,b,NORMAL,2)
    testing.expect(t,hit.entity==3 && hit.fraction==0.5)
    start_frame(&lib,1.5)
    testing.expect(t,next_entity(w,0)==0 && w.links==2)
    e.origin = {22,0,0}
    testing.expect(t,update_entity(&lib,3,&e) && w.links==1)
    testing.expect(t,w.entities[3].update_time==0.5 && nearest_entity(w,a,7)==3)
    start_frame(&lib,2)
    start_frame(&lib,3)
    testing.expect(t,w.links==0 && update_entity(&lib,3,&e) && w.links==1)
    testing.expect(t,update_entity(&lib,3,nil) && w.links==0)
}

@(test)
deep_navigation :: proc(t:^testing.T) {
    m:=test_map(5)
    nodes:[TREE_DEPTH+2]Node
    seen:[len(nodes)]bool
    visited:[3]bool
    w:=Navigation{areas=m.areas[:],planes=m.planes[:],nodes=nodes[:],seen=visited[:]}
    defer delete(w.scratch)
    for i in 1..=TREE_DEPTH do nodes[i].children={-1,i32(i+1)}
    nodes[TREE_DEPTH].children[1]=-2
    testing.expect(t,tree(&w,seen[:],1,0))
    m.planes[0].normal={1,0,0}
    m.planes[0].dist=0
    areas:[2]int
    testing.expect(t,bbox_areas(&w,{-1,-1,-1},{1,1,1},areas[:])==2)
    testing.expect(t,areas==[2]int{1,2})
    seen={}
    nodes[TREE_DEPTH].children[1]=TREE_DEPTH+1
    testing.expect(t,!tree(&w,seen[:],1,0))
}
