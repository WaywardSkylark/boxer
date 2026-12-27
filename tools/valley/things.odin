// SPDX-License-Identifier: GPL-2.0-or-later
// What stands on the ground, as triangles with the light in the corners' colour.
package main

import "core:math"

Material :: enum { Ground, Wall, Trim, Metal, Light, Water, Sky, Clip }
Tint :: [3]f64

// One drawing surface for each material that has triangles.
Mesh :: [Material]struct { vertices:[dynamic]Vertex, indices:[dynamic]i32 }

SUN :: Point{0.45,0.36,0.82}
GREY :: Tint{0.75,0.73,0.7}
WOOD :: Tint{0.42,0.31,0.2}
IRON :: Tint{0.35,0.37,0.4}

// Cosine and sine of the corners of a hexagon and an octagon, as plain numbers.
SIX :: [6][2]f64{{1,0},{0.5,0.866},{-0.5,0.866},{-1,0},{-0.5,-0.866},{0.5,-0.866}}
ARCH :: [9][2]f64{{1,0},{0.924,0.383},{0.707,0.707},{0.383,0.924},{0,1},{-0.383,0.924},{-0.707,0.707},{-0.924,0.383},{-1,0}}

cross :: proc(a,b:Point)->Point { return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x} }
dot :: proc(a,b:Point)->f64 { return a.x*b.x+a.y*b.y+a.z*b.z }
unit :: proc(v:Point)->Point { return v/math.sqrt(dot(v,v)) }

vertex :: proc(p,n:Point,uv:[2]f64,tint:Tint)->(v:Vertex) {
    light:=0.7+0.9*max(0,dot(n,SUN))
    for x,i in p do v.xyz[i]=f32(rounded(x))
    for x,i in n do v.normal[i]=f32(math.floor(x*4096+0.5)/4096)
    for x,i in uv do v.st[i]=f32(math.floor(x*256+0.5)/256)
    // The renderer multiplies stored light by four.
    for x,i in tint do v.color[i]=u8(clamp(x*light*63.75+0.5,0,255))
    v.color[3]=255
    return
}

// A flat face, its corners counted against the clock as seen from outside.
face :: proc(m:^Mesh,kind:Material,points:[]Point,tint:Tint) {
    n:=cross(points[1]-points[0],points[2]-points[0])
    assert(dot(n,n)>0,"a face without area")
    n=unit(n)
    s:=&m[kind]
    first:=i32(len(s.vertices))
    for p in points {
        uv:[2]f64
        switch {
        case abs(n.z)>=abs(n.x) && abs(n.z)>=abs(n.y): uv={p.x,-p.y}
        case abs(n.x)>=abs(n.y): uv={p.y,-p.z}
        case: uv={p.x,-p.z}
        }
        append(&s.vertices,vertex(p,n,uv/128,tint))
    }
    // Quake III draws triangles that run with the clock.
    for i in 2..<i32(len(points)) do append(&s.indices,first,first+i,first+i-1)
}

box :: proc(m:^Mesh,kind:Material,lo,hi:Point,tint:Tint,bottom:=false,joined:=[2]bool{}) {
    a,b:=lo,hi
    if !joined[0] do face(m,kind,{{a.x,a.y,a.z},{b.x,a.y,a.z},{b.x,a.y,b.z},{a.x,a.y,b.z}},tint)
    if !joined[1] do face(m,kind,{{b.x,b.y,a.z},{a.x,b.y,a.z},{a.x,b.y,b.z},{b.x,b.y,b.z}},tint)
    face(m,kind,{{a.x,b.y,a.z},{a.x,a.y,a.z},{a.x,a.y,b.z},{a.x,b.y,b.z}},tint)
    face(m,kind,{{b.x,a.y,a.z},{b.x,b.y,a.z},{b.x,b.y,b.z},{b.x,a.y,b.z}},tint)
    face(m,kind,{{a.x,a.y,b.z},{b.x,a.y,b.z},{b.x,b.y,b.z},{a.x,b.y,b.z}},tint)
    if bottom do face(m,kind,{{a.x,b.y,a.z},{b.x,b.y,a.z},{b.x,a.y,a.z},{a.x,a.y,a.z}},tint)
}

// A six-sided ring between two heights. A radius of zero makes a point.
ring :: proc(m:^Mesh,kind:Material,at:Point,z0,r0,z1,r1:f64,tint:Tint,step:=1) {
    six:=SIX
    for i:=0;i<6;i+=step {
        a,b:=six[i],six[(i+step)%6]
        p:=at+{a.x*r0,a.y*r0,z0}
        q:=at+{b.x*r0,b.y*r0,z0}
        s:=at+{b.x*r1,b.y*r1,z1}
        t:=at+{a.x*r1,a.y*r1,z1}
        switch {
        case r1==0: face(m,kind,{p,q,s},tint)
        case r0==0: face(m,kind,{p,s,t},tint)
        case: face(m,kind,{p,q,s,t},tint)
        }
    }
}

KINDS :: 5
// Three trees, a post at the roadside and a lamp. Returns half the width and the height of the
// block to walk against.
model :: proc(m:^Mesh,kind:int,at:Point)->(half,height:f64) {
    switch kind {
    case 0: // Cedar
        ring(m,.Trim,at,-16,12,100,9,WOOD,2)
        for i in 0..<3 {
            z,r:=80+f64(i)*80,90-f64(i)*24
            ring(m,.Ground,at,z,0,z+1,r,{0.12,0.24,0.12})
            ring(m,.Ground,at,z+1,r,z+130,0,{0.17,0.36,0.17})
        }
        return 10,200
    case 1: // Broad tree
        ring(m,.Trim,at,-16,14,130,9,WOOD,2)
        ring(m,.Ground,at,100,0,130,70,{0.2,0.33,0.12})
        ring(m,.Ground,at,130,70,200,95,{0.27,0.45,0.16})
        ring(m,.Ground,at,200,95,270,60,{0.31,0.5,0.18})
        ring(m,.Ground,at,270,60,295,0,{0.33,0.53,0.2})
        return 11,140
    case 2: // Fruit tree
        ring(m,.Trim,at,-16,8,60,6,WOOD,2)
        ring(m,.Ground,at,48,0,75,50,{0.3,0.38,0.14})
        ring(m,.Ground,at,75,50,120,42,{0.38,0.48,0.18})
        ring(m,.Ground,at,120,42,140,0,{0.42,0.52,0.2})
        return 7,60
    case 3: // Post
        box(m,.Trim,at+{-5,-5,-16},at+{5,5,34},GREY)
        box(m,.Light,at+{-6,-6,34},at+{6,6,40},{1,0.75,0.4},true)
        return 6,40
    case: // Lamp
        box(m,.Metal,at+{-4,-4,-16},at+{4,4,150},IRON)
        box(m,.Metal,at+{-3,-44,150},at+{3,8,156},IRON,true)
        box(m,.Light,at+{-8,-46,138},at+{8,-26,150},{1,0.9,0.7},true)
        return 5,156
    }
}

Block :: struct {
    lo,hi:Point,
    slope:f64, // rise of a roof towards its middle line
    joined:[2]bool, // another block goes on at its low or high y: a foot on both must not feel the hidden faces between them
}

// Five kinds, all with the door towards +y. Returns what stops a walker.
house :: proc(m:^Mesh,kind:int,at:Point,wall,roof:Tint)->[2]Block {
    widths:=[KINDS]f64{288,240,320,208,272}
    depths:=[KINDS]f64{208,192,216,224,176}
    stories:=[KINDS]int{2,1,1,2,1}
    pitches:=[KINDS]f64{0.5,0.65,0.4,0.7,0.55}
    w,d,h:=widths[kind]/2,depths[kind]/2,f64(stories[kind])*96+12
    lo,hi:=at+{-w,-d,-64},at+{w,d,h}
    // Four walls, two gables, a roof with an edge that hangs over.
    box(m,.Wall,lo,hi,wall)
    top:=h+pitches[kind]*d
    for s in ([2]f64{-1,1}) {
        a,b,c:=at+{s*w,-s*d,h},at+{s*w,s*d,h},at+{s*w,0,top}
        face(m,.Wall,{a,b,c},wall)
    }
    e,g:=d+20,w+16
    low:=top-pitches[kind]*e
    for s in ([2]f64{-1,1}) {
        a,b:=at+{-s*g,s*e,low+8},at+{s*g,s*e,low+8}
        c,f:=at+{s*g,0,top+8},at+{-s*g,0,top+8}
        face(m,.Metal,{b,a,f,c},roof)
        under:=Point{0,0,-8}
        face(m,.Trim,{a+under,b+under,c+under,f+under},WOOD)
        face(m,.Trim,{b+under,a+under,a,b},WOOD)
        face(m,.Trim,{a+under,f+under,f,a},WOOD)
        face(m,.Trim,{c+under,b+under,b,c},WOOD)
    }
    box(m,.Trim,at+{-24,d,-64},at+{24,d+4,72},WOOD)
    for floor in 0..<stories[kind] {
        z:=f64(floor)*96+36
        for x in ([2]f64{-w*0.62,w*0.62}) {
            box(m,.Light,at+{x-18,d,z},at+{x+18,d+3,z+40},{0.75,0.8,0.85})
        }
        side:=at+{w,0,z}
        face(m,.Light,{side+{1,-20,0},side+{1,20,0},side+{1,20,40},side+{1,-20,40}},{0.75,0.8,0.85})
    }
    box(m,.Wall,at+{-w*0.5-12,-d*0.4-12,h},at+{-w*0.5+12,-d*0.4+12,top+28},GREY)
    return {{lo=lo,hi=hi},{lo=at+{-g,-e,low},hi=at+{g,e,top+8},slope=pitches[kind]}}
}

RADIUS :: 160.0 // of the arches
DECK :: 24.0 // thickness
ARCH_HEIGHT :: RADIUS+28-DECK // from the top of a pier to the deck

// Water crosses the valley level, on piers of 2 m with round arches between them. The road runs
// under the middle of one arch.
aqueduct :: proc(l:^Land,m:^[dynamic]Placed,blocks:^[dynamic]Block) {
    PITCH,PIER,HALF :: 384.0,64.0,40.0
    x:=rounded(-0.75*l.half)
    y0:=rounded(middle(l,x)+700-PITCH/2)
    deck:=rounded(-x*0.01+480)
    from,to:=y0,y0
    for from-PITCH> -l.half+PITCH && ground(l,x,from)<deck do from-=PITCH
    for to+PITCH<l.half-PITCH && ground(l,x,to)<deck do to+=PITCH
    arch:=ARCH
    for y:=from;y<=to;y+=PITCH {
        append(m,Placed{at={x,y,0}})
        mesh:=&m[len(m)-1].mesh
        low:=ground(l,x,y)-48
        spring:=deck-DECK-ARCH_HEIGHT
        if low<spring {
            box(mesh,.Wall,{x-HALF,y-PIER/2,low},{x+HALF,y+PIER/2,spring},GREY)
            append(blocks,Block{lo={x-HALF,y-PIER/2,low},hi={x+HALF,y+PIER/2,spring}})
        }
        // The deck above, walls of its channel, and the filling beside the arch.
        append(blocks,Block{lo={x-HALF,y-PITCH/2,deck-DECK},hi={x+HALF,y+PITCH/2,deck},joined={y>from,y+PITCH<=to}})
        box(mesh,.Wall,{x-HALF,y-PITCH/2,deck-DECK},{x+HALF,y+PITCH/2,deck},GREY,true)
        for side in ([2]f64{-1,1}) {
            box(mesh,.Wall,{x+side*(HALF-5)-5,y-PITCH/2,deck},{x+side*(HALF-5)+5,y+PITCH/2,deck+28},GREY)
        }
        if y+PITCH>to do continue
        c:=Point{x,y+PITCH/2,spring}
        for i in 0..<8 {
            a,b:=arch[i]*RADIUS,arch[i+1]*RADIUS
            p,q:=c+{0,a.x,a.y},c+{0,b.x,b.y}
            back,front:=Point{-HALF,0,0},Point{HALF,0,0}
            face(mesh,.Wall,{p+back,p+front,q+front,q+back},GREY)
            face(mesh,.Wall,{q+front,p+front,{x+HALF,p.y,deck-DECK},{x+HALF,q.y,deck-DECK}},GREY)
            face(mesh,.Wall,{p+back,q+back,{x-HALF,q.y,deck-DECK},{x-HALF,p.y,deck-DECK}},GREY)
        }
    }
}

mast :: proc(m:^Mesh,at:Point)->Block {
    ring(m,.Metal,at,-32,40,480,24,IRON)
    ring(m,.Metal,at,480,24,960,6,IRON)
    ring(m,.Metal,at,960,6,1040,0,{0.8,0.2,0.15})
    for i in 0..<3 {
        z,r:=420+f64(i)*180,150-f64(i)*30
        box(m,.Metal,at+{-r,-6,z},at+{r,6,z+12},IRON,true)
        box(m,.Metal,at+{-6,-r,z},at+{6,r,z+12},IRON,true)
    }
    return {lo=at+{-34,-34,-32},hi=at+{34,34,960}}
}
