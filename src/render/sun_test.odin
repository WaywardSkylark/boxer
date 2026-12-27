// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:testing"
import ms "mapscene"

@(test)
sun_texels :: proc(t:^testing.T) {
	// Independent of camera yaw and reversed main depth. Positive Z faces
	// the sun and must win a LESS test against the ground.
	a:=ms.Sun{direction={0,0,1},width=640}
	p:=sun_params(&a,true)
	testing.expect(t,p.light[2,2]<0 && p.light[2,3]==0.5 && p.direction.w==1)
	a.centre.x=0.6
	testing.expect(t,p.light==sun_params(&a,false).light)
	a.centre.x=0.7
	q:=sun_params(&a,false)
	testing.expect(t,abs(p.light[0,3]-q.light[0,3])==2.0/SUN_SIZE && q.direction.w==0)
	a.direction={0.81,-0.57,0.083}
	a.centre={-31900,11500,7200}
	r:=sun_params(&a,true)
	for axis in 0..<2 {
		offset:=r.light[axis,3]
		testing.expect(t,offset*f32(SUN_SIZE/2)==f32(int(offset*(SUN_SIZE/2))))
	}
}
