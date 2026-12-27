#version 450
layout(set=0,binding=0) uniform sampler2D base;
layout(location=0) in vec2 uv;
layout(location=1) in vec4 color;
layout(location=2) flat in uint test;
layout(location=0) out vec4 out_color;
#ifdef HAZE
#include "haze.glsl"
layout(constant_id=0) const bool alpha_test = true;
#else
const bool alpha_test = true;
#endif
#ifdef SUN
#include "sun.glsl"
#endif
void main() {
    vec4 c = texture(base,uv)*color;
#ifdef SUN
    if (test==8u) c=color;
#endif
    if (alpha_test && ((test==1u && c.a<=0.0) || (test==2u && c.a>=0.5) || (test==4u && c.a<0.5))) discard;
#ifdef SUN
    c.rgb=light_surface(c.rgb);
#endif
    #ifdef HAZE
    if (dusk >= 0.0) c.rgb = light_air(c.rgb);
    #endif
    out_color=c;
}
