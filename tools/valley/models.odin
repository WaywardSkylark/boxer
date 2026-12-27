// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:os"
import md3 "../../src/lib/models/md3"

// A model for everything src/things knows, as large as its body there; tools/valley/rest compares them.
// Half its size, and round or square.
Look :: struct { name,texture:string, half:[3]f32, round:bool }

@(rodata)
LOOKS := [?]Look{
    {"crate","textures/boxer/trim",{16,16,16},false},
    {"barrel","textures/boxer/metal",{12,12,16},true},
    {"post","textures/boxer/light",{4,4,32},false},
    {"lift","textures/boxer/grid",{48,48,4},false},
    {"pine","textures/boxer/grid",{16, 16, 16},false},
    {"case","textures/boxer/trim",{16, 16, 16},false},
    {"steel","textures/boxer/metal",{16, 16, 16},false},
    {"drum","textures/boxer/metal",{12, 12, 16},true},
    {"plank","textures/boxer/trim",{18, 76, 4},false},
}

write_models :: proc(folder:string) {
    dir:=fmt.tprintf("%s/models/things",folder)
    if err:=os.make_directory_all(dir);err!=nil && !os.is_dir(dir) {
        fmt.eprintln("cannot make",dir,err)
        os.exit(1)
    }
    for l in LOOKS {
        points:=make([dynamic]md3.Point,context.temp_allocator)
        uv:=make([dynamic]md3.UV,context.temp_allocator)
        indices:=make([dynamic]i32,context.temp_allocator)
        // A flat face, its corners clockwise from outside.
        face :: proc(points:^[dynamic]md3.Point,uv:^[dynamic]md3.UV,indices:^[dynamic]i32,corners:[][3]f32,at:[]md3.UV,n:[3]f32) {
            first:=i32(len(points))
            for c,i in corners {
                p,why:=md3.pack_point(c,n)
                assert(why=="")
                append(points,p)
                append(uv,at[i])
                if i>1 do append(indices,first,first+i32(i)-1,first+i32(i))
            }
        }
        SQUARE:=[4]md3.UV{{0,1},{0,0},{1,0},{1,1}}
        sides:=l.round ? 8 : 4
        turn:f32=l.round ? 0 : math.TAU/8
        reach:f32=l.round ? 1 : math.SQRT_TWO // to the corners
        top,bottom:[8][3]f32
        flat:[8]md3.UV
        for j in 0..<sides {
            a:=math.TAU*f32(j)/f32(sides)+turn
            x,y:=math.cos(a)*reach,math.sin(a)*reach
            if !l.round do x,y=math.round(x),math.round(y) // systems differ in the last digit
            k:=sides-1-j // clockwise from above
            top[k],bottom[j]={x*l.half.x,y*l.half.y,l.half.z},{x*l.half.x,y*l.half.y,-l.half.z}
            flat[j]={(x+1)/2,(y+1)/2}
        }
        face(&points,&uv,&indices,top[:sides],flat[:sides],{0,0,1})
        face(&points,&uv,&indices,bottom[:sides],flat[:sides],{0,0,-1})
        for j in 0..<sides {
            a,b:=bottom[j],bottom[(j+1)%sides]
            m:=(a+b)/2
            n:=[3]f32{m.x,m.y,0}/math.sqrt(m.x*m.x+m.y*m.y)
            up:=[3]f32{0,0,2*l.half.z}
            face(&points,&uv,&indices,{a,a+up,b+up,b},SQUARE[:],n)
        }
        shader:md3.Shader
        copy(shader.name[:],l.texture)
        model:=md3.Model{
            frames={{bounds={-l.half,l.half},radius=math.sqrt(l.half.x*l.half.x+l.half.y*l.half.y+l.half.z*l.half.z)}},
            surfaces={{name=l.name,shaders={shader},points=points[:],uv=uv[:],indices=indices[:]}},
        }
        bytes,why:=md3.write(&model,context.temp_allocator)
        path:=fmt.tprintf("%s/%s.md3",dir,l.name)
        if why!="" {
            fmt.eprintln(path,why)
            os.exit(1)
        }
        if err:=os.write_entire_file(path,bytes);err!=nil {
            fmt.eprintln("cannot write",path,err)
            os.exit(1)
        }
    }
}
