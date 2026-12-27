// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// A spring beside a joint's motor, with a catch. It carries a standing leg, so that the motor needn't. A foot in the air has no use for
// it: there the motor would have to hold it back. So the catch keeps it wound meanwhile, and lets it push again when the joint is
// back where it was let go, or as soon as the leg is loaded and bent further than that.

Coil_Def :: struct {
	joint: Joint,
	stiff: f64,          // newton metres for each radian. 0: the machine has none
	loose: f64,          // radians of bend, whichever way the joint bends
}

// Plain values: a copy is a save. At any time what it holds, and has given and rounded, is what it held at first.
Coil :: struct {
	wound:    f64,       // radians
	rest:     f64,       // the bend where it would be loose
	held:     bool,
	given:    f64,       // joules to the bodies, less what they gave back
	rounding: f64,       // it got loose or tight within a step
}

in_coil :: proc "contextless" (c: ^Coil, d: ^Coil_Def) -> f64 {return d.stiff * c.wound * c.wound / 2}

make_coil :: proc "contextless" (d: ^Coil_Def, bend: f64) -> Coil {
	return {wound = max(bend - d.loose, 0), rest = d.loose}
}

// For the coming step: torque towards less bend = stiff * (bend - rest).
before_coil :: proc "contextless" (c: ^Coil, d: ^Coil_Def, bend, speed: f64, hold: bool, dt: f64) -> (stiff, rest: f64) {
	if hold do c.held = true
	else if c.held && bend >= c.rest + c.wound do c.held, c.rest = false, bend - c.wound
	if c.held do return
	if c.wound == 0 do c.rest = d.loose
	// A straight line through the torque now and the one where the joint will about be, as it may get tight or loose on the way.
	way := speed * dt
	if abs(way) < 1e-4 do way = 1e-4 if way >= 0 else -1e-4
	now := d.stiff * c.wound
	stiff = d.stiff if c.wound > 0 && bend + way > c.rest else max((d.stiff * max(bend + way - c.rest, 0) - now) / way, 0)
	if stiff < d.stiff / 1000 do return 0, 0
	return stiff, bend - now / stiff
}
after_coil :: proc "contextless" (c: ^Coil, d: ^Coil_Def, bend, work: f64) {
	if c.held do return
	had := in_coil(c, d)
	c.wound = max(bend - c.rest, 0)
	c.given += work
	c.rounding += had - in_coil(c, d) - work
}
