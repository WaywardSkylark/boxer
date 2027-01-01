// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:mem"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import "../core"
import "../files/pack"
import "move"

// A maker for the tiles of open_areas: the part says how high every other one is.
Tiles :: struct { opened,made:int, short:bool }

tiles_maker :: proc(t:^Tiles)->Maker {
    return {data=t,keeps=64,temp=64<<10,
        open=proc(data:rawptr,file:[]byte,memory:mem.Allocator)->(rawptr,string) {
            sync.atomic_add(&(cast(^Tiles)data).opened,1)
            text:=string(file)
            if !strings.has_prefix(text,"steps of ") do return nil,"has a part of another kind"
            height,ok:=strconv.parse_int(text[len("steps of "):],10)
            if !ok do return nil,"has a damaged part"
            part,oops:=new(f32,memory)
            if oops!=nil do return nil,"is too large"
            part^=f32(height)
            return part,""
        },
        cell=proc(data,part:rawptr,at:[2]int)->([]byte,string) {
            t:=cast(^Tiles)data
            sync.atomic_add(&t.made,1)
            if at=={7,7} && t.short do return nil,"has nothing to be made from"
            file:=tiny({0,0,-64},{CELL_SIZE,CELL_SIZE,f32(at.x&1)*(cast(^f32)part)^})
            return file[:len(file)-(t.short ? 4 : 0)],""
        },
        far=proc(data,part:rawptr)->([]byte,string) { return nil,"has no far ground here" },
    }
}

// The same walk over written and over made cells, with the loading threads and without: the same in every bit.
@(test)
made_as_written :: proc(t:^testing.T) {
    walks:[3][400]move.State
    for &walk,k in walks {
        r:=open_areas(t,step=1,made=k>0)
        defer close_trial(r)
        tiles:Tiles
        maker:=tiles_maker(&tiles)
        s:=&r.s
        testing.expect_value(t,start_cells(s,&r.fs,&r.errors,k<2,maker=k>0 ? &maker : nil),core.Kind.None)
        s.player=move.State{pos={100.25,2000.75,40}}
        held:=0
        for n:=0;n<len(walk); {
            if move_cells(s,&r.errors,k<2 ? 0 : time.Millisecond)!=.None { testing.expect(t,false,string(r.errors.message[:r.errors.length])); return }
            if hold(s) {
                held+=1
                if held>20000 { testing.expect(t,false,"never there"); return }
                if k==2 do time.sleep(100*time.Microsecond)
                continue
            }
            s.player=move.advance(s.player,{ms=50,yaw=10,axes={127,0,0}},collision(&s.space))
            walk[n]=s.player
            n+=1
        }
        testing.expect(t,s.player.grounded)
        // One part for each area, not for each cell.
        testing.expect(t,k==0 ? tiles=={} : tiles.opened>=4 && tiles.opened<=8 && tiles.made>40)
    }
    for k in 1..<3 {
        different:=0
        for &a,n in walks[0] do if a!=walks[k][n] do different+=1
        testing.expect_value(t,different,0)
    }
}

@(test)
bad_parts :: proc(t:^testing.T) {
    Case :: enum { No_Maker, Other_Kind, Damaged, Large, Short, Refused }
    reasons:=[Case]string{.No_Maker="its area 64_64 has to be made, which this program can't",.Other_Kind="its area 64_64 has a part of another kind",
        .Damaged="its area 64_64 has a damaged part",.Large="its area 64_64 has a part that cannot be read",
        .Short="its size isn't the list's",.Refused="has nothing to be made from"}
    for bad in Case {
        r:=open_areas(t,made=true)
        defer close_trial(r)
        tiles:=Tiles{short=bad==.Short || bad==.Refused}
        maker:=tiles_maker(&tiles)
        part:=""
        #partial switch bad {
        case .Other_Kind: part="hills"
        case .Damaged: part="steps of wood"
        case .Large: part=strings.repeat("steps of 10",10,context.temp_allocator)
        }
        if part!="" do testing.expect(t,pack.write(fmt.tprintf("%s/base/maps/trial/64_64.pk3",r.root),{{"list",nil},{"part",transmute([]byte)part}}))
        // Right in the middle, or in the corner of an area whose last cell can't be made.
        r.s.player.pos=bad==.Refused ? {-64,-64,24} : {64,64,24}
        kind:=start_cells(&r.s,&r.fs,&r.errors,true,maker=bad==.No_Maker ? nil : &maker)
        for _ in 0..<400 {
            if kind!=.None do break
            kind=move_cells(&r.s,&r.errors,0)
        }
        message:=string(r.errors.message[:r.errors.length])
        testing.expectf(t,kind==.Drop && strings.contains(message,reasons[bad]),"%v: %v %s",bad,kind,message)
    }
}
