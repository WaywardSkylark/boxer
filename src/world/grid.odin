// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package world

import "core:math"

Patch :: struct {
	bounds:Bounds,
	planes:[]Plane,
	facets:[]Facet,
	contents,flags:i32,
	stamp:u64,
}
Facet :: struct {
	surface,n:int,
	border:[26]int,
	inward:[26]bool,
}

// One scratch grid is reused across all patches of a level.
Grid :: struct {
	width,height:int,
	wrap_x,wrap_y:bool,
	v:[129][129]Vec,
	cell:[129][129][2]int,
	planes:[4096]Plane,
	facets:[1024]Facet,
	np,nf:int,
	failed:bool,
}

same_column :: proc(g:^Grid,i,j:int)->bool {
	for y in 0..<g.height {
		for d in g.v[i][y]-g.v[j][y] {
			if abs(f64(d))>0.1 do return false
		}
	}
	return true
}

remove_column :: proc(g:^Grid,i:int) {
	g.width-=1
	for k in i..<g.width do g.v[k]=g.v[k+1]
}

subdivide :: proc(g:^Grid)->bool {
	g.wrap_x=same_column(g,0,g.width-1)
	for i:=0; i+2<g.width; {
		split:=false
		for j in 0..<g.height {
			a,b,c:=g.v[i][j],g.v[i+1][j],g.v[i+2][j]
			d:=((a+b)*0.5+(b+c)*0.5)*0.5-(a+c)*0.5
			if f32(math.sqrt(f64(norm2(d))))>=16 { split=true; break }
		}
		if !split {
			remove_column(g,i+1)
			i+=1
			continue
		}
		if g.width+2>len(g.v) do return false
		for k:=g.width-1; k>i+1; k-=1 do g.v[k+2]=g.v[k]
		for j in 0..<g.height {
			a,b,c:=g.v[i][j],g.v[i+1][j],g.v[i+2][j]
			l,r:=(a+b)*0.5,(b+c)*0.5
			g.v[i+1][j],g.v[i+2][j],g.v[i+3][j]=l,(l+r)*0.5,r
		}
		g.width+=2
	}
	for i:=0; i+1<g.width; {
		if same_column(g,i,i+1) { remove_column(g,i+1) } else { i+=1 }
	}
	return true
}

cross :: proc(a,b:Vec)->Vec {
	return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x}
}

add_plane :: proc(g:^Grid,p:Plane)->int {
	if g.np==len(g.planes) { g.failed=true; return -1 }
	g.planes[g.np]=p
	g.np+=1
	return g.np-1
}

triangle :: proc(g:^Grid,a,b,c:Vec)->int {
	n:=cross(c-a,b-a)
	if normalize(&n)==0 do return -1
	for p,i in g.planes[:g.np] {
		if dot(n,p.normal)<0 do continue
		if abs(f64(dot(a,p.normal)-p.dist))<=0.1 &&
		   abs(f64(dot(b,p.normal)-p.dist))<=0.1 &&
		   abs(f64(dot(c,p.normal)-p.dist))<=0.1 { return i }
	}
	return add_plane(g,plane_of(n,dot(a,n)))
}

edge :: proc(g:^Grid,cell:[2]int,v:[4]Vec,k:int)->int {
	t:=int(k==2 || k==3 || k==5)
	p:=cell[t]
	if p<0 do p=cell[1-t]
	if p<0 do return -1
	from:=[6]int{0,1,2,3,2,0}
	to:=[6]int{1,2,3,0,0,2}
	a,b:=v[from[k]],v[to[k]]
	up:=(k==2 || k==3 ? b : a)+g.planes[p].normal*4
	return triangle(g,a,b,up)
}

mesh :: proc(g:^Grid)->bool {
	n,m:=g.width-1,g.height-1
	for x in 0..<n {
		for y in 0..<m {
			a,b,c,d:=g.v[x][y],g.v[x+1][y],g.v[x+1][y+1],g.v[x][y+1]
			g.cell[x][y]={triangle(g,a,b,c),triangle(g,c,d,a)}
			if g.failed do return false
		}
	}
	for x in 0..<n {
		for y in 0..<m {
			v:=[4]Vec{g.v[x][y],g.v[x+1][y],g.v[x+1][y+1],g.v[x][y+1]}
			cell:=g.cell[x][y]
			b:=[4]int{-1,-1,-1,-1}
			if y>0 || g.wrap_y do b[0]=g.cell[x][(y+m-1)%m][1]
			if y+1<m || g.wrap_y do b[2]=g.cell[x][(y+1)%m][0]
			if x>0 || g.wrap_x do b[3]=g.cell[(x+n-1)%n][y][0]
			if x+1<n || g.wrap_x do b[1]=g.cell[(x+1)%n][y][1]
			// Order matters when edges share a newly created plane.
			order:=[4]int{0,2,3,1}
			for k in order {
				if b[k]<0 || b[k]==cell[k/2] do b[k]=edge(g,cell,v,k)
			}
			if cell[0]==cell[1] {
				facet(g,cell[0],v[:],b[:])
			} else {
				for t in 0..<2 {
					other:=cell[1-t]
					if other<0 do other=b[2-2*t]
					if other<0 do other=edge(g,cell,v,4+t)
					borders:=[3]int{b[t*2],b[t*2+1],other}
					points:=[3]Vec{v[t*2],v[t*2+1],v[2-2*t]}
					facet(g,cell[t],points[:],borders[:])
				}
			}
			if g.failed do return false
		}
	}
	return true
}

extend :: proc(b:^Bounds,v:Vec) {
	for x,i in v {
		if x<b[0][i] do b[0][i]=x
		if x>b[1][i] do b[1][i]=x
	}
}

build_patches :: proc(w:^World)->bool {
	g:^Grid
	defer if g!=nil do free(g)
	w.patches=make([]^Patch,len(w.surfaces))
	total:=0
	for s,i in w.surfaces {
		if s.kind!=2 do continue
		if g==nil { g=new(Grid); w.scratch=new(Intersections) }
		g.np,g.nf=0,0
		g.width,g.height=int(s.columns),int(s.rows)
		for v,j in w.vertices[s.first_vertex:s.first_vertex+s.vertices] {
			g.v[j%g.width][j/g.width]=v.xyz
		}
		if !subdivide(g) do return false
		for x in 0..<max(g.width,g.height) {
			for y in 0..<x do g.v[x][y],g.v[y][x]=g.v[y][x],g.v[x][y]
		}
		g.width,g.height=g.height,g.width
		g.wrap_y=g.wrap_x
		if !subdivide(g) || !mesh(g) do return false
		total+=g.np*size_of(Plane)+g.nf*size_of(Facet)
		if total>256*1024*1024 do return false
		p:=new(Patch)
		w.patches[i]=p
		p.contents,p.flags=w.shaders[s.shader].contents,w.shaders[s.shader].flags
		p.planes=make([]Plane,g.np)
		p.facets=make([]Facet,g.nf)
		copy(p.planes,g.planes[:g.np])
		copy(p.facets,g.facets[:g.nf])
		p.bounds={{99999,99999,99999},{-99999,-99999,-99999}}
		for &col in g.v[:g.width] {
			for v in col[:g.height] do extend(&p.bounds,v)
		}
		p.bounds[0]-=1
		p.bounds[1]+=1
	}
	return true
}
