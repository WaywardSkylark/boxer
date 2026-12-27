// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:log"
import "core:math"
import "core:math/linalg"
import "core:testing"
import "../lib/physics"

Course :: struct {
	speed, yaw, stride, litres, tilt: f64,
	steps: int,
	fell, ran: bool,
}

// Four seconds on the controls, then three to straighten. Start the
// measurement one second in, after the first change of direction.
course :: proc(t: ^testing.T, request: Wish, grip: f32, slope: [2]f32, start: int, change := false) -> (c: Course) {
	y: Yard
	yard(t, &y, 0.5, 0, grip, slope)
	defer physics.destroy(&y.w)
	m, d, w := &y.m, &y.d, &y.w
	initial := stored(&m.power, &d.power)
	approach := Wish{move = {1, 0}}
	c.fell = go(t, &y, approach, 399 + 11 * start).fell
	approach.run = request.run
	if !c.fell do c.fell = go(t, &y, approach, 270).fell
	from, distance := 0.0, 0.0
	prev := feel(m, w, d, METRE)
	for k in 0 ..< 420 {
		if c.fell do break
		i := m.run.leg
		control := request
		if change && k >= 60 && k < 180 {
			control.move.x = 0.5
			control.run = 0
		}
		poses := steer(m, w, d, control if k < 240 else approach, DT, METRE)
		air := m.power.tank
		testing.expect_value(t, before(m, w, d, &poses, DT, METRE), physics.Error.None)
		c.litres += (air - m.power.tank) * 1000 / OUTSIDE
		testing.expect_value(t, physics.step(w, DT), physics.Error.None)
		after(m, w, d, DT, METRE)
		f := feel(m, w, d, METRE)
		if k >= 60 && k < 240 {
			distance += linalg.length((f.at - prev.at).xy)
			c.yaw += math.atan2(linalg.cross(prev.forward, f.forward).z, linalg.dot(prev.forward, f.forward))
			c.ran |= m.run.runs
			if m.run.runs && i != m.run.leg {
				if c.steps == 0 do from = distance
				c.stride = distance - from
				c.steps += 1
			}
		}
		at, tilt := chassis(&y)
		c.tilt = max(c.tilt, tilt)
		c.fell = at - min(f.ankles[0].z, f.ankles[1].z) < 1 || tilt > 45
		prev = f
	}
	c.speed, c.yaw = distance / 3, c.yaw / 3
	if c.steps > 1 do c.stride *= 2 / f64(c.steps - 1)
	testing.expect(t, missing(&m.power, &d.power, initial) < 1e-9)
	log.infof("course %.2f %.0f %.0f %d %.1f %.1f %.1f %.1f %.3f %.3f %.3f %.2f %.1f %v %v", grip, slope.x, slope.y, start, request.run, request.look.x, request.side.x, request.side.y, c.speed, c.yaw, c.stride, c.litres, c.tilt, c.ran, c.fell)
	return
}

@(test)
leg_controls_in_motion :: proc(t: ^testing.T) {
	for grip in ([3]f32{0.8, 0.25, 0.17}) {
		for slope in ([4][2]f32{{}, {1, 0}, {0, 2}, {0, -3}}) {
			for start in 0 ..< (4 if slope == {} else 2) {
				for way in 0 ..< 13 {
					if !#config(ASSIST_TRIALS, false) && (grip != 0.8 || slope != {} || start != 0) do continue
					wish := ALL_OF_IT
					if way >= 7 do wish.run = 0
					switch way {
					case 0:
					case 1: wish.side = 0.5
					case 2: wish.side = 1
					case 3, 7: wish.look.x = 1
					case 4, 8: wish.side = {0, 1}
					case 5, 9: wish.side = {1, 0}
					case 6: wish.side = {0, 0.5}
					case 10: wish.side = 1
					case 11: wish.side, wish.move.x = 1, 0.5
					case 12: wish.side, wish.move.x = {1, 0}, 0.5
					}
					c := course(t, wish, grip, slope, start)
					if grip == 0.8 && slope == {} && start == 0 {
						testing.expectf(t, !c.fell, "fell on course %d", way)
						if wish.side != {} do testing.expect(t, c.litres > 0)
						if wish.side.x != wish.side.y do testing.expect(t, c.yaw * (wish.side.y - wish.side.x) > 0)
					}
				}
			}
		}
	}
}

// No hard cutoff at the pressure needed for a standing jump.
// Read the inlet request, before the compressor or the tank can change it.
@(test)
moving_air_demand :: proc(t: ^testing.T) {
	y: Yard
	yard(t, &y, 0.5)
	defer physics.destroy(&y.w)
	m, w, d := &y.m, &y.w, &y.d
	go(t, &y, {move = {1, 0}}, 420)
	wish := Wish{move = {1, 0}, side = {1, 1}}
	for _ in 0 ..< 100 {
		saved := m^
		full := steer(m, w, d, wish, DT, METRE)
		i := m.gait.stance
		m^ = saved
		if full[i].order.fill != d.assist.walking {
			go(t, &y, {move = {1, 0}}, 1)
			continue
		}
		for share in ([5]f64{0, 0.1, 0.5, 0.9, 1}) {
			m^ = saved
			m.power.tank = math.lerp(d.assist.pressure.x, d.assist.pressure.y, share) * d.power.tank
			got := steer(m, w, d, wish, DT, METRE)
			testing.expect(t, abs(got[i].order.fill - share * d.assist.walking) < 1e-6)
		}
		return
	}
	testing.expect(t, false, "no powered stride")
}

// Keep the pull steady as the stick goes from full walk to half and
// back again. Let go of both triggers with the stick still forward.
@(test)
change_speed_under_power :: proc(t: ^testing.T) {
	for start in 0 ..< (24 if #config(ASSIST_TRIALS, false) else 2) {
		wish := Wish{move = {1, 0}, side = {1, 1}}
		c := course(t, wish, 0.8, {}, start, true)
		testing.expectf(t, !c.fell && c.ran, "start %d: fell %v, ran %v", start, c.fell, c.ran)
	}
}

// At one degree the approach can still be a run. Keep watching for
// three seconds after release, through the first unpowered landing.
@(test)
release_on_grade :: proc(t: ^testing.T) {
	for n in ([2]int{44, 49}) {
		for run in 0 ..< 2 {
			for change in ([2]bool{false, true}) {
				up := Wish{move = {1, 0}, run = f64(run), side = {1, 1}}
				down := up
				down.side.x = 0
				for order, i in ([2]Wish{up, down}) {
					c := course(t, order, 0.8, {1 - 2 * f32(i), 0}, n, change)
					testing.expect(t, !c.fell && c.litres > 0)
					if i == 0 do testing.expect(t, c.speed > 2)
					if i == 1 do testing.expect(t, c.yaw > 0)
				}
			}
		}
	}
}
