#version 450
layout(set=0,binding=0) uniform sampler2D first;
layout(set=2,binding=0) uniform sampler2D second;
layout(location=0) in vec4 coords;
layout(location=1) in vec3 a;
layout(location=2) in vec3 b;
layout(location=0) out vec4 result;
#ifdef SUN
#include "sun.glsl"
#endif
#ifdef HAZE
const uint test = 0u; // Opaque world geometry, never sky.
#include "haze.glsl"
#endif
#ifdef SHINE
#include "shine.glsl"
#endif
void main() {
    vec3 texel = texture(first,coords.xy).rgb;
    // The old first pass stored an eight-bit UNORM before the filter pass.
    vec3 c = roundEven(texel*a*255.)*(1./255.) * (texture(second,coords.zw).rgb*b);
#ifdef SUN
    c = light_surface(c);
    if (pulses) c+=pulse_light(texel);
#endif
#ifdef SHINE
    c = wet_surface(c,texel);
#endif
#ifdef HAZE
    if (dusk >= 0.) c = light_air(c);
#endif
    result = vec4(c,1.);
}
