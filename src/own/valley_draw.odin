// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:strings"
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
Piece :: struct { mesh:render.Cell_Mesh, handle:render.Cell_Handle, on:bool }

Paint :: struct {
    game:^ms.Game,
    gpu:^render.Renderer,
    looks:[]Look, // the loading thread reads them, so they never change
    vertices:[]ms.Draw_Vertex, // of all far pieces
    indices:[]u32,
    parts:[]render.Cell_Part,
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
        if n>=min(len(parts),render.CELL_PARTS) do return {},"over 64 surfaces to draw"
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
    return {vertices[:v],indices[:i],parts[:n]},""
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
    vertices,indices,parts:=p.vertices,p.indices,p.parts
    for &l in far.leaves {
        if l.surfaces==0 do continue
        // Trees reach over the border, but never half a cell.
        middle:=move.Vec{f32(l.bounds[0].x+l.bounds[1].x)/2,f32(l.bounds[0].y+l.bounds[1].y)/2,0}
        k:=cell_at(&v.ground,middle)
        why:="it lies outside the cells"
        mesh:render.Cell_Mesh
        if k>=0 && v.entries[k].far.mesh.parts==nil do mesh,why=build(p,&far,far.leaf_surfaces[l.first_surface:][:l.surfaces],vertices,indices,parts)
        if why!="" do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: far ground: %s.",s.path,why))
        v.entries[k].far.mesh=mesh
        vertices,indices,parts=vertices[len(mesh.vertices):],indices[len(mesh.indices):],parts[len(mesh.parts):]
    }
    return .None
}

@(private)
take_away :: proc(p:^Paint,piece:^Piece) {
    if piece.handle!=0 do _=render.remove_cell(p.gpu,piece.handle)
    piece^={}
}

@(private)
stop_paint :: proc(v:^Valley) {
    for &e in v.entries do take_away(&v.paint,&e.far)
    delete(v.paint.looks)
    delete(v.paint.vertices)
    delete(v.paint.indices)
    delete(v.paint.parts)
}

// Once for each picture, after the cells have come and gone.
@(private)
paint :: proc(v:^Valley,at:move.Vec) {
    p:=&v.paint
    p.unseen=0
    if p.gpu==nil || p.gpu.level.scene==nil || p.gpu.level.loading do return
    turn :: proc(p:^Paint,piece:^Piece,on:bool) {
        if piece.on!=on && render.show_cell(p.gpu,piece.handle,on) do piece.on=on
    }
    for &e,k in v.entries {
        for piece in ([2]^Piece{&e.near,&e.far}) do if piece.handle==0 && len(piece.mesh.parts)>0 {
            // Without room the far piece stays, and the next picture tries again.
            result:render.Cell_Result
            piece.handle,result=render.add_cell(p.gpu,piece.mesh)
            if result==.Invalid do piece.mesh={}
        }
        near:=e.near.on || render.cell_ready(p.gpu,e.near.handle)
        far:=!near && (e.far.on || render.cell_ready(p.gpu,e.far.handle))
        turn(p,&e.near,near)
        turn(p,&e.far,far)
        if e.near.handle==0 || near do continue
        lo:=move.Vec{f32(v.ground.from.x+k%v.ground.count.x),f32(v.ground.from.y+k/v.ground.count.x),0}*v.ground.size-at
        if max(lo.x,-lo.x-v.ground.size,lo.y,-lo.y-v.ground.size)<=NEEDED do p.unseen+=1
    }
}
