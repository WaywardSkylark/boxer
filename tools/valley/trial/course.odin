// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:os"
import "../../../src/core"
import "../../../src/lib/physics"
import "../../../src/own"
import "../../../src/world"

M :: 32
Course :: enum { Up, Down, Across, StepUp, StepDown, Gap, Drop, Standing, Walking, Terrace, Turn, Full, Empty, Preload }
Series :: struct { unit:string, first,increment,last:int }
SERIES :: [Course]Series{
    .Up={"deg",2,2,60}, .Down={"deg",2,2,60}, .Across={"deg",2,2,60},
    .StepUp={"cm",5,5,100}, .StepDown={"cm",5,5,100}, .Gap={"cm",5,5,200},
    .Drop={"cm",25,25,500}, .Standing={"Ns",50,50,2000}, .Walking={"Ns",50,50,2000},
    .Terrace={"m",2,0,7}, .Turn={"m",6,1,6},
    .Full={"m",10,1,10}, .Empty={"m",10,1,10}, .Preload={"m",10,1,10},
}

check :: proc(ok:bool,what:string) {
    if !ok {
        fmt.eprintln("trial failed at",what)
        os.exit(1)
    }
}

yard :: proc(path:string)->physics.Ground {
    data,err:=os.read_entire_file(path,context.allocator)
    check(err==nil,path)
    defer delete(data)
    map_data:world.World
    errors:core.Errors
    check(world.load(&map_data,data,&errors)==.None,path)
    defer world.destroy(&map_data)
    ground,bad:=own.ground_of(&map_data)
    check(bad==.None,"yard mesh")
    return ground
}

// Join adjacent strips by index, including the vertical face of a step.
// A gap omits the connecting strip. Across starts on a constant side slope.
track :: proc(c:Course,n:int)->physics.Ground {
    h:=f32(n)*0.01
    slope:=f32(math.tan(math.to_radians(f64(n))))
    corners:[8][3]f32
    faces:[6][3]u32
    used,count:int
    edge :: proc(p:^[8][3]f32,t:^[6][3]u32,i,j:^int,x,z:f32,cross:f32=0,join:=true) {
        k:=u32(i^)
        p[k]=[3]f32{x,-5,z-5*cross}*M
        p[k+1]=[3]f32{x,5,z+5*cross}*M
        if join && k>0 {
            t[j^]={k-2,k,k+1}
            t[j^+1]={k-2,k+1,k-1}
            j^+=2
        }
        i^+=2
    }
    cross:=slope if c==.Across else f32(0)
    edge(&corners,&faces,&used,&count,-5,0,cross)
    z:f32
    #partial switch c {
    case .Up,.Down:
        edge(&corners,&faces,&used,&count,6,0)
        z=12*slope*(c==.Up ? 1 : -1)
    case .StepUp,.StepDown,.Gap:
        z=h if c==.StepUp else -h if c==.StepDown else 0
        edge(&corners,&faces,&used,&count,6,0)
        edge(&corners,&faces,&used,&count,6+(c==.Gap ? h : 0),z,0,c!=.Gap)
    }
    edge(&corners,&faces,&used,&count,18,z,cross)
    g,bad:=physics.make_ground(corners[:used],faces[:count],count)
    check(bad==.None,"test mesh")
    return g
}
