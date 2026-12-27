// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:log"
import "core:math"
import "core:math/linalg"
import "core:testing"
import "../lib/physics"

Running_Leap :: struct {
	height, across, turn, litres, force: f64,
	air, pushes: int,
	fell: bool,
}

// Distance of the lower round end from the plane, including on a bank.
above_ground :: proc(y: ^Yard, leg: int, normal: [3]f32) -> f64 {
	foot, _ := physics.find(&y.w, body_number(&y.m, leg, .Foot))
	p, _ := physics.place_of(&y.w, foot)
	h := y.d.parts[.Foot].half
	axis := linalg.quaternion128_mul_vector3(p.turn, [3]f32{1, 0, 0})
	return f64(linalg.dot(p.at, normal)) / METRE - h.z - abs(f64(linalg.dot(axis, normal))) * (h.x - h.z)
}

// Compare with the same stance of an unassisted run. Watch the landing
// and the next four seconds, including any loss of balance afterwards.
running_leap :: proc(t: ^testing.T, grip: f32, slope: [2]f32, start, way: int, pace: f64, bend: f64 = 0) -> (j: Running_Leap) {
	y: Yard
	yard(t, &y, 0.5, 0, grip, slope)
	defer physics.destroy(&y.w)
	m, d, w := &y.m, &y.d, &y.w
	plane := linalg.quaternion_angle_axis_f32(-math.to_radians(slope.x), {0, 1, 0}) * linalg.quaternion_angle_axis_f32(math.to_radians(slope.y), {1, 0, 0})
	normal := linalg.quaternion128_mul_vector3(plane, [3]f32{0, 0, 1})
	first := stored(&m.power, &d.power)
	j.fell = go(t, &y, {move = {1, 0}}, 420 + 7 * start).fell
	request := ALL_OF_IT
	if pace > 0 do request = {move = {pace, 0}}
	if !j.fell do j.fell = go(t, &y, request, 300 + 13 * start).fell
	begin := -1
	takeoff: [3]f64
	landed := false
	for k in -40 ..< 300 {
		if j.fell do break
		wish := request
		if k < 80 do wish.look.x = bend
		if k < 0 && way != 0 {
			wish.load = 1
			switch way {
			case 2: wish.side = 1
			case 3: wish.side = {1, 0}
			case 4: wish.side = {0, 1}
			}
		}
		if way == 0 && k >= 0 && begin < 0 {
			if m.run.runs {
				if m.run.on && m.run.time <= d.bound.late do begin = k
			} else if !m.gait.down && m.gait.time <= d.bound.late do begin = k
		}
		was := m.bound.pushing
		poses := steer(m, w, d, wish, DT, METRE)
		if !was && m.bound.pushing {
			begin = k
			j.pushes += 1
		}
		gas := m.power.tank
		testing.expect_value(t, before(m, w, d, &poses, DT, METRE), physics.Error.None)
		j.litres += (gas - m.power.tank) * 1000 / OUTSIDE
		testing.expect_value(t, physics.step(w, DT), physics.Error.None)
		after(m, w, d, DT, METRE)
		f := feel(m, w, d, METRE)
		at, tilt := chassis(&y)
		j.fell = at - min(f.ankles[0].z, f.ankles[1].z) < 1 || tilt > 45
		if begin < 0 do continue
		j.force = max(j.force, m.record.load.x, m.record.load.y)
		j.turn = math.atan2(m.gait.heading.y, m.gait.heading.x)
		if landed || k - begin > 55 do continue
		high := min(above_ground(&y, 0, normal), above_ground(&y, 1, normal))
		if high > 0.001 {
			if j.air == 0 do takeoff = f.at
			j.air += 1
			j.height = max(j.height, high)
			j.across = linalg.length((f.at - takeoff).xy)
		} else if j.air > 0 do landed = true
	}
	testing.expect(t, missing(&m.power, &d.power, first) < 1e-9 && j.pushes <= 1)
	if bend != 0 {
		log.infof("bend %.2f %.2f %d %.4f %.4f %v", pace, bend, way, j.height, j.across, j.fell)
		return
	}
	log.infof("bound %.2f %.2f %.0f %.0f %d %d %d %.4f %.4f %.4f %.2f %.0f %d %v", pace, grip, slope.x, slope.y, start, way, j.pushes, j.height, j.across, j.turn, j.litres, j.force, j.air, j.fell)
	return
}

@(test)
release_in_stride :: proc(t: ^testing.T) {
	for pace in ([3]f64{0, 1, 0.5}) {
		for grip in ([3]f32{0.8, 0.25, 0.17}) {
			for slope in ([4][2]f32{{}, {1, 0}, {0, 2}, {0, -3}}) {
				for start in 0 ..< (12 if slope == {} && grip == 0.8 else 1) {
					if !#config(BOUND_TRIALS, false) && (start > 0 || slope != {} || grip != 0.8) do continue
					plain := running_leap(t, grip, slope, start, 0, pace)
					testing.expect(t, plain.pushes == 0)
					for way in 1 ..< 5 {
						j := running_leap(t, grip, slope, start, way, pace)
						if slope == {} {
							testing.expect(t, j.pushes == 1 && j.litres > 0)
							if way == 1 || way == 2 do testing.expect(t, !j.fell)
							if grip == 0.8 {
								testing.expect(t, j.height > plain.height && j.across > plain.across)
								if way == 3 do testing.expect(t, j.turn < plain.turn)
								if way == 4 do testing.expect(t, j.turn > plain.turn)
							}
						}
					}
				}
			}
		}
	}
}

// An empty tank must not leave a jump waiting for the compressor.
@(test)
dry_release :: proc(t: ^testing.T) {
	y: Yard
	yard(t, &y, 0.5)
	defer physics.destroy(&y.w)
	m, d, w := &y.m, &y.d, &y.w
	walk := Wish{move = {1, 0}}
	go(t, &y, walk, 420)
	testing.expect(t, m.gait.walks)
	held := walk
	held.load, held.side = 1, {1, 1}
	go(t, &y, held, 10)
	testing.expect(t, m.bound.armed && !m.bound.pushing)
	m.power.tank = OUTSIDE * d.power.tank
	steer(m, w, d, walk, DT, METRE)
	testing.expect(t, !m.bound.armed && !m.bound.pending && !m.bound.pushing)
}

@(test)
release_in_turn :: proc(t: ^testing.T) {
	for pace in ([2]f64{0, 1}) {
		for bend in ([2]f64{-0.5, 0.5}) {
			j := running_leap(t, 0.8, {}, 0, 1, pace, bend)
			testing.expect(t, j.pushes == 1 && j.height > 0 && j.across > 0)
		}
	}
}
