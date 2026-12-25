// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:strings"
import "core:strconv"

Pair :: struct { key, value: string }
BSP :: struct {
    text: string,
    entities: [dynamic][dynamic]Pair,
}

free_bsp :: proc(b: ^BSP) {
    for pairs in b.entities do delete(pairs)
    delete(b.entities)
    delete(b.text)
}

// Entity text uses the script lexer with escapes and string joining disabled.
bsp_string :: proc(l: ^Lexer) -> (string,bool) {
    if !space(l) || peek(l)!='"' do return "",false
    l.pos += 1
    start := l.pos
    for peek(l)!='"' {
        if peek(l)==0 || peek(l)=='\n' || l.pos-start>=1020 do return "",false
        l.pos += 1
    }
    l.pos += 1
    return l.text[start:l.pos-1],true
}

parse_bsp :: proc(b: ^BSP,text: string) -> bool {
    if len(text)>4<<20 do return false
    n := strings.index_byte(text,0)
    b.text = strings.clone(n<0 ? text : text[:n])
    s: Source
    l := Lexer{src=&s,text=b.text,line=1}
    append(&b.entities,[dynamic]Pair{}) // zero terminates iteration
    for {
        if !space(&l) do return false
        if l.pos==len(l.text) do return true
        if len(b.entities)>=2048 || peek(&l)!='{' do return false
        l.pos += 1
        id := len(b.entities)
        append(&b.entities,[dynamic]Pair{})
        for {
            if !space(&l) do return false
            if peek(&l)=='}' {
                l.pos += 1
                break
            }
            key,ok := bsp_string(&l)
            if !ok do return false
            value,found := bsp_string(&l)
            if !found || len(b.entities[id])>=4096 do return false
            append(&b.entities[id],Pair{key,value})
        }
    }
}

bsp_key :: proc(w: ^Navigation,id: int,key: string) -> (string,bool) {
    if id>0 && id<len(w.bsp.entities) {
        #reverse for pair in w.bsp.entities[id] {
            if pair.key==key do return pair.value,true
        }
    }
    return "",false
}

bsp_vector :: proc(w: ^Navigation,id: int,key: string) -> (Vec,bool) {
    text,ok := bsp_key(w,id,key)
    v: Vec
    for &x in v {
        text = strings.trim_space(text)
        a,n,parsed := strconv.parse_f64_prefix(text)
        if !parsed do break
        x = f32(a)
        text = text[n:]
    }
    if !finite(v) do return {},false
    return v,ok
}

bsp_float :: proc(w: ^Navigation,id: int,key: string) -> (f32,bool) {
    v,ok := bsp_vector(w,id,key)
    return v[0],ok
}

bsp_int :: proc(w: ^Navigation,id: int,key: string) -> (int,bool) {
    text,ok := bsp_key(w,id,key)
    text = strings.trim_space(text)
    n := 0
    if len(text)>0 && (text[0]=='-' || text[0]=='+') do n += 1
    for n<len(text) && digit(text[n])<10 do n += 1
    value,_ := strconv.parse_int(text[:n],10)
    return value,ok
}

// Server-owned collision callbacks. A negative entity selects a world trace.
Hit :: struct {
    fraction: f32,
    startsolid, allsolid: bool,
    endpos, normal: Vec,
    dist: f32,
    entity, contents, surface: int,
}
Imports :: struct {
    trace: proc(host: rawptr,start,mins,maxs,end: Vec,entity,pass,mask: int) -> Hit,
    model_bounds: proc(host: rawptr,model: int,angles: Vec) -> (Vec,Vec,bool),
    contents: proc(host: rawptr,point: Vec) -> int,
    visible: proc(host: rawptr,a,b: Vec) -> bool,
}

Entity_State :: struct {
    kind, flags: int,
    origin, angles, old_origin, mins, maxs: Vec,
    ground, solid, model, model2, frame, event, event_parm: int,
    powerups, weapon, legs_anim, torso_anim: int,
}
Entity :: struct {
    using state: Entity_State,
    valid: bool,
    last_time, update_time: f32,
    last_origin: Vec,
    areas: [dynamic]int,
}

unlink :: proc(w: ^Navigation,id: int) {
    for area in w.entities[id].areas {
        for other,i in w.linked[area] {
            if other==id {
                ordered_remove(&w.linked[area],i)
                w.links -= 1
                break
            }
        }
    }
    clear(&w.entities[id].areas)
}

start_frame :: proc(lib: ^Library,time: f32) {
    w := &lib.nav
    w.time = time
    w.frame += 1
    for &e,i in w.entities {
        if !e.valid do unlink(w,i)
        e.valid = false
    }
}

update_entity :: proc(lib: ^Library,id: int,state: ^Entity_State) -> bool {
    w := &lib.nav
    if id<0 || id>=len(w.entities) do return false
    e := &w.entities[id]
    if state==nil {
        unlink(w,id)
        e.valid = false
        return true
    }
    next_state := state^
    if !finite(state.origin) || !finite(state.angles) || !finite(state.old_origin) do return false
    switch state.solid {
    case 3:
        if lib.imports.model_bounds==nil do return false
        lo,hi,ok := lib.imports.model_bounds(lib.host,state.model,state.angles)
        if !ok do return false
        next_state.mins,next_state.maxs = lo,hi
    case 2:
    case 0,1:
        next_state.mins,next_state.maxs = e.mins,e.maxs
    case: return false
    }
    if !bounds(next_state.mins,next_state.maxs) do return false
    if id!=1022 && (w.frame==1 || len(e.areas)==0 || state.origin!=e.origin ||
                    next_state.mins!=e.mins || next_state.maxs!=e.maxs || state.solid==3 && state.angles!=e.angles) {
        lo,hi := presence_box(NORMAL)
        areas := box_list(w,state.origin+next_state.mins-hi,state.origin+next_state.maxs-lo)
        if w.links-len(e.areas)+len(areas)>65536 do return false
        unlink(w,id)
        #reverse for area in areas {
            append(&e.areas,area)
            append(&w.linked[area],id)
            w.links += 1
        }
    }
    e.last_origin = e.origin
    e.update_time = w.time-e.last_time
    e.last_time = w.time
    e.state = next_state
    e.valid = true
    return true
}

next_entity :: proc(w: ^Navigation,after: int) -> int {
    if after>=len(w.entities) do return 0
    for i in max(0,after+1)..<len(w.entities) {
        if w.entities[i].valid do return i
    }
    return 0
}

nearest_entity :: proc(w: ^Navigation,origin: Vec,model: int) -> int {
    best,distance := 0,f32(99999)
    for e,i in w.entities {
        if e.model!=model do continue
        delta := e.origin-origin
        if abs(delta.x)>=40 || abs(delta.y)>=40 do continue
        if d:=length(delta); d<distance do best,distance = i,d
    }
    return best
}

mover_origin :: proc(w: ^Navigation,model: int) -> (Vec,bool) {
    for e in w.entities {
        if e.kind==4 && e.model==model do return e.origin,true
    }
    return {},false
}
