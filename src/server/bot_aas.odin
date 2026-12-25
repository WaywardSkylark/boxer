// SPDX-License-Identifier: GPL-2.0-or-later
package server

import b "../bots"
import "../core"
import "../vm"

Bot_Entity :: struct {
    kind,flags: i32,
    origin,angles,old,mins,maxs: Vec,
    ground,solid,model,model2,frame,event,parm,powerups,weapon,legs,torso: i32,
}
unpack_entity :: proc(e: ^Bot_Entity) -> b.Entity_State {
    return {int(e.kind),int(e.flags),e.origin,e.angles,e.old,e.mins,e.maxs,int(e.ground),int(e.solid),
        int(e.model),int(e.model2),int(e.frame),int(e.event),int(e.parm),int(e.powerups),int(e.weapon),int(e.legs),int(e.torso)}
}
Bot_Info :: struct {
    valid,kind,flags: i32,
    last,update: f32,
    number: i32,
    origin,angles,old,previous,mins,maxs: Vec,
    ground,solid,model,model2,frame,event,parm,powerups,weapon,legs,torso: i32,
}
Bot_Area :: struct { contents,flags,presence,cluster: i32, mins,maxs,center: Vec }
Bot_Trace :: struct { solid: i32, fraction: f32, end: Vec, entity,last,area,plane: i32 }
Bot_Prediction :: struct {
    end: Vec, area: i32, velocity: Vec, trace: Bot_Trace,
    presence,event,contents: i32, time: f32, frames: i32,
}
Bot_Alternate :: struct { origin: Vec, area: i32, start,goal,extra: u16 }
Bot_Route :: struct { end: Vec, area,event,contents,flags,count,time: i32 }

#assert(size_of(Bot_Entity)==112 && size_of(Bot_Info)==140 && size_of(Bot_Prediction)==84)

bot_array :: proc(m: ^vm.Module,addr,count: i32,$T: typeid) -> (out: []T,err: core.Kind) {
    if count<0 || count>65536 || addr==0 || addr%align_of(T)!=0 {
        return nil,core.raise_error(&m.runtime.engine.errors,.Drop,"invalid bot array")
    }
    if count==0 do return nil,.None
    span := vm.span(m,addr,int(count)*size_of(T)) or_return
    return (cast([^]T)raw_data(span))[:count],.None
}

aas_service :: proc(s: ^Server,m: ^vm.Module,a: [16]i32,lib: ^b.Library) -> (result: i32,err: core.Kind) {
    op,x,y,z := a[0],a[1],a[2],a[3]
    w,id := &lib.nav,int(x)
    switch op {
    case 300: return i32(b.enable_area(w,id,int(y))),.None
    case 301,308:
        lo := pointer(m,x,Vec) or_return
        hi := pointer(m,y,Vec) or_return
        count := a[4]
        if op==308 do count = a[5]
        dst := bot_array(m,z,count,i32) or_return
        ids := make([]int,len(dst))
        defer delete(ids)
        n := 0
        if op==301 do n = b.bbox_areas(w,lo^,hi^,ids)
        else {
            pts: []Vec
            if a[4]!=0 do pts = bot_array(m,a[4],count,Vec) or_return
            n = b.trace_areas(w,lo^,hi^,ids,pts)
        }
        for v,i in ids[:n] do dst[i] = i32(v)
        return i32(n),.None
    case 302:
        out := pointer(m,y,Bot_Area) or_return
        if id<=0 || id>=len(w.areas) do return 0,.None
        area,r := w.areas[id],w.settings[id]
        out^ = {r.contents,r.flags,r.presence,r.cluster,area.mins,area.maxs,area.center}
        return size_of(Bot_Area),.None
    case 303:
        dst := pointer(m,y,Bot_Info) or_return
        dst^ = {}
        if id<0 || id>=len(w.entities) do return 0,.None
        e := &w.entities[id]
        dst^ = {i32(e.valid),i32(e.kind),i32(e.flags),e.last_time,e.update_time,x,e.origin,e.angles,
            e.old_origin,e.last_origin,e.mins,e.maxs,i32(e.ground),i32(e.solid),i32(e.model),i32(e.model2),
            i32(e.frame),i32(e.event),i32(e.event_parm),i32(e.powerups),i32(e.weapon),i32(e.legs_anim),i32(e.torso_anim)}
    case 304: return i32(len(w.areas)>0),.None
    case 305:
        lo := pointer(m,y,Vec) or_return
        hi := pointer(m,z,Vec) or_return
        lo^,hi^ = b.presence_box(x)
    case 306: return transmute(i32)w.time,.None
    case 307,309,317,577:
        if op==577 && x==0 do return i32(b.point_reach_index(w,nil)),.None
        v := pointer(m,x,Vec) or_return
        if op==307 do return i32(b.point_area(w,v^)),.None
        if op==309 do return i32(b.point_contents(lib,v^)),.None
        if op==317 do return i32(b.swimming(lib,v^)),.None
        return i32(b.point_reach_index(w,v)),.None
    case 310:
        if id>=0 && id+1<len(w.bsp.entities) do return x+1,.None
    case 311..=314:
        name := guest_string(m,y) or_return
        switch op {
        case 311:
            val,ok := b.bsp_key(w,id,name)
            return i32(ok),put_text(m,z,a[4],val)
        case 312:
            dst := pointer(m,z,Vec) or_return
            val,ok := b.bsp_vector(w,id,name)
            dst^ = val
            return i32(ok),.None
        case 313:
            dst := pointer(m,z,f32) or_return
            val,ok := b.bsp_float(w,id,name)
            dst^ = val
            return i32(ok),.None
        case 314:
            dst := pointer(m,z,i32) or_return
            val,ok := b.bsp_int(w,id,name)
            dst^ = i32(val)
            return i32(ok),.None
        }
    case 315:
        if b.reachable(w,id) do return w.settings[id].num_reach,.None
    case 316:
        start := pointer(m,y,Vec,true) or_return
        cost,_ := b.route(w,id,start,int(z),int(a[4]))
        return i32(cost),.None
    case 318:
        dst := pointer(m,x,Bot_Prediction) or_return
        start := pointer(m,z,Vec) or_return
        vel := pointer(m,a[6],Vec) or_return
        cmd := pointer(m,a[7],Vec) or_return
        move,ok := b.predict_move(lib,{entity=int(y),origin=start^,presence=a[4],ground=a[5]!=0,velocity=vel^,
            command=cmd^,command_frames=int(a[8]),frames=int(a[9]),dt=transmute(f32)a[10],events=int(a[11]),stop_area=int(a[12])})
        t := move.trace
        dst^ = {move.end,i32(move.area),move.velocity,{i32(t.startsolid),t.fraction,t.endpos,i32(t.entity),
            i32(t.last_area),i32(t.area),i32(t.plane)},move.presence,i32(move.event),i32(move.contents),move.time,i32(move.frames)}
        return i32(ok),.None
    case 575:
        start := pointer(m,x,Vec) or_return
        dst := bot_array(m,a[6],a[7],Bot_Alternate) or_return
        alts := make([]b.Alternative,len(dst))
        defer delete(alts)
        n := b.alternatives(w,int(y),start^,int(a[4]),int(a[5]),int(a[8]),alts)
        for v,i in alts[:n] do dst[i] = {v.origin,i32(v.area),u16(v.start_time),u16(v.goal_time),u16(v.extra)}
        return i32(n),.None
    case 576:
        dst := pointer(m,x,Bot_Route) or_return
        start := pointer(m,z,Vec) or_return
        r,ok := b.predict_route(w,int(y),start^,int(a[4]),int(a[5]),int(a[6]),int(a[7]),int(a[8]),int(a[9]),int(a[10]),int(a[11]))
        dst^ = {r.end,i32(r.area),i32(r.event),i32(r.contents),i32(r.flags),0,i32(r.time)}
        return i32(ok),.None
    }
    return 0,.None
}
