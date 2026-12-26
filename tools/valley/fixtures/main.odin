// SPDX-License-Identifier: GPL-2.0-or-later
// Write the eight test models to an empty models directory in a test home.
// The roofs and walls have the same material, but are separate MD3 surfaces.
package main

import "core:fmt"
import "core:math"
import "core:os"
import md3 "../../../src/lib/models/md3"

tower :: proc(path:string, kind,sides:int) -> bool {
    if os.exists(path) {
        fmt.eprintln("Already exists",path)
        return false
    }
    r:=f32(22+3*kind)
    h:=f32(52+13*kind)
    m:=md3.Model{
        frames=[]md3.Frame{{bounds={{-r,-r,0},{r,r,h}},radius=math.sqrt(2*r*r+h*h)}},
        surfaces=[]md3.Surface{{name="wall"},{name="roof"}},
    }
    for &s,i in m.surfaces {
        s.shaders=make([]md3.Shader,1)
        copy(s.shaders[0].name[:],"$whiteimage")
        s.points=make([]md3.Point,sides*(2-i)+i)
        s.uv=make([]md3.UV,len(s.points))
        s.indices=make([]i32,3*sides*(2-i))
    }
    defer {
        for s in m.surfaces {
            delete(s.shaders)
            delete(s.points)
            delete(s.uv)
            delete(s.indices)
        }
    }
    wall,roof:=&m.surfaces[0],&m.surfaces[1]
    point :: proc(pos,n:md3.Vec)->md3.Point {
        p,why:=md3.pack_point(pos,n)
        assert(why=="")
        return p
    }
    roof.points[sides]=point({0,0,h},{0,0,1})
    for j in 0..<sides {
        a:=f32(2*math.PI)*f32(j)/f32(sides)
        n:=md3.Vec{math.cos(a),math.sin(a),0}
        top:=n*r+md3.Vec{0,0,0.7*h}
        wall.points[2*j]=point(n*r,n)
        wall.points[2*j+1]=point(top,n)
        roof.points[j]=point(top,n*0.6+md3.Vec{0,0,0.8})
        l,k:=i32(j),i32((j+1)%sides)
        copy(wall.indices[j*6:],[]i32{2*l,2*l+1,2*k,2*k,2*l+1,2*k+1})
        copy(roof.indices[j*3:],[]i32{l,i32(sides),k})
    }
    bytes,why:=md3.write(&m)
    if why!="" { fmt.eprintln(why);return false }
    defer delete(bytes)
    if err:=os.write_entire_file(path,bytes);err!=nil { fmt.eprintln(path,err);return false }
    return true
}

main :: proc() {
    if len(os.args)!=2 { fmt.eprintln("usage: fixtures DIRECTORY");os.exit(2) }
    for i in 0..<8 {
        if !tower(fmt.tprintf("%s/tower%d.md3",os.args[1],i),i,10+i) ||
           !tower(fmt.tprintf("%s/tower%d_1.md3",os.args[1],i),i,4+i%3) { os.exit(1) }
    }
}
