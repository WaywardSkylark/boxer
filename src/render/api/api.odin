// SPDX-License-Identifier: GPL-2.0-or-later
// Data layouts adapted from Quake III Arena tr_types.h and q_shared.h.
// Copyright (C) 1999-2005 Id Software, Inc.
package api

import engine "../../core"

Handle :: i32
Vec :: [3]f32
Axes :: [3]Vec
Color :: [4]f32
Bounds :: [2]Vec
Entity_Type :: enum i32 { Model, Poly, Sprite, Beam, Rail_Core, Rail_Rings, Lightning, Portal_Surface }

RF_MINLIGHT :: 1
RF_THIRD_PERSON :: 2
RF_FIRST_PERSON :: 4
RF_DEPTHHACK :: 8
RF_CROSSHAIR :: 16
RF_NOSHADOW :: 64
RF_LIGHTING_ORIGIN :: 128
RF_SHADOW_PLANE :: 256
RF_WRAP_FRAMES :: 512
RDF_NOWORLDMODEL :: 1
RDF_HYPERSPACE :: 4

// Fixed-width, pointer-free records for the client game and menu boundary.
Entity :: struct {
	kind: Entity_Type,
	renderfx: i32,
	model: Handle,
	lighting_origin: Vec,
	shadow_plane: f32,
	axis: Axes,
	non_normalized_axes: i32,
	origin: Vec,
	frame: i32,
	old_origin: Vec,
	old_frame: i32,
	backlerp: f32,
	skin_num: i32,
	custom_skin, custom_shader: Handle,
	shader_rgba: [4]byte,
	shader_tex_coord: [2]f32,
	shader_time, radius, rotation: f32,
}

Refdef :: struct {
	x, y, width, height: i32,
	fov_x, fov_y: f32,
	view_origin: Vec,
	view_axis: Axes,
	time, flags: i32,
	area_mask: [32]byte,
	text: [8][32]byte,
}

Poly_Vertex :: struct { xyz: Vec, st: [2]f32, modulate: [4]byte }
Orientation :: struct { origin: Vec, axis: Axes }
Fragment :: struct { first_point, num_points: i32 }
Lighting :: struct { ambient, directed, direction: Vec }
Glyph :: struct {
	height, top, bottom, pitch, x_skip, image_width, image_height: i32,
	s, t, s2, t2: f32,
	shader: Handle,
	shader_name: [32]byte,
}
Font :: struct { glyphs: [256]Glyph, scale: f32, name: [64]byte }
Config :: struct {
	renderer, vendor, version: [1024]byte,
	extensions: [8192]byte,
	max_texture_size, num_texture_units: i32,
	color_bits, depth_bits, stencil_bits: i32,
	driver_type, hardware_type, device_supports_gamma: i32,
	texture_compression, texture_env_add_available: i32,
	width, height: i32,
	window_aspect: f32,
	display_frequency, fullscreen, stereo, smp: i32,
}

#assert(size_of(Entity)==140 && size_of(Refdef)==368)
#assert(size_of(Poly_Vertex)==24 && size_of(Orientation)==48 && size_of(Fragment)==8)
#assert(size_of(Glyph)==80 && size_of(Font)==20548 && size_of(Config)==11332)

// Pass data as the first argument. Inputs are borrowed only during the
// call. The caller supplies output storage. Zero is the fallback handle.
// A nil color resets modulation to white. Polygon vertices are contiguous
// groups of vertices_per_poly, with no partial group at the end.
// A rigid part in world space. Axes may include positive scale.
// Use shadow_only for the viewer's hidden body in first person.
Toy_Part :: struct {
	model: Handle,
	origin: Vec,
	axis: Axes,
	shadow_only: bool,
}

Calls :: struct {
	// Register the full-detail MD3 before end_level. Submit once per toy
	// per view. The renderer copies parts and sRGB tint before returning.
	register_toy: proc(rawptr, string) -> (Handle, engine.Kind),
	draw_toy: proc(data: rawptr, parts: []Toy_Part, tint: Color, first_person: bool) -> engine.Kind,
	data: rawptr,
	begin_level: proc(rawptr, ^Config) -> engine.Kind,
	load_world: proc(rawptr, string) -> engine.Kind,
	end_level: proc(rawptr) -> engine.Kind,
	register_model: proc(rawptr, string) -> (Handle, engine.Kind),
	register_skin: proc(rawptr, string) -> (Handle, engine.Kind),
	register_shader: proc(rawptr, string) -> (Handle, engine.Kind),
	register_native: proc(rawptr, string) -> (Handle, engine.Kind), // exact pixels for interface atlases
	register_shader_no_mip: proc(rawptr, string) -> (Handle, engine.Kind),
	register_font: proc(rawptr, string, i32, ^Font) -> engine.Kind,
	remap_shader: proc(rawptr, string, string, string) -> engine.Kind,
	get_entity_token: proc(rawptr, []byte) -> (bool, engine.Kind),
	clear_scene: proc(rawptr) -> engine.Kind,
	add_entity: proc(rawptr, ^Entity) -> engine.Kind,
	add_polys: proc(data: rawptr, shader: Handle, vertices_per_poly: int, vertices: []Poly_Vertex) -> engine.Kind,
	pulse: proc(data:rawptr, at,rgb:Vec),
	add_light: proc(data: rawptr, origin: Vec, intensity: f32, rgb: Vec, additive: bool) -> engine.Kind,
	light_for_point: proc(rawptr, Vec, ^Lighting) -> (bool, engine.Kind),
	render_scene: proc(rawptr, ^Refdef) -> engine.Kind,
	set_color: proc(rawptr, ^Color) -> engine.Kind,
	draw_stretch_pic: proc(data: rawptr, x,y,w,h,s1,t1,s2,t2: f32, shader: Handle) -> engine.Kind,
	lerp_tag: proc(data: rawptr, tag: ^Orientation, model: Handle, start,end: i32, frac: f32, name: string) -> (bool, engine.Kind),
	model_bounds: proc(rawptr, Handle, ^Bounds) -> engine.Kind,
	in_pvs: proc(rawptr, Vec, Vec) -> (bool, engine.Kind),
	// Draw a single triangle list. Project decals into brush-local space (model zero is the world).
	add_triangles: proc(data:rawptr, shader:Handle, vertices:[]Poly_Vertex) -> engine.Kind,
	project_mark: proc(data:rawptr, model:int, at,normal,right,up:Vec, radius:f32, out:[]Poly_Vertex) -> int,
	mark_fragments: proc(data: rawptr, polygon: []Vec, projection: Vec, points: []Vec, fragments: []Fragment) -> (int, engine.Kind),
}
