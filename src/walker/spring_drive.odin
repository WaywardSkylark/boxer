// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// One catch per spring. The bend cam works on Knee alone, the sweep cam on
// Forward + Knee/2. Use one of each on a leg and add their torques. Angles
// are in radians, torque in Nm, work in J. Only the definition owns a table.
Spring_Drive_Def :: struct {
	cam:    []Bend_Point, // nonempty for bend, in order of increasing bend
	loose:  f64,          // sweep is free between -loose and +loose
	span:   f64,          // first quarter ramps up, then constant torque
	energy: f64,          // sweep energy at loose + span
	gives:  f64,          // fraction reaching the joints on return
}

Bend_Point :: struct {
	angle, joules: f64,
}

Cam_Load :: struct {
	length, force: f64, // metres, newtons along the leg
}

// Once at design time. Integrate force over shortening before changing
// coordinates. The first point is always loose. Storage belongs to the caller.
bend_table :: proc "contextless" (out: []Bend_Point, loads: []Cam_Load, d: ^Design) {
	assert_contextless(len(out) == len(loads) && len(out) >= 2 && .Knee in d.has)
	work: f64
	for p, i in loads {
		assert_contextless(p.force >= 0 && p.length >= d.reach[0] && p.length <= d.reach[1])
		if i > 0 {
			last := loads[i-1]
			assert_contextless(last.length > p.length)
			work += (last.force + p.force) * (last.length - p.length) / 2
		}
		at: [Joint]f64
		bend(d, p.length, 0, &at)
		out[i] = {abs(at[.Knee]), work}
		if i > 0 do assert_contextless(out[i].angle > out[i-1].angle)
	}
}

// As for the coil, keep a plain value for the moment. The free angle
// stays on the cam. A late release can never advance it.
// wound + paid = stored + returned + loss + slip + dumped.
Spring_Drive :: struct {
	engaged: bool,
	stored:  f64,
	wound:   f64, // work from the joints
	paid:    f64, // engagement and synchronisation from the supply
	returned, loss, slip, dumped: f64,
}

// Energy and its derivative on the positive side. Beyond the last sample
// keep the last lever, so there is no sudden loss of support.
@(private = "file")
spring_profile :: proc "contextless" (d: ^Spring_Drive_Def, x: f64) -> (energy, torque: f64) {
	t := d.cam
	if len(t) > 0 {
		if x <= t[0].angle do return
		lo, hi := 0, len(t)-1
		for hi-lo > 1 {
			mid := (lo+hi)/2
			if x > t[mid].angle do lo = mid
			else do hi = mid
		}
		a, b := t[lo], t[hi]
		slope := (b.joules-a.joules)/(b.angle-a.angle)
		return a.joules + (x-a.angle)*slope, slope
	}
	if x <= d.loose do return
	assert_contextless(d.span > 0 && d.energy >= 0)
	u := (x-d.loose)/d.span
	scale := d.energy/0.875
	if u < 0.25 do return 2*scale*u*u, 4*scale*u/d.span
	return scale*(u-0.125), scale/d.span
}

@(private = "file")
spring_angle :: proc "contextless" (d: ^Spring_Drive_Def, at: [Joint]f64) -> f64 {
	if len(d.cam) > 0 do return at[.Knee]
	return at[.Forward] + at[.Knee]/2
}

// Once per physics tick (four calls per 60 Hz frame). Supply consecutive
// joint positions. To try a proposed motion use a copy, commit only the
// accepted motion. The mean torques do exactly the work over that travel.
// Switch at the start of the interval. On engagement reserve the preload
// and measured synchroniser heat together. Debit only 'cost'. If short,
// leave the path open. An open catch never resists the free stroke.
spring_step :: proc "contextless" (s: ^Spring_Drive, d: ^Spring_Drive_Def, from, to: [Joint]f64,
                                  engage: bool, available := 0.0, slip := 0.0) -> (torque: [Joint]f64, cost: f64) {
	if !engage {
		s.dumped += s.stored
		s.stored, s.engaged = 0, false
		return
	}
	assert_contextless(d.gives >= 0 && d.gives <= 1 && slip >= 0)
	a, b := spring_angle(d, from), spring_angle(d, to)
	if !s.engaged {
		preload, _ := spring_profile(d, abs(a))
		if preload + slip > available do return
		cost = preload + slip
		s.paid += cost
		s.slip += slip
		s.stored, s.engaged = preload, true
	}
	end, slope := spring_profile(d, abs(b))
	// The opposite stop winds only after the first has unwound. Netting
	// these would hide the loss on a crossing inside a single tick.
	least := min(s.stored, end)
	if a*b < 0 do least = 0
	input, released := end-least, s.stored-least
	output := released*d.gives
	s.wound += input
	s.returned += output
	s.loss += released-output
	s.stored = end
	push := -slope if b >= 0 else slope
	if b != a do push = (output-input)/(b-a)
	if len(d.cam) > 0 {
		torque[.Knee] = push
	} else {
		torque[.Forward], torque[.Knee] = push, push/2
	}
	return
}
