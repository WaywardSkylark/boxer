// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:fmt"
import c "../console"
import "../core"
import "../files"
import cm "../world"

Map :: cm.World

load_map :: proc(s: ^Server,path: string) -> core.Kind {
    f,ok := files.open(s.fs,path)
    if !ok do return bad(s,"Map disappeared during load")
    defer files.close(&f)
    bytes := files.read(s.fs,&f) or_return
    defer delete(bytes)
    cm.load(&s.bsp,bytes[:],&s.engine.errors) or_return
    collision_settings(&s.bsp,s.observer)
    buf: [32]byte
    checksum := i32(files.block_checksum(bytes[:]))
    _,err := c.set(&s.console,"sv_mapChecksum",fmt.bprint(buf[:],checksum),.Engine)
    return err
}

release_map :: proc(s: ^Server) {
    cm.destroy(&s.bsp)
}

game_trace :: proc(t: cm.Trace) -> Trace {
    return {
        allsolid=i32(t.allsolid), startsolid=i32(t.startsolid), fraction=t.fraction,
        end=t.endpos, normal=t.plane.normal, dist=t.plane.dist, kind=t.plane.kind,
        sign=t.plane.signs, flags=t.surface_flags, contents=t.contents, entity=t.entity,
    }
}

map_world :: proc(map_data: ^Map) -> World {
    return {
        data=map_data, entities=map_data.entities, model_count=len(map_data.models),
        model_bounds=proc(w: rawptr,n: int) -> Bounds {
            return cm.model_bounds(cast(^Map)w,n)
        },
        temp_model=proc(w: rawptr,b: Bounds,capsule: bool) -> int {
            return cm.temp_model(cast(^Map)w,b,capsule)
        },
        point_leaf=proc(w: rawptr,p: Vec) -> int {
            return cm.point_leaf(cast(^Map)w,p)
        },
        leaf=proc(w: rawptr,i: int) -> (i32,i32) {
            leaf := (cast(^Map)w).leaves[i]
            return leaf.cluster,leaf.area
        },
        box_leafnums=proc(w: rawptr,b: Bounds,out: []i32) -> (int,int,bool) {
            return cm.box_leafnums(cast(^Map)w,b,out)
        },
        cluster_pvs=proc(w: rawptr,n: int) -> []byte {
            return cm.cluster_pvs(cast(^Map)w,n)
        },
        areas_connected=proc(w: rawptr,a,b: int,e: ^core.Errors) -> (bool,core.Kind) {
            return cm.areas_connected(cast(^Map)w,a,b,e)
        },
        adjust_portal=proc(w: rawptr,a,b: int,open: bool,e: ^core.Errors) -> core.Kind {
            return cm.adjust_portal(cast(^Map)w,a,b,open,e)
        },
        write_area_bits=proc(w: rawptr,bits: []byte,a: int) -> int {
            return cm.write_area_bits(cast(^Map)w,bits,a)
        },
        point_contents=proc(w: rawptr,v: Vec,n: int) -> i32 {
            return cm.point_contents(cast(^Map)w,v,n)
        },
        transformed_contents=proc(w: rawptr,v: Vec,n: int,origin,angles: Vec) -> i32 {
            return cm.transformed_contents(cast(^Map)w,v,n,origin,angles)
        },
        trace=proc(w: rawptr,start,end: Vec,b: Bounds,n: int,mask: i32,capsule: bool) -> Trace {
            return game_trace(cm.trace(cast(^Map)w,start,end,b,n,mask,capsule))
        },
        transformed_trace=proc(w: rawptr,start,end: Vec,b: Bounds,n: int,mask: i32,origin,angles: Vec,capsule: bool) -> Trace {
            return game_trace(cm.transformed_trace(cast(^Map)w,start,end,b,n,mask,origin,angles,capsule))
        },
    }
}
