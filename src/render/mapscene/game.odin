// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:fmt"
import "core:mem"
import "core:strconv"
import "core:strings"
import engine "../../core"
import fs "../../files"
import world "../../world"
import "../api"
import md3 "../md3"
import sh "../script"

Mesh :: struct { name:string, levels:md3.Levels, inline_id:int }
Costume :: struct { name:string, skin:md3.Skin }
Material :: struct { name:string, lm:int, remap:api.Handle, offset:f32, group:Group }
Polygon :: struct { shader:api.Handle, first,count:int, triangles:bool }
Game :: struct {
	files:^fs.System,
	video:[16]Video,
	config:api.Config,
	scene:Scene,
	view:^Camera,
	bsp:world.World,
	tokens:string,
	ready,loading:bool,
	beam, sun_shader:api.Handle,
	default_model_material:Material,
	flares:bool,
	shadows:int,
	portals:bool,
	reverse:[512]int,
	reversed:int,
	missing:[4][dynamic]string,
	shadow_mode:[3]int,
	projection:api.Handle,
	has_volume:bool,
	flare_shader:api.Handle,
	fade:[]Flare,
	frame:u64,
	frame_time:f32,
	view_number:int,
	models:[dynamic]^Mesh,
	skins:[dynamic]^Costume,
	materials:[dynamic]^Material,
	entities:[dynamic]api.Entity,
	lights:[dynamic]Light,
	polys:[dynamic]Polygon,
	verts:[dynamic]api.Poly_Vertex,
	color:[4]byte,
}
game :: proc(data:rawptr) -> ^Game {return cast(^Game)data}
bad :: proc(g:^Game,msg:string) -> engine.Kind {return engine.raise_error(g.files.errors,.Drop,msg)}

shutdown :: proc(g:^Game) {
	for m in g.models {md3.release(&m.levels);delete(m.name);free(m)}
	for c in g.skins {md3.free_skin(&c.skin);delete(c.name);free(c)}
	for p in g.materials {delete(p.name);free(p)}
	delete(g.fade)
	for &v in g.video do delete(v.pixels)
	for names in g.missing {for name in names do delete(name);delete(names)}
	delete(g.models);delete(g.skins);delete(g.materials)
	delete(g.entities);delete(g.lights);delete(g.polys);delete(g.verts)
	destroy(&g.scene)
	world.destroy(&g.bsp)
	g^=Game{shadows=g.shadows,flares=g.flares,files=g.files,config=g.config}
}

begin_level :: proc(data:rawptr,config:^api.Config) -> engine.Kind {
	g:=game(data)
	shutdown(g)
	config^=g.config
	g.scene.settings=defaults
	g.scene.tile_count=1
	md3.init_sines(&g.scene.sines)
	_=mode(&g.scene,{sh.DEPTH_WRITE,.Both,false})
	sh.load(&g.scene.library,g.files) or_return
	g.color=255
	return .None
}

load_world :: proc(data:rawptr,path:string) -> engine.Kind {
	g:=game(data)
	if g.ready || g.scene.w!=nil {return bad(g,"World already loaded")}
	f,ok:=fs.open(g.files,path)
	if !ok {return bad(g,"Missing world")}
	defer fs.close(&f)
	bytes:=fs.read(g.files,&f) or_return
	defer delete(bytes)
	world.load(&g.bsp,bytes[:],g.files.errors) or_return
	g.tokens=g.bsp.entities
	return build(&g.scene,&g.bsp,g.files,true)
}

end_level :: proc(data:rawptr) -> engine.Kind {
	g:=game(data)
	if g.ready {return .None}
	prepare_flares(g) or_return
	shadow_modes(g) or_return
	g.beam=register_material(g,"$whiteimage",-4,true) or_return
	s:=&g.scene
	reserve(&g.entities,1023);reserve(&g.lights,32)
	reserve(&g.polys,2400);reserve(&g.verts,12000)
	for m in g.materials do material_fog(s,&m.group)
	if g.default_model_material.group.program.count!=0 do material_fog(s,&g.default_model_material.group)
	prepare_portals(g)
	if len(s.modes)>512 || len(s.sources)>16384 {return bad(g,"Level resource limit")}
	s.max_vertices+=262144
	s.max_indices+=524288
	reserve(&s.output,s.max_vertices);reserve(&s.indices,s.max_indices)
	reserve(&s.spans,256)
	reserve(&s.batches,cap(s.batches)*(1+int(g.portals))+16384)
	reserve(&s.scratch,max(len(s.vertices),8192))
	s.owner=g
	g.ready=true
	return .None
}

Asset :: enum { Model, Skin, Shader, Font }
missed :: proc(g:^Game,kind:Asset,name:string) -> bool {
	for key in g.missing[kind] do if strings.equal_fold(key,name) {return true}
	return false
}

remember :: proc(g:^Game,kind:Asset,name:string) {
	if len(g.missing[kind])<16384 do append(&g.missing[kind],strings.clone(name))
}

picture_exists :: proc(files:^fs.System,name:string) -> bool {
	if name=="$whiteimage" || strings.equal_fold(name,"*identityLight") {return true}
	stem:=name
	if dot:=strings.last_index_byte(name,'.');dot>strings.last_index_byte(name,'/') {
		for ext in ([4]string{"tga","jpg","jpeg","png"}) {
			if strings.equal_fold(name[dot+1:],ext) {stem=name[:dot];break}
		}
	}
	buf:[72]byte
	for ext in ([4]string{"tga","jpg","jpeg","png"}) {
		if f,ok:=fs.open(files,fmt.bprintf(buf[:],"%s.%s",stem,ext));ok {
			fs.close(&f)
			return true
		}
	}
	return false
}

register_material :: proc(g:^Game,path:string,lm:int,mip:bool,native:=false) -> (id:api.Handle,kind:engine.Kind) {
	if path=="" || len(path)>=64 {return 0,.None}
	for m,i in g.materials {
		if m.lm==lm && strings.equal_fold(m.name,path) {return api.Handle(i+1),.None}
	}
	if missed(g,.Shader,path) {return 0,.None}
	if len(g.materials)>=16384 {return 0,.None}
	m:=new(Material)
	m.name=strings.clone(path)
	m.lm=lm
	name:=shader_stem(m.name)
	p:=&m.group.program
	if body,ok:=sh.lookup(&g.scene.library,name);ok && sh.parse(body,p) {
		log_shader(&g.scene,path)
		sh.finish(p,g.scene.settings.no_detail)
		prepare_finish(&g.scene,&m.group,body)
	} else {
		if !picture_exists(g.files,path) {
			remember(g,.Shader,path)
			delete(m.name);free(m)
			return 0,.None
		}
		p^=sh.implicit(m.name,lm,mip)
		if native do p.stages[0].flags[0]|=NATIVE_IMAGE
	}
	if g.scene.settings.vertex_light && lm!= -4 do vertex_lighting(p,lm)
	register(&g.scene,p,&m.group,lm>=0)
	if lm>=0 do brush_lights(&g.scene,&m.group)
	material_fog(&g.scene,&m.group)
	append(&g.materials,m)
	if g.portals do update_mirrors(g)
	if len(g.scene.modes)>512 || len(g.scene.sources)>16384 {return 0,bad(g,"Pipeline limit")}
	return api.Handle(len(g.materials)),.None
}
register_shader :: proc(data:rawptr,name:string) -> (api.Handle,engine.Kind) {return register_material(game(data),name,-4,true)}
NATIVE_IMAGE :: 1<<22
register_native :: proc(data:rawptr,name:string) -> (api.Handle,engine.Kind) {return register_material(game(data),name,-4,false,true)}
register_no_mip :: proc(data:rawptr,name:string) -> (api.Handle,engine.Kind) {return register_material(game(data),name,-4,false)}

// A missing surface binding selects the renderer default even if the
// public shader table is full. Keep it separate from registered handles.
prepare_model_default :: proc(g:^Game) {
	b:=&g.default_model_material.group
	p:=&b.program
	if p.count!=0 {return}
	p.count=1
	p.stages[0].images[0]="*default"
	p.stages[0].state=sh.DEPTH_WRITE
	p.stages[0].flags[0]=sh.MIP
	sh.finish(p)
	register(&g.scene,p,b,false)
	material_fog(&g.scene,b)
	if g.portals do update_mirrors(g)
}

register_model :: proc(data:rawptr,name:string) -> (id:api.Handle,kind:engine.Kind) {
	g:=game(data)
	for m,i in g.models do if strings.equal_fold(m.name,name) {return api.Handle(i+1),.None}
	if name=="" || len(name)>=64 {return 0,.None}
	if missed(g,.Model,name) {return 0,.None}
	if len(g.models)>=1024 {return 0,.None}
	m:=new(Mesh)
	defer if id==0 {md3.release(&m.levels);free(m)}
	if name[0]=='*' {
		n,ok:=strconv.parse_int(name[1:],10)
		if !ok || n<1 || n>=len(g.bsp.models) {return 0,.None}
		m.inline_id=n
	} else {
		found:=md3.register(&m.levels,g.files,name) or_return
		if !found {remember(g,.Model,name);return 0,.None}
		prepare_model_default(g)
		if len(g.scene.modes)>512 || len(g.scene.sources)>16384 {return 0,bad(g,"Pipeline limit")}
		for &level in m.levels.models[:m.levels.count] {
			for &surface in level.surfaces {
				for &shader in surface.shaders {
					shader.index=register_material(g,world.name(shader.name[:]),-1,true) or_return
					if mat:=material(g,shader.index);mat!=nil && mat.group.program.stages[0].state&FINISH!=0 {
						_=finish_normals(&g.scene,&surface)
					}
				}
			}
		}
	}
	m.name=strings.clone(name)
	append(&g.models,m)
	return api.Handle(len(g.models)),.None
}

register_skin :: proc(data:rawptr,name:string) -> (id:api.Handle,kind:engine.Kind) {
	g:=game(data)
	for c,i in g.skins do if strings.equal_fold(c.name,name) {return api.Handle(i+1),.None}
	if name=="" || len(name)>=64 {return 0,.None}
	if missed(g,.Skin,name) {return 0,.None}
	if len(g.skins)>=1024 {return 0,.None}
	c:=new(Costume)
	defer if id==0 {md3.free_skin(&c.skin);free(c)}
	if len(name)>=5 && strings.equal_fold(name[len(name)-5:],".skin") {
		f,ok:=fs.open(g.files,name)
		if !ok {remember(g,.Skin,name);return 0,.None}
		defer fs.close(&f)
		bytes:=fs.read(g.files,&f) or_return
		defer delete(bytes)
		if !md3.skin(&c.skin,string(bytes[:])) {remember(g,.Skin,name);return 0,.None}
	} else {
		append(&c.skin.entries,md3.Binding{shader=strings.clone(name)})
	}
	for &b in c.skin.entries do b.handle=register_material(g,b.shader,-1,true) or_return
	c.name=strings.clone(name)
	append(&g.skins,c)
	return api.Handle(len(g.skins)),.None
}

register_font :: proc(data:rawptr,name:string,size:i32,font:^api.Font) -> engine.Kind {
	g:=game(data)
	font^={}
	buf:[64]byte
	path:=fmt.bprintf(buf[:],"fonts/fontImage_%d.dat",size<=0 ? 12 : size)
	if missed(g,.Font,path) {return .None}
	f,ok:=fs.open(g.files,path)
	if !ok {remember(g,.Font,path);return .None}
	defer fs.close(&f)
	bytes:=fs.read(g.files,&f) or_return
	defer delete(bytes)
	if len(bytes)!=size_of(api.Font) {return bad(g,"Invalid font data")}
	mem.copy(font,raw_data(bytes),len(bytes))
	for &v in font.glyphs {
		key,valid:=world.name(v.shader_name[:])
		if !valid {return bad(g,"Invalid glyph name")}
		v.shader=register_no_mip(data,key) or_return
	}
	font.name={}
	copy(font.name[:],path)
	return .None
}

remap_shader :: proc(data:rawptr,old,new_name,offset:string) -> engine.Kind {
	g:=game(data)
	from,to:=shader_stem(old),shader_stem(new_name)
	seconds,_:=strconv.parse_f32(offset)
	// Registration may grow the handle table. Read it afresh for each index.
	n:=len(g.materials)
	for i in 0..<n {
		m:=g.materials[i]
		if !strings.equal_fold(shader_stem(m.name),from) {continue}
		h:=register_material(g,new_name,m.lm,true) or_return
		if h==0 {continue}
		m.remap=int(h)==i+1 ? 0 : h
		g.materials[h-1].offset=seconds
	}

	// World and inline geometry share BSP groups, separate from the handle
	// table. They are stable from the end of map loading until shutdown.
	s:=&g.scene
	target:^Group
	matched,fogged:=false,false
	for &b in s.groups {
		name:=shader_stem(world.name(s.w.shaders[b.shader].name[:]))
		if strings.equal_fold(name,from) {
			matched=true
			if b.fog>=0 do fogged=true
		}
		if strings.equal_fold(name,to) do target=&b
	}
	if !matched do return .None
	restore:=strings.equal_fold(from,to)
	if target==nil {
		// R_RemapShader registers a missing destination with lightmap 0.
		h:=register_material(g,new_name,0,true) or_return
		if h==0 do return .None
		target=&g.materials[h-1].group
	} else if fogged && !restore && target.fog_mode<0 {
		material_fog(s,target)
		if g.portals do update_mirrors(g)
		if len(s.modes)>512 do return bad(g,"Pipeline limit")
	}
	target.time_offset=seconds
	for &b in s.groups {
		name:=shader_stem(world.name(s.w.shaders[b.shader].name[:]))
		if strings.equal_fold(name,to) do b.time_offset=seconds
		if strings.equal_fold(name,from) do b.remap=restore ? nil : target
	}
	return .None
}
get_entity_token :: proc(data:rawptr,dst:[]byte) -> (bool,engine.Kind) {
	v:=token(&game(data).tokens)
	if len(dst)>0 do dst[copy(dst[:len(dst)-1],v.text)]=0
	return v.kind!=.End,.None
}
model_bounds :: proc(data:rawptr,id:api.Handle,out:^api.Bounds) -> engine.Kind {
	g:=game(data)
	out^={}
	if id>0 && int(id)<=len(g.models) {
		m:=g.models[id-1]
		if m.inline_id!=0 {out^=g.bsp.models[m.inline_id].bounds}
		else {out^=m.levels.models[0].frames[0].bounds}
	}
	return .None
}
lerp_tag :: proc(data:rawptr,out:^api.Orientation,id:api.Handle,start,end:i32,t:f32,name:string) -> (bool,engine.Kind) {
	g:=game(data)
	out^={axis={{1,0,0},{0,1,0},{0,0,1}}}
	if id<=0 || int(id)>len(g.models) {return false,.None}
	ok:bool
	out^,ok=md3.lerp_tag(&g.models[id-1].levels.models[0],int(start),int(end),t,name)
	return ok,.None
}
light_for_point :: proc(data:rawptr,point:Vec,out:^api.Lighting) -> (bool,engine.Kind) {
	s:=&game(data).scene
	ok:bool
	out^,ok=grid_light(s,point)
	return ok,.None
}
in_pvs :: proc(data:rawptr,a,b:Vec) -> (bool,engine.Kind) {
	w:=game(data).scene.w
	if w==nil || len(w.leaves)==0 {return false,.None}
	x,y:=int(w.leaves[leaf_at(w,a)].cluster),int(w.leaves[leaf_at(w,b)].cluster)
	if x<0 || len(w.visibility)==0 {return true,.None}
	return y>=0 && y<w.clusters && world.cluster_pvs(w,x)[y/8]&(1<<uint(y%8))!=0,.None
}

calls :: proc(g:^Game) -> api.Calls {
	return {
		data=g,begin_level=begin_level,load_world=load_world,end_level=end_level,
		register_toy=register_toy,draw_toy=draw_toy,
		register_model=register_model,register_skin=register_skin,register_shader=register_shader,
		register_native=register_native,register_shader_no_mip=register_no_mip,register_font=register_font,remap_shader=remap_shader,
		get_entity_token=get_entity_token,clear_scene=clear_scene,add_entity=add_entity,
		add_polys=add_polys,add_triangles=add_triangles,project_mark=project_mark,
		add_light=add_light,pulse=pulse,light_for_point=light_for_point,
		render_scene=render_scene,set_color=set_color,draw_stretch_pic=draw_stretch_pic,
		lerp_tag=lerp_tag,model_bounds=model_bounds,in_pvs=in_pvs,mark_fragments=mark_fragments,
	}
}
