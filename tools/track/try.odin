// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "../../src/bodies"
import "../../src/lib/physics"

// The first thing to ask of a new body: does it stand, does it walk, and what is too weak.

how_it_fell :: proc(trunk:bodies.Drawn,tall:f64)->string {
    if trunk.turn[2,2]<0.4 do return "it tipped over"
    if trunk.middle.z<0.46*tall do return "it sank down"
    return "its trunk or a hip touched the ground"
}

TRY_HZ :: 240
STANDS :: 2.0 // seconds before it walks
PICTURES,APART :: 8,0.15 // of the strip, and seconds between them

Used :: struct { // of one joint's axis, all legs that have it together, in parts of its strength
    name:string,
    stands,walks:struct{sum,most:f64,count:int}, // while its foot carries
    swings:f64, // the most in the air
}
Trial :: struct {
    problem:string,
    fell:string, // how. Empty: it is still up
    at:f64, // seconds, when it fell or the end. It walks from STANDS on
    high,planned,leans:f64, // the trunk's middle over the ground and its lean, after standing
    feet:[]struct{name:string,push:f64}, // newton, the mean of the last second of standing
    speed,way,beside,watts:f64, // speed: the last second. The others since it was asked to walk
    used:[dynamic]Used,
    weak:struct{name:string,at,gave,asked,missed:f64}, // what first gave less than 9 tenths of what was asked for 20 ms on end; asked in parts of its strength, 0 for the source.
        // missed: the part of the whole body's push that the other joints and legs couldn't make up for
    pictures:[dynamic][]bodies.Drawn, // every 1/60 s
}

// All it gives lives in the temporary allocator.
try_body :: proc(b:^bodies.Body,speed,seconds:f64)->(r:Trial) {
    context.allocator=context.temp_allocator
    w:physics.World
    check(physics.init(&w,{gravity={0,0,-9.8*M},metre=M,sub_steps=2})==.None,"world")
    defer physics.destroy(&w)
    half:=f32(speed*seconds+30)*M
    ground:=[?]physics.Shape{{solid=physics.Box{{half,half,M}},place={at={0,0,-M},turn=1},friction=DRY}}
    _,err:=physics.create(&w,{number=1,kind=.Fixed,place=physics.HERE,shapes=ground[:]})
    check(err==.None,"ground",err)
    m:bodies.Mover
    if p:=bodies.start(&m,&w,b,FIRST,{},M);p.text!="" { r.problem=p.text; return }
    m.grip=DRY
    r.feet=make(type_of(r.feet),len(m.legs))
    for &l,i in m.legs do r.feet[i].name=b.bones[l.bones[l.links-1]].name
    // The axes of a joint come in the order sideways, turn, forward.
    names:=make([][bodies.TURNS]int,len(m.legs))
    for &l,i in m.legs do for k in 0..<l.count {
        bone:=b.bones[l.bones[l.turns[k].link]]
        before:=0
        for j in 0..<k do if l.turns[j].link==l.turns[k].link do before+=1
        name:=b.plan.parts[bone.part].joint.name
        for axis in bone.free {
            if before==0 && axis!=.forward do name=fmt.tprintf("%s.%v",name,axis)
            before-=1
        }
        names[i][k]=-1
        for u,j in r.used do if u.name==name do names[i][k]=j
        if names[i][k]<0 { names[i][k]=len(r.used); append(&r.used,Used{name=name}) }
    }
    even:=make([][bodies.TURNS]f64,len(m.legs)) // of about 20 ms: a single step's knock says little
    short:=make([]int,len(m.legs))
    dt:=1.0/f64(TRY_HZ)
    walks_from:=int(STANDS*TRY_HZ)
    all:=walks_from+(int(seconds*TRY_HZ) if speed>0 else 0)
    began:bodies.Seen
    lately:[TRY_HZ]f64 // where it was
    for n in 0..<all {
        walks:=n>=walks_from
        if n==walks_from do began=bodies.seen(&m,&w,M)
        weakest:=m.weakest
        bodies.step(&m,&w,b,{speed={speed if walks else 0,0}},dt,M)
        if physics.step(&w,f32(dt))!=.None { r.problem="the world broke"; return }
        bodies.after(&m,&w,M)
        now:=bodies.seen(&m,&w,M)
        r.at=f64(n+1)*dt
        if n%4==0 || m.fallen {
            drawn:=make([]bodies.Drawn,len(b.bones))
            bodies.bones_now(&m,&w,b,drawn,M)
            append(&r.pictures,drawn)
        }
        for &foot,i in m.feet {
            l:=&m.legs[i]
            if !walks && n>=walks_from-TRY_HZ do r.feet[i].push+=foot.push.z/TRY_HZ
            worst,part,gave:=-1,0.0,foot.weak
            for k in 0..<l.count {
                turns:=l.springs[k].stiff*(l.springs[k].rest-foot.angles[k])
                for p,j in l.pulls[:l.drives] do turns+=p.levers[k]*foot.held[j]
                uses:=abs(turns)/max(l.strong[k][1 if turns>0 else 0],1e-9)
                u:=&r.used[names[i][k]]
                if !foot.stands { u.swings=max(u.swings,min(uses,1)); even[i][k]=0; continue }
                // The whole leg gives only as much as its weakest joint can: what was asked is that much more.
                if foot.weak>0.01 do uses/=foot.weak
                // And what the load was shared around: what was wanted of it before.
                if foot.lacks[k]>0 {
                    uses=max(uses,abs(foot.wants[k])/max(l.strong[k][1 if foot.wants[k]>0 else 0],1e-9))
                    gave=min(gave,1-foot.lacks[k])
                }
                if m.weakest[k]>weakest[k] && uses>part do worst,part=k,uses
                even[i][k]+=(uses-even[i][k])*0.2
                of:=&u.walks if walks else &u.stands
                of.sum,of.most,of.count=of.sum+uses,max(of.most,even[i][k]),of.count+1
            }
            short[i]=short[i]+1 if foot.stands && gave<0.9 else 0
            if short[i]==5 && r.weak.name=="" {
                r.weak={"the source's power",r.at,gave,part,m.missed}
                if worst>=0 do r.weak.name=fmt.tprintf("%s of %s",r.used[names[i][worst]].name,r.feet[i].name)
            }
        }
        if n==walks_from-1 {
            r.high,r.planned=r.pictures[len(r.pictures)-1][0].middle.z,m.tall
            r.leans=math.to_degrees(math.acos(clamp(r.pictures[len(r.pictures)-1][0].turn[2,2],-1,1)))
        }
        if walks {
            i:=n-walks_from
            r.way,r.beside=now.at.x-began.at.x,now.at.y-began.at.y
            r.watts=(began.stored-now.stored)/(f64(i+1)*dt)
            r.speed=(now.at.x-(lately[i%TRY_HZ] if i>=TRY_HZ else began.at.x))/(f64(min(i+1,TRY_HZ))*dt)
            lately[i%TRY_HZ]=now.at.x
        }
        if m.fallen {
            trunk:=r.pictures[len(r.pictures)-1][0]
            r.fell=how_it_fell(trunk,m.tall)
            return
        }
    }
    return
}

tell :: proc(o:^strings.Builder,b:^bodies.Body,r:^Trial,speed:f64) {
    if r.problem!="" { fmt.sbprintfln(o,"It can't be tried: %s",r.problem); return }
    walked:=r.at-STANDS
    if r.fell!="" && walked<=0 do fmt.sbprintfln(o,"Stands: NO, falls after %.1f s: %s.",r.at,r.fell)
    else {
        fmt.sbprintfln(o,"Stands: yes, %.0f s. The trunk's middle is %.2f m up (planned %.2f) and leans %.1f degrees.",STANDS,r.high,r.planned,r.leans)
        fmt.sbprint(o,"Weight on each foot:")
        for f,i in r.feet do fmt.sbprintf(o,"%s %s %.0f kg (%.0f %%)","," if i>0 else "",f.name,f.push/9.8,100*f.push/(b.plan.mass*9.8))
        fmt.sbprintln(o)
        if speed>0 {
            if r.fell!="" do fmt.sbprintf(o,"Walks: NO, asked for %.1f m/s it falls after %.1f s: %s.",speed,walked,r.fell)
            else do fmt.sbprintf(o,"Walks: %s, asked for %.1f m/s it stays up for %.0f s.","yes" if r.speed>0.9*speed else "too slowly",speed,walked)
            fmt.sbprintfln(o," Speed in the last second %.2f m/s; %.1f m on, %.1f m to the side, %.2f kW.",r.speed,r.way,abs(r.beside),r.watts/1e3)
        }
    }
    fmt.sbprintln(o,"\nHow much of its strength each joint is asked for, in %. Above 100 it can't.")
    fmt.sbprintfln(o,"%-22s | standing | walking, mean   most | in the air, most","joint")
    for u in r.used {
        mean :: proc(sum:f64,count:int)->f64 { return 100*sum/f64(max(count,1)) }
        fmt.sbprintfln(o,"%-22s | %8.0f | %13.0f %6.0f | %16.0f",u.name,mean(u.stands.sum,u.stands.count),mean(u.walks.sum,u.walks.count),100*u.walks.most,100*u.swings)
    }
    if r.weak.name=="" { fmt.sbprintln(o,"Gives out first: nothing, every leg gave what was asked."); return }
    when_:=fmt.tprintf("%.1f s after it began to walk",r.weak.at-STANDS) if r.weak.at>STANDS else fmt.tprintf("%.1f s after it was set down",r.weak.at)
    why:="no power left for it" if r.weak.asked==0 else fmt.tprintf("too weak, asked for %.0f %% of its strength",100*r.weak.asked) if r.weak.asked>1 else "strong enough, but not that fast: more speed, or a shorter lever"
    fmt.sbprintfln(o,"Gives out first: %s, %s: %s. It gave %.0f %% of that, and the body missed %.0f %% of its push.%s",r.weak.name,when_,why,100*r.weak.gave,100*r.weak.missed," It coped." if r.fell=="" else "")
}

// ---- Drawings: metres to the right and up, the ground at 0

NEAR,FAR,MIDDLE :: "#2b5c8a","#a9c3dc","#8a8f98"

// `across` is the axis that goes to the right: 0 from the right side, 1 from the front.
draw_bones :: proc(o:^strings.Builder,b:^bodies.Body,drawn:[]bodies.Drawn,across:int,right,up,scale:f64) {
    at :: proc(p:[3]f64,across:int,right,up,scale:f64)->[2]f64 { return {right+p[across]*scale,up-p.z*scale} }
    // From the right side the left legs are behind.
    for pass in 0..<3 do for bone,i in b.bones {
        side:=2 if bone.mirrored else 0 if bone.root.y>1e-6 else 1
        if side!=pass do continue
        colours:=[3]string{FAR,MIDDLE,NEAR}
        colour:=colours[side]
        d:=drawn[i]
        if bone.thick>0 {
            a,z:=at(d.root,across,right,up,scale),at(d.end,across,right,up,scale)
            fmt.sbprintfln(o,`<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" stroke-width="%.1f" stroke-linecap="round" stroke-opacity="0.9"/>`,a.x,a.y,z.x,z.y,colour,max(bone.thick*scale,2))
            continue
        }
        corners:[8][2]f64
        for &c,k in corners {
            sign:=[3]f64{k&1==0?-1:1,k&2==0?-1:1,k&4==0?-1:1}
            c=at(d.middle+d.turn*(bone.frame*(bone.half*sign)),across,right,up,scale)
        }
        fmt.sbprintf(o,`<polygon fill="%s" fill-opacity="0.9" points="`,colour)
        hull:[17][2]f64
        for p in hull[:around_all(corners,&hull)] do fmt.sbprintf(o,"%.1f,%.1f ",p.x,p.y)
        fmt.sbprintln(o,`"/>`)
    }
}

// The corners of the smallest outline around the points, in order.
around_all :: proc(points:[8][2]f64,hull:^[17][2]f64)->(n:int) {
    p:=points
    for i in 1..<len(p) do for j:=i;j>0 && (p[j].x<p[j-1].x || p[j].x==p[j-1].x && p[j].y<p[j-1].y);j-=1 do p[j],p[j-1]=p[j-1],p[j]
    add :: proc(hull:^[17][2]f64,n:^int,from:int,q:[2]f64) {
        for n^>=from+2 && linalg.cross(hull[n^-1]-hull[n^-2],q-hull[n^-2])<=0 do n^-=1
        hull[n^]=q
        n^+=1
    }
    for q in p do add(hull,&n,0,q)
    from:=n-1
    #reverse for q in p[:7] do add(hull,&n,from,q)
    return n-1
}

// How far the drawing goes to each side of the trunk's middle, and up.
size_of_drawn :: proc(b:^bodies.Body,drawn:[]bodies.Drawn,across:int)->(side,top:f64) {
    for d,i in drawn {
        thick:=max(b.bones[i].thick/2,linalg.length(b.bones[i].half))
        for p in ([]bodies.V3{d.root,d.end}) do side,top=max(side,abs(p[across]-drawn[0].middle[across])+thick),max(top,p.z+thick)
    }
    return
}

svg_begin :: proc(o:^strings.Builder,wide,high:f64) {
    fmt.sbprintfln(o,`<svg xmlns="http://www.w3.org/2000/svg" width="%.0f" height="%.0f" viewBox="0 0 %.0f %.0f" font-family="sans-serif" font-size="12" fill="#222">`,wide,high,wide,high)
    fmt.sbprintfln(o,`<rect width="%.0f" height="%.0f" fill="#fff"/>`,wide,high)
}

// As it is written in the file, from its right side and from the front.
draw_plan :: proc(b:^bodies.Body)->string {
    o:=strings.builder_make(context.temp_allocator)
    drawn:=make([]bodies.Drawn,len(b.bones),context.temp_allocator)
    low:=0.0
    for bone in b.bones { low=min(low,bone.end.z,bone.root.z); for t in bone.touches do low=min(low,t.z) }
    for bone,i in b.bones do drawn[i]={bone.root-{0,0,low},bone.end-{0,0,low},bone.middle-{0,0,low},1}
    side,top:=size_of_drawn(b,drawn,0)
    front,_:=size_of_drawn(b,drawn,1)
    scale:=min(360/top,900/(2*side+2*front))
    up:=40+top*scale
    LABELS :: 130.0
    middles:=[2]f64{30+side*scale,30+2*side*scale+LABELS+front*scale}
    wide:=middles[1]+front*scale+30
    svg_begin(&o,max(wide,360),up+50)
    fmt.sbprintfln(&o,`<text x="12" y="20" font-size="15">%s, %.0f kg</text>`,b.plan.name,b.plan.mass)
    fmt.sbprintfln(&o,`<line x1="0" x2="%.0f" y1="%.1f" y2="%.1f" stroke="#999"/>`,max(wide,360),up,up)
    for middle,across in middles {
        draw_bones(&o,b,drawn,across,middle,up,scale)
        for bone in b.bones do for t in bone.touches do fmt.sbprintfln(&o,`<circle cx="%.1f" cy="%.1f" r="3" fill="#c0392b"/>`,middle+t[across]*scale,up-(t.z-low)*scale)
        fmt.sbprintfln(&o,`<text x="%.1f" y="%.1f" text-anchor="middle">%s</text>`,middle,up+20,"from its right, it looks to the right" if across==0 else "from the front")
    }
    // Each joint's name once, beside the side view, the highest first; a line leads to it.
    Label :: struct { name:string, at:[2]f64 }
    labels:=make([dynamic]Label,context.temp_allocator)
    for part,number in b.plan.parts do if part.joint.name!="" {
        #reverse for bone in b.bones do if bone.part==number {
            append(&labels,Label{part.joint.name,{middles[0]+bone.root.x*scale,up-(bone.root.z-low)*scale}})
            break
        }
    }
    slice.sort_by(labels[:],proc(a,b:Label)->bool { return a.at.y<b.at.y })
    last:=0.0
    for l in labels {
        last=max(l.at.y+4,last+14)
        beside:=middles[0]+side*scale+6
        fmt.sbprintfln(&o,`<circle cx="%.1f" cy="%.1f" r="3" fill="#e67e22"/><line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="#e67e22" stroke-width="0.7"/><text x="%.1f" y="%.1f">%s</text>`,
            l.at.x,l.at.y,l.at.x,l.at.y,beside,last-4,beside+4,last,l.name)
    }
    fmt.sbprintfln(&o,`<line x1="12" x2="%.1f" y1="%.1f" y2="%.1f" stroke="#222" stroke-width="2"/><text x="12" y="%.1f">%s</text>`,12+scale*(1 if top>0.8 else 0.1),up+34,up+34,up+48,"1 m" if top>0.8 else "10 cm")
    fmt.sbprintln(&o,"</svg>")
    return strings.to_string(o)
}

// The last of what it did, from its right side: when it fell, the fall.
draw_strip :: proc(b:^bodies.Body,r:^Trial)->string {
    o:=strings.builder_make(context.temp_allocator)
    each:=int(math.round(f64(APART*60)))
    count:=min(PICTURES,(len(r.pictures)-1)/each+1)
    side,top:=0.0,0.0
    for k in 0..<count {
        s,t:=size_of_drawn(b,r.pictures[len(r.pictures)-1-k*each],0)
        side,top=max(side,s),max(top,t)
    }
    scale:=min(200/top,110/side)
    cell,up:=2*side*scale+10,30+top*scale
    svg_begin(&o,cell*f64(count),up+24)
    fmt.sbprintfln(&o,`<line x1="0" x2="%.0f" y1="%.1f" y2="%.1f" stroke="#999"/>`,cell*f64(count),up,up)
    for k in 0..<count {
        back:=(count-1-k)*each
        drawn:=r.pictures[len(r.pictures)-1-back]
        middle:=cell*(f64(k)+0.5)
        draw_bones(&o,b,drawn,0,middle-drawn[0].middle.x*scale,up,scale)
        fmt.sbprintfln(&o,`<text x="%.1f" y="%.1f" text-anchor="middle">%.2f s</text>`,middle,up+17,r.at-f64(back)/60)
    }
    fmt.sbprintfln(&o,`<text x="8" y="18">%s, %s</text>`,b.plan.name,r.fell if r.fell!="" else "still up")
    fmt.sbprintln(&o,"</svg>")
    return strings.to_string(o)
}

run_try :: proc(args:[]string) {
    USAGE :: "usage: track try FILE.json5 [speed=0] [seconds=5]"
    check(len(args)>0 && strings.has_suffix(args[0],".json5"),USAGE)
    speed,seconds:=0.0,5.0
    for s in args[1:] {
        name,_,value:=strings.partition(s,"=")
        v,ok:=strconv.parse_f64(value)
        check(ok,USAGE)
        switch name {
        case "speed": speed=v
        case "seconds": seconds=v
        case: check(false,USAGE)
        }
    }
    check(speed>=0 && speed<=80 && seconds>=1 && seconds<=60,"speed 0 to 80 m/s, seconds 1 to 60")
    text,err:=os.read_entire_file(args[0],context.temp_allocator)
    check(err==nil,"can't read",args[0],err)
    b:bodies.Body
    defer bodies.destroy(&b)
    if p:=bodies.read(&b,text);p.text!="" { fmt.println("The file isn't right yet:",p.text); os.exit(1) }

    r:=try_body(&b,speed,seconds)
    o:=strings.builder_make(context.temp_allocator)
    fmt.sbprintfln(&o,"%s, %.0f kg, %d legs",b.plan.name,b.plan.mass,len(r.feet))
    tell(&o,&b,&r,speed)
    fmt.print(strings.to_string(o))

    if !os.exists("build") do check(os.make_directory("build")==nil,"can't make the folder build")
    slash:=strings.last_index_any(args[0],`/\`)
    save :: proc(name,what,svg:string) {
        file:=fmt.tprintf("build/%s-%s.svg",name,what)
        check(os.write_entire_file(file,transmute([]u8)svg)==nil,"can't write",file)
        fmt.println("Drawn:",file)
    }
    name:=strings.trim_suffix(args[0][slash+1:],".json5")
    save(name,"plan",draw_plan(&b))
    if len(r.pictures)>0 do save(name,"walk" if speed>0 else "stand",draw_strip(&b,&r))
}
