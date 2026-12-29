// SPDX-License-Identifier: GPL-2.0-or-later
layout(set=3,binding=0,std140) uniform Room {vec4 low, high, eye;} room;
layout(set=3,binding=1) uniform samplerCube reflection;

// Project to the box before looking from the bake eye. Inline to preserve
// the original wet-floor shader bytecode, including on lightmapped walls.
#define ROOM_HIT(world, r, hit) \
    vec3 wall = mix(room.low.xyz,room.high.xyz,greaterThanEqual(r,vec3(0))); \
    vec3 t = abs(wall-world)/max(abs(r),vec3(.00001)); \
    vec3 hit = world + r*min(t.x,min(t.y,t.z))
