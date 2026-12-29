// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "../../world"

// One world-space pair per frame, shared like the shadow map by all
// cameras. The caller submits in decreasing strength, strongest first.
PULSE_RADIUS :: 112
Pulse :: struct {
    origin,colour:[4]f32, // w = inverse radius squared, number of planes
    planes:[6][4]f32,
}

pulse :: proc(data:rawptr,at,rgb:Vec) {
    g:=game(data)
    a:=&g.scene.daylight
    if !a.enabled || a.pulse_count==len(a.pulses) do return
    // Both split views submit the same events.
    for q in a.pulses[:a.pulse_count] do if q.origin.xyz==at do return
    p:=lit_side(&g.bsp,at,rgb)
    if p.origin.w==0 do return
    a.pulses[a.pulse_count]=p
    a.pulse_count+=1
    if a.mode==0 {
        a.mode=1
        a.width=192
        a.direction={0,0,1}
        a.sky,a.ground={1,1,1},{1,1,1}
    }
}

// Probe the solid hull from the air side of the contact. Keep the real
// planes (including ramps), not the epsilon-offset endpoints. A plane
// deliberately clips past a wall's ends rather than wrapping light round it.
lit_side :: proc(w:^world.World,at,rgb:Vec)->Pulse {
    p:=Pulse{origin={at.x,at.y,at.z,1.0/(PULSE_RADIUS*PULSE_RADIUS)},colour={rgb.x,rgb.y,rgb.z,0}}
    for i in 0..<6 {
        end:=at
        end[i/2]+=i%2==0 ? PULSE_RADIUS : -PULSE_RADIUS
        hit:=world.trace(w,at,end,{},0,1)
        if hit.startsolid do return {}
        if hit.fraction==1 do continue
        n:=hit.plane.normal
        p.planes[int(p.colour.w)]={n.x,n.y,n.z,0.01-hit.plane.dist}
        p.colour.w+=1
    }
    return p
}
