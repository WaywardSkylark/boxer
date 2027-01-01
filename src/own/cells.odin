// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math"
import "core:mem"
import "../files"
import w "../world"
import "move"

// The ground of a map in cells. A brush that touches several cells is in each of them whole, so
// a question is answered by the cells its box touches. A cell that isn't there is nil.
Cells :: struct {
    base:^w.World, // asked every time
    size:f32,
    from,count:[2]int,
    centre:[2]int, // the cell whose corner all positions in memory count from, see centre_on
    apart:bool, // the file of a cell counts from the corner of its own cell, not from the world's
    areas:[]^Area, // rows of x. One that isn't there is nil
}

AREA :: 8 // cells along one side

Area :: struct {
    first:[2]int, // its first cell, counted from the list's
    worlds:[AREA*AREA]^w.World, // rows of x
    entries:[AREA*AREA]Entry,
    far:Piece, // its cells as seen from afar, in one piece with a part for each
    pak:files.Pak, // its files, unless they are in the game's own
    part:rawptr, // what its cells are made from, see maker.odin
    keep:mem.Arena, // in room, holds the part
    room:[]byte,
    users:int, // cells begun and not yet freed. Atomic, the loading thread counts up
    gone:bool, // no longer wanted, and dropped when nothing uses it
}

// How many areas lie along one side.
across :: proc(cells:int)->int { return (cells+AREA-1)/AREA }

// For a cell counted from the list's first.
area_of :: proc(c:^Cells,x,y:int)->(a:^Area,k:int) {
    if x<0 || y<0 || x>=c.count.x || y>=c.count.y do return nil,0
    return c.areas[y/AREA*across(c.count.x)+x/AREA],y%AREA*AREA+x%AREA
}

world_of :: proc(c:^Cells,x,y:int)->^w.World {
    a,k:=area_of(c,x,y)
    return a!=nil ? a.worlds[k] : nil
}

// Where the corner of a cell of the list is now. Whole cells, so nothing is rounded however far out it lies.
corner_of :: proc(c:^Cells,x,y:int)->move.Vec {
    at:=c.from+{x,y}-c.centre
    return {f32(at.x),f32(at.y),0}*c.size
}

// What has to be taken from a position before this cell's file is asked.
@(private)
shift_of :: proc(c:^Cells,x,y:int)->move.Vec { return c.apart ? corner_of(c,x,y) : {} }

@(private)
reached :: proc(c:^Cells,lo,hi:f32,axis:int)->(a,b:int) {
    // One unit more, as wide as the tools that write cells sort brushes in.
    a=int(math.floor((lo-1)/c.size))+c.centre[axis]-c.from[axis]
    b=int(math.floor((hi+1)/c.size))+c.centre[axis]-c.from[axis]
    return max(a,0),min(b,c.count[axis]-1)
}

trace_cells :: proc(c:^Cells,start,end,mins,maxs:move.Vec,mask:i32)->w.Trace {
    t:=w.trace(c.base,start,end,{mins,maxs},0,mask)
    x0,x1:=reached(c,min(start.x,end.x)+mins.x,max(start.x,end.x)+maxs.x,0)
    y0,y1:=reached(c,min(start.y,end.y)+mins.y,max(start.y,end.y)+maxs.y,1)
    // One map's tree asks the side the move starts on first, and the first of two equal hits counts.
    for i in 0..=x1-x0 do for j in 0..=y1-y0 {
        x:=start.x<end.x || start==end ? x0+i : x1-i
        y:=start.y<end.y || start==end ? y0+j : y1-j
        world:=world_of(c,x,y)
        if world==nil do continue
        off:=shift_of(c,x,y)
        o:=w.trace(world,start-off,end-off,{mins,maxs},0,mask)
        o.endpos=o.fraction==1 ? end : start+(end-start)*o.fraction
        solid:=t.startsolid || o.startsolid
        if !t.allsolid && (o.allsolid || o.fraction<t.fraction) do t=o
        t.startsolid=solid
    }
    return t
}

// Which of the cells a point lies in, seen from above. It may lie outside.
cell_at :: proc(c:^Cells,point:move.Vec)->(x,y:int) {
    return int(math.floor(point.x/c.size))+c.centre.x-c.from.x,int(math.floor(point.y/c.size))+c.centre.y-c.from.y
}

contents_cells :: proc(c:^Cells,point:move.Vec)->i32 {
    bits:=w.point_contents(c.base,point)
    x,y:=cell_at(c,point)
    if world:=world_of(c,x,y);world!=nil do bits|=w.point_contents(world,point-shift_of(c,x,y))
    return bits
}
