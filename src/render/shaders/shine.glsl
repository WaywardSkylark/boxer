// SPDX-License-Identifier: GPL-2.0-or-later
#include "room.glsl"
layout(location=6) flat in uint finish;
#ifndef SUN
layout(location=3) in vec3 world;
#endif

vec3 wet_surface(vec3 paint, vec3 grain) {
    vec2 delta = gl_FragCoord.xy * ray.xy + ray.zw;
    vec3 view = normalize(dusk < 0. ? world-right.xyz :
                          forward.xyz + right.xyz*delta.x + cross(right.xyz,forward.xyz)*delta.y);
    vec3 n = normalize(cross(dFdx(world),dFdy(world)));
    vec3 r = reflect(view,n);
    ROOM_HIT(world,r,hit);
    float strength = float(finish & 15u)/15.;
    float rough = float(finish >> 4)/7.;
    float mask = smoothstep(.28,.95,dot(grain,vec3(.333333)));
    float grazing = 1.-abs(dot(view,n));
    vec3 lamp = textureLod(reflection,hit-room.eye.xyz,rough*4.).rgb;
    // A separate cap per channel turns amber green on an already red tile.
    float peak = max(lamp.r,max(lamp.g,lamp.b));
    float roomLeft = max(.72*scale-max(paint.r,max(paint.g,paint.b)),0.);
    float amount = mask*strength*(.14+.68*grazing*grazing)*scale;
    return paint + lamp*min(amount,roomLeft/max(peak,.0001));
}
