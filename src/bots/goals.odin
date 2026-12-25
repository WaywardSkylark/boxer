// SPDX-License-Identifier: GPL-2.0-or-later
// Derived from be_ai_goal.c and be_ai_move.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:strings"

Goal :: struct {
    origin: Vec,
    area: int,
    mins,maxs: Vec,
    entity,number,flags,item: int,
}
Item :: struct {
    classname,name,model: Text80,
    modelindex,kind,index: i32,
    respawn: f32,
    mins,maxs: Vec,
}
Level_Item :: struct {
    goal: Goal,
    origin: Vec,
    exclude: int,
    timeout,weight: f32,
}
Avoid :: struct { id: int, until: f32 }
Goal_State :: struct {
    client,last_area,top: int,
    stack: [8]Goal,
    avoid: [256]Avoid,
    weights: Weights,
}

load_items :: proc(lib: ^Library,path := "items.c") -> bool {
    s: Source
    defer destroy(&s)
    if !load(&s,lib,path) do return false
    fields := []Field{
        {name="name",kind=.String,offset=int(offset_of(Item,name))},
        {name="model",kind=.String,offset=int(offset_of(Item,model))},
        {name="modelindex",kind=.Int,offset=int(offset_of(Item,modelindex))},
        {name="type",kind=.Int,offset=int(offset_of(Item,kind))},
        {name="index",kind=.Int,offset=int(offset_of(Item,index))},
        {name="respawntime",kind=.Float,offset=int(offset_of(Item,respawn))},
        {name="mins",kind=.Float,count=3,offset=int(offset_of(Item,mins))},
        {name="maxs",kind=.Float,count=3,offset=int(offset_of(Item,maxs))},
    }
    items: [dynamic]Item
    defer delete(items)
    for s.cursor<len(s.tokens) {
        if !expect(&s,"iteminfo") || len(items)>=256 do return false
        class,ok := string_token(&s)
        if !ok do return false
        item: Item
        copy(item.classname[:79],class)
        if !read_structure(&s,fields,record_bytes(&item)) do return false
        append(&items,item)
    }
    items,lib.ai.items = lib.ai.items,items
    clear(&lib.ai.level)
    return true
}

world_trace :: proc(lib: ^Library,start,mins,maxs,end: Vec,pass,mask: int) -> Hit {
    if lib.imports.trace==nil do return Hit{endpos=end,fraction=1,entity=1023}
    return lib.imports.trace(lib.host,start,mins,maxs,end,-1,pass,mask)
}

reachable :: proc(w: ^Navigation,id: int) -> bool {
    return id>0 && id<len(w.settings) && w.settings[id].num_reach>0
}

fuzzy_area :: proc(w: ^Navigation,p: Vec) -> int {
    first := point_area(w,p)
    if reachable(w,first) do return first
    ids: [10]int
    pts: [10]Vec
    n := trace_areas(w,p,p+Vec{0,0,4},ids[:])
    for id in ids[:n] {
        if reachable(w,id) do return id
    }
    best,dist := 0,f32(999999)
    for z := 1; z>=-1; z-=1 {
        for x := 1; x>=-1; x-=1 {
            for y := 1; y>=-1; y-=1 {
                end := p+Vec{f32(x*8),f32(y*8),f32(z*12)}
                count := trace_areas(w,p,end,ids[:],pts[:])
                for id,i in ids[:count] {
                    if reachable(w,id) {
                        if d:=length(pts[i]-p); d<dist do best,dist = id,d
                    } else if first==0 do first = id
                }
            }
        }
        if best!=0 do return best
    }
    return first
}

reach_area :: proc(lib: ^Library,p: Vec,client: int) -> int {
    w := &lib.nav
    lo,hi := presence_box(CROUCH)
    t := world_trace(lib,p,lo,hi,p-Vec{0,0,3},client,0x10001)
    a := fuzzy_area(w,p)
    if !t.startsolid && t.fraction<1 && t.entity>=0 && t.entity<min(1022,len(w.entities)) {
        link := next_model_reach(w,w.entities[t.entity].model,0)
        if link!=0 do return int(w.reaches[link].area)
        if !swimming(lib,p) && !reachable(w,a) {
            hit := trace_client(lib,p,p-Vec{0,0,800},CROUCH)
            if !hit.startsolid do return fuzzy_area(w,hit.endpos)
        }
    }
    return a
}

allowed_item :: proc(it: Level_Item,mode: int) -> bool {
    flag := mode==2 ? 4 : mode>=3 ? 2 : 1
    return it.exclude&(flag|8)==0
}

init_items :: proc(lib: ^Library,mode: int) {
    ai,w := &lib.ai,&lib.nav
    clear(&ai.level)
    ai.gametype = mode
    for e in 1..<len(w.bsp.entities) {
        name,_ := bsp_key(w,e,"classname")
        index := -1
        for &item,i in ai.items {
            if text80(&item.classname)==name {
                index = i
                break
            }
        }
        if index<0 do continue
        p,ok := bsp_vector(w,e,"origin")
        if !ok do continue
        item := &ai.items[index]
        spawn,_ := bsp_int(w,e,"spawnflags")
        area := 0
        if spawn&1!=0 {
            if point_contents(lib,p)&32==0 && world_trace(lib,p,item.mins,item.maxs,p-Vec{0,0,32},-1,0x10001).fraction>=1 {
                area = pad_goal(lib,p,item.mins,item.maxs)
                if area==0 do continue
            }
        } else if lib.imports.trace!=nil {
            floor := world_trace(lib,p,item.mins,item.maxs,p-Vec{0,0,100},0,1)
            if !floor.startsolid do p = floor.endpos
        }
        goal := Goal{origin=p,area=area,mins=item.mins,maxs=item.maxs,number=len(ai.level)+1,flags=1,item=index}
        if area==0 do goal.area,goal.origin = best_area(lib,p,item.mins,item.maxs)
        it := Level_Item{origin=p,goal=goal}
        keys := [?]string{"notfree","notteam","notsingle","notbot"}
        for key,i in keys {
            value,_ := bsp_int(w,e,key)
            if value!=0 do it.exclude |= 1<<uint(i)
        }
        if name=="item_botroam" {
            it.goal.flags |= 2
            it.weight,_ = bsp_float(w,e,"weight")
        }
        append(&ai.level,it)
    }
    ai.initial_items = len(ai.level)
}

update_items :: proc(lib: ^Library) {
    ai,w := &lib.ai,&lib.nav
    #reverse for it,i in ai.level {
        if it.timeout!=0 && it.timeout<w.time do ordered_remove(&ai.level,i)
    }
    for e,id in w.entities {
        if id==0 || !e.valid || e.kind!=2 || e.model==0 || e.origin!=e.last_origin do continue
        match := -1
        #reverse for it,i in ai.level {
            if it.goal.entity==id {
                if int(ai.items[it.goal.item].modelindex)!=e.model do ordered_remove(&ai.level,i)
                else do match = i
                break
            }
        }
        if match<0 {
            #reverse for it,i in ai.level {
                if it.goal.entity!=0 || !allowed_item(it,ai.gametype) do continue
                if int(ai.items[it.goal.item].modelindex)==e.model && length(it.origin-e.origin)<30 {
                    match = i
                    break
                }
            }
        }
        if match>=0 {
            it := &ai.level[match]
            it.goal.entity = id
            if it.origin!=e.origin {
                it.origin = e.origin
                it.goal.area,it.goal.origin = best_area(lib,e.origin,it.goal.mins,it.goal.maxs)
            }
            continue
        }
        for &item,index in ai.items {
            if int(item.modelindex)!=e.model do continue
            a,p := best_area(lib,e.origin,item.mins,item.maxs)
            if a<=0 || w.settings[a].contents&128!=0 do break
            g := Goal{p,a,item.mins,item.maxs,id,ai.initial_items+id,5,index}
            append(&ai.level,Level_Item{origin=e.origin,goal=g,timeout=w.time+30})
            break
        }
    }
}

level_goal :: proc(lib: ^Library,after: int,name: string) -> (Goal,bool) {
    found := after<0
    #reverse for it in lib.ai.level {
        if !found {
            found = it.goal.number==after
            continue
        }
        if allowed_item(it,lib.ai.gametype) && strings.equal_fold(name,text80(&lib.ai.items[it.goal.item].name)) do return it.goal,true
    }
    return {},false
}

location_goal :: proc(w: ^Navigation,name: string,camp := -1) -> (Goal,bool) {
    index := 0
    for e := len(w.bsp.entities)-1; e>0; e-=1 {
        class,_ := bsp_key(w,e,"classname")
        if camp<0 {
            if class!="target_location" do continue
            label,_ := bsp_key(w,e,"message")
            if !strings.equal_fold(label,name) do continue
        } else if class!="info_camp" do continue
        p,_ := bsp_vector(w,e,"origin")
        a := point_area(w,p)
        if camp>=0 {
            if a==0 do continue
            index += 1
            if index<=camp do continue
        }
        return Goal{origin=p,area=a,mins={-8,-8,-8},maxs={8,8,8}},true
    }
    return {},false
}

push_goal :: proc(gs: ^Goal_State,g: Goal) -> bool {
    if gs.top>=len(gs.stack)-1 do return false
    gs.top += 1
    gs.stack[gs.top] = g
    return true
}

get_goal :: proc(gs: ^Goal_State,depth := 0) -> (Goal,bool) {
    if depth<0 || depth>=gs.top do return {},false
    return gs.stack[gs.top-depth],true
}

avoid_time :: proc(lib: ^Library,gs: ^Goal_State,id: int) -> f32 {
    for a in gs.avoid {
        if a.id==id && a.until>=lib.nav.time do return a.until-lib.nav.time
    }
    return 0
}

avoid_goal :: proc(lib: ^Library,gs: ^Goal_State,id: int,seconds: f32) {
    t := seconds
    if t<0 {
        for it in lib.ai.level {
            if it.goal.number!=id do continue
            respawn := lib.ai.items[it.goal.item].respawn
            t = respawn==0 ? 30 : max(10,respawn)
            break
        }
        if t<0 do return
    }
    free_slot := -1
    for &a,i in gs.avoid {
        if a.id==id {
            a.until = lib.nav.time+t
            return
        }
        if free_slot<0 && a.until<lib.nav.time do free_slot = i
    }
    if free_slot>=0 do gs.avoid[free_slot] = {id,lib.nav.time+t}
}

choose_goal :: proc(lib: ^Library,gs: ^Goal_State,p: Vec,inv: ^Inventory,flags: int,ltg: ^Goal=nil,max_time := f32(-1)) -> bool {
    w,ai := &lib.nav,&lib.ai
    area := reach_area(lib,p,gs.client)
    if !reachable(w,area) do area = gs.last_area
    if area==0 do return false
    gs.last_area = area
    start := p
    ltg_time := 99999
    if ltg!=nil do ltg_time,_ = route(w,area,&start,ltg.area,flags)
    best,value := -1,f32(0)
    dropped := variable(lib,"droppedweight","1000").value
    #reverse for &it,i in ai.level {
        g := &it.goal
        if !allowed_item(it,ai.gametype) || g.area==0 || g.entity==0 && g.flags&2==0 do continue
        key := text80(&ai.items[g.item].classname)
        root,found := gs.weights.roots[key]
        if !found do continue
        score := weight(lib,&gs.weights,inv,root,true)
        if it.timeout!=0 do score += dropped
        if g.flags&2!=0 do score *= it.weight
        if score<=0 do continue
        t,_ := route(w,area,&start,g.area,flags)
        if t==0 || max_time>=0 && f32(t)>=max_time || f64(avoid_time(lib,gs,g.number))>f64(t)*0.009 do continue
        score = f32(f64(score)/(f64(t)*0.01))
        if score<=value do continue
        if ltg!=nil && it.timeout==0 {
            remain,_ := route(w,g.area,&g.origin,ltg.area,flags)
            if remain>ltg_time do continue
        }
        best,value = i,score
    }
    if best<0 do return false
    goal := ai.level[best].goal
    avoid_goal(lib,gs,goal.number,goal.flags&4!=0 ? 10 : -1)
    return push_goal(gs,goal)
}

touching :: proc(p: Vec,g: Goal) -> bool {
    lo,hi := presence_box(NORMAL)
    for x,i in p {
        if x<g.mins[i]-hi[i]+g.origin[i] || x>g.maxs[i]-lo[i]+g.origin[i] do return false
    }
    return true
}

missing_item :: proc(lib: ^Library,viewer: int,eye: Vec,g: Goal) -> bool {
    if g.flags&1==0 || g.entity<=0 || g.entity>=len(lib.nav.entities) do return false
    hit := world_trace(lib,eye,{},{},g.origin+g.mins,viewer,1)
    return hit.fraction>=1 && lib.nav.entities[g.entity].last_time<lib.nav.time-0.5
}

goal_name :: proc(lib: ^Library,number: int) -> string {
    for it in lib.ai.level {
        if it.goal.number==number do return text80(&lib.ai.items[it.goal.item].name)
    }
    return ""
}
reset_goals :: proc(gs: ^Goal_State) {
    gs.stack,gs.top,gs.avoid = {},0,{}
}
pop_goal :: proc(gs: ^Goal_State) {
    if gs.top>0 do gs.top -= 1
}
remove_avoid :: proc(gs: ^Goal_State,number: int) {
    for &a in gs.avoid {
        if a.id==number do a = {}
    }
}
