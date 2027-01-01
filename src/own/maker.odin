// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:mem"
import "../files"

// Makes the files of a world in areas on the way, from something smaller. An area's package then has a member `part` and may lack
// the files of cells and far.bsp; those that are there are read as always. Its `list` still names every cell with its size and
// counts, and a file made otherwise is refused. What is made must depend on nothing but the part and the place.
//
// Called on the loading threads, at times on two at once with the same part: nothing but `memory` and temporary memory may be
// written. context.allocator can't be used. Neither memory grows. `why` is "" or a constant that goes on from "its area 1_2 ".
Maker :: struct {
    data:rawptr,
    keeps:int, // bytes one area's part takes in `memory` at most, and its file
    temp:int, // bytes one call takes of context.temp_allocator at most, with the file it returns
    open:proc(data:rawptr,file:[]byte,memory:mem.Allocator)->(part:rawptr,why:string), // once for an area. The file is gone afterwards
    cell:proc(data,part:rawptr,at:[2]int)->(file:[]byte,why:string), // at: counted from the area's first, 0 to 7
    far:proc(data,part:rawptr)->(file:[]byte,why:string),
}

// On the areas' loading thread. The part lives as long as the area.
@(private)
open_part :: proc(v:^Valley,a:^Area)->string {
    if v.maker==nil do return "has to be made, which this program can't"
    file,ok:=member(&a.pak,"part",v.maker.keeps)
    if !ok do return "has a part that cannot be read"
    oops:mem.Allocator_Error
    a.room,oops=make([]byte,v.maker.keeps,heap())
    if oops!=nil do return "is too large"
    mem.arena_init(&a.keep,a.room)
    why:string
    a.part,why=v.maker.open(v.maker.data,file,mem.arena_allocator(&a.keep))
    return why
}

@(private)
member :: proc(p:^files.Pak,name:string,most:int)->(data:[]byte,ok:bool) {
    i:=p.index[name] or_return
    if p.entries[i].size>most do return
    read:=files.extract(p,p.entries[i]) or_return
    return read[:],true
}

// In temporary memory.
@(private)
made_cell :: proc(v:^Valley,x,y:int)->(file:[]byte,why:string) {
    a,k:=area_of(&v.ground,x,y)
    return v.maker.cell(v.maker.data,a.part,{k%AREA,k/AREA})
}
