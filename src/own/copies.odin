// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strconv"
import "core:strings"
import "../core"
import ms "../render/mapscene"
import "../render/api"
import w "../world"
import "move"

// What stands in the cells many times over and never moves: lamps, signs, trees. Only for the eye, nothing of it is solid. The base
// map names the models and how far off each is still drawn, in units, and a cell says where they stand in it:
//
//	{ "classname" "copies" "model" "models/street/lamp.md3" "reach" "12800" }
//	{ "classname" "copy" "of" "0" "origin" "100 200 16" "angle" "90" }
//
// "of" counts the models from 0. Places count from where the cell's file does. In a world in areas a cell keeps them from its own
// corner, so they go along when the centre moves.
COPY_KINDS :: 32
COPIES_IN_CELL :: 512 // they fit into SPARE

Copy_Kind :: struct { model:string, reach:f32, handle:api.Handle } // handle 0: cannot be drawn, and the console says why
Standing :: struct { at:move.Vec, turn:quaternion128, kind:i32 }

// The next entity's values for these names, as far as it has them. `more` is false at the end of the text.
@(private="file")
next_entity :: proc(text:^string,names:[]string,values:[]string)->(more,ok:bool) {
    for &v in values do v=""
    open:=ms.token(text)
    if open.kind==.End do return false,true
    if open.kind!=.Open do return true,false
    for {
        key:=ms.token(text)
        if key.kind==.Close do return true,true
        value:=ms.token(text)
        if key.kind!=.Word || value.kind!=.Word do return true,false
        for name,i in names do if name==key.text do values[i]=value.text
    }
}

@(private="file")
finite :: proc(text:string)->(x:f32,ok:bool) {
    x=strconv.parse_f32(text) or_return
    return x,abs(x)<=1e7
}

// From the base map's text. The names stay in it.
@(private)
copy_kinds :: proc(text:string)->(kinds:[COPY_KINDS]Copy_Kind,count:int,ok:bool) {
    rest:=text
    v:[3]string
    for {
        more:=next_entity(&rest,{"classname","model","reach"},v[:]) or_return
        if !more do return kinds,count,true
        if v[0]!="copies" do continue
        if count==COPY_KINDS || v[1]=="" do return
        kinds[count]={model=v[1],reach=finite(v[2]) or_return}
        if kinds[count].reach<=0 do return
        count+=1
    }
}

// From a cell's text, on the loading thread, kind by kind. `corner` is where the file counts from. Says what is wrong.
@(private)
read_copies :: proc(text:string,kinds:int,corner:move.Vec,allocator:=context.allocator)->(list:[]Standing,why:string) {
    DAMAGED :: "the text of a copy is damaged"
    rest:=text
    v:[4]string
    found:=make([dynamic]Standing,context.temp_allocator)
    for {
        more,ok:=next_entity(&rest,{"classname","of","origin","angle"},v[:])
        if !ok do return nil,DAMAGED
        if !more do break
        if v[0]!="copy" do continue
        one:Standing
        kind,number:=strconv.parse_int(v[1],10)
        if !number do return nil,DAMAGED
        if kind<0 || kind>=kinds do return nil,"it has a copy of a model the base map doesn't name"
        one.kind=i32(kind)
        for &x in one.at {
            word,there:=strings.fields_iterator(&v[2])
            x,ok=finite(word)
            if !there || !ok do return nil,DAMAGED
        }
        // To an eighth of a unit: then it is exact wherever the centre is, and a moved centre changes no picture.
        for &x in one.at do x=math.round(x*8)/8
        one.at-=corner
        angle:f32
        if v[3]!="" { angle,ok=finite(v[3]); if !ok do return nil,DAMAGED }
        sin,cos:=math.sincos(angle*math.PI/360)
        one.turn=quaternion(w=cos,x=0,y=0,z=sin)
        if len(found)==COPIES_IN_CELL do return nil,"it has over 512 copies"
        append(&found,one)
    }
    slice.stable_sort_by(found[:],proc(a,b:Standing)->bool { return a.kind<b.kind })
    copied,oops:=slice.clone(found[:],allocator)
    return copied,oops!=nil ? "no memory for its copies" : ""
}

// Before the level is complete, after the things.
@(private)
start_copies :: proc(v:^Valley,base:^w.World,game:^ms.Game,errors:^core.Errors,name:string)->core.Kind {
    ok:bool
    v.kinds,v.kind_count,ok=copy_kinds(base.entities)
    if !ok do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: what it says of copies is damaged.",name))
    if game==nil do return .None
    last:api.Handle
    for id in v.look.models do last=max(last,id)
    for &k in v.kinds[:v.kind_count] {
        id:=ms.register_model(game,k.model) or_return
        if id<=0 || !ms.prepare_copies(game,id) do continue
        // The renderer wants the models in rising order, and each once.
        if id<=last do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: a model for copies is already in use.",name))
        k.handle,last=id,id
    }
    if v.kind_count>0 do v.look.game=game
    return .None
}

// Adds all copies that reach the eye to what is drawn.
list_copies :: proc(v:^Valley,eye:move.Vec) {
    if v.kind_count==0 do return
    l:=&v.look
    most:f32
    for k in v.kinds[:v.kind_count] do if k.handle!=0 do most=max(most,k.reach)
    counts,next:[COPY_KINDS]int
    // Once to count, once to fill.
    for fill in ([2]bool{false,true}) {
        for a in v.live do for &e,i in a.entries {
            if len(e.copies)==0 do continue
            corner:=corner_of(&v.ground,a.first.x+i%AREA,a.first.y+i/AREA)
            // None of a cell whose ground is further off than any reaches.
            far:move.Vec
            for axis in 0..<2 do far[axis]=max(corner[axis]-eye[axis],0,eye[axis]-corner[axis]-v.ground.size)
            if far.x*far.x+far.y*far.y>most*most do continue
            for &c in e.copies {
                k:=&v.kinds[c.kind]
                if k.handle==0 do continue
                at:=corner+c.at
                way:=at-eye
                if way.x*way.x+way.y*way.y+way.z*way.z>k.reach*k.reach do continue
                if !fill { counts[c.kind]+=1; continue }
                l.places[next[c.kind]]={at=at,turn=c.turn}
                next[c.kind]+=1
            }
        }
        if fill do return
        total:=len(l.places)
        for k,i in v.kinds[:v.kind_count] do if k.handle!=0 {
            next[i]=total
            append(&l.groups,ms.Copies{k.handle,total,counts[i]})
            total+=counts[i]
        }
        resize(&l.places,total)
    }
}
