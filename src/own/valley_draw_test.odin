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
    defer { for slot in store.slots { delete(slot.draws); free(slot) }; delete(store.slots); delete(store.pages) }

    // A tiny cell: two surfaces with indices of their own, between them one that isn't drawn.
    shaders:=[2]w.Shader{{contents=1},{contents=1,flags=0x80}}
    copy(shaders[0].name[:],"GROUND")
    corners:=[6]w.Vertex{0={xyz={1,2,3},color={40,50,60,255}},3={xyz={4,5,6}}}
    ids:=[3]i32{0,1,2}
    surfaces:=[3]w.Surface{{kind=3,vertices=3,indices=3},{shader=1,kind=3,vertices=3,indices=3},{kind=3,first_vertex=3,vertices=3,indices=3}}
    world:=w.World{shaders=shaders[:],vertices=corners[:],indices=ids[:],surfaces=surfaces[:]}
    looks:=[1]Look{{"ground",1,&plain.group}}
    entries:=[1]Entry{}
    v:=Valley{entries=entries[:],ground={size=4096,count={1,1}},paint={game=game,gpu=gpu,looks=looks[:]}}
    vertices:[2][6]ms.Draw_Vertex
    indices:[2][6]u32
    parts:[2][3]render.Cell_Part
    why:string
    for piece,k in ([2]^Piece{&entries[0].near,&entries[0].far}) {
        piece.mesh,why=build(&v.paint,&world,{0,1,2},vertices[k][:],indices[k][:],parts[k][:])
        testing.expect_value(t,why,"")
    }
    mesh:=entries[0].near.mesh
    testing.expect(t,len(mesh.vertices)==6 && len(mesh.parts)==2 && mesh.parts[1]=={3,3,1} && mesh.indices[3]==3 && mesh.vertices[3].pos=={4,5,6})
    testing.expect_value(t,mesh.vertices[0].color,[4]byte{160,200,240,255})
    _,why=build(&v.paint,&world,{0,2},vertices[0][:5],indices[0][:],parts[0][:])
    testing.expect(t,why!="")
    looks[0].group=nil
    _,why=build(&v.paint,&world,{0},vertices[0][:],indices[0][:],parts[0][:])
    testing.expect(t,why!="")
    looks[0].group=&plain.group

    e:=&entries[0]
    arrive :: proc(gpu:^render.Renderer,h:render.Cell_Handle) { for slot in gpu.level.cells.slots do if slot.id==h do slot.uploaded=slot.size }
    paint(&v,{}) // no level yet
    testing.expect(t,e.near.handle==0 && v.paint.unseen==0)
    gpu.level.scene=&game.scene
    paint(&v,{})
    testing.expect(t,e.near.handle!=0 && e.far.handle!=0 && !e.near.on && !e.far.on && v.paint.unseen==1)
    paint(&v,{10000,0,0})
    testing.expect_value(t,v.paint.unseen,0)
    arrive(gpu,e.far.handle)
    paint(&v,{})
    testing.expect(t,e.far.on && !e.near.on)
    arrive(gpu,e.near.handle)
    paint(&v,{})
    testing.expect(t,e.near.on && !e.far.on && v.paint.unseen==0)
    for slot in store.slots do testing.expect(t,slot.visible==(slot.id==e.near.handle))
    // The cell goes, and the coarse piece is back in the same picture.
    take_away(&v.paint,&e.near)
    paint(&v,{})
    testing.expect(t,e.near.handle==0 && !e.near.on && e.far.on)
    for slot in store.slots do if slot.id!=0 do testing.expect(t,slot.visible)
    take_away(&v.paint,&e.far)
}
