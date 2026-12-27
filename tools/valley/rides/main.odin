// SPDX-License-Identifier: GPL-2.0-or-later
// Sends the machine through the large valley by itself and says where and why it falls. See ../README.md.
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "../../../src/core"
import "../../../src/lib/cells"
import "../../../src/own"
import "../../../src/things"
import "../../../src/walker"
import w "../../../src/world"

EACH :: 25 // ways of each kind; the short choice takes every fifth
WORST :: 5

check :: proc(ok:bool,args:..any,place:=#caller_location) {
    if ok do return
    fmt.eprintln(place,args)
    os.exit(1)
}

Valley :: struct { name:string, size:f32, from,count:int } // name: path/to/maps/valley_large_cells

read_list :: proc(name:string)->(v:Valley) {
    text,err:=os.read_entire_file(fmt.tprintf("%s.list",name),context.allocator)
    check(err==nil,"cannot read",name,err)
    head:=string(text)
    line,_:=strings.split_lines_iterator(&head)
    word:=strings.fields(line)
    check(len(word)==8 && word[0]=="cells","bad list")
    return {name,f32(number(word[3])),int(number(word[5])),int(number(word[7]))}
}
number :: proc(s:string)->f64 { n,ok:=strconv.parse_f64(s); check(ok,"bad number",s); return n }

// The world with these cells, as the game loads them. `kept` holds their ground as long as the world is there.
open :: proc(v:^Valley,worlds:[]^things.World,low,high:cells.Cell,kept:mem.Allocator,grip:f32,trees:^[dynamic][2]f64=nil) {
    for world in worlds do check(things.init(world,{size=v.size,low=low,high=high,floor=-65536,room=300})==.None,"world")
    for y in low.y..=high.y do for x in low.x..=high.x {
        path:=fmt.tprintf("%s/%d_%d.bsp",v.name,x,y)
        bytes,unread:=os.read_entire_file(path,context.allocator)
        check(unread==nil,"cannot read",path)
        defer delete(bytes)
        cell:w.World
        errors:core.Errors
        check(w.load(&cell,bytes,&errors)==.None,path,string(errors.message[:errors.length]))
        defer w.destroy(&cell)
        c:^own.Cell_Things
        for world in worlds { // a ground is lent to one world only
            why:string
            c,why=own.things_load(&cell,{x,y},v.size,kept,context.temp_allocator)
            check(c!=nil,path,why)
            check(things.enter(world,{x,y},c.ground,c.starts,grip)==.None && things.set_active(world,{x,y},true)==.None,"cell",x,y)
        }
        if trees!=nil do for s in c.starts do if s.rooted do append(trees,[2]f64{f64(s.place.at.x),f64(s.place.at.y)}/M)
        free_all(context.temp_allocator)
    }
}

find :: proc(v:^Valley) {
    m:Map
    side:=i32(v.from+v.count-1)
    open(v,{&m.world},i32(v.from),side,context.allocator,0.8,&m.trees)
    looks,unread:=os.read_entire_file(fmt.tprintf("%s.cameras",v.name),context.allocator)
    check(unread==nil,"cannot read the cameras")
    all:=string(looks)
    for line in strings.split_lines_iterator(&all) {
        f:=strings.fields(line,context.temp_allocator)
        if len(f)<4 || f[0]!="path" && f[0]!="village" do continue
        p:=[2]f64{number(f[1]),number(f[2])}/M
        if f[0]=="path" do append(&m.path,p)
        else do m.street=p
    }
    check(len(m.path)>1 && m.street!={},"no road or no street")
    fmt.println("# kind, x and y of the start in metres, direction, the first bend. The place in its kind says the manner.")
    for p in find_places(&m,f64(v.size)*f64(v.count)/2/M,EACH) {
        fmt.printf("%v %.2f %.2f %.3f %.3f %s\n",p.kind,p.from.x,p.from.y,p.ahead.x,p.ahead.y,p.left ? "left" : "right")
    }
}

read_places :: proc(text:string)->(list:[dynamic]Place) {
    rest:=text
    of:[Kind]int
    for line in strings.split_lines_iterator(&rest) {
        f:=strings.fields(line,context.temp_allocator)
        if len(f)==0 || f[0]=="#" do continue
        kind,ok:=fmt.string_to_enum_value(Kind,f[0])
        check(ok && len(f)==6,"bad place",line)
        append(&list,Place{kind,Manner(of[kind]%len(Manner)),{number(f[1]),number(f[2])},{number(f[3]),number(f[4])},f[5]=="left"})
        of[kind]+=1
    }
    return
}

// The machines that can ride. All take the same ways, so that they can be compared.
machines :: proc(name:string)->(d:walker.Design,ok:bool) {
    switch name {
    case "hare": return walker.HARE,true
    }
    return
}

Work :: struct { v:^Valley, how:How, list:[]int, places:[]Place, results:[]Result, next:int }
work :: proc(data:rawptr) {
    k:=cast(^Work)data
    for {
        i:=sync.atomic_add(&k.next,1)
        if i>=len(k.list) do return
        k.results[i]=ride(k.v,k.places[k.list[i]],k.how)
        free_all(context.temp_allocator)
    }
}

main :: proc() {
    usage :: "usage: rides path/to/maps/valley_large_cells short|full|WAY,WAY... [threads=2] [stick=1] [design=hare] [air] [grip=0.8] [pace=off|warn|on] [trace]\n       rides path/to/maps/valley_large_cells find > places.txt"
    check(len(os.args)>2,usage)
    what:=os.args[2]
    count:=2
    how:=How{design=walker.HARE,stick=1}
    for a in os.args[3:] {
        switch {
        case strings.has_prefix(a,"threads="): count=int(number(a[8:]))
        case strings.has_prefix(a,"stick="): how.stick=number(a[6:])
        case strings.has_prefix(a,"grip="): how.grip=f32(number(a[5:]))
        case strings.has_prefix(a,"design="):
            known:bool
            how.design,known=machines(a[7:])
            check(known,"no such machine",a[7:])
        case a=="air": how.air=true
        case a=="pace=off": how.pace=.Off
        case a=="pace=warn": how.pace=.Warn
        case a=="pace=on": how.pace=.On
        case a=="trace": how.trace,count=true,1
        case: check(false,usage)
        }
    }
    check(count>0 && count<=64 && how.stick>0 && how.stick<=1,usage)
    v:=read_list(os.args[1])
    if what=="find" { find(&v); return }
    places:=read_places(#load("places.txt",string))
    list:[dynamic]int
    if what=="full" || what=="short" { for i in 0..<len(places) do if what=="full" || i%EACH%5==0 do append(&list,i) }
    else do for s in strings.split(what,",") {
        i:=int(number(s))
        check(i>=0 && i<len(places),"no such way",s)
        append(&list,i)
    }

    job:=Work{v=&v,how=how,list=list[:],places=places[:],results=make([]Result,len(list))}
    threads:=make([]^thread.Thread,count)
    for &t in threads do t=thread.create_and_start_with_data(&job,work)
    for t in threads do thread.destroy(t) // waits for it

    fmt.println("way  place in the map         kind    manner  ground tilt steep edge  metres result  | upright until: second, doing, tilt, looking, tank in bar, wished and real m/s, place")
    grips:=GRIP
    for r,i in job.results {
        p:=places[list[i]]
        ground:=grips[p.kind]==0.8 ? "hard" : grips[p.kind]==0.25 ? "gravel" : "wet"
        fmt.printf("%3d %7.0f %7.0f %6.0f  %-7v %-6v  %-6s %4.1f %5.1f %4.2f %7.1f %-7v",list[i],r.from.x*M,r.from.y*M,r.from.z*M,p.kind,p.manner,ground,r.level,r.steepest,r.edge,r.metres,r.end)
        fmt.print(r.beyond ? " steep" : "      ")
        if r.end!=.Through do fmt.printf(" | %5.1f %-9v %4.1f %-8v %4.1f %5.2f %5.2f %7.0f %7.0f %6.0f",r.second,r.doing,r.tilt,r.slope,r.bar,r.wished,r.speed,r.at.x*M,r.at.y*M,r.at.z*M)
        fmt.println()
    }
    summary(job.results,list[:],places[:])
}

summary :: proc(results:[]Result,list:[]int,places:[]Place) {
    Sum :: struct { rides,falls,stuck,stops:int, metres:f64 }
    all,beyond:Sum
    kinds:[Kind]Sum
    manners:[Manner]Sum
    causes:[Doing]int
    slopes:[Slope]int
    tilts:[7]Sum // by the steepest place of the way, 3 degrees each
    edges:[5]Sum // by its highest edge, 5 cm each
    for r,i in results {
        p:=places[list[i]]
        if r.beyond { // counts apart
            beyond.rides+=1
            beyond.falls+=int(r.end==.Fell)
            beyond.metres+=r.metres
            continue
        }
        if r.edge>EDGE {
            s:=&edges[min(int(r.edge*20),4)]
            s.rides+=1
            s.falls+=int(r.end==.Fell)
            s.metres+=r.metres
        }
        for s in ([4]^Sum{&all,&kinds[p.kind],&manners[p.manner],&tilts[min(int(r.steepest/3),6)]}) {
            s.rides+=1
            s.falls+=int(r.end==.Fell)
            s.stuck+=int(r.end==.Stuck)
            s.stops+=r.stops
            s.metres+=r.metres
        }
        if r.end==.Fell { causes[r.doing]+=1; slopes[r.slope]+=1 }
    }
    row :: proc(what:any,s:Sum) {
        fmt.printf("%-9v %4d rides %4d fell %3d stuck %6.2f km %6.1f falls/km",what,s.rides,s.falls,s.stuck,s.metres/1000,f64(s.falls)*1000/max(s.metres,1))
        fmt.println()
    }
    fmt.println()
    row("too steep",beyond)
    fmt.println("The others, not steeper than it is built for:")
    row("all",all)
    for s,k in kinds do row(k,s)
    for s,k in manners do row(k,s)
    for s,k in tilts do if s.rides>0 do row(fmt.tprintf("%d-%d deg",3*k,3*k+3),s)
    for s,k in edges do if s.rides>0 do row(fmt.tprintf("%d-%d cm",5*k,5*k+5),s)
    resting:=causes[.Stopping]+causes[.Standing]
    fmt.printf("%d stops, %d falls at them, %.1f in 100\n",all.stops,resting,f64(resting)*100/f64(max(all.stops,1)))
    for n,k in causes do if n>0 do fmt.printf("fell at %-9v %3d, %5.1f a km\n",k,n,f64(n)*1000/max(all.metres,1))
    for n,k in slopes do if n>0 do fmt.printf("fell looking %-8v %3d\n",k,n)
    // The worst places: where it falls soonest.
    order:[dynamic]int
    for r,i in results do if r.end==.Fell && !r.beyond do append(&order,i)
    context.user_ptr=raw_data(results)
    slice.sort_by(order[:],proc(a,b:int)->bool {
        r:=cast([^]Result)context.user_ptr
        return r[a].metres!=r[b].metres ? r[a].metres<r[b].metres : a<b
    })
    for i in order[:min(WORST,len(order))] {
        r,p:=results[i],places[list[i]]
        fmt.printf("worst: way %d, %v %v, after %.1f m at %.0f %.0f %.0f, %v, tilt %.1f, %v\n",list[i],p.kind,p.manner,r.metres,r.at.x*M,r.at.y*M,r.at.z*M,r.doing,r.tilt,r.slope)
    }
}
