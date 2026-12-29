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
#ifdef SHINE
#include "shine.glsl"
// Only opaque depth-writing stages opt in. Reject covered tiles before sampling.
layout(early_fragment_tests) in;
#endif
void main() {
    vec4 texel = texture(base,uv);
    vec4 c = texel*color;
#ifdef SUN
    if (test==8u) c=color;
#endif
#ifndef SHINE
    if (alpha_test && ((test==1u && c.a<=0.0) || (test==2u && c.a>=0.5) || (test==4u && c.a<0.5))) discard;
#endif
#ifdef SUN
    c.rgb=light_surface(c.rgb);
    if (pulses) c.rgb+=pulse_light(test==8u ? color.rgb : texel.rgb);
#endif
    #ifdef HAZE
    #ifdef SHINE
    c.rgb = wet_surface(c.rgb,texel.rgb);
    #endif
    if (dusk >= 0.0) c.rgb = light_air(c.rgb);
    #endif
    out_color=c;
}
