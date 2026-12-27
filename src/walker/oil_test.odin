// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math/rand"
import "core:testing"
import "core:log"
import "core:hash"
import "core:mem"

TEST_OIL :: Oil_Def{0.004, 20e6, 28e6, 12e3, 0.8, 0.00192, 0.0065}

@(test)
oil_gas_and_pump :: proc(t: ^testing.T) {
	d := TEST_OIL
	full := oil_volume(&d, d.relief)
	pressure, energy := oil_store(&d, full)
	testing.expect(t, abs(pressure - 28e6) < 1e-6 && abs(full*1e6 - 851.35216) < 0.001)
	testing.expect(t, abs(energy - 20107.37544) < 1e-4)
	end, left := oil_store(&d, full - 0.00063343698)
	testing.expect(t, abs(end-21.6398366e6) < 1 && abs(energy-left-15574.4) < 0.01)
	p := Oil{shaft = 100e3}
	oil_charge(&p, &d, full, 1)
	_, stored := oil_store(&d, p.oil)
	testing.expect(t, abs(stored-9600) < 1e-8 && abs(p.shaft-88000) < 1e-8)
	oil_charge(&p, &d, full, 2)
	testing.expect(t, p.oil == full && abs(p.shaft + energy + p.book.lost[.Pump] - 100e3) < 1e-8)
	before := p
	oil_charge(&p, &d, full, 1)
	testing.expect(t, p == before)
	p = {shaft = 5}
	oil_charge(&p, &d, full, 1)
	testing.expect(t, p.shaft < 1e-9)
	d.pump = 1e-5
	p = {shaft = 100e3}
	oil_charge(&p, &d, full, 1)
	testing.expect_value(t, p.oil, d.pump)
}

@(test)
oil_both_rails :: proc(t: ^testing.T) {
	d := TEST_OIL
	full := oil_volume(&d, d.relief)
	p := Oil{shaft = 12e3, oil = full}
	asks := [?]Oil_Demand{
		{{1e-4}, .High, -1, 1, 0},
		{{1e-4}, .Low, 10, 1, 0},
		{{1e-4}, .Low, 10, 1, 1},
		{{1e-4}, .Low, 1, 1, 0},
		{{1e-4}, .Closed, 0, 1, 0},
	}
	g: [len(asks)]Oil_Grant
	oil_plan(&p, &d, 8e6, 1, asks[:], g[:])
	testing.expect(t, g[0].speed == -1 && g[0].most > 2000 && g[0].most < 2800)
	testing.expect(t, abs(g[1].speed-11.0/3) < 1e-12 && abs(g[2].speed-22.0/3) < 1e-12)
	testing.expect(t, g[3].speed == 1 && g[3].most == 800 && g[4].most == 2800)
	uses := [len(asks)]Oil_Use{{-1, 1200}, {1, 500}, {0, 0}, {0.5, -50}, {-0.1, -280}}
	before := p
	uses[0].travel = -2
	testing.expect(t, !oil_settle(&p, &d, 8e6, full, 1, asks[:], g[:], uses[:]) && p == before)
	uses[0].travel = -1
	testing.expect(t, oil_settle(&p, &d, 8e6, full, 1, asks[:], g[:], uses[:]))
	testing.expect(t, p.oil == full && p.book.work == 1370 && p.book.lost[.Relief] == 280)
	testing.expect(t, abs(p.shaft + p.book.work + p.book.lost[.Valve_Oil] + p.book.lost[.Pump] + 280 - 12e3) < 1e-8)
	p = {}
	oil_plan(&p, &d, 8e6, 1, asks[:], g[:])
	for a in g do testing.expect(t, a.volume == 0)
}

@(test)
oil_mixed_loads :: proc(t: ^testing.T) {
	r := rand.create(138)
	context.random_generator = rand.default_random_generator(&r)
	d := TEST_OIL
	full := oil_volume(&d, d.relief)
	p := Oil{shaft = 10.8e6}
	initial := p.shaft
	asks: [11]Oil_Demand // two legs and a lift
	g: [len(asks)]Oil_Grant
	uses: [len(asks)]Oil_Use
	for step in 0..<20_000 {
		low := 2e6 + 10e6*rand.float64()
		for &a, i in asks {
			a = {{0.00004 + 0.00024*rand.float64()}, .Low, 8*rand.float64()-4, rand.float64(), rand.float64()}
			if i%2 == 0 do a.rail = .High
			if rand.float64() < 0.25 do a.urgency = 0
		}
		oil_plan(&p, &d, low, DT, asks[:], g[:])
		left := d.delivery*DT
		for rail in ([2]Oil_Rail{.High, .Low}) {
			demand, given := 0.0, 0.0
			level := -1.0
			for a, i in asks {
				if a.rail != rail do continue
				need := abs(a.speed)*a.displacement*DT if a.urgency > 0 else 0
				demand += need
				given += g[i].volume
				testing.expect(t, g[i].volume >= 0 && g[i].volume <= need+1e-15)
				if g[i].volume < need-1e-15 {
					paid := g[i].volume / oil_weight(a)
					if level >= 0 do testing.expect(t, abs(paid-level) < 1e-14)
					level = paid
				}
			}
			limit := p.oil if rail == .High else min(d.pump*DT, d.shaft*d.efficiency*DT/low)
			testing.expect(t, abs(given-min(demand,limit,left)) < 1e-15)
			left -= given
		}
		for grant, i in g {
			distance := grant.speed*DT*rand.float64()
			uses[i] = {distance, abs(distance)*grant.most*(1.5*rand.float64()-0.5)}
		}
		prev := p
		testing.expect(t, oil_settle(&p, &d, low, full, DT, asks[:], g[:], uses[:]))
		testing.expect(t, p.oil >= 0 && p.oil <= full && p.shaft <= prev.shaft && prev.shaft-p.shaft <= d.shaft*DT+1e-8)
		_, gas := oil_store(&d, p.oil)
		total := p.shaft + gas + p.book.work
		for loss, i in p.book.lost {
			testing.expect(t, loss >= prev.book.lost[i])
			total += loss
		}
		testing.expectf(t, abs(total-initial) < 1e-5, "step %d, residual %.12f J", step, total-initial)
	}
	log.infof("oil checksum %x", hash.crc64_xz(mem.ptr_to_bytes(&p)))
}

@(test)
oil_empty_and_limited :: proc(t: ^testing.T) {
	d := TEST_OIL
	testing.expect_value(t, oil_volume(&d, d.precharge), f64(0))
	p := Oil{shaft = 1000, oil = oil_volume(&d, d.relief)}
	asks := [?]Oil_Demand{{{0.001}, .High, 7, 1, 0}, {{0.001}, .Low, 2, 1, 0}}
	g: [2]Oil_Grant
	oil_plan(&p, &d, 5e6, DT, asks[:], g[:])
	testing.expect(t, abs(g[0].speed-6.5) < 1e-12 && g[1].volume == 0)
	p.oil = 0
	oil_plan(&p, &d, 5e6, DT, asks[:], g[:])
	testing.expect(t, g[0].volume == 0 && abs(g[1].speed-1.92) < 1e-12)
	uses := [2]Oil_Use{{}, {g[1].speed*DT, 160}}
	testing.expect(t, oil_settle(&p, &d, 5e6, oil_volume(&d, 21e6), DT, asks[:], g[:], uses[:]))
	testing.expect(t, abs(p.shaft-800) < 1e-9 && p.oil < 1e-15 && p.book.lost[.Valve_Oil] < 1e-9)
}
