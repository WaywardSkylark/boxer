// SPDX-License-Identifier: GPL-2.0-or-later
// BSP layouts and collision rules adapted from Quake III Arena.
// Copyright (C) 1999-2005 Id Software, Inc.
package world

import engine "../core"
import bsp "../lib/bsp/q3bsp"

Vec :: bsp.Vec
Bounds :: bsp.Bounds
Lump :: bsp.Lump
Header :: bsp.Header
Shader :: bsp.Shader
Disk_Plane :: bsp.Disk_Plane
Node :: bsp.Node
Leaf :: bsp.Leaf
Model :: bsp.Model
Disk_Brush :: bsp.Disk_Brush
Side :: bsp.Side
Vertex :: bsp.Vertex
Fog :: bsp.Fog
Surface :: bsp.Surface
name :: bsp.name

Plane :: struct {
	normal: Vec,
	dist: f32,
	kind, signs: u8,
}
Brush :: struct {
	stamp:u64,
	bounds: Bounds,
	sides: []Side,
	contents: i32,
}
World :: struct {
    count:bool,
    counters:Counters,
	stamp:u64,
	patches:[]^Patch,
	scratch:^Intersections,
	no_point_curves:bool,
	temp:Bounds,
	box:Brush,
	box_sides:[6]Side,
	// All disk records borrow this private aligned copy.
	data: []byte,
	entities: string,
	shaders: []Shader,
	planes: []Plane,
	nodes: []Node,
	leaves: []Leaf,
	leaf_surfaces, leaf_brushes: []i32,
	models: []Model,
	brushes: []Brush,
	sides: []Side,
	vertices: []Vertex,
	indices: []i32,
	fogs: []Fog,
	surfaces: []Surface,
	surface_copy: []Surface,
	lightmaps: [][128*128*3]byte,
	lightgrid: [][8]byte,
	visibility: []byte,
	fallback: []byte,
	no_areas, no_curves: bool,
	debug:struct{watch:bool,hit:^Patch},
	clusters, stride, areas: int,
	portals, flood: []i32,
}

destroy :: proc(w: ^World) {
	for p in w.patches {
		if p==nil do continue
		delete(p.facets)
		delete(p.planes)
		free(p)
	}
	delete(w.patches)
	delete(w.surface_copy)
	if w.scratch!=nil do free(w.scratch)
	delete(w.planes)
	delete(w.fallback)
	delete(w.brushes)
	delete(w.portals)
	delete(w.flood)
	delete(w.data)
	w^ = {}
}

plane_of :: proc(normal: Vec, dist: f32) -> Plane {
	p := Plane{normal=normal,dist=dist,kind=3}
	for x,i in normal {
		if x == 1 && p.kind == 3 do p.kind = u8(i)
		if x < 0 do p.signs |= 1<<uint(i)
	}
	return p
}

// Transactional. A failed load leaves the previous level alive.
load :: proc(dst: ^World, bytes: []byte, errors: ^engine.Errors) -> engine.Kind {
	level,reason:=bsp.read(bytes)
	if reason!="" do return engine.raise_error(errors,.Drop,reason)
	// Transfer ownership of the aligned data and any corrected surfaces.
	w:=World{
		data=level.data,entities=level.entities,shaders=level.shaders,
		nodes=level.nodes,leaves=level.leaves,leaf_surfaces=level.leaf_surfaces,
		leaf_brushes=level.leaf_brushes,models=level.models,sides=level.sides,
		vertices=level.vertices,indices=level.indices,fogs=level.fogs,
		surfaces=level.surfaces,surface_copy=level.surface_copy,
		lightmaps=level.lightmaps,lightgrid=level.lightgrid,visibility=level.visibility,
		clusters=level.clusters,stride=level.stride,areas=level.areas,
	}
	committed:=false
	defer if !committed do destroy(&w)
	planes,brushes:=level.planes,level.brushes
	w.planes=make([]Plane,len(planes)+6)
	for p,i in planes do w.planes[i]=plane_of(p.normal,p.dist)
	w.brushes=make([]Brush,len(brushes))
	for d,i in brushes {
		br:=&w.brushes[i]
		br.sides=w.sides[d.first:d.first+d.count]
		br.contents=w.shaders[d.shader].contents
		for axis in 0..<3 {
			br.bounds[0][axis]= -w.planes[br.sides[2*axis].plane].dist
			br.bounds[1][axis]=  w.planes[br.sides[2*axis+1].plane].dist
		}
	}
	if w.visibility==nil {
		w.fallback=make([]byte,w.stride)
		for &b in w.fallback do b=255
	}
	w.portals=make([]i32,w.areas*w.areas)
	w.flood=make([]i32,w.areas)
	reset_portals(&w)
	if !build_patches(&w) do return engine.raise_error(errors,.Drop,"BSP patch limit")
	destroy(dst)
	dst^=w
	committed=true
	return .None
}
