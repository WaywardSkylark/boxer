// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// Snapshot after a solver step. All quantities are SI. Flow is the oil
// the cylinders used, which can be less than they were offered.
Flow_Reading :: struct {
	pressure, asked, granted, used: f64,
	mass, height, stroke: f64,
	reserve, energy: f64, // fractions of target volume and initial shaft energy
	limited: bool,
}

flow_reading :: proc(h: ^Hydraulic, d: ^Hydraulic_Def) -> (r: Flow_Reading) {
	r.pressure = h.pressure
	r.asked, r.granted, r.used = h.asked, h.granted, h.used
	r.limited = r.asked > r.granted + 1e-8
	if h.lift != 0 {
		r.mass, r.height, r.stroke = d.cargo.mass, h.height, d.stroke
	}
	if h.target > 0 do r.reserve = clamp(h.oil.oil/h.target, 0, 1)
	if d.energy > 0 do r.energy = clamp(h.oil.shaft/d.energy, 0, 1)
	return
}
