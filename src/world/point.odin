// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package world

dot :: #force_inline proc(a,b: Vec) -> f32 {
	return a.x*b.x + a.y*b.y + a.z*b.z
}

distance :: #force_inline proc(p: Plane, v: Vec) -> f32 {
	if p.kind<3 do return v[p.kind]-p.dist
	return dot(p.normal,v)-p.dist
}

point_leaf :: proc(w: ^World, p: Vec) -> int {
	if len(w.nodes)==0 do return 0
	n: i32
	for n>=0 {
		node:=&w.nodes[n]
		d:=distance(w.planes[node.plane],p)
		n=node.children[d<0 ? 1 : 0]
	}
	return -1-int(n)
}

model_bounds :: proc(w: ^World, model: int) -> Bounds {
	if model==BOX || model==CAPSULE do return w.temp
	b:=w.models[model].bounds
	return {b[0]-1,b[1]+1}
}

inside :: proc(w: ^World, br: ^Brush, p: Vec) -> bool {
	for x,i in p {
		if x-0.125>br.bounds[1][i] || x+0.125<br.bounds[0][i] do return false
	}
	for side in br.sides {
		pl:=w.planes[side.plane]
		if dot(p,pl.normal)>pl.dist do return false
	}
	return true
}

point_contents :: proc(w: ^World, p: Vec, model:=0) -> i32 {
    if w.count do w.counters.points+=1
	if model==BOX do return inside(w,&w.box,p) ? BODY : 0
	if len(w.nodes)==0 || model<0 || model>=len(w.models) do return 0
	result: i32
	if model==0 {
		l:=w.leaves[point_leaf(w,p)]
		for i in w.leaf_brushes[l.first_brush:l.first_brush+l.brushes] {
			if inside(w,&w.brushes[i],p) do result |= w.brushes[i].contents
		}
	} else {
		m:=w.models[model]
		for i in m.first_brush..<m.first_brush+m.brushes {
			br:=&w.brushes[i]
			if inside(w,br,p) do result |= br.contents
		}
	}
	return result
}

// Keep walking after overflow. The server uses the last non-solid leaf
// to extend a truncated list of clusters.
box_leafnums :: proc(w:^World,b:Bounds,out:[]i32)->(count,last:int,overflow:bool) {
	if len(w.nodes)>0 do collect_leaves(w,b,0,out,&count,&last,&overflow)
	return
}

collect_leaves :: proc(w:^World,b:Bounds,n:i32,out:[]i32,count,last:^int,overflow:^bool) {
	if n<0 {
		k:= -1-n
		if w.leaves[k].cluster!= -1 do last^=int(k)
		if count^>=len(out) { overflow^=true; return }
		out[count^]=k
		count^+=1
		return
	}
	node:=w.nodes[n]
	s:=box_side(b,w.planes[node.plane])
	if s&1!=0 do collect_leaves(w,b,node.children[0],out,count,last,overflow)
	if s&2!=0 do collect_leaves(w,b,node.children[1],out,count,last,overflow)
}
