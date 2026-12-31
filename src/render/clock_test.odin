// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:testing"
import "core:time"

@(test)
timestamp_period :: proc(t: ^testing.T) {
	r := new(Renderer)
	defer free(r)
	r.timestamp_bits = 32
	r.properties.limits.timestampPeriod = 20
	start := time.Tick{}
	base :: 0xffff_0000
	// A 100 MHz counter advertised as 50 MHz, wrapping in the first frame.
	for i in 0..=10 {
		end := (base+u64(i)*10_000_000) & 0xffff_ffff
		sample_clock(r, end, time.tick_add(start, time.Duration(i)*100*time.Millisecond))
		testing.expect_value(t, ticks_ms(r, base, 100_000-(1<<16)), 2.0 if i<10 else 1.0)
	}
	// Re-reading a frame and a long pause must not distort the estimate.
	sample_clock(r, r.clock.end, time.tick_add(start, 1100*time.Millisecond))
	sample_clock(r, 0, time.tick_add(start, 10*time.Second))
	testing.expect_value(t, r.clock.elapsed, time.Second)
	testing.expect_value(t, r.clock.period, 10)
	// Scheduling noise up to and including ten percent leaves the device alone.
	for ns in 18..=22 {
		r.clock = {}
		for i in 0..=12 {
			sample_clock(r, u64(i)*5_000_000, time.tick_add(start, time.Duration(ns*i)*5*time.Millisecond))
		}
		testing.expect_value(t, r.clock.period, 20)
	}
}

@(test)
delayed_page :: proc(t:^testing.T) {
	after:=u64(1200)
	testing.expect(t,!page_due(&after,1000) && !page_due(&after,1199))
	testing.expect(t,page_due(&after,1200))
	testing.expect(t,!page_due(&after,1700))
}
