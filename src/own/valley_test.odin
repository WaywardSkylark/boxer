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
import "../lib/cells"
import "../lib/ecs"
import "../things"
import w "../world"
import "move"

CELL_SIZE :: 4096
SIDE :: 12 // cells

// A map file with one block: a cell's floor with its top at 0, or for the base a ceiling.
// With `text`, its things, it also has the two models for physics: the floor, and a triangle beyond each side.
tiny :: proc(lo,hi:move.Vec,text:="")->[]byte {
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
    models:=[3]w.Model{{bounds={lo,hi},brushes=1},{first_surface=0,surfaces=1},{first_surface=1,surfaces=1}}
    a,b,c,d:=move.Vec{lo.x,lo.y,hi.z},move.Vec{hi.x,lo.y,hi.z},hi,move.Vec{lo.x,hi.y,hi.z}
    east,north:=move.Vec{hi.x-lo.x,0,0},move.Vec{0,hi.y-lo.y,0}
    vertices:=[8]w.Vertex{{xyz=a},{xyz=b},{xyz=c},{xyz=d},{xyz=a-north},{xyz=b+east},{xyz=c+north},{xyz=d-east}}
    indices:=[18]i32{0,2,1,0,3,2, 0,1,4,1,2,5,2,3,6,3,0,7} // clockwise from above
    surfaces:=[2]w.Surface{{fog= -1,kind=1,vertices=8,indices=6},{fog= -1,kind=1,vertices=8,first_index=6,indices=12}}
    brushes:=[1]w.Disk_Brush{{0,6,0}}
    entities:=text=="" ? "{}\x00\x00" : strings.concatenate({text,strings.repeat(" ",(7-len(text)%4)%4,context.temp_allocator),"\x00"},context.temp_allocator)
    h:=w.Header{magic={'I','B','S','P'},version=46}
    lumps:[17][]byte
    lumps[0],lumps[1],lumps[2]=transmute([]byte)entities,slice.to_bytes(shaders[:]),slice.to_bytes(planes[:])
    lumps[3],lumps[4],lumps[6]=slice.to_bytes(nodes[:]),slice.to_bytes(leaves[:]),slice.to_bytes(ids[:])
    lumps[7],lumps[8],lumps[9]=slice.to_bytes(models[:text=="" ? 1 : 3]),slice.to_bytes(brushes[:]),slice.to_bytes(sides[:])
    if text!="" do lumps[10],lumps[11],lumps[13]=slice.to_bytes(vertices[:]),slice.to_bytes(indices[:]),slice.to_bytes(surfaces[:])
    out:=make([dynamic]byte,size_of(h),context.temp_allocator)
    for l,i in lumps {
        h.lumps[i]={i32(len(out)),i32(len(l))}
        append(&out,..l)
    }
    mem.copy(raw_data(out),&h,size_of(h))
    return out[:]
}

Trial :: struct { root:string, fs:files.System, errors:core.Errors, base:w.World, s:Session }

open_trial :: proc(t:^testing.T,name:string,text:="",counts:="")->^Trial {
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
        // Only the cell 0 0 has things, the others have ground for them.
        data:=tiny(at-{0,0,64},at+{CELL_SIZE,CELL_SIZE,0},text=="" ? "" : x==0 && y==0 ? text : "{ \"classname\" \"worldspawn\" }")
        testing.expect(t,os.write_entire_file(fmt.tprintf("%s/trial/%d_%d.bsp",maps,x,y),data)==nil)
        fmt.sbprintf(&list,"%d %d file %d planes 6 brushes 1 vertices %d indices %d",x,y,len(data),text=="" ? 0 : 8,text=="" ? 0 : 18)
        if text!="" do fmt.sbprintf(&list," %s",x==0 && y==0 && counts!="" ? counts : x==0 && y==0 ? "ground 2 rim 4 things 2" : "ground 2 rim 4 things 0")
        fmt.sbprint(&list,"\n")
    }
    testing.expect(t,os.write_entire_file(fmt.tprintf("%s/trial.list",maps),list.buf[:])==nil)
    files.init(&r.fs,&r.errors,r.root)
    testing.expect(t,files.add_game(&r.fs,r.root,"base")==.None)
    testing.expect(t,w.load(&r.base,tiny({-9e4,-9e4,5000},{9e4,9e4,5064}),&r.errors)==.None)
    r.base.models[0].bounds[0].z= -1000 // as the sky of a real one, it encloses the cells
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
        for a in r.s.valley.live do for world in a.worlds do if world!=nil do testing.expect(t,len(world.brushes)==1 && len(world.nodes)==1)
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

// A game's player is somewhere else than Boxer's own.
@(test)
ground_follows_a_game :: proc(t:^testing.T) {
    r:=open_trial(t,"trial")
    defer close_trial(r)
    s:=&r.s
    testing.expect_value(t,start_cells(s,&r.fs,&r.errors,true),core.Kind.None)
    solid :: proc(s:^Session,at:move.Vec)->bool { return trace(&s.space,at,at-{0,0,8},{-15,-15,-24},{15,15,32}).fraction<1 }
    for at in ([2]move.Vec{{20000,20000,24},{-20000,-20000,24}}) {
        held:=0
        for {
            testing.expect_value(t,follow_cells(s,&r.errors,at,{960,0,0},0),core.Kind.None)
            if !hold(s) do break
            held+=1
            if held>10000 { testing.expect(t,false,"no ground"); return }
        }
        for s.valley.report.waiting>0 do testing.expect_value(t,follow_cells(s,&r.errors,at,{},0),core.Kind.None)
        testing.expect(t,held>0 && solid(s,at) && !solid(s,-at))
    }
    testing.expect_value(t,s.player.pos,move.Vec{64,64,25})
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

CRATES :: `
    { "classname" "thing" "what" "crate" "number" "1" "origin" "300 64 16" }
    { "classname" "thing" "what" "lift" "number" "2" "origin" "2000 2000 4" "to" "2000 2000 300" "travel" "7" "loops" "1" }`

// Through the files, the loader and the walk: a crate is pushed, its cell goes and comes, and it is where it was left.
@(test)
things_in_cells :: proc(t:^testing.T) {
    for no_loader in ([2]bool{true,false}) {
        r:=open_trial(t,"trial",CRATES)
        defer close_trial(r)
        s:=&r.s
        testing.expect_value(t,start_cells(s,&r.fs,&r.errors,no_loader),core.Kind.None)
        share:=no_loader ? time.Duration(0) : time.Millisecond
        until_ground(t,r,share)
        world:=s.valley.things.world
        crate :: proc(world:^things.World)->(p:things.Place,ok:bool) {
            h:=ecs.find(&world.objects,{cells.number_of({0,0}),1}) or_return
            return (ecs.get(&world.objects,h,world.place) or_return)^,true
        }
        walk :: proc(t:^testing.T,s:^Session,yaw,forward:f32,steps:int) {
            for _ in 0..<steps {
                input:=move.Input{ms=16,yaw=yaw,axes={forward,0,0}}
                carry(s.space.things,&s.player,collision(&s.space))
                s.player=move.advance(s.player,input,collision(&s.space))
                testing.expect_value(t,after(s.space.things,&s.player,input),things.Error.None)
            }
        }
        for s.valley.report.waiting>0 do until_ground(t,r,share)
        walk(t,s,0,127,120)
        walk(t,s,0,0,120)
        left,_:=crate(world)
        testing.expectf(t,left.at.x>330 && s.player.pos.x<left.at.x-30,"%v, player %v",left.at,s.player.pos)

        // Away until the cell is gone, and back.
        s.player.pos={-22000,-22000,24.125}
        s.player.velocity={}
        for _ in 0..<2000 {
            until_ground(t,r,share)
            if _,there:=crate(world);!there && s.valley.report.waiting==0 do break
        }
        _,there:=crate(world)
        testing.expect(t,!there)
        s.player.pos={64,64,24.125}
        for until_ground(t,r,share);s.valley.report.waiting>0; do until_ground(t,r,share)
        again,_:=crate(world)
        testing.expect_value(t,again,left)
        walk(t,s,0,127,120)
        again,_=crate(world)
        testing.expect(t,again.at.x>left.at.x+20)
        testing.expect(t,world.lost==0 && !s.valley.broken)
    }
}

@(test)
bad_things :: proc(t:^testing.T) {
    Case :: struct { text,counts,reason:string }
    // More than fits into what a cell without things has to spare.
    many:=strings.builder_make()
    defer strings.builder_destroy(&many)
    for k in 1..=600 do fmt.sbprintf(&many,"{{ \"classname\" \"thing\" \"what\" \"crate\" \"number\" \"%d\" \"origin\" \"300 64 16\" }}\n",k)
    for bad in ([?]Case{
        {`{ "classname" "thing" "what" "crown" "number" "1" "origin" "300 64 16" }`,"","its cell 0_0: it has a thing nobody knows."},
        {`{ "classname" "thing" "what" "crate" "number" "1" "origin" "5000 64 16" }`,"","its cell 0_0: a thing lies outside the cell."},
        {strings.to_string(many),"ground 0 rim 0 things 0","its cell 0_0: no memory for its things."},
        {strings.to_string(many),"ground 2 rim 4 things 600",""},
        {CRATES,"ground 2 rim 4","its list of cells is damaged."},
        {CRATES,"ground 2 rim -4 things 2","its list of cells is damaged."},
        {CRATES,"ground 2 rim 4 things 99999999","its list of cells is damaged."},
    }) {
        r:=open_trial(t,"trial",bad.text,bad.counts)
        defer close_trial(r)
        kind:=start_cells(&r.s,&r.fs,&r.errors,true)
        for _ in 0..<400 {
            if kind!=.None do break
            kind=move_cells(&r.s,&r.errors,0)
        }
        message:=string(r.errors.message[:r.errors.length])
        if bad.reason=="" {
            testing.expectf(t,kind==.None && !hold(&r.s),"600 things: %v %s",kind,message)
            continue
        }
        testing.expectf(t,kind==.Drop && strings.has_prefix(message,fmt.tprintf("Cannot load trial: %s",bad.reason)),"%s: %v %s",bad.reason,kind,message)
    }
}
