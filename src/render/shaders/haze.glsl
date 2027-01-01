// SPDX-License-Identifier: GPL-2.0-or-later
// World-space sun, sky and ground RGB, haze per map unit, elevation
// at which the sky reaches its full colour.
struct Mood {
    vec3 sun, horizon, warmth, zenith, cloud, ground;
    float density, height;
};
const Mood day = Mood(
    vec3(.45,-.54,.71), vec3(.56,.74,.92), vec3(.98,.91,.76),
    vec3(.17,.43,.76), vec3(1.), vec3(1.07,1.03,.97), .000032, .37);
const Mood evening = Mood(
    vec3(.81,-.57,.083), vec3(.63,.43,.56), vec3(1.,.68,.51),
    vec3(.21,.16,.34), vec3(.86,.40,.29), vec3(.77,.50,.68), .000044, .54);

layout(push_constant) uniform Air {
    layout(offset=68) float dusk;
    float scale;
    float altitude;
    vec4 ray;
    vec4 right;
    vec4 forward;
};

#include "mist.glsl"

// The horizon is also the limiting colour of distant terrain.
vec3 light_air(vec3 base) {
    if (mistMode != 0u) return mist_colour(base);
    vec3 view = vec3(gl_FragCoord.xy * ray.xy + ray.zw, 1.);
    float invLen = inversesqrt(dot(view,view));
    // Move one disc. It approaches the horizon early and lingers there.
    float arc = dusk + dusk*(1.-dusk)*.85;
    vec3 sun = normalize(mix(day.sun, evening.sun, arc));
    vec3 light = sun * mat3(right.xyz, cross(right.xyz,forward.xyz), forward.xyz);
    float toward = clamp(dot(view,light) * invLen, 0., 1.);
    float glow = toward * toward;
    glow *= glow;
    vec3 horizon = mix(day.horizon, evening.horizon, dusk);
    vec3 warmth = mix(day.warmth, evening.warmth, dusk);
    vec3 air = mix(horizon, warmth, glow) * scale;
    float rise = dot(view,vec3(right.z,right.w,forward.z));
    if (test == 7u) {
        float elevation = max(0., rise * invLen);
        vec3 zenith = mix(day.zenith, evening.zenith, dusk);
        vec3 dome = mix(air, zenith * scale, smoothstep(0.,mix(day.height,evening.height,dusk),elevation));
        // Retain the painted cloud highlights of the valley sky box.
        float clouds = max(0.,base.r - scale * max(.25,.73-elevation));
        dome += clouds * mix(day.cloud, evening.cloud, dusk);
        dome += scale * vec3(1.,.79,.38) * (.24*pow(toward,160.) + .65*smoothstep(.9997,.9999,toward));
        return dome;
    }
    // Clip W is forward distance in both depth conventions. Sample
    // density at the midpoint of the path through the low haze.
    float z = 1. / gl_FragCoord.w;
    float layer = clamp(1.-(2.*altitude+rise*z)/24000.,0.,1.);
    float depth = z / invLen * mix(day.density,evening.density,dusk) * (.47+layer);
    vec3 lit = base * mix(day.ground,evening.ground,dusk);
    return mix(air,lit,exp2(-depth));
}
