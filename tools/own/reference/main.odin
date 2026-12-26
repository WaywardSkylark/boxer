// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:os"
import "../../../src/own"
import "../../../src/own/move"
import "../../../src/core"
import "../../../src/world"

V :: move.Vec
Sweep :: #type proc "c" (rawptr,^V,^V,^V,^V,^V,^V,^i32)->f32
Contents :: #type proc "c" (rawptr,^V)->i32
foreign import ref "../../../build/libmovement.so"
foreign ref {
    reset_player :: proc(space:rawptr,a:Sweep,b:Contents,start:^V) ---
    run_input :: proc(ms,forward,right,up,yaw:i32,pos,vel:^V) ---
}
sweep :: proc "c" (data:rawptr,a,b,lo,hi,end,normal:^V,bits:^i32)->f32 {
    context=runtime.default_context()
    t:=own.trace(data,a^,b^,lo^,hi^)
    end^,normal^=t.end,t.normal
    bits^=i32(t.solid)+2*i32(t.slick)
    return t.fraction
}
contents :: proc "c" (data:rawptr,p:^V)->i32 {
    context=runtime.default_context()
    return own.contents(data,p^)
}

main :: proc() {
    data,e:=os.read_entire_file(os.args[1],context.allocator)
    assert(e==nil)
    defer delete(data)
    w:world.World
    err:core.Errors
    assert(world.load(&w,data,&err)==.None,string(err.message[:err.length]))
    defer world.destroy(&w)
    space:=own.Space{world=&w}
    names:=[6]string{"walk","jump","steps","slope","crouch","water"}
    failed:=false
    for label,i in names {
        s:=move.State{pos={0,f32(i*256),24}}
        reset_player(&space,sweep,contents,&s.pos)
        worst,vel_error:f32
        for n in 0..<120 {
            x:i32=n<95 ? 127 : 0
            y:i32=i==0 && n>50 ? 127 : 0
            z:i32
            if i==1 && n>=12 && n<18 do z=127
            if i==4 && n>=14 && n<78 do z= -127
            if i==5 && n>28 && n<45 do z=127
            p,v:V
            run_input(16,x,y,z,0,&p,&v)
            s=move.advance(s,{ms=16,axes={f32(x),f32(y),f32(z)}},own.collision(&space))
            diff,dv:=move.length(p-s.pos),move.length(v-s.velocity)
            if (diff>0 || dv>0) && worst==0 && vel_error==0 do fmt.println(label,n,p,s.pos,v,s.velocity)
            worst,vel_error=max(worst,diff),max(vel_error,dv)
        }
        fmt.println(label,"max errors",worst,vel_error,"end",s.pos)
        failed=failed || worst>0.001 || vel_error>0
    }
    if failed do os.exit(1)
}
