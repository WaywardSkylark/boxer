// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "base:runtime"
import "core:fmt"
import "core:time"
import "../../../src/render/api"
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
    run_input :: proc(ms,forward,right,up,yaw,pitch:i32,pos,vel:^V,flags:^[6]i32) ---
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
    start:=time.tick_now()
    custom:=len(os.args)>2 && os.args[2]=="--map"
    session:own.Session
    defer own.clear(&session)
    if custom {
        r:api.Calls
        assert(own.start(&session,&w,&r,&err)==.None)
        space=session.space
    }
    seed:u32=0x3b0c_2026
    next :: proc(seed:^u32,n:u32)->i32 {
        seed^=seed^*1664525+1013904223
        return i32((u64(seed^)*u64(n))>>32)
    }
    buttons:=[6]i32{-127,-64,0,0,64,127}
    for i in -1..<206 {
        if custom && i<6 do continue
        random:=i>=6
        lane:=max(i,0)%6
        s:=move.State{pos={0,f32(lane*256),24}}
        if custom do s=session.player
        ledge:=i== -1
        if ledge do s.pos={0,1536,88}
        landed,jumped:= -1,-1
        reset_player(&space,sweep,contents,&s.pos)
        for n in 0..<(random ? 100 : 120) {
            x:i32=n<95 ? 127 : 0
            y:i32=lane==0 && n>50 ? 127 : 0
            z,yaw,pitch:i32
            ms:i32=16
            if ledge {
                x=0
                if landed<0 do yaw= -32768
            } else if random {
                ms=1+next(&seed,50)
                x,y,z=buttons[next(&seed,6)],buttons[next(&seed,6)],buttons[next(&seed,6)]
                yaw=next(&seed,65536)-32768
                pitch=next(&seed,32001)-16000
                if n%7==0 do pitch=16000
                if n%7==1 do pitch= -16000
            } else {
                if lane==1 && n>=12 && n<18 do z=127
                if lane==4 && n>=14 && n<78 do z= -127
                if lane==5 && n>28 && n<45 do z=127
            }
            p,v:V
            flags:[6]i32
            run_input(ms,x,y,z,yaw,pitch,&p,&v,&flags)
            cmd:=move.Input{ms=int(ms),axes={f32(x),f32(y),f32(z)},yaw=f32(yaw)*(360.0/65536),pitch=f32(pitch)*(360.0/65536)}
            last:=s
            s=move.advance(s,cmd,own.collision(&space))
            if ledge {
                if landed<0 && s.landing>0 && s.water==2 do landed=n
                if jumped<0 && s.water_jump>0 do jumped=n
            }
            actual:=[6]i32{i32(s.crouch),i32(s.jump_held),i32(s.grounded),i32(s.water),i32(s.water_jump),i32(s.landing)}
            if p!=s.pos || v!=s.velocity || flags!=actual {
                fmt.println("first difference",i,n,names[lane],"input",cmd,"before",last)
                fmt.printf("C    %.9f %.9f %v\n",p,v,flags)
                fmt.printf("Odin %.9f %.9f %v\n",s.pos,s.velocity,actual)
                os.exit(1)
            }
        }
        if ledge {
            fmt.println("water ledge landed",landed,"jumped",jumped)
            assert(landed>=0 && (jumped-landed)==16)
        } else if !random do fmt.println(names[lane],"120 identical commands")
    }
    fmt.println("20000 identical random commands",time.tick_since(start))
}
