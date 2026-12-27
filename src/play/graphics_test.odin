// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:os"
import "core:testing"
import c "../console"
import "../files"
import "../render"
import "../render/api"
import ms "../render/mapscene"
import md3 "../render/md3"
import sh "../render/script"
import "../world"

@(test)
graphics_controls :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    files.init(&p.fs,&p.engine.errors,"")
    defer files.destroy(&p.fs)
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    d:=p.display
    g:=&d.scene
    s:=&g.scene
    restart:=proc(p:^Program) {
        g:=&p.display.scene
        assert(mode_settings(&p.shell.console)==.None)
        assert(ms.begin_level(g,&p.modules.media.config)==.None)
        level_settings(p)
        assert(live_settings(p)==.None)
        assert(ms.end_level(g)==.None)
    }
    restart(p)
    testing.expect(t,p.modules.media.config.device_supports_gamma==1 && d.gpu.gamma==1)
    testing.expect(t,s.settings==ms.defaults && g.shadows==1 && !g.flares)
    testing.expect(t,render.sampler_info(d.textures,8).mipmapMode==.LINEAR)

    // A successful Alt+Enter changes the actual mode before registration.
    // Keep the requested value while the window forces zero.
    testing.expect(t,number(p,"r_overBrightBits")==1 && s.settings.overbright==0)
    g.config.fullscreen=1
    restart(p)
    testing.expect(t,s.settings.overbright==1)
    p.own.walking=true
    level_settings(p)
    testing.expect(t,s.settings.overbright==0)
    p.own.walking=false
    c.set(con,"r_overBrightBits","3")
    testing.expect(t,number(p,"r_overBrightBits")==1)
    restart(p)
    testing.expect(t,s.settings.overbright==2)
    g.config.color_bits=16
    restart(p)
    testing.expect(t,s.settings.overbright==1)
    g.config.color_bits,g.config.fullscreen=32,0
    restart(p)
    testing.expect(t,s.settings.overbright==0 && number(p,"r_overBrightBits")==3)

    data:[8*8*4]byte
    mip:=proc(d:^Display,data:[]byte)->int {
        return render.picture_base({8,8,data},true,d.textures.picmip).width
    }
    curve:=proc(s:^ms.Scene)->int {
        grid:=new(ms.Grid)
        defer free(grid)
        for i in 0..<3 {
            for j in 0..<3 do grid[i][j].pos={f32(j*64),f32(i*64),j==1 ? 64 : 0}
        }
        patch:=ms.Patch{width=3,height=3}
        ms.subdivide(grid,&patch,s.settings.subdivisions)
        return patch.width
    }
    fine:=curve(s)
    testing.expect(t,!d.textures.weighted_mips)
    c.set(con,"r_simpleMipMaps","0")
    testing.expect(t,number(p,"r_simpleMipMaps")==1)
    for v in ([][2]string{{"r_picmip","2"},{"r_subdivisions","20"},{"r_vertexLight","1"},
                          {"r_ext_texture_filter_anisotropic","1"},{"r_ext_max_anisotropy","8"}}) {
        c.set(con,v[0],v[1])
    }
    testing.expect(t,mip(d,data[:])==4 && !s.settings.vertex_light)
    w:=world.World{nodes=[]world.Node{{children={-1,-1}}},planes=[]world.Plane{{}},leaves=[]world.Leaf{{cluster= -1,surfaces=1,bounds={{5,-1,-1},{10,1,1}}}},
                   leaf_surfaces=[]i32{0}}
    s.w=&w
    s.has_sky=true
    s.sky_materials=make([]ms.Sky_Material,1)
    w.surfaces=[]world.Surface{{kind=1,indices=3,vertices=3}}
    w.indices=[]i32{0,1,2}
    resize(&s.vertices,ms.OUTER_VERTICES)
    append(&s.vertices,ms.Vertex{pos={5,-1,-1}},ms.Vertex{pos={5,1,-1}},ms.Vertex{pos={5,0,1}})
    s.faces=make([]ms.Face,1)
    s.faces[0].picture=ms.SKY_FACE
    s.faces[0].start=ms.OUTER_VERTICES
    s.light_bounds=make([]ms.Light_Bounds,1)
    s.light_bounds[0].box={{5,-1,-1},{10,1,1}}
    append(&s.leaf_order,0)
    camera:=ms.camera({},1)
    ms.draw_world(s,&camera)
    testing.expect(t,len(s.batches)==1 && s.batches[0].sky)
    ms.add_light(g,{},100,1,false)
    testing.expect(t,len(g.lights)==1)
    for v in ([][2]string{{"r_fastsky","1"},{"r_dynamiclight","0"},{"cg_shadows","2"},{"r_flares","1"},
                          {"r_lodbias","1"},{"r_gamma","2"},{"r_textureMode","GL_LINEAR_MIPMAP_NEAREST"}}) {
        c.set(con,v[0],v[1])
    }
    testing.expect(t,begin_frame(p)==.None)
    ms.draw_world(s,&camera)
    ms.add_light(g,{},100,1,false)
    testing.expect(t,len(s.batches)==0 && len(g.lights)==0)
    testing.expect(t,s.modes[g.shadow_mode[0]].state==ms.STENCIL_ADD && !g.flares && g.fade==nil)
    c.set(con,"r_flares","2")
    testing.expect(t,begin_frame(p)==.None && g.flares && len(g.fade)>0)
    testing.expect(t,d.gpu.gamma==2 && render.sampler_info(d.textures,8).mipmapMode==.NEAREST)
    testing.expect(t,md3.lod({{-1,-1,-1},{1,1,1}},3,10,1,s.settings.lod_scale,s.settings.lod_bias)==1)
    c.set(con,"cg_shadows","3")
    c.set(con,"r_flares","0")
    testing.expect(t,begin_frame(p)==.None && g.projection==0 && g.shadow_mode[0]== -1 && !g.flares)
    restart(p)
    testing.expect(t,d.textures.weighted_mips && mip(d,data[:])==2 && curve(s)<fine)
    testing.expect(t,g.projection==0 && g.shadow_mode[0]== -1 && s.settings.vertex_light)
    sampler:=render.sampler_info(d.textures,4)
    testing.expect(t,bool(sampler.anisotropyEnable) && sampler.maxAnisotropy==4)
    prog:=sh.implicit("wall",0)
    ms.vertex_lighting(&prog,0)
    testing.expect(t,prog.count==1 && prog.stages[0].rgb==.Exact && prog.stages[0].images[0]=="wall")
    for time in ([]i32{0,511}) {
        ms.begin_frame(g,time)
        r:=api.Refdef{width=640,height=480,fov_x=90,fov_y=75,flags=api.RDF_HYPERSPACE|api.RDF_NOWORLDMODEL,time=time}
        testing.expect(t,ms.render_scene(g,&r)==.None && len(s.spans)==1 && s.spans[0].flash==1+int(time&255))
    }
    c.set(con,"r_fullbright","1")
    c.set(con,"r_lightmap","1")
    c.set(con,"r_mapOverBrightBits","0")
    c.set(con,"r_intensity","2")
    c.set(con,"r_greyscale","0.5")
    c.set(con,"r_mapGreyScale","1")
    testing.expect(t,live_settings(p)==.None && s.settings.lightmap && !s.settings.fullbright)
    testing.expect(t,s.settings.map_shift==0 && d.textures.intensity==1)
    restart(p)
    testing.expect(t,s.settings.fullbright && s.settings.map_shift== -2 && d.textures.intensity==2)
    testing.expect(t,s.settings.grey==0.5 && s.settings.map_grey==1)
}

@(test)
numbered_shots :: proc(t:^testing.T) {
    path,err:=os.make_directory_temp("","shots-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(path)
    defer os.remove_all(path)
    p:=new(Program)
    defer free(p)
    c.init(&p.shell.console,&p.engine.errors)
    defer c.destroy(&p.shell.console)
    files.init(&p.fs,&p.engine.errors,path)
    defer files.destroy(&p.fs)
    buf:[512]byte
    p.display=new(Display)
    defer close_display(p)
    shot:Screenshot
    name:=shot_path(p,&shot,buf[:])
    testing.expect(t,name=="baseq3/screenshots/shot0000.tga")
    testing.expect(t,files.try_write_home(&p.fs,name,[]byte{1}))
    name=shot_path(p,&shot,buf[:])
    testing.expect(t,name=="baseq3/screenshots/shot0001.tga")
    testing.expect(t,files.try_write_home(&p.fs,name,[]byte{2}))
    shot_saved(p,&shot)
    testing.expect(t,p.display.shot_numbers["baseq3"][0]==2)
    name=shot_path(p,&shot,buf[:])
    testing.expect(t,name=="baseq3/screenshots/shot0002.tga")
    testing.expect(t,files.try_write_home(&p.fs,name,[]byte{3}))
    shot_saved(p,&shot)
    testing.expect(t,p.display.shot_numbers["baseq3"][0]==3)
    shot.jpg=true
    testing.expect(t,shot_path(p,&shot,buf[:])=="baseq3/screenshots/shot0000.jpg")
}
