// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_shader.c. Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import engine "../../core"
import sh "../script"

Settings :: struct {
	single_shader,no_cull,no_curves,no_entities,no_portals,no_vis,lock_pvs,clear_color,no_bind:bool,
	light_scales:bool,
	ambient,directed,near,flare_size,flare_fade,factor,units,debug_sort:f32,
	measure,tris,normals,draw_sun,debug_light,print_shaders:bool,
	images:int,
	fullbright, lightmap, no_light_backs:bool,
	curve_error, rail_width, core_width, segment:f32,
	map_shift:int, // relative to the stock two baked bits
	map_grey, grey:f32,
	overbright:uint, // effective display bits for this registration, 0..2
	subdivisions, lod_scale:f32,
	lod_bias:int,
	fast_sky, no_lights, vertex_light, no_world, no_detail, no_night:bool,
}

identity_light :: #force_inline proc(bits:uint) -> f32 {
	return 1/f32(int(1)<<bits)
}

// The viewer can construct a Scene directly, without a client console.
defaults :: Settings{subdivisions=4,lod_scale=5,curve_error=250,rail_width=16,core_width=6,segment=32,
                     light_scales=true,ambient=0.6,directed=1,near=4,flare_size=40,flare_fade=7,factor= -1,units= -2}

effects :: proc(g:^Game,shadows:int,flares:bool) -> engine.Kind {
	if g.shadows!=shadows {
		g.shadows=shadows
		if g.ready do shadow_modes(g) or_return
	}
	if g.flares!=flares {
		g.flares=flares
		if g.ready && flares && g.fade==nil do prepare_flares(g) or_return
	}
	if g.scene.settings.draw_sun && g.sun_shader==0 && g.files!=nil {
		g.sun_shader=register_material(g,"sun",-1,true) or_return
	}
	if g.scene.settings.tris || g.scene.settings.normals || g.scene.collision!=nil {
		_=mode(&g.scene,{LINES|sh.DEPTH_OFF,.Both,false})
	}
	if g.portals do update_mirrors(g)
	if len(g.scene.modes)>len(g.reverse) {return bad(g,"Level mode limit")}
	return .None
}

// GL1 VertexLightingCollapse chooses the least modified diffuse texture.
vertex_lighting :: proc(p:^sh.Shader,lm:int) {
	if p.count<2 {return}
	a,b:=&p.stages[0],&p.stages[1]
	if p.sort==3 {
		best,score:=0,-1000
		for &v,i in p.stages[:p.count] {
			rank:=0
			if v.lightmap do rank-=100
			if v.tc!=.Texture do rank-=5
			if v.mod_count!=0 do rank-=5
			if v.rgb!=.Identity && v.rgb!=.Identity_Lighting do rank-=3
			if rank>score {score,best=rank,i}
		}
		state:=(a.state &~ 255)|sh.DEPTH_WRITE
		a^=p.stages[best]
		a.state=state
		a.rgb=lm== -1 ? .Diffuse : .Exact
		a.alpha=.Skip
	} else {
		if a.lightmap do a^=b^
		if a.rgb==.Inverse_Entity || b.rgb==.Inverse_Entity ||
		   (a.rgb==.Wave && b.rgb==.Wave && ((a.rgb_wave.fn==.Saw && b.rgb_wave.fn==.Inverse) ||
		                                     (a.rgb_wave.fn==.Inverse && b.rgb_wave.fn==.Saw))) {
			a.rgb=.Identity_Lighting
		}
	}
	p.count=1
}
