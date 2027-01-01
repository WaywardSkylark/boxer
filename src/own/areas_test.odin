// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import "../core"
import "../files"
import "../files/pack"
import w "../world"
import "move"

// 1,048,576 cells, of which the areas around the two corners given and the middle are there.
WORLD :: 1024

// made: the packages hold a part for the tiles below instead of the cells.
open_areas :: proc(t:^testing.T,step:=0,text:="",made:=false)->^Trial {
    r:=new(Trial)
    err:os.Error
    r.root,err=os.make_directory_temp("","areas-*",context.allocator)
    testing.expect(t,err==nil)
    folder:=fmt.tprintf("%s/base/maps/trial",r.root)
    testing.expect(t,os.make_directory_all(folder)==nil)
    lines:=strings.builder_make(context.temp_allocator)
    size:=0
    for a in ([?][2]int{{63,63},{64,63},{63,64},{64,64},{127,127},{126,127},{127,126},{126,126}}) {
        list:=strings.builder_make(context.temp_allocator)
        members:=make([dynamic]pack.Member,context.temp_allocator)
        append(&members,pack.Member{})
        for k in 0..<AREA*AREA {
            x,y:=k%AREA,k/AREA
            data:=tiny({0,0,-64},{CELL_SIZE,CELL_SIZE,f32(x&1)*10},text) // from its own corner. Every other one is higher
            size=len(data)
            if !made do append(&members,pack.Member{fmt.tprintf("%d_%d.bsp",x,y),data})
            fmt.sbprintf(&list,"%d %d file %d planes 6 brushes 1 vertices %d indices %d\n",x,y,size,text=="" ? 0 : 8,text=="" ? 0 : 18)
        }
        members[0]={"list",list.buf[:]}
        if made do append(&members,pack.Member{"part",transmute([]byte)string("steps of 10")})
        testing.expect(t,pack.write(fmt.tprintf("%s/%d_%d.pk3",folder,a.x,a.y),members[:]))
        fmt.sbprintf(&lines,"%d %d file 1000 vertices 0 indices 0 surfaces 0\n",a.x,a.y)
    }
    text:=fmt.tprintf("cells 2 size %d from %d count %d step %d file %d ground 0 rim 0 things 0 all 0 far 1000\n%s",CELL_SIZE,-WORLD/2,WORLD,step,size,string(lines.buf[:]))
    testing.expect(t,os.write_entire_file(fmt.tprintf("%s.list",folder),text)==nil)
    files.init(&r.fs,&r.errors,r.root)
    testing.expect(t,files.add_game(&r.fs,r.root,"base")==.None)
    testing.expect(t,w.load(&r.base,tiny({-3e6,-3e6,5000},{3e6,3e6,5064}),&r.errors)==.None)
    r.s.path=strings.clone("trial")
    r.s.page=.Walk
    r.s.space.world=&r.base
    return r
}

@(test)
areas_come_and_go :: proc(t:^testing.T) {
    CORNER :: f32(504*CELL_SIZE)
    for no_loader in ([2]bool{true,false}) {
        r:=open_areas(t)
        defer close_trial(r)
        s:=&r.s
        testing.expect_value(t,start_cells(s,&r.fs,&r.errors,no_loader),core.Kind.None)
        testing.expect(t,s.valley!=nil && len(s.valley.live)==0)
        share:=no_loader ? time.Duration(0) : time.Millisecond
        arrive :: proc(t:^testing.T,r:^Trial,at:move.Vec,share:time.Duration) {
            for _ in 0..<20000 {
                kind:=follow_cells(&r.s,&r.errors,at,{},share)
                testing.expectf(t,kind==.None,"%s",string(r.errors.message[:r.errors.length]))
                if kind!=.None do return
                if !hold(&r.s) && r.s.valley.report.waiting==0 do return
                if share>0 do time.sleep(100*time.Microsecond)
            }
            testing.expect(t,false,"never all there")
        }
        solid :: proc(s:^Session,at:move.Vec)->bool { return trace(&s.space,at,at-{0,0,8},{-15,-15,-24},{15,15,32}).fraction<1 }
        bytes:=0
        for round in 0..<3 {
            for at,side in ([2]move.Vec{{64,64,24},{CORNER,CORNER,24}}) {
                arrive(t,r,at,share)
                testing.expect(t,solid(s,at) && solid(s,at-{6000,0,0}))
                for _ in 0..<200 do testing.expect_value(t,follow_cells(s,&r.errors,at,{},share),core.Kind.None) // what is on its way out
                testing.expect_value(t,len(s.valley.live),4)
                if side==0 {
                    if round==0 do bytes=s.valley.report.bytes
                    testing.expect_value(t,s.valley.report.bytes,bytes)
                }
            }
        }
        // There and back before anything of the last place has gone.
        arrive(t,r,{64,64,24},share)
        for _ in 0..<3 do _=follow_cells(s,&r.errors,{CORNER,CORNER,24},{},0)
        arrive(t,r,{64,64,24},share)
        testing.expect(t,solid(s,{64,64,24}))
        // Where the list has nothing one falls, but doesn't wait.
        arrive(t,r,{1e6,-1e6,24},share)
        testing.expect(t,!solid(s,{1e6,-1e6,24}))
    }
}

// The same walk in the middle and 64 km out, with the centre going along: the same in every bit.
@(test)
far_out_is_as_exact :: proc(t:^testing.T) {
    OUT :: move.Vec{500*CELL_SIZE,500*CELL_SIZE,0}
    walks:[2][700]move.State
    for &walk,far in walks {
        r:=open_areas(t,step=1)
        defer close_trial(r)
        s:=&r.s
        testing.expect_value(t,start_cells(s,&r.fs,&r.errors,true),core.Kind.None)
        // 32-bit numbers have steps of 1/8 unit out there, so the start has to be one of them.
        s.player=move.State{pos={100.25,2000.75,40}+(far==1 ? OUT : 0)}
        s.launcher.bursts[0].at=s.player.pos
        moves:=0
        for n:=0;n<len(walk); {
            before:=s.valley.ground.centre
            if move_cells(s,&r.errors,0)!=.None { testing.expect(t,false,string(r.errors.message[:r.errors.length])); return }
            moves+=int(s.valley.ground.centre!=before)
            if hold(s) do continue
            // Past the edge of a cell each 260 pictures, up and down the steps between them.
            s.player=move.advance(s.player,{ms=50,yaw=10,axes={127,0,0}},collision(&s.space))
            // The first centre is far out moved to at once.
            at:=s.player
            corner:=s.valley.ground.centre-(far==1 ? 500 : 0)
            at.pos+=move.Vec{f32(corner.x),f32(corner.y),0}*CELL_SIZE
            walk[n]=at
            n+=1
        }
        testing.expect(t,s.valley.ground.centre.x>=(far==1 ? 502 : 2) && moves==(far==1 ? 2 : 1))
        // What was left behind is where it was.
        way:=s.launcher.bursts[0].at+corner_of(&s.valley.ground,-s.valley.ground.from.x,-s.valley.ground.from.y)*-1
        testing.expect_value(t,way.xy,[2]f32{100.25,2000.75}+(far==1 ? OUT.xy : 0))
        testing.expect(t,s.player.grounded)
    }
    different:=0
    for &a,n in walks[0] do if a!=walks[1][n] do different+=1
    testing.expect_value(t,different,0)
}

@(test)
bad_areas :: proc(t:^testing.T) {
    Case :: enum { Missing, Garbage, Short_List, Large, Twice, Uneven, No_File }
    reasons:=[Case]string{.Missing="its area 64_64 is missing",.Garbage="its area 64_64 cannot be read",.Short_List="its area 64_64 has a damaged list",
        .Large="its area 64_64 has a cell beyond the list's limits",.Twice="its list of cells is damaged.",.Uneven="its list of cells is damaged.",.No_File="its area 64_64 lacks the file of a cell"}
    for bad in Case {
        r:=open_areas(t)
        defer close_trial(r)
        package_path:=fmt.tprintf("%s/base/maps/trial/64_64.pk3",r.root)
        path:=fmt.tprintf("%s/base/maps/trial.list",r.root)
        text,_:=os.read_entire_file(path,context.temp_allocator)
        list:=""
        switch bad {
        case .Missing: testing.expect(t,os.remove(package_path)==nil)
        case .Garbage: testing.expect(t,os.write_entire_file(package_path,"no package at all, only text")==nil)
        case .Short_List: list="0 0 file 7"
        case .Large: list="0 0 file 900000 planes 6 brushes 1 vertices 0 indices 0"
        case .No_File: list="0 0 file 100 planes 6 brushes 1 vertices 0 indices 0"
        case .Twice: text=slice.concatenate([][]byte{text,transmute([]byte)string("64 64 file 1000 vertices 0 indices 0 surfaces 0\n")},context.temp_allocator)
        case .Uneven:
            changed,_:=strings.replace(string(text),"from -512","from -511",1,context.temp_allocator)
            text=transmute([]byte)changed
        }
        testing.expect(t,os.write_entire_file(path,text)==nil)
        if list!="" do testing.expect(t,pack.write(package_path,{{"list",transmute([]byte)list}}))
        r.s.player.pos={64,64,24}
        kind:=start_cells(&r.s,&r.fs,&r.errors,true)
        for _ in 0..<400 {
            if kind!=.None do break
            kind=move_cells(&r.s,&r.errors,0)
        }
        message:=string(r.errors.message[:r.errors.length])
        testing.expectf(t,kind==.Drop && strings.has_prefix(message,fmt.tprintf("Cannot load trial: %s",reasons[bad])),"%v: %v %s",bad,kind,message)
    }
}
