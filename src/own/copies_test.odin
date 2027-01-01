// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:strings"
import "core:testing"
import "../core"
import ms "../render/mapscene"
import "move"

MODELS :: `{ "classname" "worldspawn" }
{ "classname" "copies" "model" "models/a.md3" "reach" "6000" }
{ "classname" "copies" "model" "models/b.md3" "reach" "1500.5" }`

// The same place seen before and after the centre went along: the same copies at the same distances, in every bit.
@(test)
copies_go_along :: proc(t:^testing.T) {
    TEXT :: `{ "classname" "copy" "of" "1" "origin" "4000.13 2000 8" "angle" "90" } { "classname" "copy" "of" "0" "origin" "10 20 30" }`
    r:=open_areas(t,step=1,text=TEXT)
    defer close_trial(r)
    s:=&r.s
    r.base.entities=MODELS
    testing.expect_value(t,start_cells(s,&r.fs,&r.errors,true),core.Kind.None)
    v:=s.valley
    defer r.base.entities=""
    // As if there was a picture. Nothing is asked of the renderer here.
    v.kinds[0].handle,v.kinds[1].handle=1,2
    s.player.pos={2*CELL_SIZE+100,2000,24}
    wait :: proc(t:^testing.T,s:^Session,r:^Trial) {
        for _ in 0..<20000 {
            if !testing.expect_value(t,follow_cells(s,&r.errors,s.player.pos,{},0),core.Kind.None) do return
            if !hold(s) && s.valley.report.waiting==0 do return
        }
        testing.expect(t,false,"never all there")
    }
    wait(t,s,r)
    seen:[2][dynamic]ms.Instance
    groups:[2][2]ms.Copies
    defer for list in seen do delete(list)
    for &list,after in seen {
        if after==1 {
            by:=centre_on(s,s.player.pos)
            testing.expect_value(t,by,move.Vec{-2*CELL_SIZE,0,0})
            wait(t,s,r)
        }
        list_things(&v.things,&v.look)
        list_copies(v,s.player.pos)
        if !testing.expect_value(t,len(v.look.groups),2) do return
        groups[after]={v.look.groups[0],v.look.groups[1]}
        for p in v.look.places do append(&list,ms.Instance{at=p.at-s.player.pos,turn=p.turn})
        for g,k in v.look.groups do for p in v.look.places[g.first:][:g.count] {
            way:=p.at-s.player.pos
            testing.expect(t,move.length(way)<=v.kinds[k].reach)
        }
    }
    testing.expect_value(t,groups[0],groups[1])
    // The eye is at 100 2000 of its cell. Of the first kind, at 10 20 of each, those within 6000 units are -4186, -90 and 4006 away
    // to the east and -1980 and 2116 to the north. Of the second only the one just west of the border is within 1500.
    testing.expect_value(t,groups[0][0].count,6)
    testing.expect_value(t,groups[0][1].count,1)
    if !testing.expect_value(t,len(seen[0]),len(seen[1])) do return
    // The areas are asked in another order when the centre is elsewhere only if they came anew, which they did not.
    for p,i in seen[0] do testing.expect_value(t,seen[1][i],p)
}

@(test)
damaged_copies :: proc(t:^testing.T) {
    defer free_all(context.temp_allocator)
    kinds,count,ok:=copy_kinds(MODELS)
    testing.expect(t,ok && count==2 && kinds[1].model=="models/b.md3" && kinds[1].reach==1500.5)
    for bad in ([?]string{`{ "classname" "copies" "model" "a" }`,`{ "classname" "copies" "reach" "5" }`,`{ "classname" "copies" "model" "a" "reach" "nan" }`,`{ "classname" "copies"`}) {
        _,_,ok=copy_kinds(bad)
        testing.expect(t,!ok,bad)
    }
    list,why:=read_copies(`{ "classname" "thing" } { "classname" "copy" "of" "1" "origin" "1 2 3.06" } { "classname" "copy" "of" "0" "origin" "4 5 6" }`,2,{1,0,0})
    testing.expect(t,why=="" && len(list)==2 && list[0].kind==0 && list[1].at=={0,2,3})
    delete(list)
    for bad in ([?]string{`{ "classname" "copy" "of" "2" "origin" "1 2 3" }`,`{ "classname" "copy" "of" "-1" "origin" "1 2 3" }`,`{ "classname" "copy" "origin" "1 2 3" }`,
        `{ "classname" "copy" "of" "0" "origin" "1 2" }`,`{ "classname" "copy" "of" "0" "origin" "1 inf 3" }`,`{ "classname" "copy" "of" "0" "origin" "1 2 3" "angle" "x" }`,`{ "classname" "copy" "of"`}) {
        list,why=read_copies(bad,2,{})
        testing.expect(t,why!="" && list==nil,bad)
    }
    many:=strings.builder_make(context.temp_allocator)
    for i in 0..=COPIES_IN_CELL do fmt.sbprintf(&many,"{{ \"classname\" \"copy\" \"of\" \"0\" \"origin\" \"%d 0 0\" }}\n",i)
    list,why=read_copies(strings.to_string(many),1,{})
    testing.expect(t,why!="" && list==nil)
}
