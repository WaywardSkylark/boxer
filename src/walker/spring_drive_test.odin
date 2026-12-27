// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:testing"
import "core:math"

@(private = "file")
sweep_test :: Spring_Drive_Def{loose = 0.5, span = 0.25, energy = 875, gives = 0.8}

@(private = "file")
spring_balance :: proc(t: ^testing.T, s: Spring_Drive, work: f64) {
	testing.expect(t, abs(s.wound+s.paid-s.stored-s.returned-s.loss-s.slip-s.dumped) < 1e-7)
	testing.expect(t, abs(work-(s.returned-s.wound)) < 1e-7)
}

@(test)
bend_cam_work :: proc(t: ^testing.T) {
	frame := Design{has = {.Knee}, knee = 0.6, ankle = 1.2, reach = {0.65, 1.18}}
	table: [3]Bend_Point
	bend_table(table[:], []Cam_Load{{1.1, 0}, {1, 10000}, {0.9, 20000}}, &frame)
	d := Spring_Drive_Def{cam = table[:], gives = 0.90}
	s: Spring_Drive
	start := #partial [Joint]f64{.Knee = table[0].angle}
	middle := #partial [Joint]f64{.Knee = table[1].angle}
	end := #partial [Joint]f64{.Knee = table[2].angle}
	free, _ := spring_step(&s, &d, {}, start, true)
	testing.expect(t, free == [Joint]f64{} && s.stored == 0)
	wind, _ := spring_step(&s, &d, start, middle, true)
	testing.expect(t, abs(s.stored-500) < 1e-9 && wind[.Knee] < 0 && wind[.Forward] == 0)
	last, _ := spring_step(&s, &d, middle, end, true)
	testing.expect(t, abs(s.stored-2000) < 1e-9)
	back, _ := spring_step(&s, &d, end, start, true)
	testing.expect(t, abs(s.returned-1800) < 1e-9 && s.stored == 0)
	spring_balance(t, s, wind[.Knee]*(middle-start)[.Knee] + last[.Knee]*(end-middle)[.Knee] + back[.Knee]*(start-end)[.Knee])
}

@(test)
sweep_both_stops :: proc(t: ^testing.T) {
	s: Spring_Drive
	d := sweep_test
	a := #partial [Joint]f64{.Forward = 0.5, .Knee = 0.5}
	b := #partial [Joint]f64{.Forward = 0.375, .Knee = 0.75}
	_, short := spring_step(&s, &d, a, a, true, 876, 2)
	testing.expect(t, !s.engaged && short == 0)
	held, paid := spring_step(&s, &d, a, b, true, 877, 2)
	testing.expect(t, paid == 877 && s.slip == 2 && s.stored == 875)
	testing.expect(t, held[.Forward] == -4000 && held[.Knee] == -2000)
	cross, _ := spring_step(&s, &d, b, -b, true)
	testing.expect(t, s.returned == 700 && s.loss == 175 && s.wound == 875)
	free, _ := spring_step(&s, &d, -b, {}, false)
	testing.expect(t, s.dumped == 875 && free == [Joint]f64{} && !s.engaged)
	spring_balance(t, s, -2*(cross[.Forward]*b[.Forward]+cross[.Knee]*b[.Knee]))
}

@(test)
thousand_late_catches :: proc(t: ^testing.T) {
	s: Spring_Drive
	d := sweep_test
	last: [Joint]f64
	work: f64
	for i in 0..<1000 {
		// Engage and release progressively farther into the ramp.
		x := 0.5 + f64(i)/16000
		points := [?]f64{x, 0.75, x, 0}
		for angle, j in points {
			next := #partial [Joint]f64{.Forward = angle}
			push, _ := spring_step(&s, &d, last, next, j == 1 || j == 2, 900)
			work += push[.Forward]*(angle-last[.Forward])
			if j == 1 do testing.expect(t, s.stored == 875)
			if j == 2 do testing.expect(t, abs(s.stored-2000*(x*4-2)*(x*4-2)) < 1e-8)
			last = next
		}
	}
	spring_balance(t, s, work)
	testing.expect(t, s.stored == 0 && s.dumped > 0 && s.paid == s.dumped)
}

// Alternate which joint winds the spring. A frame has four independent
// decisions, including one release that would be missed at frame rate.
@(private = "file")
drive_frames :: proc(t: ^testing.T, hz, substeps: int) -> (bank: [2]Spring_Drive) {
	frame := Design{has = {.Knee}, knee = 0.6, ankle = 1.2, reach = {0.65, 1.18}}
	table: [3]Bend_Point
	bend_table(table[:], []Cam_Load{{1.1, 0}, {1, 10000}, {0.9, 20000}}, &frame)
	defs := [2]Spring_Drive_Def{{cam = table[:], gives = 0.9}, sweep_test}
	work: [2]f64
	prev: [Joint]f64
	dt := 1.0/f64(hz*substeps)
	for i in 0..<hz*4 {
		for j in 0..<substeps {
			tick := i*substeps+j
			s, c := math.sincos(f64(tick)*dt*16)
			next := #partial [Joint]f64{.Forward = 0.85*s - 0.5, .Knee = 1+0.6*c}
			for &drive, k in bank {
				on := tick%48 < 19 if k == 0 else tick%97 != 2
				push, _ := spring_step(&drive, &defs[k], prev, next, on, 5000, 0.125)
				work[k] += push[.Knee]*(next[.Knee]-prev[.Knee]) + push[.Forward]*(next[.Forward]-prev[.Forward])
				testing.expect(t, drive.engaged == on && drive.stored >= 0)
				spring_balance(t, drive, work[k])
			}
			prev = next
		}
	}
	return
}

@(test)
spring_drive_each_tick :: proc(t: ^testing.T) {
	fast := drive_frames(t, 240, 1)
	frames := drive_frames(t, 60, 4)
	testing.expect(t, fast == frames)
	for s in fast do testing.expect(t, s.returned > 0 && s.dumped > 0 && s.slip > 0)
}

// A knee that never gets all the way straight between catches. Neither
// the free angle nor the holding moment at the same bend may drift.
@(test)
bend_catch_keeps_its_zero :: proc(t: ^testing.T) {
	points := [?]Bend_Point{{0.6, 0}, {1.0, 200}, {1.25, 500}}
	d := Spring_Drive_Def{cam = points[:], gives = 0.9}
	s: Spring_Drive
	top := #partial [Joint]f64{.Knee = 1.125}
	work: f64
	for i in 0..<1000 {
		late := #partial [Joint]f64{.Knee = 0.61 + f64(i)*0.00035}
		free, _ := spring_step(&s, &d, top, late, false)
		testing.expect(t, free == [Joint]f64{})
		wind, cost := spring_step(&s, &d, late, top, true, 200)
		work += wind[.Knee]*(top[.Knee]-late[.Knee])
		hold, _ := spring_step(&s, &d, top, top, true)
		testing.expect(t, cost > 0 && hold[.Knee] == -1200 && s.stored == 350)
	}
	spring_balance(t, s, work)
}
