// SPDX-License-Identifier: GPL-2.0-or-later
package play

import c "../console"
import "../core"
import "../render"
import ms "../render/mapscene"
import sh "../shell"

graphics_settings :: proc(con:^c.Console)->core.Kind {
    for v in ([]struct{name,val:string,bits:u32}{
        {"r_dlightBacks","1",c.ARCHIVE},{"r_lodCurveError","250",c.CHEAT|c.ARCHIVE},
        {"r_railWidth","16",c.ARCHIVE},{"r_railCoreWidth","6",c.ARCHIVE},{"r_railSegmentLength","32",c.ARCHIVE},
        {"r_nocurves","0",c.CHEAT},{"r_drawentities","1",c.CHEAT},{"r_noportals","0",c.CHEAT},{"r_nocull","0",c.CHEAT},
        {"r_novis","0",c.CHEAT},{"r_lockpvs","0",c.CHEAT},{"r_singleShader","0",c.CHEAT|c.LATCH},
        {"r_clear","0",c.CHEAT},{"r_nobind","0",c.CHEAT},{"r_debugSort","0",c.CHEAT},
        {"r_ambientScale","0.6",c.CHEAT},{"r_directedScale","1",c.CHEAT},
        {"r_offsetfactor","-1",c.CHEAT},{"r_offsetunits","-2",c.CHEAT},{"r_znear","4",c.CHEAT},
        {"r_flareSize","40",c.CHEAT},{"r_flareFade","7",c.CHEAT},
        {"r_measureOverdraw","0",c.CHEAT},
        {"r_showtris","0",c.CHEAT},{"r_shownormals","0",c.CHEAT},{"r_debugSurface","0",c.CHEAT},
        {"r_debugSurfaceUpdate","1",0},{"r_showcluster","0",c.CHEAT},{"r_speeds","0",c.CHEAT},
        {"r_debugLight","0",c.TEMP},{"r_showImages","0",c.TEMP},{"r_printShaders","0",0},
        {"r_drawSun","0",c.ARCHIVE},
        {"r_fullbright","0",c.LATCH},{"r_lightmap","0",0},
        {"r_mapOverBrightBits","2",c.LATCH},{"r_intensity","1",c.LATCH},
        {"r_mapGreyScale","0",c.ARCHIVE|c.LATCH},{"r_greyscale","0",c.ARCHIVE|c.LATCH},
        {"r_ext_multisample","0",c.ARCHIVE|c.LATCH},
        {"r_detailTextures","1",c.ARCHIVE|c.LATCH},
        {"r_simpleMipMaps","1",c.ARCHIVE|c.LATCH},
        {"r_picmip","1",c.ARCHIVE|c.LATCH},{"r_subdivisions","4",c.ARCHIVE|c.LATCH},
        {"r_vertexLight","0",c.ARCHIVE|c.LATCH},{"r_lodbias","0",c.ARCHIVE},
        {"r_ext_texture_filter_anisotropic","0",c.ARCHIVE|c.LATCH},
        {"r_ext_max_anisotropy","2",c.ARCHIVE|c.LATCH},
        {"r_textureMode","GL_LINEAR_MIPMAP_LINEAR",c.ARCHIVE},
        {"r_sun","2",c.ARCHIVE},{"r_night","1",c.ARCHIVE|c.LATCH},
        {"r_dynamiclight","1",c.ARCHIVE},{"r_fastsky","0",c.ARCHIVE},
        {"cg_shadows","1",c.ARCHIVE},{"r_flares","0",c.ARCHIVE},
        {"r_overBrightBits","1",c.ARCHIVE|c.LATCH},
        {"r_gamma","1",c.ARCHIVE},{"r_screenshotJpegQuality","90",c.ARCHIVE},
        {"r_lodscale","5",c.CHEAT},{"r_drawworld","1",c.CHEAT},
    }) {
        setting:=c.get(con,v.name,v.val,v.bits) or_return
        if v.name=="r_ext_multisample" do c.check_range(con,setting,-1,64,true)
        if v.name=="r_picmip" do c.check_range(con,setting,0,16,true)
        if v.name=="r_intensity" do c.check_range(con,setting,1,255,false)
        if v.name=="r_mapOverBrightBits" do c.check_range(con,setting,0,8,true)
        if v.name=="r_znear" do c.check_range(con,setting,0.001,200,false)
        if v.name=="r_gamma" do c.check_range(con,setting,0.5,3,false)
    }
    return .None
}

level_settings :: proc(p:^Program) {
    d,s:=p.display,&p.shell
    o:=&d.scene.scene.settings
    // R_SetColorMappings uses the actual window mode, including fallback
    // after a failed switch. Preserve the archived request in a window.
    cfg:=&d.scene.config
    o.overbright=0
    // Our own maps look the same in a window and in full screen. Only Quake's are made for its brighter full screen.
    if !local_game(p) && cfg.fullscreen!=0 && cfg.device_supports_gamma!=0 {
        limit:=cfg.color_bits>16 ? 2 : 1
        o.overbright=uint(clamp(number(p,"r_overBrightBits"),0,limit))
    }
    o.single_shader=sh.enabled(s,"r_singleShader")
    o.fullbright=sh.enabled(s,"r_fullbright")
    o.map_shift=number(p,"r_mapOverBrightBits")-2
    o.map_grey=clamp(sh.value(s,"r_mapGreyScale"),-1,1)
    o.grey=clamp(sh.value(s,"r_greyscale"),0,1)
    o.subdivisions=sh.value(s,"r_subdivisions")
    o.no_night=!sh.enabled(s,"r_night")
    o.no_detail=!sh.enabled(s,"r_detailTextures")
    o.vertex_light=sh.enabled(s,"r_vertexLight")
    d.textures={samples=smoothing_samples(p),intensity=sh.value(s,"r_intensity"),weighted_mips=number(p,"r_simpleMipMaps")==0,
                picmip=number(p,"r_picmip"),filter=render.filter_mode(get(p,"r_textureMode"))}
    if sh.enabled(s,"r_ext_texture_filter_anisotropic") {
        d.textures.anisotropy=sh.value(s,"r_ext_max_anisotropy")
    }
}

live_settings :: proc(p:^Program)->core.Kind {
    d,s:=p.display,&p.shell
    o:=&d.scene.scene.settings
    o.no_light_backs=!sh.enabled(s,"r_dlightBacks")
    o.curve_error=sh.value(s,"r_lodCurveError")
    o.rail_width=sh.value(s,"r_railWidth")
    o.core_width=f32(number(p,"r_railCoreWidth"))
    o.segment=max(f32(1),sh.value(s,"r_railSegmentLength"))
    o.no_curves=sh.enabled(s,"r_nocurves")
    o.no_cull=sh.enabled(s,"r_nocull")
    o.no_entities=!sh.enabled(s,"r_drawentities")
    o.no_portals=sh.enabled(s,"r_noportals")
    o.no_vis=sh.enabled(s,"r_novis")
    o.lock_pvs=sh.enabled(s,"r_lockpvs")
    o.clear_color=sh.enabled(s,"r_clear")
    o.no_bind=sh.enabled(s,"r_nobind")
    o.debug_sort=sh.value(s,"r_debugSort")
    o.light_scales=true
    o.ambient=sh.value(s,"r_ambientScale")
    o.directed=sh.value(s,"r_directedScale")
    o.factor=sh.value(s,"r_offsetfactor")
    o.units=sh.value(s,"r_offsetunits")
    o.near=sh.value(s,"r_znear")
    o.flare_size=sh.value(s,"r_flareSize")
    o.flare_fade=sh.value(s,"r_flareFade")
    o.measure=sh.enabled(s,"r_measureOverdraw")
    if o.measure && (number(p,"cg_shadows")==2 || d.textures.samples!=0 || (d.gpu.device!=nil && !render.has_stencil(&d.gpu))) {
        c.say(&s.console,"Overdraw requires stencil, cg_shadows other than 2 and r_ext_multisample 0.\n")
        c.set(&s.console,"r_measureOverdraw","0") or_return
        o.measure=false
    }
    o.tris=sh.enabled(s,"r_showtris")
    o.normals=sh.enabled(s,"r_shownormals")
    o.draw_sun=sh.enabled(s,"r_drawSun")
    o.images=number(p,"r_showImages")
    o.debug_light=sh.enabled(s,"r_debugLight")
    o.print_shaders=sh.enabled(s,"r_printShaders")
    o.lightmap=sh.enabled(s,"r_lightmap")
    o.fast_sky=sh.enabled(s,"r_fastsky")
    o.no_lights=!sh.enabled(s,"r_dynamiclight") || o.vertex_light
    o.no_world=!sh.enabled(s,"r_drawworld")
    o.lod_bias=number(p,"r_lodbias")
    o.lod_scale=sh.value(s,"r_lodscale")
    // Original GL1 leaves both flare sources disabled even at 1.
    // Mode 2 explicitly selects ioquake3's surface flares.
    ms.effects(&d.scene,number(p,"cg_shadows"),number(p,"r_flares")==2) or_return
    d.textures.filter=render.filter_mode(get(p,"r_textureMode"))
    d.scene.scene.collision=nil
    w:=&p.modules.collision
    w.debug.watch=number(p,"r_debugSurface")==1 && sh.enabled(s,"r_debugSurfaceUpdate")
    if number(p,"r_debugSurface")==1 do d.scene.scene.collision=w
    d.scene.scene.log=&p.shell.console
    render.set_gamma(&d.gpu,sh.value(s,"r_gamma"))
    if d.gpu.device!=nil {
        render.set_filter(&d.gpu,d.textures.filter) or_return
    }
    return .None
}

graphics_stats :: proc(p:^Program) {
    d,con:=p.display,&p.shell.console
    s:=&d.scene.scene
    speed:=number(p,"r_speeds")
    cluster:=number(p,"r_showcluster")!=0
    if cluster && (!d.cluster_shown || s.cluster!=d.last_cluster) && s.w!=nil && s.leaf<len(s.w.leaves) && s.leaf>=0 {
        c.say(con,"cluster %d area %d\n",s.cluster,s.w.leaves[s.leaf].area)
        d.last_cluster=s.cluster
    }
    d.cluster_shown=cluster
    switch speed {
    case 0:
    case 2:
        patches,marked:=0,0
        for &face in s.faces {
            if face.grid==nil {continue}
            patches+=1
            if face.stamp==s.stamp do marked+=1
        }
        c.say(con,"patches %d/%d marked, %d registered models\n",marked,patches,len(d.scene.models))
    case 3: c.say(con,"viewcluster: %d\n",s.cluster)
    case 4:
        draws,tris:=0,0
        for b in s.batches do if b.picture==ms.DLIGHT {draws+=1;tris+=int(b.count)/3}
        c.say(con,"dlight draws:%d tris:%d\n",draws,tris)
    case 5: c.say(con,"zFar: 262144\n")
    case 7:
        // Of each kind: tested, drawn, left out.
        for t,kind in s.tally do c.say(con,"%v %d/%d/%d ",kind,t.tested,t.drawn,t.tested-t.drawn)
        c.say(con,"\n")
    case 6:
        active,visible:=0,0
        for f in d.scene.fade do if f.frame==d.scene.frame {active+=1;visible+=int(f.visible)}
        c.say(con,"flare tests:%d visible:%d\n",active,visible)
    case:
        tris:=0
        for b in s.batches do if s.modes[b.mode].state&ms.LINES==0 do tris+=int(b.count)/3
        c.say(con,"%d draws %d PVS leaves %d streamed verts %d tris %.2f overdraw\n",
              len(s.batches),len(s.visible),len(s.output),tris,d.gpu.target.overdraw)
    }
}
