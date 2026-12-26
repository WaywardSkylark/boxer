// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "../core"
import "../files"
import sv "../server"
import "../vm"
import w "../world"

Vec :: w.Vec

load_world :: proc(h:^Modules,name:string) -> core.Kind {
    data,ok:=files.read_file(h.fs,h.runtime.engine,name) or_return
    if !ok do return fault(h,"Missing collision map")
    defer files.free_file(h.fs,&data)
    w.load(&h.collision,data.bytes,&h.runtime.engine.errors) or_return
    sv.collision_settings(&h.collision,&h.shell.console)
    h.entities=h.collision.entities
    return .None
}

collision_call :: proc(h:^Modules,m:^vm.Module,a:[16]i32) -> (result:i32,err:core.Kind) {
    op,x,y,z:=a[0],a[1],a[2],a[3]
    map_data:=&h.collision
    if op==18 {
        name:=string_at(m,x) or_return
        return 0,load_world(h,name)
    }
    if op==86 {
        if r:=&h.media.render; r.get_entity_token!=nil {
            if x==0 || y<=0 do return 0,fault(h,"Bad token buffer")
            dst:=vm.span(m,x,int(y)) or_return
            ok:=r.get_entity_token(r.data,dst) or_return
            dst[len(dst)-1]=0
            return i32(ok),.None
        }
        text,ok:=sv.token(&h.entities)
        return i32(ok),put(m,x,y,text)
    }
    count:=len(map_data.models)
    if count==0 do return 0,fault(h,"No collision map loaded")
    model:=int(y)
    switch op {
    case 19: return i32(count),.None
    case 20:
        if x<0 || int(x)>=count do return 0,fault(h,"Bad inline model")
        return x,.None
    case 22,82:
        mins:=ptr(m,x,Vec) or_return
        maxs:=ptr(m,y,Vec) or_return
        return i32(w.temp_model(map_data,{mins^,maxs^},op==82)),.None
    case 25,26,83,84: model=int(a[6])
    }
    if model<0 || (model>=count && model!=w.BOX && model!=w.CAPSULE) do return 0,fault(h,"Bad collision model")
    if op==23 || op==24 {
        p:=ptr(m,x,Vec) or_return
        if op==23 do return w.point_contents(map_data,p^,model),.None
        origin:=ptr(m,z,Vec) or_return
        angles:=ptr(m,a[4],Vec) or_return
        return w.transformed_contents(map_data,p^,model,origin^,angles^),.None
    }
    dst:=ptr(m,x,sv.Trace) or_return
    start:=ptr(m,y,Vec) or_return
    end:=ptr(m,z,Vec) or_return
    b:w.Bounds
    for &side,i in b {
        if a[4+i]!=0 {
            point:=ptr(m,a[4+i],Vec) or_return
            side=point^
        }
    }
    hit:w.Trace
    if op==26 || op==84 {
        origin:=ptr(m,a[8],Vec) or_return
        angles:=ptr(m,a[9],Vec) or_return
        hit=w.transformed_trace(map_data,start^,end^,b,model,a[7],origin^,angles^,op==84)
    } else {
        hit=w.trace(map_data,start^,end^,b,model,a[7],op==83)
    }
    dst^={i32(hit.allsolid),i32(hit.startsolid),hit.fraction,hit.endpos,hit.plane.normal,
          hit.plane.dist,hit.plane.kind,hit.plane.signs,{},hit.surface_flags,hit.contents,hit.entity}
    return 0,.None
}
