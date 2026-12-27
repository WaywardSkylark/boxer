// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "../../src/bodies"
import "../../src/lib/physics"
import "../../src/walker"

// Awkward ground, one kind after the other, each entered from a run-up on the level. The judge knows a machine only by what is in
// Seen: a new way of walking is one more set of these four.
Seen :: struct { at,speed:[3]f64, energy:f64, fallen:bool, why:string }
Judged :: struct {
    data:rawptr,
    front:f64, // metres from its middle to its foremost foot as it stands: that far ahead it is on the new ground
    step:proc(data:rawptr,w:^physics.World,line:Course,stick,dt:f64)->bool, // it steers itself along the line, which begins at 0
    see:proc(data:rawptr,w:^physics.World)->Seen,
    shove:proc(data:rawptr,w:^physics.World,faster:[3]f64), // by so many metres a second, all at once
}

Section :: enum { Level, Up, Down, Across, Steps, Gaps, Stones, Wet, Bend, Shoves }
NAMES :: [Section]string{.Level="level",.Up="15 degrees up",.Down="15 degrees down",.Across="15 degrees across",.Steps="30 cm steps",
    .Gaps="1 m gaps",.Stones="loose stones, 20 cm",.Wet="wet",.Bend="bend",.Shoves="shoves from the side"}
SLOPE :: 15.0
STEP,GAP,STONE :: 0.3,1.0,0.2
WIDTH :: 24.0
DRY,SLIPPERY :: 0.8,0.17
SHOVE :: 0.5 // metres a second to the side, within a fifth of a second, every 2.5 seconds

Tried :: struct {
    end:enum { Through, Stuck, Fell, Before, Wide }, // Before: on the run-up already. Wide: it left the way
    metres,seconds,joules:f64, // in the section
    top:f64, // metres a second at its fastest, along the ground
    at:f64, // progress from the start of the section, or of the run-up for Before
    before_time:f64,
    why:string,
    stop:f64, // metres from letting go of the stick until it stands, on the level only. 0: it didn't
}

// The ground is boxes whose upper faces join, so its corners are sharp.
Ground :: struct { shapes:[dynamic]physics.Shape, x,z:f64 }
piece :: proc(g:^Ground,long:f64,pitch:=0.0,roll:=0.0,grip:=DRY) {
    THICK :: 2.0
    s,c:=math.sincos(math.to_radians(pitch))
    turn:=linalg.quaternion_angle_axis_f32(f32(-math.to_radians(pitch)),{0,1,0})*linalg.quaternion_angle_axis_f32(f32(math.to_radians(roll)),{1,0,0})
    middle:=[3]f32{f32(g.x+c*long/2),0,f32(g.z+s*long/2)}*M
    half:=[3]f32{f32(long/2),WIDTH/2,THICK/2}*M
    append(&g.shapes,physics.Shape{solid=physics.Box{half},place={at=middle+linalg.quaternion128_mul_vector3(turn,[3]f32{0,0,-half.z}),turn=turn},friction=f32(grip)})
    g.x+=c*long
    g.z+=s*long
}

// Metres to get fast in, or to stop: 2.5 m/s each second.
run_in :: proc(target:f64)->f64 { return max(0.2*target*target,10) }

// Where the section begins and ends along the line.
lay :: proc(w:^physics.World,kind:Section,target:f64,start:int)->(line:Course,from,to:f64) {
    before:=run_in(target)
    long:=clamp(6*target,20,420)
    g:=Ground{x=-6}
    defer delete(g.shapes)
    from=before
    if kind==.Bend {
        // A third of its weight to the side, at the speed the run-up is made for. Half a circle, or 12 seconds of it.
        line={radius=max(target*target/3.27,8),run_up=before}
        way:=min(math.PI*line.radius,max(12*target,30))
        half:=f32(before+min(2*line.radius,way)+100)*M
        big:=[?]physics.Shape{{solid=physics.Box{{half,half,M}},place={at={0,0,-M},turn=1},friction=DRY}}
        _,err:=physics.create(w,{number=1,kind=.Fixed,place=physics.HERE,shapes=big[:]})
        check(err==.None,"ground",err)
        return line,from,from+way
    }
    piece(&g,before+6)
    #partial switch kind {
    case .Up: piece(&g,long,pitch=SLOPE)
    case .Down: piece(&g,long,pitch=-SLOPE)
    case .Across:
        for roll in ([4]f64{3,6,9,12}) do piece(&g,1.5,roll=roll)
        piece(&g,long-12,roll=SLOPE)
        for roll in ([4]f64{12,9,6,3}) do piece(&g,1.5,roll=roll)
    case .Steps:
        // Up three and down three, 3 metres apart.
        for n:=0;g.x<from+long;n+=1 {
            g.z+=n%6<3 ? STEP : -STEP
            piece(&g,3)
        }
    case .Gaps:
        for g.x<from+long {
            g.x,g.z=g.x+GAP,g.z-1
            floor:=g
            floor.x-=GAP+0.5
            piece(&floor,GAP+1)
            g.shapes=floor.shapes
            g.z+=1
            piece(&g,5)
        }
    case .Wet: piece(&g,long,grip=SLIPPERY)
    case .Level: piece(&g,clamp(20*target,20,1400))
    case: piece(&g,long)
    }
    to=g.x
    piece(&g,before+40)
    _,err:=physics.create(w,{number=1,kind=.Fixed,place=physics.HERE,shapes=g.shapes[:]})
    check(err==.None,"ground",err)
    if kind==.Stones {
        dice:=u64(start)*7919+17
        roll :: proc(dice:^u64)->f32 {
            dice^=dice^*6364136223846793005+1442695040888963407
            return f32(u32((dice^~(dice^>>31))>>40))/(1<<24)
        }
        for i in 0..<int(4*(to-from)) {
            half:=[3]f32{0.6+0.4*roll(&dice),0.6+0.4*roll(&dice),0.6+0.4*roll(&dice)}*STONE/2
            at:=[3]f32{f32(from)+f32(to-from)*roll(&dice),3*roll(&dice)-1.5,half.z}
            shape:=[?]physics.Shape{{solid=physics.Box{half*M},place=physics.HERE,density=2500/f32(M*M*M),friction=DRY}}
            turn:=linalg.quaternion_angle_axis_f32(roll(&dice)*math.TAU,{0,0,1})
            _,wrong:=physics.create(w,{number=u64(10000+i),kind=.Free,place={at*M,turn},gravity=1,shapes=shape[:]})
            check(wrong==.None,"stone",wrong)
        }
    }
    return
}

judge :: proc(j:^Judged,w:^physics.World,kind:Section,line:Course,from,to,stick,dt:f64)->(r:Tried) {
    PATIENCE :: 12.0 // seconds for two metres
    seen:=j.see(j.data,w)
    inside:=false
    had,entered,moved,best:=0.0,0.0,0.0,0.0
    for n:=0;;n+=1 {
        s:=f64(n)*dt
        left,along:=where_on(line,seen.at.xy)
        if !inside && along>=from do inside,entered,had=true,s,seen.energy
        if inside {
            r.metres,r.seconds,r.joules=clamp(along-from,0,to-from),s-entered,had-seen.energy
            r.at=r.metres
            r.top=max(r.top,linalg.length(seen.speed))
        }
        fell:=type_of(r.end).Fell if along>=from-j.front else .Before
        if seen.fallen {
            r.end,r.why=fell,seen.why
            if fell==.Before do r.before_time,r.at=s,along
            return
        }
        if abs(left)>WIDTH/2 { r.end=.Wide; return }
        if along>=to do break
        if along>best+2 do best,moved=along,s
        if s-moved>PATIENCE {
            r.end=.Stuck
            if fell==.Before do r.end,r.before_time,r.at,r.why=.Before,s,along,"it got stuck"
            return
        }
        if kind==.Shoves && inside {
            EVERY,LASTS :: 2.5,0.2
            if t:=math.mod(s-entered,EVERY);t<LASTS-dt/2 {
                side:=f64(1) if int((s-entered)/EVERY)%2==0 else -1
                j.shove(j.data,w,{0,side*SHOVE*dt/LASTS,0})
            }
        }
        if !j.step(j.data,w,line,stick,dt) {
            r.end=fell
            if fell==.Before do r.before_time,r.at,r.why=s,along,"the step failed"
            return
        }
        seen=j.see(j.data,w)
    }
    if kind!=.Level do return
    let_go:=seen.at
    for still,n:=0,0;f64(n)*dt<30;n+=1 {
        if !j.step(j.data,w,line,0,dt) { r.end=.Fell; return }
        seen=j.see(j.data,w)
        if seen.fallen { r.end=.Fell; return }
        still=still+1 if linalg.length(seen.speed)<0.3 else 0
        if f64(still)*dt>=1 { r.stop=linalg.length(seen.at.xy-let_go.xy); return }
    }
    return
}

// ---- Today's machines

Walker_Ride :: struct { a:Any, rider:Rider, low:f64 }

ready :: proc(k:^Walker_Ride,w:^physics.World,name:string,start:int,dt:f64)->Judged {
    pick(&k.a,name)
    d:=design(&k.a)
    rod:=.Knee in d.has ? d.stands-d.ankle : 0.5
    place:=physics.Place{{0,0,f32(walker.height_over_ground(d,rod))*M},1}
    if k.a.oily do check(walker.build_loader(&k.a.h,w,&k.a.hd,FIRST,place,M)==.None,"machine")
    else do check(walker.build(&k.a.m,w,&k.a.d,FIRST,place,M,rod)==.None,"machine")
    k.low=(d.placed.high>0 ? min(0.7,d.placed.low) : 0.7)-0.12
    primed:=!k.a.oily
    for left:=int(2/dt)+7*start;left>0; {
        if !primed do primed=walker.flow_reading(&k.a.h,&k.a.hd).reserve>=1
        else do left-=1
        check(step(&k.a,w,{},dt,primed),"it can't stand")
    }
    return {
        data=k,
        front=1.5,
        step=proc(data:rawptr,w:^physics.World,line:Course,stick,dt:f64)->bool {
            k:=cast(^Walker_Ride)data
            d:=design(&k.a)
            f:=walker.feel(body(&k.a),w,d,M)
            _,along:=where_on(line,f.at.xy)
            if stick<=0 do return step(&k.a,w,{},dt,true)
            return step(&k.a,w,drives(body(&k.a),d,{course=line,stick=stick},&k.rider,&f,along,f.at.xy),dt,true)
        },
        see=proc(data:rawptr,w:^physics.World)->Seen {
            k:=cast(^Walker_Ride)data
            f:=walker.feel(body(&k.a),w,design(&k.a),M)
            why:=""
            if fallen(&f,k.low) do why="it tipped over" if f.axes[2].z<0.5 else "it sank down"
            return {f.at,f.speed,stores(&k.a),why!="",why}
        },
        shove=proc(data:rawptr,w:^physics.World,faster:[3]f64) {
            k:=cast(^Walker_Ride)data
            f:=walker.feel(body(&k.a),w,design(&k.a),M)
            chassis,_:=physics.find(w,FIRST)
            _,at,_:=physics.mass_of(w,chassis)
            blow:=faster*f.mass*M
            physics.push(w,chassis,{f32(blow.x),f32(blow.y),f32(blow.z)},at)
        },
    }
}

COURSE_USAGE :: "usage: track course MACHINE|FILE.json5 [target=3] [starts=4] [stick=1] [only=SECTION, 0 to 9] [hz=60] [sub=4] [threads=2]"

course_value :: proc(arg:string)->(name:string,v:f64,problem:string) {
    key,_,value:=strings.partition(arg,"=")
    n,ok:=strconv.parse_f64(value)
    switch key {
    case "target": if !ok || !(n>0 && n<=80) do problem="expected 0 < target <= 80 m/s"
    case "stick": if !ok || !(n>0 && n<=1) do problem="expected 0 < stick <= 1 (use track try FILE.json5 to stand)"
    case "hz": if !ok || !(n>=20 && n<=960) do problem="expected 20 to 960 Hz"
    case "starts": if !ok || !(n>=1 && n<=100 && n==math.floor(n)) do problem="expected an integer from 1 to 100"
    case "only": if !ok || !(n>=0 && n<len(Section) && n==math.floor(n)) do problem="expected a section number from 0 to 9"
    case "sub","threads": if !ok || !(n>=1 && n<=64 && n==math.floor(n)) do problem="expected an integer from 1 to 64"
    case: problem="unknown option, choose target, stick, hz, starts, only, sub or threads"
    }
    return key,n,problem
}

run_course :: proc(args:[]string) {
    check(len(args)>0,COURSE_USAGE)
    Job :: struct { name:string, target,stick,dt:f64, sub:int, rides:[]Tried, kinds:[]Section, starts,next:int }
    job:=Job{name=args[0],target=3,stick=1,sub=4,starts=4}
    count,only,hz:=2,-1,60.0
    for s in args[1:] {
        name,v,problem:=course_value(s)
        if problem!="" {
            fmt.eprintf("track course: '%s': %s\n",s,problem)
            os.exit(1)
        }
        switch name {
        case "target": job.target=v
        case "starts": job.starts=int(v)
        case "stick": job.stick=v
        case "only": only=int(v)
        case "hz": hz=v
        case "sub": job.sub=int(v)
        case "threads": count=int(v)
        }
    }
    job.dt=1/hz
    kinds:[dynamic]Section
    for k in Section do if only<0 || int(k)==only do append(&kinds,k)
    job.kinds=kinds[:]
    job.rides=make([]Tried,len(kinds)*job.starts)
    threads:=make([]^thread.Thread,count)
    for &t in threads do t=thread.create_and_start_with_data(&job,proc(data:rawptr) {
        j:=cast(^Job)data
        for {
            i:=sync.atomic_add(&j.next,1)
            if i>=len(j.rides) do return
            kind,start:=j.kinds[i/j.starts],i%j.starts
            w:physics.World
            check(physics.init(&w,{gravity={0,0,-9.8*M},metre=M,sub_steps=j.sub})==.None,"world")
            defer physics.destroy(&w)
            line,from,to:=lay(&w,kind,j.target,start)
            if strings.has_suffix(j.name,".json5") {
                k:=new(Plan_Ride)
                defer { bodies.destroy(&k.b); free(k) }
                body:=ready_plan(k,&w,j.name,kind,from,to,j.target,start,j.dt)
                j.rides[i]=judge(&body,&w,kind,line,from,to,j.stick,j.dt)
            } else {
                k:=new(Walker_Ride)
                defer free(k)
                machine:=ready(k,&w,j.name,start,j.dt)
                j.rides[i]=judge(&machine,&w,kind,line,from,to,j.stick,j.dt)
            }
            free_all(context.temp_allocator)
        }
    })
    for t in threads do thread.destroy(t)

    fmt.printf("%s, stick %v, run-up %.0f m, %d starts\n",job.name,job.stick,run_in(job.target),job.starts)
    fmt.println("section                through stuck fell before wide | metres | m/s   |  top  |  kW  | falls a km | ended at m")
    names:=NAMES
    all_metres,all_seconds:=0.0,0.0
    all_falls:=0
    for kind,i in kinds {
        ends:[5]int
        metres,seconds,joules,top,stop:=0.0,0.0,0.0,0.0,0.0
        where_:=strings.builder_make(context.temp_allocator)
        rides:=job.rides[i*job.starts:][:job.starts]
        for r in rides {
            ends[int(r.end)]+=1
            metres,seconds,joules=metres+r.metres,seconds+r.seconds,joules+r.joules
            top,stop=max(top,r.top),max(stop,r.stop)
            if r.end!=.Through && r.end!=.Before do fmt.sbprintf(&where_," %.0f",r.at)
        }
        fmt.printf("%-22s %6d %6d %4d %6d %4d | %6.0f | %5.2f | %5.2f | %4.1f | %10.0f |%s\n",names[kind],ends[0],ends[1],ends[2],ends[3],ends[4],metres,
            metres/max(seconds,1e-9),top,joules/max(seconds,1e-9)/1e3,1000*f64(ends[2])/max(metres,1),strings.to_string(where_))
        for r,start in rides {
            if r.end==.Before do fmt.printf("    run-up %d after %.2f s at %.2f m: %s\n",start+1,r.before_time,r.at,r.why)
        }
        if stop>0 do fmt.printf("%-22s it stops within %.1f m\n","",stop)
        all_metres,all_seconds,all_falls=all_metres+metres,all_seconds+seconds,all_falls+ends[2]
    }
    fmt.printf("%-22s %32s | %6.0f | %5.2f |       |      | %10.0f |\n","all of it","",all_metres,all_metres/max(all_seconds,1e-9),1000*f64(all_falls)/max(all_metres,1))
}
