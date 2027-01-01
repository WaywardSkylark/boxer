// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:math/linalg"
import "../core"
import "../files"
import "../lib/physics"
import ms "../render/mapscene"
import "../things"
import w "../world"
import "move"

// One always active cell. Its things live in positive X,Y just like cell (0,0)
// of a valley. The player still traces the original map and its submodels.
start_room :: proc(s:^Session,fs:^files.System,errors:^core.Errors,game:^ms.Game,lists:^things.Lists)->core.Kind {
    f,found:=files.open(fs,fmt.tprintf("maps/%s.things",s.path))
    if !found do return .None
    bytes,kind:=files.read(fs,&f)
    files.close(&f)
    defer delete(bytes)
    if kind!=.None do return kind
    SIZE :: 65536
    world:=s.space.world
    v:=new(Valley)
    s.valley=v
    v.begun=true
    v.room=new(Cell_Things)
    v.ground={base=world,size=SIZE,count={1,1},areas=make([]^Area,1)}
    a:=new(Area,heap())
    a.worlds[0],a.entries[0].things=world,v.room
    v.ground.areas[0]=a
    append(&v.live,a)
    starts,at,why:=things.parse(string(bytes[:]),{},SIZE,context.allocator,lists)
    if why!=.None do return core.raise_error(errors,.Drop,fmt.tprintf("%.28s.things at %d: %v",s.path,at,why))
    v.room.starts=starts
    v.room.friction=things.PLAIN
    ground,bad:=room_ground(world)
    if bad!=.None do return core.raise_error(errors,.Drop,fmt.tprintf("%.28s ground: %v",s.path,bad))
    v.room.ground=ground
    o:=new(things.World)
    v.things.world=o
    err:=things.init(o,{size=SIZE,floor=world.models[0].bounds[0].z-1024,room=len(starts)+128,lists=lists})
    if err==.None do err=things.enter(o,{},ground,starts)
    if err!=.None do return core.raise_error(errors,.Drop,fmt.tprintf("%.28s things: %v",s.path,err))
    things.set_active(o,{},true)
    s.space.things=&v.things
    find_plans(&v.things.plans,fs)
    if game!=nil {
        if len(v.things.plans.names)>0 do v.things.plans.paint=ms.register_shader(game,"models/plan/paint") or_return
        start_look(&v.look,game,o.def.lists) or_return
    }
    return .None
}

free_room :: proc(c:^Cell_Things) {
    physics.delete_ground(c.ground)
    delete(c.starts)
    free(c)
}

// For each face cut a square by every other half space. Bevel planes
// generally leave no area. Clips and triggers never carry loose things.
room_ground :: proc(world:^w.World)->(physics.Ground,physics.Error) {
    points:[dynamic]move.Vec
    triangles:[dynamic][3]u32
    a,b:[dynamic]move.Vec
    defer delete(points)
    defer delete(triangles)
    defer delete(a)
    defer delete(b)
    m:=world.models[0]
    for brush in world.brushes[m.first_brush:m.first_brush+m.brushes] {
        if brush.contents&1==0 || brush.contents&(0x10000|0x20000|0x40000000)!=0 do continue
        if len(brush.sides)>128 do return {},.Bad_Value
        mid:=(brush.bounds[1]+brush.bounds[0])*0.5
        radius:=move.length(brush.bounds[1]-brush.bounds[0])+1
        for face,i in brush.sides {
            plane:=world.planes[face.plane]
            n:=plane.normal
            center:=mid+n*(plane.dist-move.dot(mid,n))
            up:=move.Vec{0,0,1}
            if abs(n.z)>0.9 do up={1,0,0}
            u:=move.unit(linalg.cross(up,n))*radius
            v:=linalg.cross(n,u)
            resize(&a,0)
            append(&a,center-u-v,center+u-v,center+u+v,center-u+v)
            for side,j in brush.sides {
                if len(a)<3 do break
                if i==j do continue
                p:=world.planes[side.plane]
                resize(&b,0)
                x:=a[len(a)-1]
                dx:=move.dot(p.normal,x)-p.dist
                for y in a {
                    dy:=move.dot(p.normal,y)-p.dist
                    if (dx>0)!=(dy>0) do append(&b,x+(y-x)*(dx/(dx-dy)))
                    if dy<=0 do append(&b,y)
                    x,dx=y,dy
                }
                a,b=b,a
            }
            if len(a)<3 do continue
            first:=u32(len(points))
            append(&points,..a[:])
            for k in 2..<len(a) {
                if move.dot(n,linalg.cross(a[k-1]-a[0],a[k]-a[0]))<0.001 do continue
                append(&triangles,[3]u32{first,first+u32(k-1),first+u32(k)})
            }
        }
    }
    return physics.make_ground(points[:],triangles[:],len(triangles))
}
