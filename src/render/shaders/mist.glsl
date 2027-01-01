// SPDX-License-Identifier: GPL-2.0-or-later
// Zero on legacy pipelines. One is paint, two adds light, three filters.
layout(constant_id=2) const uint mistMode = 0u;
layout(constant_id=3) const float clearDistance = 0.;
layout(constant_id=4) const float mistLimit = 1.;
layout(constant_id=5) const float mistHeight = 1.;
layout(constant_id=6) const float sunX = .45;
layout(constant_id=7) const float sunY = -.54;
layout(constant_id=8) const float sunZ = .71;

vec3 mist_colour(vec3 base) {
    vec2 xy = gl_FragCoord.xy*ray.xy + ray.zw;
    float invLen = inversesqrt(1. + dot(xy,xy));
    float z = 1./gl_FragCoord.w;
    float distance = z / invLen;
    if (test < 6u && (distance <= clearDistance || forward.w == 0.)) return base;

    // The painted dome, sky box and last metre of terrain meet in one band.
    vec3 view = vec3(xy,1.);
    float rise = dot(view,vec3(right.z,right.w,forward.z));
    float elevation = rise * invLen;
    vec3 sun = normalize(vec3(sunX,sunY,sunZ));
    vec3 light = sun * mat3(right.xyz,cross(right.xyz,forward.xyz),forward.xyz);
    float toward = max(0.,dot(view,light)*invLen);
    float glow = toward*toward;
    vec3 horizon = mix(day.horizon,evening.horizon,dusk);
    vec3 warmth = mix(day.warmth,evening.warmth,dusk);
    vec3 air = mix(horizon,warmth,.48*glow*glow)*scale;
    if (test >= 6u) {
        float band = smoothstep(.035,.15,elevation);
        if (mistMode == 2u) return base*band;
        if (test == 6u) return mix(air,base,band);
        float high = smoothstep(.035,mix(day.height,evening.height,dusk),elevation);
        vec3 dome = mix(air,mix(day.zenith,evening.zenith,dusk)*scale,high);
        float clouds = max(0.,base.r - scale*max(.25,.73-elevation));
        vec3 disc = vec3(1.,.79,.38)*scale*(.24*pow(toward,160.)+.65*smoothstep(.9997,.9999,toward));
        return dome + band*(disc+clouds*mix(day.cloud,evening.cloud,dusk));
    }

    // Density halves one scale height above the origin. Ease out the
    // remaining contrast before the streaming limit, even from a high eye.
    float t = clamp((distance-clearDistance)/(mistLimit-clearDistance),0.,1.);
    float height = max(0.,altitude+.5*rise*z);
    float density = forward.w * mistHeight/(mistHeight+height);
    float edge = smoothstep(1.-clamp(forward.w*2.,.001,.38),1.,t);
    float haze = mix(density*t*(2.-t),1.,edge);
    if (mistMode == 2u) return base*(1.-haze);
    if (mistMode == 3u) return mix(base,vec3(1.),haze);
    float blue = haze*(1.-haze);
    return mix(base,air,haze+vec3(-.32,.04,.65)*blue);
}
