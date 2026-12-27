// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"

// A spring beside a joint's motor, with a catch. It carries a standing leg, so that the motor needn't. A foot in the air has no use for
// it: there the motor would have to hold it back. So the catch keeps it wound meanwhile. A leg is bent most when it comes down, so on the
// way up the motor winds the spring that far first. Else each step would leave it looser, and after a few it carried nothing.
// On the ground it pushes as soon as the joint isn't bent further than it is wound. If it is wound further, the difference is lost.

Coil_Def :: struct {
	joint: Joint,
	stiff: f64,          // newton metres for each radian. 0: the machine has none
	loose: f64,          // radians of bend, whichever way the joint bends
	catch: f64,          // radians of bend: from there on a foot in the air winds it no further
}

// Plain values: a copy is a save. At any time what it holds, and has given and rounded, is what it held at first.
Coil :: struct {
	wound:    f64,       // radians
	rest:     f64,       // the bend where it would be loose
	held:     bool,
	given:    f64,       // joules to the bodies, less what they gave back
	rounding: f64,       // it got loose or tight within a step at another speed than it seemed. Above 0, so a loss
}

in_coil :: proc "contextless" (c: ^Coil, d: ^Coil_Def) -> f64 {return d.stiff * c.wound * c.wound / 2}

// How hard it pushes a leg on the ground.
coil_pushes :: proc "contextless" (c: ^Coil, d: ^Coil_Def, bend: f64) -> f64 {
	if c.held && bend > c.rest + c.wound do return 0
	return d.stiff * min(c.wound, max(bend - c.rest, 0)) if c.held else d.stiff * c.wound
}

BACK :: 1.0               // radians a second. Slower is only a tremble as the foot leaves the ground

make_coil :: proc "contextless" (d: ^Coil_Def, bend: f64) -> Coil {
	return {wound = max(bend - d.loose, 0), rest = d.loose}
}

// For the coming step: torque towards less bend = stiff * (bend - rest).
before_coil :: proc "contextless" (c: ^Coil, d: ^Coil_Def, bend, speed: f64, hold: bool, dt: f64) -> (stiff, rest: f64) {
	if hold do c.held |= bend >= d.catch || speed < -BACK     // not bent that far, but on its way down again
	else if c.held && bend <= c.rest + c.wound {
		had := in_coil(c, d)
		c.held, c.wound = false, max(bend - c.rest, 0)
		c.rounding += had - in_coil(c, d)
	}
	if c.held do return
	// Let go late, it is loose further on than new, until the joint has been all the way back.
	if c.wound == 0 && bend <= d.loose do c.rest = d.loose
	next := bend + speed * dt
	switch {
	case c.wound > 0 && next > c.rest: return d.stiff, c.rest
	case c.wound == 0 && next <= c.rest: return
	}
	// It gets loose or tight on the way: a weaker spring over the whole way, that does the same work.
	part := max(c.wound, next - c.rest) / (next - bend)
	return d.stiff * part * part, next if c.wound > 0 else bend
}
after_coil :: proc "contextless" (c: ^Coil, d: ^Coil_Def, bend, work: f64) {
	if c.held do return
	had := in_coil(c, d)
	between := c.wound == 0
	c.wound = max(bend - c.rest, 0)
	c.given += work
	// It got tight at another speed than it seemed: it holds no more than it was given.
	if between && c.wound > 0 && in_coil(c, d) > had - work {
		c.wound = math.sqrt(2 * max(had - work, 0) / d.stiff)
		c.rest = bend - c.wound
	}
	c.rounding += had - in_coil(c, d) - work
}
