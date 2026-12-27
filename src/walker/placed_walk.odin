// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// `pace` says when and where the feet come down and where the standing one should press. The legs that carry are not sent to an
// angle, each joint gets the torque for the force the ground should give: so no joint can lag behind another one.
@(private)
walks_placed :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, wish: Wish, dt: f64, metre: f32) -> (poses: [LEGS]Pose, walks: bool) {
	g, p := &m.gait, &m.placed
	if !g.walks {
		if wish.load > 0 || wish.side != 0 || d.gait.beat == 0 do return
		// The first step begins at rest, not in the swing of a landing, unless it falls.
		CALM :: 0.12       // metres a second
		high := max(f.at.z - min(f.ankles[0].z, f.ankles[1].z), 0.5)
		if _, falls := tips(d, f, f.at + f.settles * math.sqrt(high / GRAVITY)); !falls && linalg.length(f.speed) > CALM do return
		if g.started do g.heading = f.forward.xy
	}
	LEVEL, STEADY :: 5000, 600 // stiffer than standing, the swinging leg pulls: newton metres for each radian, and for each radian a second
	NEARLY :: 0.1              // seconds: `pace` plans at least that far, and nearer to the end it would brake
	stance, pressed := g.stance, m.record.press
	poses = pace(m, w, d, f, wish, clock_beat(d, g), dt, metre)
	if g.off && g.stance == stance && g.time > d.gait.beat - NEARLY do m.record.press = pressed
	// With both feet down for good the standing control goes on: it can hold the weight over either of them.
	if g.last do g^ = {started = true, heading = g.heading}
	if !g.walks {
		m.buttons = {}
		m.assist.turn = 0
		p^ = {started = true, height = f.middle.z - (f.ankles[0].z + f.ankles[1].z) / 2, heading = f.forward.xy, time = p.time}
		return
	}
	if m.hop.now != .Walks {
		for &pose, i in poses do if pose.free == {} {
			pose.at[.Tip] = -(f.roll + pose.at[.Sideways])
			pose.unhook = true
		}
		return poses, true
	}
	height, damping := carrying_height(m, d, dt)
	height -= m.hop.below
	share := m.record.carries
	for down, i in m.record.stands do if !down && share[i] > 0 && m.record.stands[1 - i] do share[i], share[1 - i] = 0, 1
	at: [LEGS][3]f64
	from, held: [3]f64
	for &a, i in at {
		axes := foot_axes(m, w, i)
		most := f.mass * GRAVITY * max(share[i], 0.1)
		ahead := min(0.9 * d.joints[.Ankle].motor.torque / most, d.toes[1].x)
		aside := min(0.9 * d.joints[.Tip].motor.torque / most, d.toes[3].y)
		a = f.ankles[i] - {0, 0, underside(d)} + axes[0] * clamp(m.record.press.x, max(d.toes[3].x, -ahead), ahead)
		if i == g.stance do a += axes[1] * clamp(m.record.press.y, -aside, aside)
		from += a * share[i]
		held += f.ankles[i] * share[i]
	}
	high := max(f.at.z - from.z, 0.4)
	force := [3]f64{0, 0, f.mass * GRAVITY}
	force.z = clamp(force.z + STIFF * (height - (f.middle.z - held.z)) - damping * f.speed.z, 0, 3 * force.z)
	force.xy = (f.at - from).xy * (force.z / high)
	pitching, rolling := LEVEL * f.pitch + STEADY * f.pitching, LEVEL * f.roll + STEADY * f.rolling
	force += f.forward * (pitching / high) - f.left * (rolling / high)
	off := math.atan2(f.forward.x * g.heading.y - f.forward.y * g.heading.x, linalg.dot(f.forward.xy, g.heading))
	most := d.joints[.Turn].motor.torque
	spin := clamp(TURN * off - TURNS * (f.turning - g.turning), -most, most)
	for &pose, i in poses {
		if share[i] > 0 {
			pose = {}
			carry(m, w, d, i, at[i], force * share[i], {0, 0, spin * share[i]}, metre, &pose)
		} else {
			pose.free, pose.torque = {}, {}
			pose.at[.Tip] = -(f.roll + pose.at[.Sideways])
			pose.unhook = true
		}
	}
	return poses, true
}
