// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import "../core"
import "../files"
import w "../world"
import "move"

CELL_SIZE :: 4096
SIDE :: 12 // cells

// A map file with one block: a cell's floor with its top at 0, or for the base a ceiling.
tiny :: proc(lo,hi:move.Vec)->[]byte {
    shaders:=[1]w.Shader{{contents=1}}
    planes:[6]w.Disk_Plane
    sides:[6]w.Side
    for axis in 0..<3 {
        n:move.Vec
        n[axis]= -1
        planes[2*axis]={n,-lo[axis]}
        planes[2*axis+1]={-n,hi[axis]}
        sides[2*axis].plane=i32(2*axis)
        sides[2*axis+1].plane=i32(2*axis+1)
    }
    nodes:=[1]w.Node{{plane=1,children={-1,-1}}}
    leaves:=[1]w.Leaf{{brushes=1}}
    ids:=[1]i32{0}
    models:=[1]w.Model{{bounds={lo,hi},brushes=1}}
    brushes:=[1]w.Disk_Brush{{0,6,0}}
    entities:="{}\x00\x00"
    h:=w.Header{magic={'I','B','S','P'},version=46}
    lumps:[17][]byte
    lumps[0],lumps[1],lumps[2]=transmute([]byte)entities,slice.to_bytes(shaders[:]),slice.to_bytes(planes[:])
    lumps[3],lumps[4],lumps[6]=slice.to_bytes(nodes[:]),slice.to_bytes(leaves[:]),slice.to_bytes(ids[:])
    lumps[7],lumps[8],lumps[9]=slice.to_bytes(models[:]),slice.to_bytes(brushes[:]),slice.to_bytes(sides[:])
    out:=make([dynamic]byte,size_of(h),context.temp_allocator)
    for l,i in lumps {
        h.lumps[i]={i32(len(out)),i32(len(l))}
        append(&out,..l)
    }
    mem.copy(raw_data(out),&h,size_of(h))
    return out[:]
}

Trial :: struct { root:string, fs:files.System, errors:core.Errors, base:w.World, s:Session }

open_trial :: proc(t:^testing.T,name:string)->^Trial {
    r:=new(Trial)
    err:os.Error
    r.root,err=os.make_directory_temp("","cells-*",context.allocator)
    testing.expect(t,err==nil)
    maps:=fmt.tprintf("%s/base/maps",r.root)
    testing.expect(t,os.make_directory_all(fmt.tprintf("%s/trial",maps))==nil)
    list:=strings.builder_make(context.temp_allocator)
    fmt.sbprintf(&list,"cells 1 size %d from %d count %d\n",CELL_SIZE,-SIDE/2,SIDE)
    for y in -SIDE/2..<SIDE/2 do for x in -SIDE/2..<SIDE/2 {
        at:=move.Vec{f32(x),f32(y),0}*CELL_SIZE
        data:=tiny(at-{0,0,64},at+{CELL_SIZE,CELL_SIZE,0})
        testing.expect(t,os.write_entire_file(fmt.tprintf("%s/trial/%d_%d.bsp",maps,x,y),data)==nil)
        fmt.sbprintf(&list,"%d %d file %d planes 6 brushes 1 vertices 0 indices 0\n",x,y,len(data))
    }
    testing.expect(t,os.write_entire_file(fmt.tprintf("%s/trial.list",maps),list.buf[:])==nil)
    files.init(&r.fs,&r.errors,r.root)
    testing.expect(t,files.add_game(&r.fs,r.root,"base")==.None)
    testing.expect(t,w.load(&r.base,tiny({-9e4,-9e4,5000},{9e4,9e4,5064}),&r.errors)==.None)
    r.s.path=strings.clone(name)
    r.s.page=.Walk
    r.s.space.world=&r.base
    r.s.player.pos={64,64,25}
    return r
}

close_trial :: proc(r:^Trial) {
    clear(&r.s)
    w.destroy(&r.base)
    files.destroy(&r.fs)
    _=os.remove_all(r.root)
    delete(r.root)
    free(r)
    free_all(context.temp_allocator)
}

// Pictures until the player gets time; returns how many had none.
until_ground :: proc(t:^testing.T,r:^Trial,share:time.Duration=0)->(held:int) {
    for {
        testing.expect_value(t,move_cells(&r.s,&r.errors,share),core.Kind.None)
        // Never a question to a cell that isn't finished.
        for world in r.s.valley.ground.worlds do if world!=nil do testing.expect(t,len(world.brushes)==1 && len(world.nodes)==1)
        if !hold(&r.s) do return
        held+=1
        if held>10000 { testing.expect(t,false,"no ground"); return }
        if share>0 do time.sleep(time.Millisecond)
    }
}

falls :: proc(r:^Trial)->bool {
    for _ in 0..<20 do r.s.player=move.advance(r.s.player,{ms=16},collision(&r.s.space))
    return !r.s.player.grounded
}

@(test)
ground_comes_and_goes :: proc(t:^testing.T) {
    for no_loader in ([2]bool{true,false}) {
        r:=open_trial(t,"trial")
        defer close_trial(r)
        s:=&r.s
        testing.expect_value(t,start_cells(s,&r.fs,&r.errors,no_loader),core.Kind.None)
        testing.expect(t,hold(s)) // before the first cell came
        share:=no_loader ? time.Duration(0) : time.Millisecond
        testing.expect(t,until_ground(t,r,share)>0)
        testing.expect(t,!falls(r) && abs(s.player.pos.z-24)<1)
        testing.expect_value(t,s.valley.held,0)

        // Four times over the whole ground and back. Without a loader each picture does one step.
        most:=0
        for round in 0..<4 {
            for k in 0..<800 {
                x:=f32(k<400 ? k-200 : 600-k)*100
                s.player.pos={x,x*0.9,24}
                s.player.velocity={k<400 ? 960 : -960,0,0}
                until_ground(t,r,share)
                testing.expect(t,trace(&s.space,s.player.pos,s.player.pos-{0,0,8},{-15,-15,-24},{15,15,32}).fraction<1)
            }
            if round==0 { most=s.valley.report.bytes } else if no_loader { testing.expect_value(t,s.valley.report.bytes,most) }
        }

        // A jump to the other end: no time until the ground there is loaded, and flying needs none.
        s.player.pos={-20000,-20000,24}
        s.player.velocity={}
        until_ground(t,r,share)
        s.player.pos={20000,20000,24}
        testing.expect_value(t,move_cells(s,&r.errors,0),core.Kind.None)
        if no_loader do testing.expect(t,s.valley.report.missing>0)
        s.noclip=true
        testing.expect(t,!hold(s))
        s.noclip=false
        until_ground(t,r,share)
        testing.expect(t,!falls(r))
    }
}

@(test)
bad_cells :: proc(t:^testing.T) {
    Case :: enum { Missing, Short, Garbage, Curve, List, Twice, Huge }
    reasons:=[Case]string{.Missing="its cell 0_0 is missing.",.Short="its cell 0_0: its size isn't the list's.",.Garbage="its cell 0_0: ",
        .Curve="its cell 0_0: it has curves.",.List="its list of cells is damaged.",.Twice="its list of cells is damaged.",.Huge="its cells need too much memory."}
    for bad in Case {
        r:=open_trial(t,"trial")
        defer close_trial(r)
        cell:=fmt.tprintf("%s/base/maps/trial/0_0.bsp",r.root)
        list:=fmt.tprintf("%s/base/maps/trial.list",r.root)
        data,_:=os.read_entire_file(cell,context.temp_allocator)
        text,_:=os.read_entire_file(list,context.temp_allocator)
        put :: proc(t:^testing.T,path:string,data:[]byte) { testing.expect(t,os.write_entire_file(path,data)==nil) }
        switch bad {
        case .Missing: testing.expect(t,os.remove(cell)==nil)
        case .Short: put(t,cell,data[:len(data)-8])
        case .Garbage:
            for &b,i in data[200:] do b=byte(i*37)
            put(t,cell,data)
        case .Curve:
            // One curved surface at the end, and the list knows of the longer file.
            h:=(cast(^w.Header)raw_data(data))^
            surface:=w.Surface{kind=2,fog= -1}
            h.lumps[13]={i32(len(data)),size_of(surface)}
            mem.copy(raw_data(data),&h,size_of(h))
            longer:=slice.concatenate([][]byte{data,mem.ptr_to_bytes(&surface)},context.temp_allocator)
            put(t,cell,longer)
            changed,_:=strings.replace(string(text),fmt.tprintf("\n0 0 file %d ",len(data)),fmt.tprintf("\n0 0 file %d ",len(longer)),1,context.temp_allocator)
            put(t,list,transmute([]byte)changed)
        case .List: put(t,list,text[:len(text)/2+3])
        case .Twice: put(t,list,transmute([]byte)fmt.tprintf("%s0 0 file 700 planes 6 brushes 1 vertices 0 indices 0\n",string(text)))
        case .Huge:
            changed,_:=strings.replace(string(text),fmt.tprintf("0 0 file %d planes 6",len(data)),"0 0 file 16000000 planes 9000000",1,context.temp_allocator)
            put(t,list,transmute([]byte)changed)
        }
        kind:=start_cells(&r.s,&r.fs,&r.errors,true)
        for _ in 0..<400 {
            if kind!=.None do break
            kind=move_cells(&r.s,&r.errors,0)
        }
        message:=string(r.errors.message[:r.errors.length])
        testing.expectf(t,kind==.Drop && strings.has_prefix(message,fmt.tprintf("Cannot load trial: %s",reasons[bad])) && len(message)<132,"%v: %v %s",bad,kind,message)
    }
}

@(test)
map_in_one_piece :: proc(t:^testing.T) {
    r:=open_trial(t,"other")
    defer close_trial(r)
    testing.expect_value(t,start_cells(&r.s,&r.fs,&r.errors),core.Kind.None)
    testing.expect(t,r.s.valley==nil && !hold(&r.s))
    testing.expect_value(t,move_cells(&r.s,&r.errors),core.Kind.None)
}
