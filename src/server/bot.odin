// SPDX-License-Identifier: GPL-2.0-or-later
// Server side of the botlib game imports.
package server

import b "../bots"
import c "../console"
import "../core"
import "../files"
import p "../protocol"
import "../vm"
import "core:fmt"
import "core:strings"

Bot_Server :: struct {
    lib: b.Library,
    sources: [65]^b.Source,
    data: [dynamic]byte,
    ready: bool,
}

stop_bots :: proc(s: ^Server) {
    bs := s.bots
    if bs==nil do return
    for src in bs.sources {
        if src!=nil { b.destroy(src); free(src) }
    }
    b.shutdown(&bs.lib)
    delete(bs.data)
    free(bs)
    s.bots = nil
}

bot_frame :: proc(s: ^Server,residual := 0) -> core.Kind {
    if s.bots==nil || !s.bots.ready do return .None
    // SV_Frame gives local bots the time of the client frame. Dedicated
    // servers and the initial settling frames use the last game tick.
    now := int(s.level.time)
    if number(s,"dedicated")==0 do now += residual
    b.warm_route(&s.bots.lib.nav)
    _,err := invoke(s,.Bot_Frame,now)
    return err
}

allocate_bot :: proc(s: ^Server,g: ^Game) -> i32 {
    if g==nil || s.bots==nil || !s.bots.ready do return -1
    for &cl,i in s.clients {
        if cl.state!=.Free || i>=g.count do continue
        cl = Client{number=i,bot=true,state=.Active,last_packet=s.now,rate=16384,pure=true,history=make([]Snapshot,1)}
        shared(g,i).state.number = i32(i)
        return i32(i)
    }
    return -1
}

free_bot :: proc(s: ^Server,id: int) {
    if id<0 || id>=len(s.clients) || !s.clients[id].bot do return
    if g:=cast(^Game)s.game; g!=nil && id<g.count {
        ent := shared(g,id)
        ent.flags = ent.flags&~8
    }
    release_client(&s.clients[id])
}

bot_read :: proc(host: rawptr,name: string) -> (string,bool) {
    s := cast(^Server)host
    if s.fs==nil || !files.safe_path(name) do return "",false
    f,ok := files.open(s.fs,name)
    if !ok {
        path := strings.concatenate({"botfiles/",name})
        defer delete(path)
        f,ok = files.open(s.fs,path)
        if !ok do return "",false
    }
    defer files.close(&f)
    data,err := files.read(s.fs,&f)
    if err!=.None do return "",false
    delete(s.bots.data)
    s.bots.data = data
    return string(data[:]),true
}

bot_command :: proc(host: rawptr,client: int,text: string) {
    s := cast(^Server)host
    if client<0 || client>=len(s.clients) || !s.clients[client].bot do return
    // Bots speak while the game shuts down, after it closed its log.
    if s.level.loading || s.level.restarting do return
    // EA commands enter ClientCommand directly and never the server console.
    line := strings.clone(text)
    defer delete(line)
    argv: [1024]string
    old := s.args
    defer s.args = old
    s.args = c.tokenize(line,argv[:])
    if len(s.args)>0 do invoke(s,.Command,client)
}

bot_trace :: proc(host: rawptr,start,lo,hi,end: Vec,id,skip,mask: int) -> b.Hit {
    s := cast(^Server)host
    g := cast(^Game)s.game
    t := Trace{fraction=1,end=end,entity=1023}
    if id<0 {
        t,_ = trace(s,g,start,end,{lo,hi},i32(skip),i32(mask),false)
    } else if id<g.count && g.world.transformed_trace!=nil {
        e := shared(g,id)
        if e.linked!=0 && e.contents&i32(mask)!=0 {
            model,err := clip_model(s,&g.world,e)
            if err==.None {
                angles := e.angles
                if e.brush==0 do angles = {}
                t = g.world.transformed_trace(g.world.data,start,end,{lo,hi},model,i32(mask),e.origin,angles,false)
                t.entity = i32(id)
            }
        }
    }
    return {t.fraction,t.startsolid!=0,t.allsolid!=0,t.end,t.normal,t.dist,int(t.entity),int(t.contents),int(t.flags)}
}

bot_bounds :: proc(host: rawptr,model: int,angles: Vec) -> (Vec,Vec,bool) {
    w := &(cast(^Game)(cast(^Server)host).game).world
    if w.model_bounds==nil || model<0 || model>=w.model_count do return {},{},false
    box := w.model_bounds(w.data,model)
    if angles!=(Vec{}) {
        v: Vec
        for &x,i in v do x = max(abs(box[0][i]),abs(box[1][i]))
        r := b.length(v)
        return {-r,-r,-r},{r,r,r},true
    }
    return box[0],box[1],true
}
bot_contents :: proc(host: rawptr,v: Vec) -> int {
    s := cast(^Server)host
    bits,_ := point_contents(s,cast(^Game)s.game,v,-1)
    return int(bits)
}
bot_visible :: proc(host: rawptr,u,v: Vec) -> bool {
    s := cast(^Server)host
    ok,_ := in_pvs(s,&(cast(^Game)s.game).world,u,v,false)
    return ok
}
bot_library :: proc(s: ^Server) -> ^b.Library {
    if s.bots==nil {
        s.bots = new(Bot_Server)
        lib := &s.bots.lib
        lib.host,lib.read,lib.ai.command = s,bot_read,bot_command
        lib.imports = {bot_trace,bot_bounds,bot_contents,bot_visible}
    }
    return &s.bots.lib
}

bot_map :: proc(s: ^Server,lib: ^b.Library,name: string) -> bool {
    if name!=value(s,"mapname") || !files.safe_path(name) do return false
    path := strings.concatenate({"maps/",name,".aas"})
    defer delete(path)
    f,ok := files.open(s.fs,path)
    if !ok {
        c.say(&s.console,"No bot navigation file for %s\n",name)
        return false
    }
    defer files.close(&f)
    data,err := files.read(s.fs,&f)
    if err!=.None do return false
    defer delete(data)
    problem := b.load_aas(lib,data[:],i32(number(s,"sv_mapChecksum")),(cast(^Game)s.game).world.entities)
    if problem!="" {
        c.say(&s.console,"Could not load %s (%s)\n",path,problem)
        return false
    }
    b.init_items(lib,number(s,"g_gametype"))
    return true
}

bot_service :: proc(s: ^Server,m: ^vm.Module,a: [16]i32) -> (result: i32,err: core.Kind) {
    lib := bot_library(s)
    op,x,y,z := a[0],a[1],a[2],a[3]
    id := int(x)
    switch op {
    case 200:
        if !b.load_items(lib) || !b.load_weapons(lib) || !b.load_dialog(lib) {
            output(s,"Could not initialize bot scripts\n")
            return 1,.None
        }
        s.bots.ready = true
    case 201: stop_bots(s)
    case 202:
        key := guest_string(m,x) or_return
        text := guest_string(m,y) or_return
        b.set(lib,key,text)
    case 203:
        key := guest_string(m,x) or_return
        v := b.find(lib,key)
        return 0,put_text(m,y,z,v!=nil ? v.text : "")
    case 204:
        text := guest_string(m,x) or_return
        return i32(b.add_define(lib,text)),.None
    case 205: b.start_frame(lib,transmute(f32)x)
    case 206:
        name := guest_string(m,x) or_return
        return i32(!bot_map(s,lib,name)),.None
    case 207:
        state := pointer(m,y,Bot_Entity,true) or_return
        if state==nil do b.update_entity(lib,id,nil)
        else {
            v := unpack_entity(state)
            b.update_entity(lib,id,&v)
        }
    case 208: // Debug visualization.
    case 209..=211:
        if id<0 || id>=len(s.clients) || !s.clients[id].bot do return op==209 ? -1 : 0,.None
        cl := &s.clients[id]
        if op==209 {
            snap := &cl.history[0]
            if y<0 || int(y)>=snap.count do return -1,.None
            return snap.entities[y].number,.None
        }
        if op==210 {
            cl.last_packet = s.now
            if cl.ack==cl.sequence do return 0,.None
            cl.ack += 1
            text := cl.reliable[cl.ack&63]
            return i32(text!=""),put_text(m,y,z,text)
        }
        cmd := pointer(m,y,p.Command) or_return
        cl.last = cmd^
        _,code := invoke(s,.Think,id)
        return 0,code
    case 300..=318,575..=577: return aas_service(s,m,a,lib)
    case 400..=423: return action_service(s,m,a,lib)
    case 500..=506:
        if op==500 {
            path := guest_string(m,x) or_return
            handle := b.load_character(lib,path,transmute(f32)y)
            if handle==0 do c.say(&s.console,"Cannot load bot character %s\n",path)
            return i32(handle),.None
        }
        if op==501 {
            if v:=b.find(lib,"bot_reloadcharacters"); v!=nil && v.value!=0 do b.release(&lib.ai.characters,id)
            return 0,.None
        }
        v := b.characteristic(lib,id,int(y))
        switch op {
        case 502: return transmute(i32)v.number,.None
        case 503:
            lo,hi := transmute(f32)z,transmute(f32)a[4]
            if lo<=hi do return transmute(i32)clamp(v.number,lo,hi),.None
        case 504: return i32(v.number),.None
        case 505: if z<=a[4] do return clamp(i32(v.number),z,a[4]),.None
        case 506: return 0,put_text(m,z,a[4],v.text)
        }
    case 507..=524,569,570: return chat_service(s,m,a,lib)
    case 525..=547,565..=568,571,573: return goal_service(s,m,a,lib)
    case 548..=564,572,574: return steering_service(s,m,a,lib)
    case 578..=581: return bot_parser(s,m,a)
    case: return 0,bad(s,fmt.tprintf("unknown bot trap %d",op))
    }
    return 0,.None
}
