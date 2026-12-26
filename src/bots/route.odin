// SPDX-License-Identifier: GPL-2.0-or-later
// Derived from ioquake3 be_aas_route.c, Copyright (C) 1999-2005 Id Software, Inc.
package bots

TFL_ROCKETJUMP :: 0x1000
TFL_DEFAULT :: 0x011c0fbe
TFL_DONOTENTER :: 0x800000
TRAVEL_MASK :: 0xffffff

travel_flag :: proc(travel: i32) -> int {
    kind := travel & TRAVEL_MASK
    flags := int(travel & 0x3000000)<<3
    if kind==19 do return flags|0x1000000
    if kind<1 || kind>18 do return 1
    return flags | (1<<uint(kind<7 ? kind-1 : kind))
}

contents_flags :: proc(s: Settings) -> int {
    result := 0x80000
    if s.contents&1!=0 do result = 0x100000
    else if s.contents&4!=0 do result = 0x200000
    else if s.contents&2!=0 do result = 0x400000
    if s.contents&256!=0 do result |= TFL_DONOTENTER
    if s.flags&16!=0 do result |= 0x4000000
    return result | (int(s.contents & 6144)<<16)
}

area_time :: proc(w: ^Navigation,area: int,a,b: Vec) -> int {
    if area<=0 || area>=len(w.settings) do return 0
    s := w.settings[area]
    d := length(a-b)
    if s.presence&NORMAL==0 do d *= 1.3
    else if s.flags&4==0 do d *= 0.33
    if !(d>=1 && d<2147483648) do return 1
    return int(u16(d))
}

next_reach :: proc(w: ^Navigation,area,last: int) -> int {
    if area<=0 || area>=len(w.settings) do return 0
    s := w.settings[area]
    if s.num_reach==0 do return 0
    if last==0 do return int(s.first_reach)
    if last<int(s.first_reach) || last>=int(s.first_reach+s.num_reach)-1 do return 0
    return last+1
}

next_model_reach :: proc(w: ^Navigation,model,last: int) -> int {
    if last>=len(w.reaches) do return 0
    for i in max(last+1,1)..<len(w.reaches) {
        r := w.reaches[i]
        switch r.travel&TRAVEL_MASK {
        case 11: if int(r.face)==model do return i
        case 19: if int(r.face&65535)==model do return i
        }
    }
    return 0
}

Reverse :: struct { area, index: int }
Route_Key :: struct { cluster, goal, flags: int }
Cost :: struct { time, link: u16 }
Cache :: struct { values: []Cost, stamp: u64 }
Routing :: struct {
    incoming: [][dynamic]Reverse,
    crossing: []int,
    cache: map[Route_Key]Cache,
    stamp: u64,
    entries: int,
    has_rocket: bool,
    pending: [256]Route_Key,
    count: int,
}

clear_routes :: proc(r: ^Routing) {
    for _,c in r.cache do delete(c.values)
    clear(&r.cache)
    r.entries = 0
    r.count = 0
}

free_routing :: proc(r: ^Routing) {
    clear_routes(r)
    delete(r.cache)
    for list in r.incoming do delete(list)
    delete(r.incoming)
    delete(r.crossing)
    r^ = {}
}

enable_area :: proc(w: ^Navigation,area,enable: int) -> bool {
    if area<=0 || area>=len(w.settings) do return false
    s := &w.settings[area]
    old := s.flags&8==0
    if enable>=0 && old!=(enable!=0) {
        s.flags ~= 8
        clear_routes(&w.routing)
    }
    return old
}

init_routing :: proc(w: ^Navigation) {
    r := &w.routing
    if r.incoming!=nil do return
    r.incoming = make([][dynamic]Reverse,len(w.areas))
    for s,i in w.settings {
        if i==0 do continue
        for j in int(s.first_reach)..<int(s.first_reach)+min(int(s.num_reach),128) {
            if travel_flag(w.reaches[j].travel)&TFL_ROCKETJUMP!=0 do r.has_rocket = true
            append(&r.incoming[w.reaches[j].area],Reverse{i,j})
        }
    }
    r.crossing = make([]int,len(w.portals))
    for p,i in w.portals {
        if i==0 do continue
        a := int(p.area)
        s := w.settings[a]
        for j in s.first_reach..<s.first_reach+min(s.num_reach,128) {
            for incoming in r.incoming[a] {
                t := area_time(w,a,w.reaches[incoming.index].end,w.reaches[j].start)
                r.crossing[i] = max(r.crossing[i],t)
            }
        }
    }
}

local_area :: proc(w: ^Navigation,cluster,area: int) -> int {
    s := w.settings[area]
    if s.cluster>=0 do return int(s.local)
    p := w.portals[-s.cluster]
    return int(p.local[int(int(p.clusters[0])!=cluster)])
}

// Cache cluster and portal tables independently. A table under construction
// stays outside the map, so looking up its dependencies cannot evict it.
cached :: proc(r: ^Routing,key: Route_Key) -> []Cost {
    if c,ok:=&r.cache[key]; ok {
        r.stamp += 1
        c.stamp = r.stamp
        return c.values
    }
    return nil
}

store_table :: proc(r: ^Routing,key: Route_Key,v: []Cost) {
    for len(r.cache)>=1024 || r.entries+len(v)>2<<20 {
        victim: Route_Key
        oldest := max(u64)
        for k,c in r.cache {
            if c.stamp<oldest do oldest,victim = c.stamp,k
        }
        r.entries -= len(r.cache[victim].values)
        delete(r.cache[victim].values)
        delete_key(&r.cache,victim)
    }
    r.entries += len(v)
    r.stamp += 1
    r.cache[key] = Cache{v,r.stamp}
}

Update :: struct { area,cluster,time: int, queued: bool }
Queue :: struct { list: []int, updates: []Update, head,tail,count: int }
new_queue :: proc(n: int) -> Queue {
    return Queue{list=make([]int,n),updates=make([]Update,n)}
}
free_queue :: proc(q: ^Queue) { delete(q.list); delete(q.updates) }
enqueue :: proc(q: ^Queue,id,area,cluster,time: int) {
    if !q.updates[id].queued {
        q.list[q.tail] = id
        q.tail = (q.tail+1)%len(q.list)
        q.count += 1
    }
    q.updates[id] = {area,cluster,time,true}
}
dequeue :: proc(q: ^Queue) -> (int,Update) {
    id := q.list[q.head]
    q.head = (q.head+1)%len(q.list)
    q.count -= 1
    q.updates[id].queued = false
    return id,q.updates[id]
}

// Picking up a rocket launcher can make all item routes cold at once.
// Prepare one previously requested area at a time. Never evict useful
// results to do this, and abandon expensive searches. A real request
// always uses the normal budget and the same FIFO order.
warm_route :: proc(w: ^Navigation) {
    r := &w.routing
    if r.count==0 do return
    r.count -= 1
    key := r.pending[r.count]
    n := int(w.clusters[key.cluster].num_reach)
    if n>2048 || len(r.cache)>=512 || r.entries+n>1<<20 do return
    area_table(w,key.cluster,key.goal,key.flags|TFL_ROCKETJUMP,true)
}

area_table :: proc(w: ^Navigation,c,goal,flags: int,warming := false) -> []Cost {
    r := &w.routing
    key := Route_Key{c,goal,flags}
    if v:=cached(r,key); v!=nil do return v
    n := int(w.clusters[c].num_reach)
    start := local_area(w,c,goal)
    if start>=n do return nil
    values := make([]Cost,n)
    q := new_queue(n)
    defer free_queue(&q)
    values[start].time = 1
    enqueue(&q,start,goal,c,1)
    // Preserve C's FIFO relaxation and head-inserted reverse link order.
    // Compute internal travel on demand to avoid quadratic tables on bad maps.
    budget := 256*(len(w.reaches)+1)
    if warming do budget = min(budget,65536)
    for q.count>0 {
        id,u := dequeue(&q)
        dst := w.settings[u.area]
        if dst.flags&8!=0 || contents_flags(dst)&~flags!=0 do continue
        outgoing := int(values[id].link)
        #reverse for edge in r.incoming[u.area] {
            budget -= 1
            if budget<0 {
                delete(values)
                return nil
            }
            reach := w.reaches[edge.index]
            if travel_flag(reach.travel)&~flags!=0 do continue
            src := w.settings[edge.area]
            if src.cluster==0 || src.cluster>0 && int(src.cluster)!=c do continue
            next_id := local_area(w,c,edge.area)
            if next_id>=n do continue
            t := u.time+int(reach.time)
            if outgoing!=0 do t += area_time(w,u.area,reach.end,w.reaches[outgoing].start)
            if t>=65536 || values[next_id].time!=0 && int(values[next_id].time)<=t do continue
            values[next_id] = Cost{u16(t),u16(edge.index)}
            enqueue(&q,next_id,edge.area,c,t)
        }
    }
    if r.has_rocket && flags==TFL_DEFAULT && r.count<len(r.pending) {
        r.pending[r.count] = key
        r.count += 1
    }
    store_table(r,key,values)
    return values
}

portal_table :: proc(w: ^Navigation,c,goal,flags: int) -> []Cost {
    r := &w.routing
    key := Route_Key{-c,goal,flags}
    if v:=cached(r,key); v!=nil do return v
    n := len(w.portals)
    values := make([]Cost,n)
    if cl:=w.settings[goal].cluster; cl<0 do values[-cl].time = 1
    q := new_queue(n+1)
    defer free_queue(&q)
    enqueue(&q,n,goal,c,1)
    budget := 256*(n+1)
    for q.count>0 {
        _,u := dequeue(&q)
        cluster := w.clusters[u.cluster]
        table := area_table(w,u.cluster,u.area,flags)
        for index in w.portal_index[cluster.first_portal:cluster.first_portal+cluster.num_portals] {
            budget -= 1
            if budget<0 {
                delete(values)
                return nil
            }
            p := w.portals[index]
            area := int(p.area)
            if area==u.area do continue
            local := local_area(w,u.cluster,area)
            if local>=len(table) || table[local].time==0 do continue
            t := int(table[local].time)+u.time
            if t>=65536 || values[index].time!=0 && int(values[index].time)<=t do continue
            values[index].time = u16(t)
            other := p.clusters[int(int(p.clusters[0])==u.cluster)]
            enqueue(&q,int(index),area,int(other),t+r.crossing[index])
        }
    }
    store_table(r,key,values)
    return values
}

joins :: proc(p: Portal,c: int) -> bool { return int(p.clusters[0])==c || int(p.clusters[1])==c }

route :: proc(w: ^Navigation,area: int,origin: ^Vec,goal: int,flags := TFL_DEFAULT) -> (time,reach: int) {
    if area<=0 || goal<=0 || area>=len(w.areas) || goal>=len(w.areas) do return 0,0
    if area==goal do return 1,0
    src,dst := w.settings[area],w.settings[goal]
    if src.num_reach==0 || dst.num_reach==0 || src.cluster==0 || dst.cluster==0 do return 0,0
    init_routing(w)
    mask := flags
    if (src.contents|dst.contents)&256!=0 do mask |= TFL_DONOTENTER
    a,b := int(src.cluster),int(dst.cluster)
    if a<0 && b>0 && joins(w.portals[-a],b) do a = b
    else if b<0 && a>0 && joins(w.portals[-b],a) do b = a
    if a==b && a>0 {
        table := area_table(w,a,goal,mask)
        id := local_area(w,a,area)
        if id<len(table) && table[id].time!=0 {
            t,link := int(table[id].time),int(table[id].link)
            if origin!=nil do t += area_time(w,area,origin^,w.reaches[link].start)
            return t,link
        }
    }
    a,b = int(src.cluster),int(dst.cluster)
    if b<0 do b = int(w.portals[-b].clusters[0])
    if len(w.portals)<=1 do return 0,0
    portals := portal_table(w,b,goal,mask)
    if portals==nil do return 0,0
    if a<0 do return int(portals[-a].time),int(src.first_reach)
    cluster := w.clusters[a]
    id := local_area(w,a,area)
    best,link := 0,0
    for index in w.portal_index[cluster.first_portal:cluster.first_portal+cluster.num_portals] {
        // Reacquire after area lookup, which can evict a portal table.
        costs := portal_table(w,b,goal,mask)
        if costs==nil || costs[index].time==0 do continue
        t := int(costs[index].time)+w.routing.crossing[index]
        table := area_table(w,a,int(w.portals[index].area),mask)
        if id>=len(table) || table[id].time==0 do continue
        t += int(table[id].time)
        candidate := int(table[id].link)
        if origin!=nil do t += area_time(w,area,origin^,w.reaches[candidate].start)
        if t<65536 && (best==0 || t<best) do best,link = t,candidate
    }
    return best,link
}

Predicted_Route :: struct {
    event, area, contents, flags, time: int,
    end: Vec,
}

predict_route :: proc(w: ^Navigation,area: int,origin: Vec,goal,flags,max_areas,max_time,events,contents,stop_flags,stop_area: int) -> (Predicted_Route,bool) {
    out := Predicted_Route{area=goal,end=origin}
    cur := area
    for i in 0..<len(w.areas) {
        if cur==goal || max_areas!=0 && i>=max_areas do break
        _,link := route(w,cur,&out.end,goal,flags)
        if link==0 {
            out.event = 1
            return out,false
        }
        r := w.reaches[link]
        kind := travel_flag(r.travel)
        dst := w.settings[r.area]
        // Original prediction charges each departure from the initial point.
        cost := area_time(w,area,origin,r.start)+int(r.time)
        if events&2!=0 {
            if kind&stop_flags!=0 {
                out.event,out.area,out.end,out.flags = 2,cur,r.start,kind
                out.contents = int(w.settings[cur].contents)
                return out,true
            }
            if mask:=contents_flags(dst); mask&stop_flags!=0 {
                out.event,out.area,out.end,out.flags = 2,int(r.area),r.end,mask
                out.contents = int(dst.contents)
                out.time += cost
                return out,true
            }
        }
        if events&12!=0 {
            ids: [33]int
            n := 0
            switch r.travel&TRAVEL_MASK {
            case 4,9: n = trace_areas(w,r.start,{r.start.x,r.start.y,r.end.z},ids[:32])
            case 7: n = trace_areas(w,{r.end.x,r.end.y,r.start.z},r.end,ids[:32])
            case 14: n = trace_areas(w,r.start,r.end,ids[:32])
            }
            ids[n] = int(r.area)
            for id in ids[:n+1] {
                bits := int(w.settings[id].contents)
                if events&4!=0 && bits&contents!=0 {
                    out.event,out.area,out.end,out.contents = 4,id,r.end,bits
                    out.time += cost
                    return out,true
                }
                if events&8!=0 && id==stop_area {
                    out.event,out.area,out.end,out.contents = 8,id,r.start,bits
                    return out,true
                }
            }
        }
        cur = int(r.area)
        out.area,out.end,out.flags,out.contents = cur,r.end,kind,int(dst.contents)
        out.time += cost
        if max_time!=0 && out.time>max_time do break
    }
    return out,cur==goal
}

Alternative :: struct { origin: Vec, area,start_time,goal_time,extra: int }
alternatives :: proc(w: ^Navigation,area: int,start: Vec,goal,flags,types: int,out: []Alternative) -> int {
    if len(out)==0 || area<=0 || goal<=0 do return 0
    origin := start
    direct,_ := route(w,area,&origin,goal,flags)
    if direct==0 do return 0
    candidates := make([]Alternative,len(w.areas))
    defer delete(candidates)
    for s,i in w.settings {
        if s.num_reach==0 do continue
        if types&1==0 && !(types&2!=0 && s.contents&8!=0 || types&4!=0 && s.contents&512!=0) do continue
        a,_ := route(w,area,&origin,i,flags)
        if a==0 || f32(a)>1.1*f32(direct) do continue
        b,_ := route(w,i,nil,goal,flags)
        if b==0 || f32(b)>0.8*f32(direct) do continue
        candidates[i] = {w.areas[i].center,i,a,b,a+b-direct}
    }
    // Stack of face cursors reproduces the recursive visit order.
    Cursor :: struct { id,face: int }
    stack: [dynamic]Cursor
    group: [dynamic]int
    defer delete(stack)
    defer delete(group)
    count := 0
    for candidate,i in candidates {
        if candidate.area==0 do continue
        clear(&group)
        append(&stack,Cursor{i,0})
        mid: Vec
        for len(stack)>0 {
            cursor := &stack[len(stack)-1]
            a := w.areas[cursor.id]
            if cursor.face==0 {
                candidates[cursor.id].area = 0
                append(&group,cursor.id)
                mid += a.center
            }
            if cursor.face>=int(a.num_faces) {
                pop(&stack)
                continue
            }
            f := w.faces[abs(w.face_index[int(a.first_face)+cursor.face])]
            cursor.face += 1
            other := int(f.front)==cursor.id ? f.back : f.front
            if candidates[other].area!=0 do append(&stack,Cursor{int(other),0})
        }
        for &v in mid do v = f32(f64(v)*(1/f64(len(group))))
        best,distance := i,f32(1e30)
        for id in group {
            if d:=length(mid-w.areas[id].center); d<distance do best,distance = id,d
        }
        out[count] = candidates[best]
        out[count].area = best
        count += 1
        if count==len(out) do break
    }
    return count
}
