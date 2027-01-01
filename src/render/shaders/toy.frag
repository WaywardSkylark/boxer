#version 450
layout(set=0,binding=0) uniform sampler2D base;
layout(set=2,binding=0) uniform sampler2D mask;
layout(location=0) in vec2 uv;
layout(location=1) flat in vec4 paint;
layout(location=2) flat in int material;
layout(location=6) in vec3 sight;
layout(location=7) flat in float masked;
layout(location=0) out vec4 outputColor;
#define TOY_LAMPS
#include "sun.glsl"
#include "finish.glsl"
#ifdef HAZE
const uint test = 0u;
#include "haze.glsl"
#endif

// Two banks of lights above a dark grandstand and a warm strip of floor.
// Evaluate the ramp in reflection space so brass turns with the eye.
vec3 reflection(vec3 r,float rough) {
    float b=.027+.18*rough;
    float row=r.z+.16*r.y;
    vec3 c=mix(vec3(.46,.29,.20),vec3(.074,.046,.106),smoothstep(-.54,-.10,row));
    c+=vec3(.23,.23,.34)*smoothstep(.02,.88,row);
    c+=vec3(.97,.75,.48)*(1.-smoothstep(.035,.035+b,abs(row+.08)));
    c+=mix(vec3(.62,.76,1.),vec3(1.,.65,.26),smoothstep(-.1,.6,r.y))*
        (1.-smoothstep(.09,.09+b,abs(row-.46)))*(1.95-rough);
    // A line of bulbs breaks up the strip on long cylindrical parts.
    float az=r.x+.55*r.y;
    c+=vec3(1.,.83,.54)*(1.-smoothstep(.018,.018+b,abs(row-.62)))*
       (.3+.7*smoothstep(-.6,.35,cos(az*38.)));
    return c;
}

void main() {
    vec3 n=normalize(normal),v=normalize(sight),l=sun.direction.xyz;
    if (material<=1 && dot(n,v)<0.) n= -n;
    float facing=clamp(dot(n,v),0.,1.);
    vec3 r=reflect(-v,n);
    vec3 tex=texture(base,uv).rgb;
    vec4 m=texture(mask,uv);
    bool pane=material==1;
    bool plastic=material<=1;
    bool metal=material==2 || material==3;
    if (masked<.5) m=vec4(1.,metal?.16:.32,0.,plastic?.6:0.);
    float rough=surface_roughness(m.g);
    float gloss=1.-rough;
    float ndl=dot(n,l);
    float rim=surface_rim(facing);
    float sunlit=beam>.5 ? visibility(true) : 1.;
    float wrap=smoothstep(-.25,.95,ndl);
    vec3 key=vec3(1.,.64,.27);
    vec3 fill=mix(vec3(.22,.105,.18),vec3(.36,.39,.62),.5+.5*n.z);
    // Neutral plastic takes the player colour. Keep ink, teeth and metal independent.
    vec3 pigment=plastic ? tex*paint.rgb : tex;
    // Painted visors keep their hue. Feather the transition in filtered mip levels.
    float spread=max(max(tex.r,tex.g),tex.b)-min(min(tex.r,tex.g),tex.b);
    float fixedPaint=pane ? smoothstep(.20,.40,spread) : 0.;
    pigment=mix(pigment,tex,fixedPaint);
    if (material==3) pigment=masked<.5 ? vec3(1.,.79,.29) : tex*vec3(.96,1.15,1.08);
    float hot=max(0.,dot(r,l));
    vec3 spec=reflection(r,rough);
    vec3 glint=(surface_glint(key,hot,gloss)+
        vec3(.48,.64,1.)*pow(max(0.,dot(r,normalize(vec3(.26,-.71,.66)))),64.))*sunlit;
    vec3 c=pigment*(fill+key*sunlit*wrap*.83);
    float thin=m.a*m.a;
    if (plastic) {
        // Light crossing the thin wall is strongest at grazing angles.
        // Keep the centre saturated even when a lamp is directly behind.
        float edge=1.-facing;
        float back=smoothstep(-.12,.8,-ndl);
        float through=m.a*(.24+.76*sunlit)*(.24+edge*edge);
        c*=.68+.22*rim;
        float transmitted=smoothstep(.2,.98,-dot(v,l))*smoothstep(.04,.84,-ndl);
        vec3 amber=vec3(1.,.48,.085);
        // A single film has no second surface to scatter a lamp on.
        // Keep some transmission even on the reverse side of the film.
        float film=pane ? thin*(.52+.48*sunlit) : 0.;
        c+=amber*transmitted*(through*(.45+1.9*edge)*m.a+film*1.18);
        c+=film*(.27*pigment+.11*key);
        // A bank aligned with the camera ray shines through a thin wall.
        // Use a smooth angular falloff so the highlight travels with the eye.
        float lamp=0.;
        for (int i=0; i<int(sun.sky.w); ++i) {
            vec3 toLamp=sun.lamps[i].xyz-world;
            float alignment=-dot(v,toLamp)*inversesqrt(max(.01,dot(toLamp,toLamp)));
            lamp=max(lamp,smoothstep(.993,.9998,alignment));
        }
        c+=vec3(.91,.235,.025)*lamp*thin*(pane ? .94 : .48);
        c+=amber*rim*m.a*back*.68;
        c+=through*(pigment*.72+key*(.10+.64*back));
        vec3 pearl=mix(vec3(1.),mix(mix(paint.rgb,tex,fixedPaint),vec3(1.),.27),rim);
        c+=gloss*pearl*(spec*(.076+.29*rim)+glint*.68);
        float bank=smoothstep(.0,.75,abs(n.y+.35*n.z));
        c+=rim*pearl*mix(vec3(.24,.15,.34),vec3(.63,.40,.24),bank)*(.55+sunlit*.45);
        c+=pigment*gloss*(.12+.28*edge)*smoothstep(.18,.92,-r.z);
    } else if (material==4) {
        c+=gloss*.09*(spec+glint);
    } else if (material==5) {
        // Keep dark ink dark while lifting the pale muzzle under the brow.
        c+=tex*vec3(.48,.39,.30)*smoothstep(.20,.75,tex.r);
    } else if (material==6) {
        c=tex*1.7;
    }
    vec3 reflected=surface_metal(pigment,spec,sunlit,glint);
    // The lit pitch gives even the shaded side of brass a warm floor.
    if (material==3) reflected+=pigment*(.17+.21*max(0.,-r.z));
    reflected+=vec3(1.,.81,.52)*smoothstep(.88,1.65,spec.r)*gloss*.35;
    c=mix(c,reflected,metal ? 1. : m.b);
    c*=surface_occlusion(m.r);
    float alpha=1.;
    if (plastic) {
        // Broad coloured edge on the silhouette, even below the deck.
        // Keep the tint in unlit facets without whitening dark face paint.
        float silhouette=smoothstep(.18,.86,1.-facing);
        vec3 dye=mix(paint.rgb,tex,fixedPaint);
        float lift=pane ? .44 : 1.;
        c=max(c,dye*lift*(.36+.29*silhouette));
        c+=lift*silhouette*(dye*.24+vec3(.072,.043,.081));
        if (pane) c/=max(1.,max(c.r,max(c.g,c.b)));
        float opacity=pane ? .50-.12*m.a+.27*rim : .70-.15*m.a+.13*rim;
        alpha=paint.a*(gl_FrontFacing || pane ? opacity : .65*opacity);
    }
    if (pulses && beam>.5) c+=pulse_light(pigment);
#ifdef HAZE
    if (mistMode != 0u && dusk >= 0.) c=mist_colour(c);
#endif
    outputColor=vec4(c,alpha);
}
