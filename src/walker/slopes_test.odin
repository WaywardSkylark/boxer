// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:log"
import "core:math"
import "core:math/linalg"
import "core:testing"
import "../lib/physics"

// Degrees, the most that the axis of a hinge in one of its bodies is off from the same axis in the other. The solver holds it by a
// spring that is weaker the lighter the bodies are: a small part between two strong motors is twisted out of its joint.
@(private = "file")
twisted :: proc(y: ^Yard) -> (most: f64, worst: Joint) {
	for leg in 0 ..< LEGS {
		above, _ := physics.find(&y.w, y.m.first)
		for joint in y.m.has {
			below, _ := physics.find(&y.w, body_number(&y.m, leg, Part(joint)))
			a, _ := physics.place_of(&y.w, above)
			b, _ := physics.place_of(&y.w, below)
			_, axis := axis_of(&y.d, joint)
			u, v := linalg.quaternion128_mul_vector3(a.turn, axis), linalg.quaternion128_mul_vector3(b.turn, axis)
			off := math.to_degrees(f64(linalg.length(linalg.cross(u, v))))      // small: the sine will do
			if off > most do most, worst = off, joint
			above = below
		}
	}
	return
}

@(test)
hinges_hold :: proc(t: ^testing.T) {
	names := [?]string{"Finch", "Mule", "plain knee", "hock"}
	for d, i in ([?]Design{FINCH, MULE, bent(), bird()}) {
		y: Yard
		bent_yard(t, &y, d)
		defer physics.destroy(&y.w)
		most: f64
		worst: Joint
		for wish in ([]Wish{{move = {1, 0}}, {move = {-1, 0}}}) do for _ in 0 ..< 300 {
			testing.expect(t, !go(t, &y, wish, 1).fell)
			if off, joint := twisted(&y); off > most do most, worst = off, joint
		}
		log.infof("%s: %.1f degrees, %v", names[i], most, worst)
		testing.expectf(t, most < 15, "%s: %v is twisted by %.0f degrees", names[i], worst, most)
	}
}

@(test)
bird_walks_on_slopes :: proc(t: ^testing.T) {
	for slope in ([]([2]f32){{5, 0}, {-5, 0}, {0, 5}}) {
		for wish in ([]Wish{{move = {1, 0}}, {move = {-1, 0}}, {move = {0, 1}}, {look = {1, 0}}}) {
			y: Yard
			bent_yard(t, &y, FINCH, slope = slope)
			defer physics.destroy(&y.w)
			go(t, &y, {}, 60)
			r := go(t, &y, wish, 600)
			testing.expectf(t, !r.fell, "slope %v, %v: it fell", slope, wish)
			testing.expect(t, wish.move == 0 || r.speed > 0.2)
		}
	}
}

// From inside the leg down to the ground: past every part of its own.
@(test)
sees_the_ground_under_its_own_foot :: proc(t: ^testing.T) {
	y: Yard
	bent_yard(t, &y, FINCH, slope = {5, 0})
	defer physics.destroy(&y.w)
	go(t, &y, {}, 60)
	f := feel(&y.m, &y.w, &y.d, METRE)
	grade, height, ok := surface_under(&y.m, &y.w, f.ankles[0], 0, METRE, group = {y.m.first, y.m.first + BODIES})
	testing.expect(t, ok && abs(grade.x - 0.0875) < 0.001)
	testing.expectf(t, abs(height - f.ankles[0].x * grade.x) < 0.002, "ground at %.3f", height)
}

// A foot that has just come down bears next to nothing, and the hip's whole torque threw it aside. One ride in thirty fell of it: these.
@(test)
mule_feet_stay_where_they_come_down :: proc(t: ^testing.T) {
	Ride :: struct {slope: [2]f32, late: int}
	for ride in ([]Ride{{{0, -5}, 128}, {{0, -5}, 324}, {{5, 0}, 135}, {{5, 0}, 170}}) {
		y: Yard
		bent_yard(t, &y, MULE, slope = ride.slope)
		defer physics.destroy(&y.w)
		go(t, &y, {}, ride.late)
		testing.expectf(t, !go(t, &y, {move = {1, 0}}, 480).fell, "slope %v, %v steps after the start: it fell", ride.slope, ride.late)
	}
}
