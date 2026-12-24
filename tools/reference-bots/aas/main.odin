// SPDX-License-Identifier: GPL-2.0-or-later
package main

import b "../../../src/bots"
import files "../../../src/files"
import "core:fmt"
import "core:os"
import "core:strconv"

bits :: proc(v: f32) -> u32 { return transmute(u32)v }
vec :: proc(p: b.Vec) { fmt.printf(" %d %d %d",bits(p.x),bits(p.y),bits(p.z)) }

contents :: proc(host: rawptr,p: b.Vec) -> int { return p.z< -96 ? 32 : 0 }

main :: proc() {
    size,_ := strconv.parse_int(os.args[1])
    textlen,_ := strconv.parse_int(os.args[3])
    count,_ := strconv.parse_int(os.args[4])
    data,err := os.read_entire_file(os.stdin,context.allocator)
    assert(err==nil)
    defer delete(data)
    lib: b.Library
    defer b.shutdown(&lib)
    checksum := i32(files.block_checksum(data[textlen+size:]))
    problem := b.load_aas(&lib,data[textlen:textlen+size],checksum,string(data[:textlen]))
    if problem!="" {
        fmt.eprintln(problem)
        os.exit(1)
    }
    w := &lib.nav
    if os.get_env("COMPARE_ROUTES",context.temp_allocator)!="" {
        ids: [dynamic]int
        defer delete(ids)
        for s,i in w.settings {
            if s.num_reach>0 do append(&ids,i)
        }
        n := len(ids)
        for i in 0..<count {
            a,g := ids[(i*103+1)%n],ids[(i/16*251+7)%n]
            flags := b.TFL_DEFAULT | (i/32%2==1 ? 0x4001000 : 0)
            t,r := b.route(w,a,&w.areas[a].center,g,flags)
            fmt.printf("r %d %d %d %d %d\n",i,a,g,t,r)
        }
        lib.imports.contents = contents
        for i in 0..<count {
            a := ids[(i*31+3)%n]
            events := i%3==0 ? 0 : i%3==1 ? 1|4|8|16|32|128|256 : 64|4096
            m,ok := b.predict_move(&lib,{entity= -1,origin=w.areas[a].center,presence=2,ground=i%2!=0,
                velocity={17,-31,50},command={250,-165,i%4==0 ? 400 : i%4==1 ? -400 : 0},
                command_frames=4,frames=8,dt=i%5!=0 ? 0.1 : 0.05,events=events})
            fmt.printf("m %d %d",i,int(ok))
            if ok {
                fmt.printf(" %d %d %d %d %d %d",m.area,m.event,m.presence,m.contents,m.frames,bits(m.time))
                vec(m.end)
                vec(m.velocity)
            }
            fmt.println()
        }
        for i in 0..<count/16 {
            a,g := ids[(i*127+1)%n],ids[(i*251+7)%n]
            p,ok := b.predict_route(w,a,w.areas[a].center,g,b.TFL_DEFAULT,8,500,6,192,16,0)
            fmt.printf("p %d %d %d %d %d %d %d",i,int(ok),p.area,p.event,p.contents,p.flags,p.time)
            vec(p.end)
            fmt.println()
            if i<2 {
                alts: [8]b.Alternative
                num := b.alternatives(w,a,w.areas[a].center,g,b.TFL_DEFAULT,6,alts[:])
                fmt.printf("a %d",num)
                for alt in alts[:num] do fmt.printf(" %d %d %d",alt.area,alt.start_time,alt.goal_time)
                fmt.println()
            }
        }
        return
    }
    for i in 1..<len(w.bsp.entities) {
        classname,ok := b.bsp_key(w,i,"classname")
        origin,found := b.bsp_vector(w,i,"origin")
        fmt.printf("b %d %d %s %d",i,int(ok),classname,int(found))
        vec(origin)
        fmt.println()
    }
    num := len(w.areas)-1
    for frame in 1..=32 {
        b.start_frame(&lib,f32(frame)*0.125)
        for id in 1..=3 {
            state := b.Entity_State{solid=2,mins={-12,-15,-24},maxs={12,15,32},
                                    origin=w.areas[1+(frame*83+id*37)%num].center}
            if (frame+id)%5>1 {
                updated := b.update_entity(&lib,id,&state)
                assert(updated)
            }
            e := &w.entities[id]
            fmt.printf("e %d %d %d",id,int(e.valid),bits(e.update_time))
            vec(e.last_origin)
            for area in e.areas do fmt.printf(" %d",area)
            fmt.println()
        }
    }
    for i in 1..=num {
        p := w.areas[i].center
        fmt.printf("p %d %d %d %d\n",i,b.point_area(w,p),b.point_presence(w,p),b.ground_face(w,i,p))
    }
    for i in 0..<count {
        a := w.areas[1+(i*257+13)%num].center
        end := w.areas[1+(i*101+73)%num].center
        ids: [64]int
        pts: [64]b.Vec
        n := b.bbox_areas(w,a-24,a+24,ids[:])
        fmt.printf("b %d",n)
        for id in ids[:n] do fmt.printf(" %d",id)
        n = b.trace_areas(w,a,end,ids[:],pts[:])
        fmt.printf(" a %d",n)
        for id,j in ids[:n] {
            fmt.printf(" %d",id)
            vec(pts[j])
        }
        t := b.trace_client(&lib,a,end,i%2==1 ? b.NORMAL : b.CROUCH)
        fmt.printf(" t %d %d %d %d %d %d %d",int(t.startsolid),bits(t.fraction),t.entity,t.last_area,t.area,t.plane,b.trace_end_face(w,t))
        vec(t.endpos)
        fmt.println()
    }
}
