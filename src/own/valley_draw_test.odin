// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:testing"
import "../render"
import ms "../render/mapscene"
import w "../world"

// Without a graphics card: a cell is ready once its slot counts as uploaded.
@(test)
one_piece_in_each_place :: proc(t:^testing.T) {
    game:=new(ms.Game)
    defer free(game)
    plain:=ms.Material{name="ground"}
    plain.group.program.count,plain.group.program.sort=1,3
    plain.group.program.stages[0].rgb=.Vertex
    append(&game.materials,&plain)
    defer delete(game.materials)
    game.scene.owner=game
    gpu:=new(render.Renderer)
    defer free(gpu)
    store:=&gpu.level.cells
    defer { for slot in store.slots do render.free_slot(slot); delete(store.slots); delete(store.pages) }

    // A tiny cell: two surfaces with indices of their own, between them one that isn't drawn.
    shaders:=[2]w.Shader{{contents=1},{contents=1,flags=0x80}}
    copy(shaders[0].name[:],"GROUND")
    corners:=[6]w.Vertex{0={xyz={1,2,3},color={40,50,60,255}},3={xyz={4,5,6}}}
    ids:=[3]i32{0,1,2}
    surfaces:=[3]w.Surface{{kind=3,vertices=3,indices=3},{shader=1,kind=3,vertices=3,indices=3},{kind=3,first_vertex=3,vertices=3,indices=3}}
    world:=w.World{shaders=shaders[:],vertices=corners[:],indices=ids[:],surfaces=surfaces[:]}
    looks:=[1]Look{{"ground",1,&plain.group}}
    area:=Area{users=1}
    v:=Valley{ground={size=4096,count={1,1}},paint={game=game,gpu=gpu,looks=looks[:]}}
    append(&v.live,&area)
    defer delete(v.live)
    e:=&area.entries[0]
    vertices:[2][6]ms.Draw_Vertex
    indices:[2][6]u32
    parts:[2][3]render.Cell_Part
    why:string
    for piece,k in ([2]^Piece{&e.near,&area.far}) {
        piece.mesh,why=build(&v.paint,&world,{0,1,2},vertices[k][:],indices[k][:],parts[k][:])
        testing.expect_value(t,why,"")
    }
    area.far.mesh.pieces={0,0}
    mesh:=e.near.mesh
    testing.expect(t,len(mesh.vertices)==6 && len(mesh.parts)==2 && mesh.parts[1]=={3,3,1} && mesh.indices[3]==3 && mesh.vertices[3].pos=={4,5,6})
    testing.expect_value(t,mesh.vertices[0].color,[4]byte{160,200,240,255})
    _,why=build(&v.paint,&world,{0,2},vertices[0][:5],indices[0][:],parts[0][:])
    testing.expect(t,why!="")
    looks[0].group=nil
    _,why=build(&v.paint,&world,{0},vertices[0][:],indices[0][:],parts[0][:])
    testing.expect(t,why!="")
    looks[0].group=&plain.group

    arrive :: proc(gpu:^render.Renderer,h:render.Cell_Handle) { for slot in gpu.level.cells.slots do if slot.id==h do slot.uploaded=slot.size }
    shown :: proc(a:^Area)->[2]bool { near,far:=pieces_shown(a,0); return {near,far} }
    paint(&v,{}) // no level yet
    testing.expect(t,e.near.handle==0 && v.paint.unseen==0)
    gpu.level.scene=&game.scene
    paint(&v,{})
    testing.expect(t,e.near.handle!=0 && area.far.handle!=0 && shown(&area)=={false,false} && v.paint.unseen==1)
    paint(&v,{10000,0,0})
    testing.expect_value(t,v.paint.unseen,0)
    arrive(gpu,area.far.handle)
    paint(&v,{})
    testing.expect(t,shown(&area)=={false,true})
    arrive(gpu,e.near.handle)
    paint(&v,{})
    testing.expect(t,shown(&area)=={true,false} && v.paint.unseen==0)
    for slot in store.slots do testing.expect(t,(slot.shown&1!=0)==(slot.id==e.near.handle))
    // The cell goes, and the coarse piece is back in the same picture.
    take_away(&v.paint,&e.near)
    paint(&v,{})
    testing.expect(t,e.near.handle==0 && shown(&area)=={false,true})
    for slot in store.slots do if slot.id!=0 do testing.expect(t,slot.shown&1!=0)
    take_away(&v.paint,&area.far)
}

// Two cells of an area with two looks each: by look first, then by cell.
@(test)
far_ground_by_look :: proc(t:^testing.T) {
    game:=new(ms.Game)
    defer free(game)
    plain:[2]ms.Material
    looks:[2]Look
    shaders:[2]w.Shader
    for &m,i in plain {
        m.group.program.count,m.group.program.sort=1,3
        looks[i]={i==0 ? "earth" : "stone",i32(i+1),&m.group}
        copy(shaders[i].name[:],looks[i].name)
        shaders[i].contents=1
    }
    corners:[12]w.Vertex
    for &c,i in corners do c.xyz.x=f32(i)
    surfaces:[4]w.Surface
    for &s,i in surfaces do s={shader=i32(i%2),kind=3,first_vertex=i32(3*i),vertices=3,indices=3}
    far:=w.World{shaders=shaders[:],vertices=corners[:],indices={0,1,2},surfaces=surfaces[:],leaf_surfaces={0,1,2,3},
        leaves={{first_surface=0,surfaces=2},{first_surface=2,surfaces=2}}}
    p:=Paint{game=game,looks=looks[:]}
    leaves:[AREA*AREA]int
    leaves[9],leaves[3]=1,2
    vertices:[12]ms.Draw_Vertex
    indices:[12]u32
    parts:[4]render.Cell_Part
    pieces:[4]u8
    mesh,why:=build_far(&p,&far,&leaves,vertices[:],indices[:],parts[:],pieces[:])
    testing.expect_value(t,why,"")
    testing.expect(t,pieces=={3,9,3,9} && parts=={{0,3,1},{3,3,1},{6,3,2},{9,3,2}} && len(mesh.pieces)==4)
    testing.expect(t,vertices[0].pos.x==6 && vertices[3].pos.x==0 && vertices[6].pos.x==9)
    _,why=build_far(&p,&far,&leaves,vertices[:],indices[:],parts[:],pieces[:3])
    testing.expect(t,why!="")
}
