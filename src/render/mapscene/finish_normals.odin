// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:math"
import models "../../lib/models/md3"
import "../../world"
import md3 "../md3"

// Share a smooth corner across UV seams only when BOTH position and
// authored normal match. Keep the original if the face fan would move
// it by more than three degrees (e.g. a hard bevel or an open seam).
finish_normals :: proc(s:^Scene,mesh:^md3.Surface)->[]Vec {
	if cached,ok:=s.polished[mesh];ok do return cached
	n:=len(mesh.uv)
	if n==0 do return nil
	out:=make([]Vec,len(mesh.points))
	sums:=make(map[models.Point]Vec,n)
	defer delete(sums)
	for start:=0;start<len(out);start+=n {
		clear(&sums)
		points:=mesh.points[start:start+n]
		for p,i in points do out[start+i]=unit(md3.normal(&s.sines,p.normal))
		for j:=0;j<len(mesh.indices);j+=3 {
			t:=mesh.indices[j:j+3]
			a,b,c:=Vec(points[t[0]].xyz),Vec(points[t[1]].xyz),Vec(points[t[2]].xyz)
			face:=unit(cross(b-a,c-a))
			if face==(Vec{}) do continue
			for id,k in t {
				p:=points[id]
				u:=unit(Vec(points[t[(k+1)%3]].xyz)-Vec(p.xyz))
				v:=unit(Vec(points[t[(k+2)%3]].xyz)-Vec(p.xyz))
				angle:=math.acos(clamp(world.dot(u,v),-1,1))
				sums[p]=sums[p]+face*(angle if world.dot(face,out[start+int(id)])>=0 else -angle)
			}
		}
		for p,i in points {
			candidate:=unit(sums[p])
			if world.dot(candidate,out[start+i])>=0.998629535 do out[start+i]=candidate
		}
	}
	if s.polished==nil do s.polished=make(map[^md3.Surface][]Vec)
	s.polished[mesh]=out
	return out
}

// Pack two 12-bit octahedral coordinates in the old RGB bytes.
// The fourth byte still carries per-vertex light intensity.
finish_direction :: proc(n:Vec,light:byte)->[4]byte {
	d:=abs(n.x)+abs(n.y)+abs(n.z)
	v:=[2]f32{n.x,n.y}
	if d>0 do v/=d
	if n.z<0 {
		v={(1-abs(v.y))*(1 if v.x>=0 else -1),(1-abs(v.x))*(1 if v.y>=0 else -1)}
	}
	x,y:=u32((v.x+1)*2047.5+0.5),u32((v.y+1)*2047.5+0.5)
	return {byte(x&255),byte(y&255),byte((x>>8)|((y>>8)<<4)),light}
}
