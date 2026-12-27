// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "../lib/physics"

// In place of before_hydraulic for a walk. The same after_hydraulic
// settles the joints and recharges the store after the physics step.
walk_oil :: proc(h: ^Hydraulic, w: ^physics.World, d: ^Hydraulic_Def, wish: Wish, height, dt: f64, metre: f32) -> physics.Error {
	m := &h.body
	f := feel(m, w, &d.frame, metre)
	// The ram carries a separate body. Include its moving centre and
	// linear momentum in the foothold estimate, neglecting its spin.
	if h.lift != 0 {
		cargo, ok := physics.find(w, h.lift)
		if !ok do return .Gone
		kg, centre, _ := physics.mass_of(w, cargo)
		speed, _, _ := physics.motion_of(w, cargo)
		share := f64(kg) / (f.mass + f64(kg))
		at := [3]f64{f64(centre.x), f64(centre.y), f64(centre.z)} / f64(metre)
		v := [3]f64{f64(speed.x), f64(speed.y), f64(speed.z)} / f64(metre)
		f.at += (at - f.at) * share
		f.settles += (v - f.settles) * share
		f.speed += (v - f.speed) * share
		f.mass += f64(kg)
	}

	// Shorten the stride as the reserve falls from 85% to 35%.
	// A moving lift needs its share even before the pressure drops.
	target := clamp(height, 0, d.stroke)
	command := wish
	command.move *= 0.55 + 0.45 * clamp((h.oil.oil / h.target - 0.35) * 2, 0, 1)
	// With hardly any left the joints give way. So it stops before, and goes on when there is some again.
	left := clamp((h.oil.oil / h.target - 0.15) * 5, 0, 1)
	command.move *= left
	command.look.x *= left
	if target > h.height + 0.01 do command.move *= 0.6
	poses := pace(m, w, &d.frame, &f, command, clock_beat(&d.frame, &m.gait), dt, metre)
	n := 0
	for pose, leg in poses {
		for j in m.has {
			s, ok := physics.state_of(w, joint_number(m, leg, j))
			if !ok do return .Gone
			h.start[n] = f64(s.position)
			a := &h.asks[n]
			a^ = {cylinder = {d.displacement[j]}, rail = .High, trigger = wish.side[leg]}
			if j in pose.free {
				// A torque request needs a speed ceiling above the
				// present speed. Only oil actually taken is charged.
				a.speed = math.copy_sign(abs(f64(s.speed)) + 1.3, pose.torque[j])
			} else {
				// The knee carries by torque, swings by position.
				if .Knee not_in pose.free do a.rail = .Low
				a.speed = clamp((pose.at[j] - h.start[n]) / dt, -pose.speed, pose.speed)
			}
			a.urgency = abs(a.speed) * a.displacement
			n += 1
		}
	}
	if h.lift != 0 {
		s, ok := physics.state_of(w, h.lift)
		if !ok do return .Gone
		h.start[n] = f64(s.position / metre)
		a := &h.asks[n]
		a^ = {cylinder = {d.ram}, rail = .High}
		a.speed = clamp(8 * (target - h.start[n]), -d.lift, d.lift)
		a.urgency = abs(a.speed) * d.ram
		n += 1
	}

	// Reserve at least 45% of pump time for recharge below 30% oil or while crouching.
	// Settle at full shaft power so the time left by swing goes to stance.
	p := d.supply
	if h.oil.oil < h.target * 0.3 || m.buttons.dip > 0 do p.shaft *= 0.55
	h.low = d.swing
	oil_plan(&h.oil, &p, h.low, dt, h.asks[:n], h.grants[:n])
	return drive_ports(h, w, d, n, dt, metre, &poses)
}
