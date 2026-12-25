// SPDX-License-Identifier: GPL-2.0-or-later
package play

import c "../console"
import "../core"
import "../render"
import ms "../render/mapscene"
import sh "../shell"

graphics_settings :: proc(con:^c.Console)->core.Kind {
    for v in ([]struct{name,val:string,bits:u32}{
        {"r_detailTextures","1",c.ARCHIVE|c.LATCH},
        {"r_simpleMipMaps","1",c.ARCHIVE|c.LATCH},
        {"r_picmip","1",c.ARCHIVE|c.LATCH},{"r_subdivisions","4",c.ARCHIVE|c.LATCH},
        {"r_vertexLight","0",c.ARCHIVE|c.LATCH},{"r_lodbias","0",c.ARCHIVE},
        {"r_ext_texture_filter_anisotropic","0",c.ARCHIVE|c.LATCH},
        {"r_ext_max_anisotropy","2",c.ARCHIVE|c.LATCH},
        {"r_textureMode","GL_LINEAR_MIPMAP_LINEAR",c.ARCHIVE},
        {"r_dynamiclight","1",c.ARCHIVE},{"r_fastsky","0",c.ARCHIVE},
        {"cg_shadows","1",c.ARCHIVE},{"r_flares","0",c.ARCHIVE},
        {"r_overBrightBits","1",c.ARCHIVE|c.LATCH},
        {"r_gamma","1",c.ARCHIVE},{"r_screenshotJpegQuality","90",c.ARCHIVE},
        {"r_lodscale","5",c.CHEAT},{"r_drawworld","1",c.CHEAT},
    }) {
        setting:=c.get(con,v.name,v.val,v.bits) or_return
        if v.name=="r_picmip" do c.check_range(con,setting,0,16,true)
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
    if cfg.fullscreen!=0 && cfg.device_supports_gamma!=0 {
        limit:=cfg.color_bits>16 ? 2 : 1
        o.overbright=uint(clamp(number(p,"r_overBrightBits"),0,limit))
    }
    o.subdivisions=sh.value(s,"r_subdivisions")
    o.no_detail=!sh.enabled(s,"r_detailTextures")
    o.vertex_light=sh.enabled(s,"r_vertexLight")
    d.textures={weighted_mips=number(p,"r_simpleMipMaps")==0,
                picmip=number(p,"r_picmip"),filter=render.filter_mode(get(p,"r_textureMode"))}
    if sh.enabled(s,"r_ext_texture_filter_anisotropic") {
        d.textures.anisotropy=sh.value(s,"r_ext_max_anisotropy")
    }
}

live_settings :: proc(p:^Program)->core.Kind {
    d,s:=p.display,&p.shell
    o:=&d.scene.scene.settings
    o.fast_sky=sh.enabled(s,"r_fastsky")
    o.no_lights=!sh.enabled(s,"r_dynamiclight") || o.vertex_light
    o.no_world=!sh.enabled(s,"r_drawworld")
    o.lod_bias=number(p,"r_lodbias")
    o.lod_scale=sh.value(s,"r_lodscale")
    // Original GL1 leaves both flare sources disabled even at 1.
    // Mode 2 explicitly selects ioquake3's surface flares.
    ms.effects(&d.scene,number(p,"cg_shadows"),number(p,"r_flares")==2) or_return
    d.textures.filter=render.filter_mode(get(p,"r_textureMode"))
    render.set_gamma(&d.gpu,sh.value(s,"r_gamma"))
    if d.gpu.device!=nil {
        render.set_filter(&d.gpu,d.textures.filter) or_return
    }
    return .None
}
