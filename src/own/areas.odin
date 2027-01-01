// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:time"
import "../core"
import "../files"
import "../lib/cells"
import "../render"
import ms "../render/mapscene"
import w "../world"
import "move"

// A list of kind 2 names areas of 8 x 8 cells, not cells. Each is a package of its own beside the map,
// maps/NAME/X_Y.pk3, with the lines of its cells, their files and its far ground. X and Y count from the list's
// first area, and everything in the package from its own first cell, so areas with the same in them can be the same
// file. They come and go around the player as cells do, only further out, so that the size of the world decides
// nothing but the length of the list.
FAR_LOADED :: 98304 // 3 km
FAR_KEPT :: 114688
FAR_MEMORY :: 64<<20

// What the list says of an area. The loading thread writes why, and the main thread reads it once the area failed.
Line :: struct {
    bytes,vertices,indices,surfaces:int, // of its far ground. 0 bytes: nothing is there
    path:string,
    why:string, // a constant
}

// An area outlives its memory in the grid while cells of it are on their way out, and it is made on one
// thread and dropped on another.
@(private)
heap :: proc()->runtime.Allocator { return runtime.heap_allocator() }

@(private)
drop_area :: proc(a:^Area) {
    context.allocator=heap()
    for e in a.entries do delete(e.loose)
    files.close_pak(&a.pak)
    delete(a.room)
    free(a)
}

@(private)
read_areas :: proc(v:^Valley,text:^string)->bool {
    wide:=across(v.ground.count.x)
    v.lines=make([]Line,wide*wide)
    for line in strings.split_lines_iterator(text) {
        f:=strings.fields(line,context.temp_allocator)
        if len(f)==0 do continue
        if len(f)!=10 do return false
        x:=strconv.parse_int(f[0],10) or_return
        y:=strconv.parse_int(f[1],10) or_return
        if x<0 || y<0 || x>=wide || y>=wide do return false
        l:=&v.lines[y*wide+x]
        if l.bytes!=0 do return false
        read_numbers(f[2:],{"file","vertices","indices","surfaces"},{&l.bytes,&l.vertices,&l.indices,&l.surfaces}) or_return
        if l.bytes<=0 || l.bytes>v.far_bytes do return false
        for n in ([3]int{l.vertices,l.indices,l.surfaces}) do if n<0 || n>l.bytes do return false
    }
    return true
}

@(private)
start_areas :: proc(v:^Valley,fs:^files.System,name:string,no_loader:bool)->cells.Error {
    v.fs,v.name=fs,name
    def:=cells.Def{size=v.ground.size*AREA,must=KEPT,active=KEPT,load=FAR_LOADED,free=FAR_KEPT,ahead=AHEAD,budget=FAR_MEMORY+(v.maker!=nil ? 64*v.maker.keeps : 0), // no more areas than that lie within reach
        temp=5*v.far_bytes+512<<10+(v.maker!=nil ? v.maker.temp+3*v.maker.keeps : 0),no_loader=no_loader}
    return cells.init(&v.wide,def,{v,measure_area,load_area,finish_area,free_area})
}

@(private="file")
index_of :: proc(v:^Valley,cell:cells.Cell)->(k:int,at:[2]int) {
    at={int(cell.x)-v.ground.from.x/AREA,int(cell.y)-v.ground.from.y/AREA}
    wide:=across(v.ground.count.x)
    if at.x<0 || at.y<0 || at.x>=wide || at.y>=wide do return -1,at
    return at.y*wide+at.x,at
}

@(private="file")
measure_area :: proc(data:rawptr,cell:cells.Cell)->cells.Need {
    v:=cast(^Valley)data
    k,at:=index_of(v,cell)
    if k<0 || v.lines[k].bytes==0 do return {}
    l:=&v.lines[k]
    if l.path=="" {
        name:=fmt.tprintf("maps/%s/%d_%d.pk3",v.name,at.x,at.y)
        f,there:=files.open(v.fs,name)
        // shortcut: only as a file of its own, read packages inside packages when a game needs to ship one file.
        if !there || f.loose==nil { l.why="is missing" }
        else do l.path=fmt.aprintf("%s/%s",files.which(v.fs,name),name)
        files.close(&f)
    }
    if l.path=="" do return {block= -1}
    drawn:=v.paint.gpu!=nil ? l.vertices*size_of(ms.Draw_Vertex)+l.indices*size_of(u32)+l.surfaces*(size_of(render.Cell_Part)+1) : 0
    return {block=drawn+SPARE,beside=v.maker!=nil ? v.maker.keeps : 0}
}

// On a loading thread of its own.
@(private="file")
load_area :: proc(data:rawptr,work:^cells.Work)->cells.Answer {
    v:=cast(^Valley)data
    k,at:=index_of(v,work.cell)
    l:=&v.lines[k]
    a,oops:=new(Area,heap())
    if oops!=nil { l.why="is too large"; return .Failed }
    a.first=at*AREA
    l.why=read_area(v,a,l,work.memory)
    if l.why!="" { drop_area(a); return .Failed }
    work.user=a
    return .Done
}

@(private="file")
read_area :: proc(v:^Valley,a:^Area,l:^Line,memory:runtime.Allocator)->string {
    opened:bool
    {
        context.allocator=heap()
        opened=files.open_pak(&a.pak,l.path,0)
    }
    context.allocator=context.temp_allocator
    if !opened do return "cannot be read"
    list,ok:=member(&a.pak,"list",256<<10)
    if !ok do return "has no list"
    has_part:="part" in a.pak.index
    if has_part do if why:=open_part(v,a);why!="" do return why
    text:=string(list)
    for line in strings.split_lines_iterator(&text) {
        if len(line)==0 do continue
        at,e,with_ground,fine:=read_line(line)
        if !fine || min(at.x,at.y)<0 || max(at.x,at.y)>=AREA || with_ground!=(v.most.ground>0) do return "has a damaged list"
        if e.bytes>v.most.bytes || e.ground>v.most.ground || e.rim>v.most.rim || e.count>v.most.count do return "has a cell beyond the list's limits"
        i,there:=a.pak.index[fmt.tprintf("%d_%d.bsp",at.x,at.y)]
        if !there && !has_part do return "lacks the file of a cell"
        e.made=!there
        if there {
            e.pak,e.entry=&a.pak,a.pak.entries[i]
            if e.entry.size!=e.bytes do return "has a cell of another size"
        }
        own:=&a.entries[at.y*AREA+at.x]
        if own.bytes!=0 do return "has a cell twice"
        own^=e
    }
    if v.paint.gpu==nil do return ""
    bytes:[]byte
    if "far.bsp" in a.pak.index || !has_part {
        read:bool
        bytes,read=member(&a.pak,"far.bsp",l.bytes)
        if !read do return "has no far ground"
    } else {
        why:string
        bytes,why=v.maker.far(v.maker.data,a.part)
        if why!="" do return why
        if len(bytes)!=l.bytes do return "has far ground of another size than the list's"
    }
    far:w.World
    errors:=new(core.Errors)
    if w.load(&far,bytes,errors)!=.None do return "has a damaged far ground"
    leaves:[AREA*AREA]int
    for &leaf,i in far.leaves do if leaf.surfaces>0 {
        // Counted from the area's own corner. Trees reach over the border, but never half a cell.
        x:=int(math.floor(f32(leaf.bounds[0].x+leaf.bounds[1].x)/2/v.ground.size))
        y:=int(math.floor(f32(leaf.bounds[0].y+leaf.bounds[1].y)/2/v.ground.size))
        if min(x,y)<0 || max(x,y)>=AREA || leaves[y*AREA+x]!=0 do return "has far ground of another"
        k:=y*AREA+x
        leaves[k]=i+1
    }
    context.allocator=memory
    why:string
    a.far.mesh,why=build_far(&v.paint,&far,&leaves,make([]ms.Draw_Vertex,l.vertices),make([]u32,l.indices),make([]render.Cell_Part,l.surfaces),make([]u8,l.surfaces))
    return why
}

@(private="file")
finish_area :: proc(data:rawptr,work:^cells.Work)->cells.Answer {
    v:=cast(^Valley)data
    k,_:=index_of(v,work.cell)
    a:=cast(^Area)work.user
    if old:=v.ground.areas[k];old!=nil {
        // Back before the last one was dropped. Its cells may still be in use.
        old.far,old.gone=a.far,false
        drop_area(a)
        work.user=old
        return .Done
    }
    if _,oops:=append(&v.live,a);oops!=nil { v.lines[k].why="has no memory"; return .Failed }
    v.ground.areas[k]=a
    return .Done
}

@(private="file")
free_area :: proc(data:rawptr,work:^cells.Work,reached:cells.Reached)->cells.Answer {
    v:=cast(^Valley)data
    k,_:=index_of(v,work.cell)
    a:=cast(^Area)work.user
    if a==nil do return .Done
    if v.ground.areas[k]!=a { drop_area(a); return .Done }
    take_away(&v.paint,&a.far)
    a.gone=true
    return .Done
}

// After the cells have been asked from the same place, so that none of a gone area is still wanted.
@(private="file")
sweep_areas :: proc(v:^Valley) {
    each: #reverse for a,i in v.live {
        if !a.gone || sync.atomic_load(&a.users)>0 do continue
        for k in 0..<AREA*AREA {
            at:=v.ground.from+a.first+{k%AREA,k/AREA}
            if cells.state(&v.grid,{i32(at.x),i32(at.y)})!=.Gone do continue each
        }
        at:=a.first/AREA
        v.ground.areas[at.y*across(v.ground.count.x)+at.x]=nil
        unordered_remove(&v.live,i)
        drop_area(a)
    }
}

@(private)
middle_of :: proc(v:^Valley)->cells.Cell { return {i32(v.ground.centre.x),i32(v.ground.centre.y)} }

// The same place among areas instead of cells.
@(private="file")
area_at :: proc(v:^Valley,at:move.Vec)->cells.Place {
    p:=cells.from_world(middle_of(v),at,v.ground.size)
    area:=cells.Cell{i32(math.floor(f32(p.cell.x)/AREA)),i32(math.floor(f32(p.cell.y)/AREA))}
    inside:=p.cell-area*AREA
    return {area,p.at+{f32(inside.x),f32(inside.y),0}*v.ground.size}
}

// Moves the centre under the player once they are more cells from it than the list allows, and what the walk keeps with
// it. `by` is to be added to every other position in memory. Call before follow_cells.
centre_on :: proc(s:^Session,at:move.Vec)->(by:move.Vec) {
    v:=s.valley
    if v==nil || v.step==0 do return {}
    now:=cells.from_world(middle_of(v),at,v.ground.size).cell
    way:=[2]int{int(now.x),int(now.y)}-v.ground.centre
    if max(abs(way.x),abs(way.y))<=v.step || max(abs(now.x),abs(now.y))>2048 do return {} // or not a place
    v.ground.centre+=way
    by=move.Vec{f32(-way.x),f32(-way.y),0}*v.ground.size
    s.player.pos+=by
    for &shot in s.launcher.shots do shot.at+=by
    for &burst in s.launcher.bursts do burst.at+=by
    return by
}

// Both grids. Cells are only asked for where their area is there, since it knows their size.
@(private)
update_areas :: proc(v:^Valley,at,speed:move.Vec,share:time.Duration)->(failed:string,err:cells.Error) {
    wide:=cells.update(&v.wide,area_at(v,at),speed,share/2) or_return
    for c in wide.changes do if c.now==.Failed {
        k,place:=index_of(v,c.cell)
        return fmt.tprintf("its area %d_%d %s",place.x,place.y,k>=0 ? v.lines[k].why : "is unknown"),.None
    }
    if wide.missing>0 { v.report={missing=wide.missing,waiting=wide.waiting,ready=v.report.ready,bytes=wide.bytes}; return }
    v.report=cells.update(&v.grid,cells.from_world(middle_of(v),at,v.ground.size),speed,share/2) or_return
    v.report.waiting+=wide.waiting
    v.report.bytes+=wide.bytes
    sweep_areas(v)
    return
}
