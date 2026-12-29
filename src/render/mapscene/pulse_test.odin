// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import "../../world"

@(test)
thin_wall_light :: proc(t:^testing.T) {
    // Solid slab one unit thick, source just outside the positive X face.
    sides:[6]world.Side
    planes:[6]world.Plane
    hi:=Vec{0.5,160,160}
    for &p,i in planes {
        sides[i].plane=i32(i)
        p.normal[i/2]=i%2==0 ? 1 : -1
        p.dist=hi[i/2]
        p.kind=u8(i/2) if i%2==0 else 3
        p.signs=0 if i%2==0 else u8(1<<uint(i/2))
    }
    g:=new(Game)
    defer free(g)
    g.bsp={nodes=[]world.Node{{children={-1,-1}}},leaves=[]world.Leaf{{brushes=1}},
           leaf_brushes=[]i32{0},shaders=[]world.Shader{{}},planes=planes[:],
           brushes=[]world.Brush{{sides=sides[:],contents=1,bounds={-hi,hi}}}}
    a:=&g.scene.daylight
    a.enabled=true
    for _ in 0..<2 do pulse(g,{0.625,0,0},{1,0,0})
    testing.expect_value(t,a.pulse_count,1)
    p:=a.pulses[0]
    testing.expect_value(t,p.colour.w,1)
    plane:=p.planes[0]
    testing.expect(t,world.dot(plane.xyz,{0.5,0,0})+plane.w>=0)
    testing.expect(t,world.dot(plane.xyz,{-0.5,0,0})+plane.w<0)
    begin_frame(g,10)
    testing.expect_value(t,a.pulse_count,0)
}
