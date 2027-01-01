// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "../core"
import "../files"
import "../own"
import w "../world"

@(private="file")
Steps :: struct { at:[3]f32, asked,stepped,held:int }

// Cells with nothing in them: what counts is who is asked, when, and where the cells then are.
@(test)
game_leads_cells :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","game-cells-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    maps:=fmt.tprintf("%s/base/maps",root)
    testing.expect(t,os.make_directory_all(maps)==nil)
    testing.expect(t,os.write_entire_file(fmt.tprintf("%s/empty.list",maps),"cells 1 size 4096 from -32 count 64\n")==nil)
    p:=new(Program)
    defer free(p)
    files.init(&p.fs,&p.engine.errors,root)
    defer files.destroy(&p.fs)
    testing.expect(t,files.add_game(&p.fs,root,"base")==.None)
    world:w.World
    s:=&p.own.session
    s.path=strings.clone("empty")
    s.space.world=&world
    defer own.clear(s)
    testing.expect_value(t,own.start_cells(s,&p.fs,&p.engine.errors,true),core.Kind.None)
    d:=Steps{at={100000,-60000,0}}
    p.game={data=&d,
        step=proc(p:^Program,elapsed:int) {
            d:=cast(^Steps)p.game.data
            if own.hold(&p.own.session) { d.held+=1; return }
            d.stepped+=1
        },
        view=proc(p:^Program)->core.Kind { return .None },
    }
    testing.expect_value(t,step_game(p,16),core.Kind.None)
    testing.expect(t,d.held==1 && d.stepped==0 && s.valley.report.ready==0) // nobody says where
    p.game.place=proc(p:^Program)->(at,speed:[3]f32) {
        d:=cast(^Steps)p.game.data
        d.asked+=1
        return d.at,{2880,0,0}
    }
    for _ in 0..<100 do testing.expect_value(t,step_game(p,16),core.Kind.None)
    testing.expect(t,d.asked==100 && d.stepped==100 && d.held==1 && s.valley.report.ready>0)
    d.at.x=max(f32)*2 // not a place
    testing.expect_value(t,step_game(p,16),core.Kind.Drop)
    testing.expect_value(t,d.stepped,100)
}

// In a wide world the centre goes along, but only with a game that goes along too.
@(test)
game_goes_along :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","game-wide-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    maps:=fmt.tprintf("%s/base/maps",root)
    testing.expect(t,os.make_directory_all(maps)==nil)
    testing.expect(t,os.write_entire_file(fmt.tprintf("%s/wide.list",maps),
        "cells 2 size 4096 from -512 count 1024 step 4 file 1000 ground 0 rim 0 things 0 all 0 far 1000\n")==nil)
    p:=new(Program)
    defer free(p)
    files.init(&p.fs,&p.engine.errors,root)
    defer files.destroy(&p.fs)
    testing.expect(t,files.add_game(&p.fs,root,"base")==.None)
    world:w.World
    s:=&p.own.session
    s.path=strings.clone("wide")
    s.space.world=&world
    defer own.clear(s)
    testing.expect_value(t,own.start_cells(s,&p.fs,&p.engine.errors,true),core.Kind.None)
    d:=Steps{at={4096*100+7,-4096*50+9,3}}
    p.game={data=&d,
        place=proc(p:^Program)->(at,speed:[3]f32) { return (cast(^Steps)p.game.data).at,{} },
        step=proc(p:^Program,elapsed:int) {},
        view=proc(p:^Program)->core.Kind { return .None },
    }
    testing.expect_value(t,step_game(p,16),core.Kind.None)
    testing.expect(t,s.valley.ground.centre=={})
    p.game.moved=proc(p:^Program,by:[3]f32) { d:=cast(^Steps)p.game.data; d.at+=by; d.asked+=1 }
    testing.expect_value(t,step_game(p,16),core.Kind.None)
    testing.expect(t,s.valley.ground.centre=={100,-50} && d.at=={7,9,3} && d.asked==1)
    d.at.x+=4*4096 // not yet far enough
    testing.expect_value(t,step_game(p,16),core.Kind.None)
    testing.expect_value(t,d.asked,1)
}
