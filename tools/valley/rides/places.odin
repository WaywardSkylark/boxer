// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "../../../src/lib/cells"
import "../../../src/lib/physics"
import "../../../src/things"

// Where to walk. Only the ground decides, never the machine, so two versions of it get the same ways. No sine here, because
// two computers can have different ones.

M :: things.METRE
SPACING :: 0.25 // metres from one point of a way to the next
LENGTH :: 90 // metres, more than 40 seconds at 2 m/s
EDGE :: 0.04 // metres of height that the slope doesn't explain
MOST_EDGE :: 0.25 // a rider goes round anything higher

Kind :: enum { Street, Road, Meadow, Slope, Edge, Forest, Gravel, Wet }
Manner :: enum { Stops, Bends, Walks }
MOST_TILT :: [Kind]f64{.Street=6,.Road=12,.Meadow=6,.Slope=17,.Edge=15,.Forest=12,.Gravel=12,.Wet=8} // degrees
SLOPES :: [?]f64{6,8,10,12,14,17} // five sorts of slopes by their steepest place, so that it shows where falling begins
GRIP :: [Kind]f32{.Street=0.8,.Road=0.8,.Meadow=0.8,.Slope=0.8,.Edge=0.8,.Forest=0.8,.Gravel=0.25,.Wet=0.17}

Place :: struct {
    kind:Kind,
    manner:Manner,
    from,ahead:[2]f64, // metres, and where it goes first
    left:bool, // the first bend
}

Ground :: struct { z:f64, normal:[3]f64 }
// The ground there, through whatever stands or walks on it.
under :: proc(w:^physics.World,x,y,from:f64)->(g:Ground,ok:bool) {
    z:=f32(from*M)
    for _ in 0..<12 {
        hit,met:=physics.ray(w,{f32(x*M),f32(y*M),z},{0,0,-400*M})
        if !met do return
        if hit.triangle>=0 do return {f64(hit.at.z)/M,{f64(hit.normal.x),f64(hit.normal.y),f64(hit.normal.z)}},true
        z=hit.at.z-0.02*M
    }
    return
}
tilt_of :: proc(n:[3]f64)->f64 { return math.to_degrees(math.acos(clamp(n.z,-1,1))) }
// How much higher b is than a, beyond what the slopes there explain.
edge_between :: proc(a,b:Ground,far:f64)->f64 {
    steep :: proc(n:[3]f64)->f64 { return linalg.length(n.xy)/max(n.z,0.1) }
    rise:=b.z-a.z
    return math.copy_sign(max(abs(rise)-far*max(steep(a.normal),steep(b.normal)),0),rise)
}

random :: proc(state:^u64)->f64 {
    state^+=0x9e3779b97f4a7c15
    z:=state^
    z=(z~(z>>30))*0xbf58476d1ce4e5b9
    z=(z~(z>>27))*0x94d049bb133111eb
    return f64((z~(z>>31))>>11)/f64(1<<53)
}
direction :: proc(state:^u64)->[2]f64 {
    for {
        d:=[2]f64{random(state)*2-1,random(state)*2-1}
        if l:=linalg.length(d);l>0.1 && l<1 do return d/l
    }
}

// 6 m ahead, then quarter circles of 10 m, left and right by turns. In a street and on a road only as wide as it is.
bends :: proc(from,ahead:[2]f64,narrow,left:bool,out:^[LENGTH*4][2]f64) {
    RADIUS :: 10.0
    t:=SPACING/RADIUS/2
    cos,sin:=(1-t*t)/(1+t*t),2*t/(1+t*t)
    full:=narrow ? 14 : 63 // points of an arc
    at,d:=from,ahead
    side:f64=left ? 1 : -1
    n:=narrow ? full/2 : full // to one side of the middle, then across it
    for &p,i in out {
        p=at
        if i>=24 {
            if n==0 { n=full; side= -side }
            n-=1
            d={d.x*cos-side*d.y*sin,side*d.x*sin+d.y*cos}
        }
        at+=d*SPACING
    }
}

points_of :: proc(p:Place)->(points:[LENGTH*4][2]f64) {
    ahead:=linalg.normalize(p.ahead)
    if p.manner==.Bends { bends(p.from,ahead,p.kind==.Street || p.kind==.Road,p.left,&points) }
    else do for &q,i in points do q=p.from+ahead*(f64(i)*SPACING)
    return
}

Map :: struct {
    world:things.World, // all of it, nothing moves
    path:[dynamic][2]f64, // the road's corners
    street:[2]f64, // the west end of one, the others are 16 m apart
    trees:[dynamic][2]f64,
}

// Looks for as many of each kind. Slow, so what it finds is kept in places.txt.
find_places :: proc(m:^Map,half:f64,each:int)->(list:[dynamic]Place) {
    w:=&m.world.bodies
    for kind in Kind {
        state:=u64(0x2612+int(kind))
        found:=0
        for tries:=0;found<each;tries+=1 {
            check(tries<1000000,"too few places",kind,found)
            p:=Place{kind=kind,manner=Manner(found%len(Manner))}
            #partial switch kind {
            case .Street:
                p.from=m.street+{4+random(&state)*160,math.floor(random(&state)*10-5)*16}
                p.ahead={random(&state)<0.5 ? 1 : -1,0}
            case .Road:
                i:=1+int(random(&state)*f64(len(m.path)-1))
                a,b:=m.path[i-1],m.path[i]
                p.from=a+(b-a)*random(&state)
                p.ahead=linalg.normalize(b-a)*(random(&state)<0.5 ? 1 : -1)
            case .Edge:
                // The fronts of terraces are mostly over a metre high. Their ends, on lines 4 m apart, run out into the slope: where one is low, 10 m on.
                x,y:=math.floor((random(&state)*2-1)*(half/4-6))*4,(random(&state)*2-1)*(half-20)
                p.ahead=direction(&state)
                a,_:=under(w,x-0.05,y,390)
                b,_:=under(w,x+0.05,y,390)
                if e:=abs(edge_between(a,b,0.1));e<EDGE || e>MOST_EDGE do continue
                p.from=[2]f64{x,y}-p.ahead*10
            case:
                p.from={random(&state)*2-1,random(&state)*2-1}*(half-8)
                p.ahead=direction(&state)
            }
            p.left=random(&state)<0.5
            // As it will be read from the list.
            for &v in p.from do v=math.floor(v*100+0.5)/100
            for &v in p.ahead do v=math.floor(v*1000+0.5)/1000

            way,steepest,edge:=walkable(w,p)
            if len(way)==0 do continue
            near:=0
            for t in m.trees do for i:=0;i<len(way);i+=16 do if linalg.length(t-way[i].xy)<8 { near+=1; break }
            ok:=true
            #partial switch kind {
            case .Meadow: ok=edge<=EDGE && near<4
            case .Slope:
                sort:=found/5%5 // the short choice gets one of each
                slopes:=SLOPES
                ok=edge<=EDGE && steepest>=slopes[sort] && steepest<slopes[sort+1]
            case .Gravel,.Wet: ok=edge<=EDGE
            case .Edge: ok=edge>EDGE
            case .Forest: ok=near>=8
            }
            if !ok do continue
            append(&list,p)
            found+=1
            if found==each do fmt.eprintln(kind,tries+1,"tries")
        }
    }
    return
}

// The way on the ground, as far as a rider would take it: nothing in it as wide and high as the machine, not too steep, and no
// edge that is too high, in the middle or under a foot. `edge` is the highest. Empty when that isn't far enough. Temporary.
walkable :: proc(w:^physics.World,p:Place)->(way:[][3]f64,steepest,edge:f64) {
    BESIDE :: 0.45 // metres, the outside of a foot
    LEAST :: 60 // metres
    LEAST_EDGE :: 25
    @(thread_local) kept:[LENGTH*4][3]f64
    limits:=MOST_TILT
    last:Ground
    n:=0
    points:=points_of(p)
    for q,i in points {
        g:=under(w,q.x,q.y,i==0 ? 390 : last.z+1) or_break
        tilt:=tilt_of(g.normal)
        if tilt>limits[p.kind] do break
        e:=i==0 ? 0 : abs(edge_between(last,g,SPACING))
        if e>MOST_EDGE do break
        found:[1]physics.Handle
        // Room for its nose and tail, whichever way it looks.
        if i==0 && physics.overlap(w,physics.Box{{1.6*M,1.6*M,0.6*M}},{{f32(q.x),f32(q.y),f32(g.z+1.7)}*M,1},found[:])>0 do break
        if i%2==0 {
            if physics.overlap(w,physics.Box{{0.5*M,0.5*M,0.6*M}},{{f32(q.x),f32(q.y),f32(g.z+1.1)}*M,1},found[:])>0 do break
        }
        d:=linalg.normalize(points[min(i+1,len(points)-1)]-points[min(i,len(points)-2)])
        for s in ([2]f64{-BESIDE,BESIDE}) {
            foot,there:=under(w,q.x-d.y*s,q.y+d.x*s,g.z+1)
            e=max(e,there ? abs(edge_between(g,foot,BESIDE)) : max(f64))
        }
        if e>MOST_EDGE do break
        steepest,edge=max(steepest,tilt),max(edge,e)
        kept[i]={q.x,q.y,g.z}
        last=g
        n+=1
    }
    if f64(n)*SPACING<(p.kind==.Edge ? LEAST_EDGE : LEAST) do return nil,0,0
    return kept[:n],steepest,edge
}

// The cells a place needs, with 12 m around the way.
cells_of :: proc(p:Place,size:f64,from,count:int)->(low,high:cells.Cell) {
    points:=points_of(p)
    lo,hi:=points[0],points[0]
    for q in points do lo,hi=linalg.min(lo,q),linalg.max(hi,q)
    cell :: proc(v,size:f64,from,count:int)->i32 { return i32(clamp(int(math.floor(v/size)),from,from+count-1)) }
    return {cell(lo.x-12,size,from,count),cell(lo.y-12,size,from,count)},{cell(hi.x+12,size,from,count),cell(hi.y+12,size,from,count)}
}
