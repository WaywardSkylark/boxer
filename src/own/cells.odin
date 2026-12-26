// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math"
import w "../world"
import "move"

// The ground of a map in cells. A brush that touches several cells is in each of them whole, so
// a question is answered by the cells its box touches. A cell that isn't there is nil.
Cells :: struct {
    base:^w.World, // asked every time
    size:f32,
    from,count:[2]int,
    worlds:[]^w.World, // rows of x
}

@(private)
reached :: proc(c:^Cells,lo,hi:f32,axis:int)->(a,b:int) {
    // One unit more, as wide as the tools that write cells sort brushes in.
    a=int(math.floor((lo-1)/c.size))-c.from[axis]
    b=int(math.floor((hi+1)/c.size))-c.from[axis]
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
        world:=c.worlds[y*c.count.x+x]
        if world==nil do continue
        o:=w.trace(world,start,end,{mins,maxs},0,mask)
        solid:=t.startsolid || o.startsolid
        if !t.allsolid && (o.allsolid || o.fraction<t.fraction) do t=o
        t.startsolid=solid
    }
    return t
}

// Which of the cells a point lies in, seen from above, or -1.
cell_at :: proc(c:^Cells,point:move.Vec)->int {
    x,y:=int(math.floor(point.x/c.size))-c.from.x,int(math.floor(point.y/c.size))-c.from.y
    if x<0 || y<0 || x>=c.count.x || y>=c.count.y do return -1
    return y*c.count.x+x
}

contents_cells :: proc(c:^Cells,point:move.Vec)->i32 {
    bits:=w.point_contents(c.base,point)
    k:=cell_at(c,point)
    if k<0 do return bits
    if world:=c.worlds[k];world!=nil do bits|=w.point_contents(world,point)
    return bits
}
