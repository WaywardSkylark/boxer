// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:strings"
import "core:sync"
import "../core"
import "../files"
import "../render"
import "../render/api"
import ms "../render/mapscene"
import w "../world"
import "move"

// The picture of a map in cells: each cell is drawn as its coarse piece from NAME/far.bsp until the
// real one has reached the graphics card. Both change places in the same picture.
Look :: struct { name:string, handle:api.Handle, group:^ms.Group } // no group: cells can't use it
Piece :: struct { mesh:render.Cell_Mesh, handle:render.Cell_Handle, shown:u64 } // a bit for each part that can hide alone

Paint :: struct {
    game:^ms.Game,
    gpu:^render.Renderer,
    looks:[]Look, // the loading thread reads them, so they never change
    vertices:[]ms.Draw_Vertex, // of all far pieces
    indices:[]u32,
    parts:[]render.Cell_Part,
    pieces:[]u8,
    unseen:int, // cells near the player still on their way to the graphics card
}

// Everything the base map names, before the level is complete.
@(private)
start_paint :: proc(p:^Paint,base:^w.World)->core.Kind {
    p.looks=make([]Look,len(base.shaders))
    for &l,i in p.looks {
        s:=&base.shaders[i]
        l.name=w.name(s.name[:])
        // Sky, water and what isn't drawn stay in the base map.
        if s.contents&1==0 || s.flags&(0x80|4)!=0 do continue
        l.handle=ms.register_material(p.game,l.name,-3,true) or_return
        if m:=ms.material(p.game,l.handle);m!=nil && render.cell_group(&m.group) do l.group=&m.group
    }
    return .None
}

@(private)
hidden :: proc(world:^w.World,s:^w.Surface)->bool { return s.kind==4 || world.shaders[s.shader].flags&(0x80|4)!=0 }

// Fills the slices from their front and returns what it used. As the scene does it for a map in one piece.
// shortcut: colours come from the vertices, read the lightmap here when a cell has one.
@(private)
build :: proc(p:^Paint,world:^w.World,ids:[]i32,vertices:[]ms.Draw_Vertex,indices:[]u32,parts:[]render.Cell_Part)->(mesh:render.Cell_Mesh,why:string) {
    v,i,n:=0,0,0
    settings:=&p.game.scene.settings
    camera:ms.Camera
    for id in ids {
        s:=&world.surfaces[id]
        if hidden(world,s) do continue
        if v+int(s.vertices)>len(vertices) || i+int(s.indices)>len(indices) do return {},"its counts aren't the list's"
        if n>=len(parts) do return {},"too many surfaces to draw"
        look:^Look
        name:=w.name(world.shaders[s.shader].name[:])
        for &l in p.looks do if l.group!=nil && strings.equal_fold(l.name,name) { look=&l; break }
        if look==nil do return {},"a material isn't in the base map or not plain"
        program:=&look.group.program
        for corner,k in world.vertices[s.first_vertex:][:s.vertices] {
            one:=ms.vertex(corner,-3,settings.overbright,uint(settings.map_shift+2),settings.map_grey)
            vertices[v+k]={one.pos,ms.coordinates(&program.stages[0],&one,&camera,0),ms.shade(program,&program.stages[0],&one,&camera,0,nil,settings.overbright)}
        }
        for x,k in world.indices[s.first_index:][:s.indices] do indices[i+k]=u32(v)+u32(x)
        parts[n]={u32(i),u32(s.indices),look.handle}
        v+=int(s.vertices)
        i+=int(s.indices)
        n+=1
    }
    return {vertices[:v],indices[:i],parts[:n],nil},""
}

@(private)
load_far :: proc(s:^Session,fs:^files.System,errors:^core.Errors)->core.Kind {
    v:=s.valley
    p:=&v.paint
    f,found:=files.open(fs,fmt.tprintf("maps/%s/far.bsp",s.path))
    if !found do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: its far ground is missing.",s.path))
    data,kind:=files.read(fs,&f)
    files.close(&f)
    defer delete(data)
    if kind!=.None do return kind
    far:w.World
    defer w.destroy(&far)
    w.load(&far,data[:],errors) or_return
    p.vertices=make([]ms.Draw_Vertex,len(far.vertices))
    p.indices=make([]u32,len(far.indices))
    p.parts=make([]render.Cell_Part,len(far.leaf_surfaces))
    p.pieces=make([]u8,len(far.leaf_surfaces))
    leaves:=make([][AREA*AREA]int,len(v.ground.areas),context.temp_allocator)
    for &l,i in far.leaves {
        if l.surfaces==0 do continue
        first,k:=leaf_cell(v,&l)
        a,_:=area_of(&v.ground,first.x,first.y)
        at:=first.y/AREA*across(v.ground.count.x)+first.x/AREA
        if a==nil || leaves[at][k]!=0 do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: far ground: it lies outside the cells.",s.path))
        leaves[at][k]=i+1
    }
    vertices,indices,parts,pieces:=p.vertices,p.indices,p.parts,p.pieces
    for a,k in v.ground.areas {
        why:string
        a.far.mesh,why=build_far(p,&far,&leaves[k],vertices,indices,parts,pieces)
        if why!="" do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: far ground: %s.",s.path,why))
        m:=&a.far.mesh
        vertices,indices,parts,pieces=vertices[len(m.vertices):],indices[len(m.indices):],parts[len(m.parts):],pieces[len(m.pieces):]
    }
    return .None
}

// Whose far ground a leaf holds: the first cell of the area, and which of its cells. The area may lie outside.
@(private)
leaf_cell :: proc(v:^Valley,l:^w.Leaf)->(first:[2]int,k:int) {
    // Trees reach over the border, but never half a cell.
    x,y:=cell_at(&v.ground,{f32(l.bounds[0].x+l.bounds[1].x)/2,f32(l.bounds[0].y+l.bounds[1].y)/2,0})
    if min(x,y)<0 || max(x,y)>=v.ground.count.x do return {-1,-1},0
    return {x/AREA,y/AREA}*AREA,y%AREA*AREA+x%AREA
}

// The far ground of an area, `leaves` counted from 1. By material first, so that cells side by side draw in one call.
@(private)
build_far :: proc(p:^Paint,far:^w.World,leaves:^[AREA*AREA]int,vertices:[]ms.Draw_Vertex,indices:[]u32,parts:[]render.Cell_Part,pieces:[]u8)->(mesh:render.Cell_Mesh,why:string) {
    ids:=make([]i32,len(pieces),context.temp_allocator)
    n:=0
    for material in 0..<len(far.shaders) do for leaf,k in leaves do if leaf>0 {
        l:=&far.leaves[leaf-1]
        for id in far.leaf_surfaces[l.first_surface:][:l.surfaces] {
            if int(far.surfaces[id].shader)!=material || hidden(far,&far.surfaces[id]) do continue
            if n>=len(pieces) do return {},"its counts aren't the list's"
            ids[n],pieces[n]=id,u8(k)
            n+=1
        }
    }
    mesh,why=build(p,far,ids[:n],vertices,indices,parts)
    mesh.pieces=pieces[:n]
    return
}

@(private)
take_away :: proc(p:^Paint,piece:^Piece) {
    if piece.handle!=0 do _=render.remove_cell(p.gpu,piece.handle)
    piece^={}
}

@(private)
stop_paint :: proc(v:^Valley) {
    for a in v.live do take_away(&v.paint,&a.far)
    delete(v.paint.looks)
    delete(v.paint.vertices)
    delete(v.paint.indices)
    delete(v.paint.parts)
    delete(v.paint.pieces)
}

// Once for each picture, after the cells have come and gone.
@(private)
paint :: proc(v:^Valley,at:move.Vec) {
    p:=&v.paint
    p.unseen=0
    if p.gpu==nil || p.gpu.level.scene==nil || p.gpu.level.loading do return
    turn :: proc(p:^Paint,piece:^Piece,shown:u64) {
        if piece.shown!=shown && render.show_pieces(p.gpu,piece.handle,shown) do piece.shown=shown
    }
    add :: proc(p:^Paint,piece:^Piece,corner:[2]int) {
        if piece.handle!=0 || len(piece.mesh.parts)==0 do return
        // Without room the far piece stays, and the next picture tries again.
        result:render.Cell_Result
        piece.handle,result=render.add_cell(p.gpu,piece.mesh,corner)
        if result==.Invalid do piece.mesh={}
    }
    g:=&v.ground
    size:=int(g.size)
    p.gpu.level.cells.centre=g.centre*size
    for a in v.live {
        far:=~u64(0)
        if sync.atomic_load(&a.users)>0 do for &e,k in a.entries {
            cell:=g.from+a.first+{k%AREA,k/AREA}
            add(p,&e.near,g.apart ? cell*size : 0)
            if e.near.handle==0 do continue
            if e.near.shown!=0 || render.cell_ready(p.gpu,e.near.handle) {
                turn(p,&e.near,~u64(0))
                far&~=1<<uint(k)
                continue
            }
            cell-=g.centre
            lo:=move.Vec{f32(cell.x),f32(cell.y),0}*g.size-at
            if max(lo.x,-lo.x-v.ground.size,lo.y,-lo.y-v.ground.size)<=NEEDED do p.unseen+=1
        }
        add(p,&a.far,g.apart ? (g.from+a.first)*size : 0)
        if a.far.handle!=0 do turn(p,&a.far,far)
    }
}

// Whether a cell shows its near piece, and its far one.
pieces_shown :: proc(a:^Area,k:int)->(near,far:bool) { return a.entries[k].near.shown!=0,a.far.shown>>uint(k)&1!=0 }
