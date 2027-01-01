// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:testing"
import "../core"
import "../lib/physics"
import ms "../render/mapscene"
import w "../world"

@(test)
contact_follows_ground :: proc(t:^testing.T) {
    g:=new(ms.Game)
    defer free(g)
    v:=new(Valley)
    defer free(v)
    v.look.game=g
    floor,base:w.World
    errors:core.Errors
    testing.expect(t,w.load(&floor,tiny({0,0,-32},{256,256,0}),&errors)==.None)
    testing.expect(t,w.load(&base,tiny({0,0,500},{256,256,520}),&errors)==.None)
    defer {w.destroy(&base); w.destroy(&floor)}
    area:Area
    area.worlds[0]=&floor
    cells:=Cells{base=&base,size=256,count={2,1},areas=[]^Area{&area}}
    s:=Session{valley=v,space={world=&base,cells=&cells}}
    a:=&g.scene.daylight
    // Copies alone need none of it.
    daylight(&s,nil)
    testing.expect_value(t,a.mode,0)
    half:=[3]f64{0.3,0.06,0.06}
    foot:=physics.Place{at={255,100,1.92},turn=1}
    foot_mark(&s,foot,half)
    testing.expect(t,a.count==0)
    a.mode=1
    foot_mark(&s,foot,half)
    testing.expect(t,a.count==1 && a.feet[0][0].w>0.95)
    foot.at.z+=2.4
    foot_mark(&s,foot,half)
    testing.expect(t,a.count==2 && abs(a.feet[1][0].w-0.5)<0.04)
    foot.at.z+=3
    foot_mark(&s,foot,half)
    foot.at={258,100,1.92}
    foot_mark(&s,foot,half)
    foot.at.x=100
    floor.brushes[0].contents=32
    foot_mark(&s,foot,half)
    testing.expect(t,a.count==2)
    floor.brushes[0].contents=1
    floor.planes[5]=w.plane_of({0.6,0,0.8},60)
    foot_mark(&s,foot,half)
    testing.expect(t,a.count==3 && a.feet[2][1].x==0.6 && a.feet[2][1].z==0.8)
}
