// SPDX-License-Identifier: GPL-2.0-or-later
// The ground: heights on a square grid, the road, the stream and the terraces.
// Everything is rounded to 1/8 unit, and nothing here uses a sine, so every computer gets the same.
package main

import "core:math"
import "../../src/lib/procedural"

CELL :: 128.0 // 4 m
BLOCK :: 8 // cells along one side of a drawing block, 32 m
FLOOR :: 1280.0 // half the width of the valley floor
BAND :: 4 // cells from one village street to the next
HOUSE :: 3 // cells along the street for one house

Point :: [3]f64

Path_Point :: struct { pos:Point, along:f64 }

Land :: struct {
    n:int, // cells along one side
    half,seed:f64,
    height:[]f64, // (n+1)^2 corners
    road:[]f64, // distance from each corner to the road
    path:[dynamic]Path_Point,
    // For each cell: 0 plain ground, otherwise how many cells share one step.
    steps:[]u8,
    village:[4]int, // first and last cell, x then y
    hill:Point,
    hill_radius:f64,
}

rounded :: proc(v:f64)->f64 { return math.floor(v*8+0.5)/8 }

random :: proc(state:^u64)->f64 {
    state^+=0x9e3779b97f4a7c15
    z:=state^
    z=(z~(z>>30))*0xbf58476d1ce4e5b9
    z=(z~(z>>27))*0x94d049bb133111eb
    return f64((z~(z>>31))>>11)/f64(1<<53)
}

corner :: proc(l:^Land,i,j:int)->int { return j*(l.n+1)+i }

// The middle of the valley, where the stream runs.
middle :: proc(l:^Land,x:f64)->f64 {
    return (procedural.noise2(x/6400,0.5,l.seed)-0.5)*1600
}

natural :: proc(l:^Land,x,y:f64)->f64 {
    v:=abs(y-middle(l,x))
    d:=max(0,v-FLOOR)
    z:= -x*0.01+0.3*d*d/(d+800)
    z+=(procedural.noise2(x/3200,y/3200,l.seed+1)-0.5)*300*min(d/1600,1)
    z+=(procedural.noise2(x/700,y/700,l.seed+2)-0.5)*40*min(d/800,1)
    r:=((x-l.hill.x)*(x-l.hill.x)+(y-l.hill.y)*(y-l.hill.y))/(l.hill_radius*l.hill_radius)
    if r<1 do z+=640*(1-r)*(1-r)
    if v<256 do z-=88*(1-(v/256)*(v/256))
    return z
}

water_level :: proc(x:f64)->f64 { return rounded(-x*0.01-28) }

add_point :: proc(l:^Land,p:Point) {
    along:f64
    if len(l.path)>0 {
        last:=l.path[len(l.path)-1]
        d:=p.xy-last.pos.xy
        along=last.along+math.sqrt(d.x*d.x+d.y*d.y)
    }
    append(&l.path,Path_Point{p,along})
}

// Along the valley floor, then five legs up the side opposite the village.
make_path :: proc(l:^Land) {
    west,east,first:= -0.95*l.half,0.05*l.half,-0.55*l.half
    for x:=west;x<east;x+=256 {
        y:=middle(l,x)+700
        add_point(l,{x,y,natural(l,x,y)})
    }
    LEGS :: 5
    low:=middle(l,east)+700
    high:=l.half*0.92
    for leg in 0..=LEGS {
        x:=leg%2==0 ? east : first
        y:=low+(high-low)*f64(leg)/LEGS
        add_point(l,{x,y,natural(l,x,y)})
    }
}

nearest :: proc(l:^Land,x,y:f64)->(distance,z:f64) {
    best:=max(f64)
    for i in 1..<len(l.path) {
        a,b:=l.path[i-1].pos,l.path[i].pos
        d:=b-a
        t:=clamp(((x-a.x)*d.x+(y-a.y)*d.y)/(d.x*d.x+d.y*d.y),0,1)
        q:=a+d*t
        r:=(x-q.x)*(x-q.x)+(y-q.y)*(y-q.y)
        if r<best do best,z=r,q.z
    }
    return math.sqrt(best),z
}

along :: proc(l:^Land,distance:f64)->Point {
    for i in 1..<len(l.path) {
        a,b:=l.path[i-1],l.path[i]
        if distance<=b.along do return a.pos+(b.pos-a.pos)*((distance-a.along)/(b.along-a.along))
    }
    return l.path[len(l.path)-1].pos
}

make_land :: proc(n:int,seed:f64)->^Land {
    l:=new(Land)
    l.n,l.seed,l.half=n,seed,f64(n)*CELL/2
    l.hill={rounded(l.half*0.5),rounded(l.half*0.62),0}
    l.hill_radius=min(l.half*0.35,6400)
    make_path(l)
    l.height=make([]f64,(n+1)*(n+1))
    l.road=make([]f64,(n+1)*(n+1))
    l.steps=make([]u8,n*n)
    for j in 0..=n do for i in 0..=n {
        x,y:=f64(i)*CELL-l.half,f64(j)*CELL-l.half
        z:=natural(l,x,y)
        d,road:=nearest(l,x,y)
        t:=clamp((640-d)/480,0,1)
        k:=corner(l,i,j)
        l.height[k]=rounded(z+(road-z)*t*t*(3-2*t))
        l.road[k]=d
    }
    // Ten streets of up to 21 houses on the side without the road.
    rows,columns:=10,21
    bottom:=(n/2-int(math.floor((FLOOR+500)/CELL)))/BAND*BAND
    l.village={n/2-columns*HOUSE/2,n/2-columns*HOUSE/2+columns*HOUSE,bottom-rows*BAND,bottom}
    for j in 0..<n do for i in 0..<n {
        v:=l.village
        k:=j*n+i
        if i>=v[0] && i<v[1] && j>=v[2] && j<v[3] { l.steps[k]=BAND; continue }
        if i>=v[0]-2 && i<v[1]+2 && j>=v[2]-2 && j<v[3]+2 do continue
        x,y:=(f64(i)+0.5)*CELL-l.half,(f64(j)+0.5)*CELL-l.half
        if abs(y-middle(l,x))<FLOOR+200 || l.road[corner(l,i,j)]<800 do continue
        r:=Point{x,y,0}-l.hill
        if r.x*r.x+r.y*r.y<l.hill_radius*l.hill_radius do continue
        if procedural.noise2(f64(i/16)*0.77,f64(j/16)*0.77,seed+3)>0.45 do l.steps[k]=2
    }
    return l
}

// Corners of a cell: x0y0, x1y0, x0y1, x1y1. A stepped cell is level across the slope and takes its
// height from the middle line of its step; along the slope steps stay joined.
cell :: proc(l:^Land,i,j:int)->(h:[4]f64) {
    if step:=int(l.steps[j*l.n+i]);step>0 {
        row:=j/step*step+step/2
        a,b:=l.height[corner(l,i,row)],l.height[corner(l,i+1,row)]
        return {a,b,a,b}
    }
    return {l.height[corner(l,i,j)],l.height[corner(l,i+1,j)],l.height[corner(l,i,j+1)],l.height[corner(l,i+1,j+1)]}
}

// The cell is cut along the diagonal that makes a ridge, so that both triangles together are the
// top of one convex block. Slopes are {rise per unit x, rise per unit y, height at the cell's x0y0}.
tops :: proc(h:[4]f64)->(planes:[2]Point,main:bool) {
    main=h[0]+h[3]>=h[1]+h[2]
    if main {
        planes[0]={h[1]-h[0],h[3]-h[1],h[0]}
        planes[1]={h[3]-h[2],h[2]-h[0],h[0]}
    } else {
        planes[0]={h[1]-h[0],h[2]-h[0],h[0]}
        planes[1]={h[3]-h[2],h[3]-h[1],h[1]+h[2]-h[3]}
    }
    for &p in planes do p.xy/=CELL
    return
}

ground :: proc(l:^Land,x,y:f64)->f64 {
    i,j:=clamp(int((x+l.half)/CELL),0,l.n-1),clamp(int((y+l.half)/CELL),0,l.n-1)
    u,v:=x+l.half-f64(i)*CELL,y+l.half-f64(j)*CELL
    planes,_:=tops(cell(l,i,j))
    return min(planes[0].z+planes[0].x*u+planes[0].y*v,planes[1].z+planes[1].x*u+planes[1].y*v)
}
