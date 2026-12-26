// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:time"
import "../core"

when #config(FRAME_RECORD,0)>0 && #config(BENCH,false) {
    // One client, one thread. The frame recorder takes the delta around cg_draw.
    picture_time: time.Duration
}
import "../vm"
import "../render/api"

GL_Config :: api.Config

// Strings and spans borrow the guest image for the duration of the call.
// Each is indexed by its original argument number. Scalar values retain
// their bit patterns. The callback has no access to unchecked guest memory.
Media_Call :: struct {
    ui:bool,
    args:[16]i32,
    names:[7]string,
    spans:[8][]byte,
}
Media_Proc :: #type proc(host:rawptr,call:^Media_Call) -> i32
Media :: struct {
    config:GL_Config,
    host:rawptr,
    render:api.Calls,
    observe,sound,cinematic,update_screen:Media_Proc,
}

is_media :: proc(ui:bool,op:i32) -> bool {
    if ui do return (op>=18 && op<=32) || op==55 || op==56 || op==62 || op==63 || (op>=75 && op<=80)
    return op==17 || (op>=27 && op<=48) || op==57 || op==59 || op==69 ||
           (op>=73 && op<=81) || op==85 || op==87 || op==88
}

media_span :: proc(m:^vm.Module,call:^Media_Call,index:int,size:int,optional:=false) -> core.Kind {
    addr:=call.args[index]
    if optional && addr==0 do return .None
    if (addr==0 && size!=0) || addr%4!=0 do return core.raise_error(&m.runtime.engine.errors,.Drop,"Bad media pointer")
    call.spans[index]=vm.span(m,addr,size) or_return
    return .None
}

media_call :: proc(h:^Modules,m:^vm.Module,ui:bool,a:[16]i32) -> (answer:i32,err:core.Kind) {
    call:=Media_Call{ui=ui,args=a}
    op:=a[0]
    if ui {
        // Match each UI service to the cgame argument layout.
        switch op {
        case 18..=32:
            ops:=[?]i32{37,38,57,40,41,42,43,44,45,46,17,48,21,34,29}
            op=ops[op-18]
        case 55: op=59
        case 56: op=47
        case 62: op=69
        case 63: op=35
        case 75..=80: op-=1
        }
    }
    fn:Media_Proc
    if op==17 do fn=h.media.update_screen
    if (op>=28 && op<=35) || op==69 || op==80 || op==81 do fn=h.media.sound
    if op>=74 && op<=78 do fn=h.media.cinematic
    switch op {
    case 21,34,36,37,38,39,57,74:
        call.names[1]=string_at(m,a[1]) or_return
    case 27:
        if a[1]<0 || a[4]<0 || a[6]<0 do return 0,fault(h,"Bad mark counts")
        media_span(m,&call,2,12*int(a[1])) or_return
        media_span(m,&call,3,12) or_return
        media_span(m,&call,5,12*int(a[4])) or_return
        media_span(m,&call,7,8*int(a[6])) or_return
    case 28: media_span(m,&call,1,12,true) or_return
    case 31,80:
        media_span(m,&call,2,12) or_return
        media_span(m,&call,3,12) or_return
    case 32: media_span(m,&call,2,12) or_return
    case 33:
        media_span(m,&call,2,12) or_return
        media_span(m,&call,3,36) or_return
    case 35,79:
        for i in 1..=(op==35 ? 2 : 3) {
            call.names[i]=string_at(m,a[i]) or_return
        }
    case 41: media_span(m,&call,1,140) or_return
    case 42,87:
        polys:=op==87 ? int(a[4]) : 1
        if polys<0 || a[2]<0 || polys*int(a[2])>len(m.memory)/24 do return 0,fault(h,"Bad vertex count")
        media_span(m,&call,3,24*polys*int(a[2])) or_return
    case 43,85: media_span(m,&call,1,12) or_return
    case 44: media_span(m,&call,1,368) or_return
    case 45: media_span(m,&call,1,16,true) or_return
    case 47:
        media_span(m,&call,2,12) or_return
        media_span(m,&call,3,12) or_return
    case 48:
        media_span(m,&call,1,48) or_return
        call.names[6]=string_at(m,a[6]) or_return
    case 59:
        call.names[1]=string_at(m,a[1]) or_return
        media_span(m,&call,3,20548) or_return
    case 73:
        for i in 1..=4 do media_span(m,&call,i,12) or_return
    case 88:
        media_span(m,&call,1,12) or_return
        media_span(m,&call,2,12) or_return
    }
    if h.media.observe!=nil do h.media.observe(h.media.host,&call)
    if fn!=nil do return fn(h.media.host,&call),.None
    when #config(FRAME_RECORD,0)>0 && #config(BENCH,false) {
        start:=time.tick_now()
        result:=draw(&h.media.render,op,&call) or_return
        picture_time+=time.tick_since(start)
        return result,.None
    } else {
        return draw(&h.media.render,op,&call)
    }
}

typed :: proc(bytes:[]byte,$T:typeid) -> ^T {
    if len(bytes)==0 do return nil
    return cast(^T)raw_data(bytes)
}

array :: proc(bytes:[]byte,$T:typeid) -> []T {
    return (cast([^]T)raw_data(bytes))[:len(bytes)/size_of(T)]
}

draw :: proc(r:^api.Calls,op:i32,b:^Media_Call) -> (result:i32,err:core.Kind) {
    a,d:=b.args,r.data
    data:=&b.spans
    switch op {
    case 27:
        if r.mark_fragments!=nil {
            n:=r.mark_fragments(d,array(data[2],Vec),typed(data[3],Vec)^,array(data[5],Vec),array(data[7],api.Fragment)) or_return
            return i32(n),.None
        }
    case 36: if r.load_world!=nil do return 0,r.load_world(d,b.names[1])
    case 37: if r.register_model!=nil do return r.register_model(d,b.names[1])
    case 38: if r.register_skin!=nil do return r.register_skin(d,b.names[1])
    case 39: if r.register_shader!=nil do return r.register_shader(d,b.names[1])
    case 40: if r.clear_scene!=nil do return 0,r.clear_scene(d)
    case 41: if r.add_entity!=nil do return 0,r.add_entity(d,typed(data[1],api.Entity))
    case 42,87:
        if r.add_polys!=nil do return 0,r.add_polys(d,a[1],int(a[2]),array(data[3],api.Poly_Vertex))
    case 43,85:
        rgb:=Vec{transmute(f32)a[3],transmute(f32)a[4],transmute(f32)a[5]}
        if r.add_light!=nil do return 0,r.add_light(d,typed(data[1],Vec)^,transmute(f32)a[2],rgb,op==85)
    case 44: if r.render_scene!=nil do return 0,r.render_scene(d,typed(data[1],api.Refdef))
    case 45: if r.set_color!=nil do return 0,r.set_color(d,typed(data[1],api.Color))
    case 46:
        if r.draw_stretch_pic!=nil {
            f:=transmute([16]f32)a
            return 0,r.draw_stretch_pic(d,f[1],f[2],f[3],f[4],f[5],f[6],f[7],f[8],a[9])
        }
    case 47:
        bounds:api.Bounds
        if r.model_bounds!=nil do r.model_bounds(d,a[1],&bounds) or_return
        typed(data[2],Vec)^,typed(data[3],Vec)^=bounds[0],bounds[1]
    case 48:
        out:=typed(data[1],api.Orientation)
        if r.lerp_tag!=nil {
            found:=r.lerp_tag(d,out,a[2],a[3],a[4],transmute(f32)a[5],b.names[6]) or_return
            return i32(found),.None
        }
        out^={}
    case 57: if r.register_shader_no_mip!=nil do return r.register_shader_no_mip(d,b.names[1])
    case 59:
        out:=typed(data[3],api.Font)
        if r.register_font!=nil do return 0,r.register_font(d,b.names[1],a[2],out)
        out^={}
    case 73:
        light:api.Lighting
        ok:=false
        if r.light_for_point!=nil do ok=r.light_for_point(d,typed(data[1],Vec)^,&light) or_return
        typed(data[2],Vec)^,typed(data[3],Vec)^,typed(data[4],Vec)^=light.ambient,light.directed,light.direction
        return i32(ok),.None
    case 79:
        if r.remap_shader!=nil do return 0,r.remap_shader(d,b.names[1],b.names[2],b.names[3])
    case 88:
        if r.in_pvs!=nil {
            visible:=r.in_pvs(d,typed(data[1],Vec)^,typed(data[2],Vec)^) or_return
            return i32(visible),.None
        }
    }
    return 0,.None
}
