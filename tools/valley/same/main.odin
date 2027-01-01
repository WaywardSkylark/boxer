// SPDX-License-Identifier: GPL-2.0-or-later
// Compares a valley in one map with the same valley in cells: the triangles, and what the walk does on
// them, bit for bit. See ../README.md.
package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import "../../../src/core"
import "../../../src/files"
import "../../../src/own"
import "../../../src/own/move"
import w "../../../src/world"

MASK :: 0x2010001 // solid, player clip, body: as own/walk.odin
Vec :: move.Vec

stop :: proc(args:..any) {
    fmt.eprintln(..args)
    os.exit(1)
}

load :: proc(path:string)->^w.World {
    bytes,err:=os.read_entire_file(path,context.allocator)
    if err!=nil do stop("cannot read",path,err)
    defer delete(bytes)
    world:=new(w.World)
    errors:core.Errors
    if w.load(world,bytes,&errors)!=.None do stop(path,string(errors.message[:errors.length]))
    return world
}

whole_trace :: proc(data:rawptr,start,end,mins,maxs:Vec)->move.Hit {
    return hit(w.trace(cast(^w.World)data,start,end,{mins,maxs},0,MASK))
}
whole_contents :: proc(data:rawptr,p:Vec)->i32 { return w.point_contents(cast(^w.World)data,p) }
cut_trace :: proc(data:rawptr,start,end,mins,maxs:Vec)->move.Hit {
    return hit(own.trace_cells(cast(^own.Cells)data,start,end,mins,maxs,MASK))
}
cut_contents :: proc(data:rawptr,p:Vec)->i32 { return own.contents_cells(cast(^own.Cells)data,p) }
hit :: proc(t:w.Trace)->move.Hit { return {t.fraction,t.endpos,t.plane.normal,t.allsolid,t.surface_flags&2!=0} }

Pair :: struct {
    whole:^w.World,
    cells:own.Cells,
    worlds:[]^w.World, // of the cells, rows of x
    steps,air,landed,crossed,crossed_air,corners,different:int,
}

cell_of :: proc(p:^Pair,at:Vec)->[2]int {
    return {int(math.floor(at.x/p.cells.size)),int(math.floor(at.y/p.cells.size))}
}

// One step in both. After a difference both go on from the single map's answer, so each is counted once.
step :: proc(p:^Pair,s:^move.State,input:move.Input) {
    a:=move.advance(s^,input,{p.whole,whole_trace,whole_contents})
    b:=move.advance(s^,input,{&p.cells,cut_trace,cut_contents})
    p.steps+=1
    if !a.grounded do p.air+=1
    if a.grounded && !s.grounded do p.landed+=1
    before,after:=cell_of(p,s.pos),cell_of(p,a.pos)
    if before!=after {
        p.crossed+=1
        if !a.grounded do p.crossed_air+=1
    }
    near:=[2]bool{}
    for x,k in a.pos.xy do near[k]=abs(x-math.round(x/p.cells.size)*p.cells.size)<15
    if near.x && near.y && a.grounded do p.corners+=1
    if a!=b {
        p.different+=1
        if p.different<=10 do fmt.println("different after",s^,input,"\n  one map",a,"\n  cells  ",b)
    }
    s^=a
}

random :: proc(state:^u64)->f32 {
    state^=state^*6364136223846793005+1442695040888963407
    return f32(state^>>40)/f32(1<<24)
}

// Runs, circle jumps and falls over borders and over the points where four cells meet.
jumps :: proc(p:^Pair,count:int) {
    seed:u64=7
    for n in 0..<count {
        inside:=p.cells.count-1
        line:=[2]f32{}
        for &x,k in line do x=f32(p.cells.from[k]+1+int(random(&seed)*f32(inside[k])))*p.cells.size
        at:=Vec{line.x,line.y,0}
        // Every third one at a corner of four cells, the others somewhere along a border.
        if n%3!=0 do at[n%2]+=(random(&seed)-0.5)*p.cells.size
        away:=random(&seed)*2*math.PI
        distance:=60+random(&seed)*400
        towards:=away*(180/math.PI)+180
        at+=Vec{math.cos(away),math.sin(away),0}*distance
        // From just below the ceiling, not from above it.
        top:=p.whole.models[0].bounds[1].z-40
        down:=w.trace(p.whole,{at.x,at.y,top},{at.x,at.y,top-20000},{{-15,-15,-24},{15,15,32}},0,MASK)
        s:=move.State{pos=down.endpos+{0,0,1+random(&seed)*100}}
        turn:=(random(&seed)-0.5)*5
        right:f32=turn<0 ? 127 : -127
        rates:=[4][3]int{{8,8,8},{16,17,17},{7,7,8},{33,33,34}}
        times:=rates[n%4]
        speed:=f32(n%5)*220
        s.velocity=Vec{-math.cos(away),-math.sin(away),0}*speed
        for k in 0..<240 {
            // Turned into the jump on the ground, then turned on in the air with the side key held.
            yaw:=towards+turn*(f32(k)-20)
            up:f32=k%6<3 ? 127 : 0
            if n%7==0 && k%80>60 do up= -127
            step(p,&s,{ms=times[k%3],yaw=yaw,axes={127,right,up}})
        }
    }
}

// The road from its start to its end, walking or jumping.
road :: proc(p:^Pair,path:[]Vec,up:f32)->bool {
    s:=move.State{pos=path[0]+{0,0,40}}
    for goal in path {
        for tries:=0;;tries+=1 {
            d:=goal-s.pos
            if d.x*d.x+d.y*d.y<48*48 do break
            if tries>20000 {
                fmt.println("stuck at",s.pos,"on the way to",goal)
                return false
            }
            step(p,&s,{ms=16,yaw=math.atan2(d.y,d.x)*(180/math.PI),axes={127,0,tries%40<4 ? up : 0}})
        }
    }
    return true
}

// The road once more with the program's own loading, without a thread and one step for each picture, so
// that every run is the same. The walk must do what it does in one map, and never wait on the way.
// `slack`: how far apart one step may end, in units. Files that count from other corners round
// otherwise, and then a foot just touches the ground or just doesn't. Every trace ends 1/8 unit before it.
loaded :: proc(p:^Pair,folder,name:string,path:[]Vec,slack:f32=0)->bool {
    fs:files.System
    errors:core.Errors
    files.init(&fs,&errors,"")
    cut:=strings.last_index_any(folder,"/\\")
    root,game:=cut<0 ? "." : folder[:cut],folder[cut+1:]
    if files.add_game(&fs,root,game)!=.None do stop("cannot open",folder)
    s:own.Session
    s.path=strings.clone(name)
    s.space.world=p.cells.base
    s.player=move.State{pos=path[0]+{0,0,40}}
    if own.start_cells(&s,&fs,&errors,true)!=.None do stop(string(errors.message[:errors.length]))
    if s.valley==nil do stop("no list for",name)
    first,steps,different,most,loads:=0,0,0,0,0
    worst:f32
    for goal in path {
        for tries:=0;tries<20000;tries+=1 {
            d:=goal-s.player.pos
            if d.x*d.x+d.y*d.y<48*48 do break
            if own.move_cells(&s,&errors,0)!=.None do stop(string(errors.message[:errors.length]))
            most=max(most,s.valley.report.bytes)
            if own.hold(&s) {
                if !s.valley.begun do first+=1
                continue
            }
            input:=move.Input{ms=16,yaw=math.atan2(d.y,d.x)*(180/math.PI),axes={127,0,tries%60<4 ? 127 : 0}}
            a:=move.advance(s.player,input,{p.whole,whole_trace,whole_contents})
            b:=move.advance(s.player,input,own.collision(&s.space))
            steps+=1
            off:=a.pos-b.pos
            apart:=max(abs(off.x),abs(off.y),abs(off.z))
            worst=max(worst,apart)
            if slack==0 ? a!=b : apart>slack do different+=1
            s.player=a
        }
    }
    // Of a world in areas only what is still there.
    for a in s.valley.live do for e in a.entries do loads+=e.loads
    fmt.printf("road, loading: %d pictures until the start, %d steps, %d pictures waiting on the way, %d cells loaded, at most %.1f MB; %d different, at most %.5f units\n",
        first,steps,s.valley.held,loads,f64(most)/(1<<20),different,worst)
    d:=path[len(path)-1]-s.player.pos
    ok:=different==0 && s.valley.held==0 && d.x*d.x+d.y*d.y<64*64
    own.clear(&s)
    files.destroy(&fs)
    return ok
}

report :: proc(p:^Pair,name:string)->bool {
    fmt.printf("%s: %d steps, %d in the air, %d landings; %d times over a border, %d of them in the air; %d steps on the ground of four cells at once; %d different\n",
        name,p.steps,p.air,p.landed,p.crossed,p.crossed_air,p.corners,p.different)
    ok:=p.different==0 && p.crossed>0
    p.steps,p.air,p.landed,p.crossed,p.crossed_air,p.corners,p.different={},{},{},{},{},{},{}
    return ok
}

// A triangle as one number, whichever corner comes first.
Triangle :: [3]w.Vertex
number :: proc(world:^w.World,s:w.Surface,k:int)->(key:Triangle) {
    for &v,t in key do v=world.vertices[int(s.first_vertex)+int(world.indices[int(s.first_index)+k+t])]
    first:=0
    for v,t in key do if v.xyz.x<key[first].xyz.x || (v.xyz.x==key[first].xyz.x && (v.xyz.y<key[first].xyz.y || (v.xyz.y==key[first].xyz.y && v.xyz.z<key[first].xyz.z))) do first=t
    return {key[first],key[(first+1)%3],key[(first+2)%3]}
}
key_of :: proc(t:Triangle,shader:i32)->u64 {
    t:=t
    sum:u64=14695981039346656037~u64(shader)
    for b in (cast([^]u32)&t)[:size_of(t)/4] do sum=(sum~u64(b))*1099511628211
    return sum
}

// Every triangle of the single map once in the cells or the base, and nothing more but the skirts.
drawn :: proc(p:^Pair)->bool {
    left:map[u64]int
    defer delete(left)
    count:=0
    each :: proc(world:^w.World,left:^map[u64]int,add:int)->(count,unknown:int) {
        for s in world.surfaces[world.models[0].first_surface:][:world.models[0].surfaces] {
            for k:=0;k<int(s.indices);k+=3 {
                key:=key_of(number(world,s,k),s.shader)
                count+=1
                if add<0 && left[key]==0 { unknown+=1; continue }
                left[key]+=add
            }
        }
        return
    }
    count,_=each(p.whole,&left,1)
    inside,skirts:=0,0
    for world in p.worlds {
        n,extra:=each(world,&left,-1)
        inside+=n-extra
        skirts+=extra
    }
    n,extra:=each(p.cells.base,&left,-1)
    inside+=n-extra
    lost:=0
    for _,n in left do lost+=n
    fmt.printf("drawn: %d triangles in one map, %d the same in cells and base, %d missing, %d skirts\n",count,inside,lost,skirts)
    return lost==0 && extra==0 && skirts==len(p.worlds)*256
}

// The ground alone and the neighbours' first row, as physics will want them.
ground :: proc(p:^Pair)->bool {
    Edge :: [2]Vec
    edge :: proc(a,b:Vec)->Edge {
        for x,k in a do if x!=b[k] do return x<b[k] ? {a,b} : {b,a}
        return {a,b}
    }
    grounds,rims,loose,open,open_border:=0,0,0,0,0
    lo:=f32(p.cells.from.x)*p.cells.size
    hi:=lo+f32(p.cells.count.x)*p.cells.size
    for world in p.worlds {
        edges:map[Edge]int
        defer delete(edges)
        for m in 1..=2 {
            model:=world.models[m]
            for s in world.surfaces[model.first_surface:][:model.surfaces] do for k:=0;k<int(s.indices);k+=3 {
                t:=number(world,s,k)
                if m==1 {
                    grounds+=1
                    for i in 0..<3 do edges[edge(t[i].xyz,t[(i+1)%3].xyz)]+=1
                    continue
                }
                rims+=1
                touches:=false
                for i in 0..<3 {
                    key:=edge(t[i].xyz,t[(i+1)%3].xyz)
                    if key in edges { touches=true; edges[key]+=1 }
                }
                if !touches do loose+=1
            }
        }
        // Edges with ground on one side only, but for upright ones and the valley's outside: a hole
        // that a foot of the physics could feel.
        for e,n in edges {
            if n!=1 || e[0].xy==e[1].xy do continue
            border,outside:=false,false
            for k in 0..<2 do if e[0][k]==e[1][k] {
                border|=math.mod(e[0][k],p.cells.size)==0
                outside|=e[0][k]==lo || e[0][k]==hi
            }
            if outside do continue
            if border { open_border+=1 } else { open+=1 }
        }
    }
    fmt.printf("ground: %d triangles, %d more from the neighbours, %d of them without a common edge; one side only: %d edges inside, %d on borders\n",grounds,rims,loose,open,open_border)
    return loose==0 && rims>0 && open==0 && open_border==0
}

main :: proc() {
    if len(os.args)!=3 {
        fmt.eprintln("usage: same FOLDER SIZE\nFOLDER holds maps/valley_SIZE.bsp, written with 0 objects, and valley_SIZE_cells")
        os.exit(2)
    }
    maps,size:=fmt.tprintf("%s/maps",os.args[1]),os.args[2]
    p:Pair
    p.whole=load(fmt.tprintf("%s/valley_%s.bsp",maps,size))
    p.cells.base=load(fmt.tprintf("%s/valley_%s_cells.bsp",maps,size))
    list,err:=os.read_entire_file(fmt.tprintf("%s/valley_%s_cells.list",maps,size),context.allocator)
    if err!=nil do stop("cannot read the list",err)
    text:=string(list)
    for line in strings.split_lines_iterator(&text) {
        f:=strings.fields(line)
        if len(f)<8 do stop("not a list of cells:",line)
        if p.worlds==nil {
            n:[3]int
            for &x,k in n do x,_=strconv.parse_int(f[3+2*k])
            p.cells.size,p.cells.from,p.cells.count=f32(n[0]),{n[1],n[1]},{n[2],n[2]}
            p.worlds=make([]^w.World,n[2]*n[2])
            wide:=own.across(n[2])
            p.cells.areas=make([]^own.Area,wide*wide)
            for &a in p.cells.areas do a=new(own.Area)
            continue
        }
        x,_:=strconv.parse_int(f[0])
        y,_:=strconv.parse_int(f[1])
        x,y=x-p.cells.from.x,y-p.cells.from.y
        world:=load(fmt.tprintf("%s/valley_%s_cells/%s_%s.bsp",maps,size,f[0],f[1]))
        a,k:=own.area_of(&p.cells,x,y)
        p.worlds[y*p.cells.count.x+x],a.worlds[k]=world,world
    }
    far:=load(fmt.tprintf("%s/valley_%s_cells/far.bsp",maps,size))
    ok:=len(far.leaves)==len(p.worlds)
    ok=drawn(&p) && ok
    ok=ground(&p) && ok

    path:[dynamic]Vec
    views,oops:=os.read_entire_file(fmt.tprintf("%s/valley_%s_cells.cameras",maps,size),context.allocator)
    if oops!=nil do stop("cannot read the cameras",oops)
    text=string(views)
    for line in strings.split_lines_iterator(&text) {
        f:=strings.fields(line)
        if len(f)!=6 || f[0]!="path" do continue
        v:Vec
        for &x,k in v do x,_=strconv.parse_f32(f[k+1])
        append(&path,v)
    }
    if len(path)==0 do stop("no road")
    ok=road(&p,path[:],0) && ok
    ok=report(&p,"road, walking") && ok
    ok=road(&p,path[:],127) && ok
    ok=report(&p,"road, jumping") && ok
    ok=loaded(&p,os.args[1],fmt.tprintf("valley_%s_cells",size),path[:]) && ok
    if areas:=fmt.tprintf("valley_%s_areas",size);os.exists(fmt.tprintf("%s/%s.list",maps,areas)) do ok=loaded(&p,os.args[1],areas,path[:],0.125) && ok
    jumps(&p,1500)
    ok=p.corners>0 && p.crossed_air>0 && ok
    ok=report(&p,"jumps") && ok
    if !ok do os.exit(1)
    fmt.println("the same")
}
