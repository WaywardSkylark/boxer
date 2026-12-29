#version 450
// SPDX-License-Identifier: GPL-2.0-or-later
layout(early_fragment_tests) in;
layout(set=0,binding=0) uniform sampler2D base;
layout(set=2,binding=0) uniform sampler2D mask;
layout(location=0) in vec2 uv;
layout(location=1) in vec4 color;
layout(location=2) flat in uint test;
layout(location=6) flat in uint finish;
layout(location=0) out vec4 out_color;
#include "finish.glsl"
#include "room.glsl"
#include "haze.glsl"
#ifdef SUN
#include "sun.glsl"
#else
layout(location=3) in vec3 world;
layout(location=4) in vec3 normal;
#endif

#ifdef PAGE
layout(set=4,binding=0) uniform sampler2D lightPage;
layout(location=7) in vec2 lightUV;
layout(location=8) in vec3 lightColor;
#endif
void main() {
#ifdef PAGE
    vec3 filterLight=texture(lightPage,lightUV).rgb*lightColor;
#endif
    uint kind=finish&3u;
    bool glass=kind==2u;
    bool smoothMesh=(finish&1024u)!=0u;
    vec4 tex=texture(base,uv);
    vec4 m=vec4(1.,float((finish>>2)&255u)/255.,kind==1u?1.:0.,kind==3u?1.:0.);
    if ((finish&2048u)!=0u) m=texture(mask,uv);
    vec3 flatNormal=cross(dFdx(world),dFdy(world));
    // A fully emissive texel needs neither a shadow nor a room sample.
    if (kind==3u && m.a==1.) {
        vec3 c=tex.rgb*1.7*scale;
#ifdef PAGE
        c=roundEven(clamp(c,0.,1.)*255.)*(1./255.)*filterLight;
#endif
        if (dusk>=0.) c=light_air(c);
        out_color=vec4(c,1.);
        return;
    }
    float rough=surface_roughness(m.g);
    float gloss=1.-rough;
    vec2 delta=gl_FragCoord.xy*ray.xy+ray.zw;
    vec3 view=normalize(dusk<0. ? world-right.xyz :
                        forward.xyz+right.xyz*delta.x+cross(right.xyz,forward.xyz)*delta.y);
    vec3 src=normal;
    vec3 n=normalize(dot(src,src)>.001 ? src : flatNormal);
    if (dot(n,view)>0.) n=-n;
    float facing=clamp(-dot(n,view),0.,1.);
    float rim=surface_rim(facing);
    vec3 r=reflect(view,n);
    ROOM_HIT(world,r,hit);
    vec3 dir=room.eye.w>0. ? r : hit-room.eye.xyz;
    // Low-resolution angular normals break sharp lamp lines on curved metal.
    float lod=max(rough*5.,1.55*m.b);
    vec3 spec=textureLod(reflection,dir,lod).rgb;
    if (room.eye.w>0.) {
        // A narrow bright horizon above a dark ground, softer on satin.
        spec=mix(spec,vec3(.96),gloss*(1.-smoothstep(.0,.12+.35*rough,abs(r.z))));
    }
    float sunlit=1.;
    vec3 glint=vec3(0.);
    vec3 illumination=color.rgb;
    if (smoothMesh) {
        uvec3 tint=(uvec3(finish)>>uvec3(12,16,20))&15u;
        illumination=vec3(tint)*(color.a/15.);
    }
#ifdef SUN
    sunlit=visibility(smoothMesh);
    float hot=max(0.,dot(r,sun.direction.xyz));
    glint=surface_glint(sun.warmth.rgb,hot,gloss)*sunlit;
    illumination*=mix(sun.shade.rgb,vec3(1.),sunlit);
    if (!smoothMesh) illumination*=contact();
#endif
    vec3 pigment=tex.rgb;
    float fresnel=.05+.75*rim;
    // The grid includes a small ambient floor. Expand its middle range
    // for reflections, retaining some neutral fill in coloured light.
    vec3 light=illumination/scale;
    float level=max(light.r,max(light.g,light.b));
    vec3 local=clamp(2.5*mix(light,vec3(level),.36)+.035,.33,1.);
    vec3 shine=spec+glint;
    // A wall's light is baked, with or without normals of its own.
    bool model=dot(normal,normal)>.001 && (finish&5120u)!=4096u;
    vec3 diffuse=model ? max(illumination,local*.82*scale) : illumination;
    vec3 paint=pigment*diffuse+shine*(.22+.54*rim)*gloss*scale;
    // Keep the pigment readable even when the baked light is amber.
    vec3 lamp=mix(spec,vec3(max(spec.r,max(spec.g,spec.b))),.58);
    // A baked room needs only a small neutral return to keep dark brass
    // legible. Retain the full studio fill for the fallback horizon.
    vec3 reflected=room.eye.w>0. ? .39+lamp*(.45+.42*sunlit) : lamp+.10;
    vec3 metal=(pigment*reflected+.32*glint)*local*scale;
    vec3 c=mix(paint,metal,m.b)*surface_occlusion(m.r);
    c+=pigment*m.a*1.7*scale;
    float alpha=1.;
    if (glass) {
        // Straight alpha. Preserve the reflection even on clear glass.
        alpha=mix(tex.a,1.,fresnel);
        c=mix(pigment*illumination,(spec+glint)*scale,fresnel/alpha);
    }
#ifdef SUN
    if (pulses) c+=pulse_light(pigment)*scale;
#endif
#ifdef PAGE
    // The filter used to multiply the eight-bit result of the first draw.
    c=roundEven(clamp(c,0.,1.)*255.)*(1./255.)*filterLight;
#endif
    if (dusk>=0.) c=light_air(c);
    out_color=vec4(c,alpha);
}
