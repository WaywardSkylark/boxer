// SPDX-License-Identifier: GPL-2.0-or-later
// Lets a machine run on a track and counts. See README.md.
package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "../../src/walker"

check :: proc(ok:bool,args:..any,place:=#caller_location) {
    if ok do return
    fmt.eprintln(place,args)
    os.exit(1)
}

// Another machine, or a trial of one, is one more line here.
pick :: proc(a:^Any,name:string) {
    switch name {
    case "hare": a.d=walker.HARE
    case "finch": a.d=walker.FINCH
    case "mule": a.d=walker.MULE
    case "loader": a.oily,a.hd=true,walker.loader(true)
    case: check(false,"no such machine:",name)
    }
}

report :: proc(s:f64,f:^walker.Feel,k:^walker.Machine,going,left,along,have:f64) {
    fmt.printf("%7.2f s, %7.1f m on, %5.2f beside, %5.2f m/s, high %.2f, pitch %5.1f roll %5.1f, %s, load %6.0f %6.0f N, %.1f kJ left\n",
        s,along,left,going,f.middle.z-min(f.ankles[0].z,f.ankles[1].z),math.to_degrees(f.pitch),math.to_degrees(f.roll),
        k.run.runs ? "runs " : k.gait.walks ? "walks" : "stands",k.record.load[0],k.record.load[1],have/1e3)
}

Work :: struct { how:How, results:[]Result, next:int }

main :: proc() {
    usage :: "usage: track hare|finch|mule|loader [straight|bend=METRES|slope=DEGREES|all] [target=13.5] [starts=12] [stick=1] [grip=0.8] [gear=N] [hz=60] [sub=4] [threads=2] [whole] [trace]"
    check(len(os.args)>1,usage)
    if os.args[1]=="try" { run_try(os.args[2:]); return }
    if os.args[1]=="course" { run_course(os.args[2:]); return }
    if os.args[1]=="practice" { run_practice(os.args[2:],.Practice); return }
    if os.args[1]=="spread" { run_practice(os.args[2:],.Spread); return }
    if os.args[1]=="judge" { run_practice(os.args[2:],.Judge); return }
    if os.args[1]=="remember" { run_remember(os.args[2:]); return }
    how:=How{machine=os.args[1],target=13.5,stick=1,grip=0.8,hz=60,sub=4}
    starts,count:=12,2
    courses:[dynamic]Course
    number :: proc(s:string)->f64 { v,ok:=strconv.parse_f64(s[strings.index(s,"=")+1:]); check(ok,"bad number",s); return v }
    for s in os.args[2:] {
        name,_,_:=strings.partition(s,"=")
        switch name {
        case "straight": append(&courses,Course{})
        case "bend": append(&courses,Course{radius=number(s)})
        case "slope": append(&courses,Course{slope=number(s)})
        case "all": append(&courses,Course{},Course{radius=150},Course{radius=100},Course{radius=70},Course{radius=40},Course{slope=3},Course{slope=6},Course{slope=-3},Course{slope=-6})
        case "target": how.target=number(s)
        case "starts": starts=int(number(s))
        case "stick": how.stick=number(s)
        case "grip": how.grip=f32(number(s))
        case "gear": how.gear=int(number(s))
        case "hz": how.hz=int(number(s))
        case "sub": how.sub=int(number(s))
        case "threads": count=int(number(s))
        case "whole": how.whole=true
        case "trace": how.trace,starts,count=true,1,1
        case: check(false,usage)
        }
    }
    if len(courses)==0 do append(&courses,Course{})
    check(starts>0 && count>0 && count<=64 && how.hz>=20 && how.hz<=960 && how.sub>0 && how.sub<=64 && how.target>0 && how.stick>0 && how.stick<=1,usage)
    for &c in courses do c.run_up=run_up(how.target)
    for c in courses do check(c.radius>=0 && c.radius<=400 && abs(c.slope)<=30,"radius up to 400 m, slope up to 30 degrees")

    fmt.printf("%s, target %.1f m/s for %.0f s, %d starts, friction %.2f, %d steps a second in %d parts\n",how.machine,how.target,HOLD,starts,how.grip,how.hz,how.sub)
    fmt.println("course       held slow wide fell broke | top m/s | s to target | held s | pace m/s | kW mean | kW most | leg kN | beside m | stop m    s  | m until a fall")
    for c in courses {
        job:=Work{how=how,results=make([]Result,starts)}
        job.how.course=c
        threads:=make([]^thread.Thread,count)
        for &t in threads do t=thread.create_and_start_with_data(&job,proc(data:rawptr) {
            k:=cast(^Work)data
            for {
                i:=sync.atomic_add(&k.next,1)
                if i>=len(k.results) do return
                k.results[i]=run(k.how,i)
                free_all(context.temp_allocator)
            }
        })
        for t in threads do thread.destroy(t)
        row(c,job.results)
    }
}

// The middle one of all starts, the worst for loads.
row :: proc(c:Course,all:[]Result) {
    ends:[End]int
    for r in all do ends[r.end]+=1
    middle :: proc(all:[]Result,of:proc(r:Result)->(f64,bool))->f64 {
        list:=make([dynamic]f64,context.temp_allocator)
        for r in all do if v,ok:=of(r);ok do append(&list,v)
        if len(list)==0 do return 0
        slice.sort(list[:])
        return list[len(list)/2]
    }
    most :: proc(all:[]Result,of:proc(r:Result)->f64)->(m:f64) { for r in all do m=max(m,of(r)); return }
    stopped :: proc(r:Result)->bool { return r.end==.Held || r.end==.Slow || r.end==.Wide }
    name:=c.radius>0 ? fmt.tprintf("bend %.0f",c.radius) : c.slope!=0 ? fmt.tprintf("slope %+.0f",c.slope) : "straight"
    fmt.printf("%-11s %4d %4d %4d %4d %5d | %7.2f | %11.1f | %6.1f | %8.2f | %7.1f | %7.1f | %6.1f | %8.2f | %6.1f %5.1f | %.0f\n",name,ends[.Held],ends[.Slow],ends[.Wide],ends[.Fell]+ends[.Fell_Stopping],ends[.Broke],
        middle(all,proc(r:Result)->(f64,bool) { return r.top,true }),
        middle(all,proc(r:Result)->(f64,bool) { return r.reached,r.reached>0 }),
        middle(all,proc(r:Result)->(f64,bool) { return r.held,true }),
        middle(all,proc(r:Result)->(f64,bool) { return r.pace,true }),
        middle(all,proc(r:Result)->(f64,bool) { return r.watts/1e3,true }),
        most(all,proc(r:Result)->f64 { return r.most_watts/1e3 }),
        most(all,proc(r:Result)->f64 { return r.load/1e3 }),
        most(all,proc(r:Result)->f64 { return r.beside }),
        middle(all,proc(r:Result)->(f64,bool) { return r.stop,stopped(r) }),
        middle(all,proc(r:Result)->(f64,bool) { return r.stop_time,stopped(r) }),
        middle(all,proc(r:Result)->(f64,bool) { return r.metres,r.end==.Fell }))
    if ends[.Fell_Stopping]>0 do fmt.printf("            %d of the falls while stopping\n",ends[.Fell_Stopping])
    away:=0
    for r in all do if c.radius>0 && !r.bent do away+=1
    if away>0 do fmt.printf("            %d never came to the bend, %.0f m on: a lower target= puts it nearer\n",away,c.run_up)
}
