// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:slice"
import "core:testing"
import "../lib/physics"

// Of all its bytes but those of joints that the machine doesn't have. So it stays the same when there are more kinds of joint.
@(private = "file")
checksum :: proc(r: ^Report, m: ^Machine) -> u64 {
	all := slice.bytes_from_ptr(r, size_of(Report))
	list := make([dynamic]u8, 0, len(all), context.temp_allocator)
	from := 0
	for &leg in r.legs do for &j, joint in leg.joints {
		if joint in m.has do continue
		at := int(uintptr(&j) - uintptr(r))
		append(&list, ..all[from:at])
		from = at + size_of(j)
	}
	append(&list, ..all[from:])
	return hash.crc64_xz(list[:])
}

// Reads the machine while it walks on each ground, stops and falls over. The numbers have to agree with each other and with the
// machine's own book, and looking changes nothing.
@(test)
report_says_what_happens :: proc(t: ^testing.T) {
	grip :: proc(data: rawptr, on: u64) -> f64 {return (cast(^f64)data)^ if on == 1 else 0}
	slips: [3]f64
	for ground, i in ([3]f64{0.8, 0.25, 0.17}) {
		y, blind: Yard
		yard(t, &y, 0.5, grip = f32(ground))
		defer physics.destroy(&y.w)
		yard(t, &blind, 0.5, grip = f32(ground))
		defer physics.destroy(&blind.w)
		ground := ground
		r: Report
		landings, steps := 0, 0
		load, out, hit: f64
		full := y.m.power.battery
		for k in 0 ..< 1200 {
			wish := Wish{move = {1, 0}} if k >= 60 && k < 660 else Wish{}
			for one in ([2]^Yard{&y, &blind}) {
				poses := steer(&one.m, &one.w, &one.d, wish, DT, METRE)
				testing.expect_value(t, before(&one.m, &one.w, &one.d, &poses, DT, METRE), physics.Error.None)
				testing.expect_value(t, physics.step(&one.w, DT), physics.Error.None)
				after(&one.m, &one.w, &one.d, DT, METRE)
			}
			look(&r, &y.m, &y.w, &y.d, grip, &ground, DT, METRE)
			out += r.from_battery * DT
			for foot in r.feet {
				testing.expect(t, foot.grip >= 0 && foot.grip <= 1 && foot.load >= 0 && (foot.on == 1) == (foot.load > 0))
				testing.expect(t, foot.on == 0 || foot.friction == ground)
				if k >= 240 && k < 660 {
					load += foot.load
					slips[i] = max(slips[i], foot.slip)
					if foot.landed do landings, hit = landings + 1, max(hit, foot.hit)
				}
			}
			if k >= 240 && k < 660 do steps += 1
		}
		testing.expectf(t, abs(load / f64(steps) / (600 * GRAVITY) - 1) < 0.1, "the feet carry %.0f N on average", load / f64(steps))
		// About two steps a second. A foot that bounces lands twice.
		testing.expectf(t, landings >= 9 && landings <= 40 && hit > 0.05 && hit < 3, "%d landings, up to %.2f m/s", landings, hit)
		testing.expect(t, abs(out - (full - y.m.power.battery)) < 1e-3 * out)
		testing.expect(t, slice.equal(slice.bytes_from_ptr(&y.m, size_of(Machine)), slice.bytes_from_ptr(&blind.m, size_of(Machine))))
		if ground > 0.3 do testing.expectf(t, r.stands && !r.fallen, "stands %v, fallen %v", r.stands, r.fallen)
		log.infof("ground %.2f: %d landings, up to %.2f m/s, slip up to %.2f m/s, checksum %x", ground, landings, hit, slips[i], checksum(&r, &y.m))
	}
	testing.expect(t, slips[2] > slips[0])

	y: Yard
	yard(t, &y, 0.5)
	defer physics.destroy(&y.w)
	chassis, _ := physics.find(&y.w, y.m.first)
	physics.push(&y.w, chassis, {0, 2000 * METRE, 0}, {0, 0, 2.5 * METRE})
	r: Report
	ground := 0.9
	for _ in 0 ..< 300 {
		poses := steer(&y.m, &y.w, &y.d, {}, DT, METRE)
		testing.expect_value(t, before(&y.m, &y.w, &y.d, &poses, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&y.w, DT), physics.Error.None)
		after(&y.m, &y.w, &y.d, DT, METRE)
		look(&r, &y.m, &y.w, &y.d, grip, &ground, DT, METRE)
	}
	testing.expectf(t, r.fallen && !r.stands, "lies with its up at %.2f", r.up)
}
