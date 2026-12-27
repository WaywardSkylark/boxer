// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// One variable pump. The high rail draws from a gas accumulator, the low
// rail directly from the pump. Low delivery and refill take turns. All
// quantities in SI, pressures relative to the return line.
Oil_Def :: struct {
	gas, precharge, relief: f64, // m³ empty, Pa empty and at relief
	shaft, efficiency:      f64, // W, fraction reaching the oil
	pump, delivery:         f64, // m³/s pump alone, both rails together
}

Oil :: struct {
	shaft: f64, // J left at the shaft
	oil:   f64, // m³ in accumulator
	book:  Oil_Book,
}

Oil_Loss :: enum {Pump, Valve_Oil, Relief}
Oil_Book :: struct {
	work:   f64, // J given to bodies (negative on braking)
	lost:   [Oil_Loss]f64, // heat, J
}

Oil_Rail :: enum {Closed, High, Low}

Cylinder_Def :: struct {
	displacement: f64, // m³/rad (or m² for a linear ram)
}

Oil_Demand :: struct {
	using cylinder: Cylinder_Def,
	rail: Oil_Rail,
	speed: f64,        // signed rad/s or m/s
	urgency, trigger: f64,
}

Oil_Grant :: struct {
	speed, most: f64, // signed speed and unsigned torque or force limit
	volume: f64,     // maximum draw in this step
}

Oil_Use :: struct {
	travel, work: f64, // signed joint travel and signed work on bodies
}

// Adiabatic gas, exponent 7/5. arXiv 2410.17936 (10), integrated above
// return pressure. Fixed arithmetic avoids different platform pow results.
// t = (V0/V)^(2/5), so t^5 = (V0/V)^2.
oil_store :: proc(d: ^Oil_Def, oil: f64) -> (pressure, joules: f64) {
	assert(oil >= 0 && oil < d.gas)
	r := d.gas / (d.gas - oil)
	t := r
	// For larger compression ratios start no more than twice the root.
	if r > 2 {
		t = 2
		for t*t*t*t*t < r*r do t *= 2
	}
	for _ in 0..<10 do t = (4*t + r*r/(t*t*t*t))/5
	p := d.precharge + OUTSIDE
	// Factor t^5-1 to retain small charges even when r rounds to one.
	extra := oil * (r+1) * r / (1 + t*(1 + t*(1 + t*(1 + t))))
	return p*r*t - OUTSIDE, 2.5*p*extra - OUTSIDE*oil
}

// Convert a pressure setting to a volume once, when setting up the drive.
oil_volume :: proc(d: ^Oil_Def, pressure: f64) -> f64 {
	if pressure <= d.precharge do return 0
	want := min(pressure, d.relief)
	lo, hi := 0.0, d.gas
	for _ in 0..<54 {
		mid := (lo+hi)*0.5
		p, _ := oil_store(d, mid)
		if p > want do hi = mid
		else do lo = mid
	}
	return lo
}

oil_weight :: proc "contextless" (a: Oil_Demand) -> f64 {
	return max(a.urgency, 0) * (1 + clamp(a.trigger, 0, 1))
}

// Share a volume, not a power limit per cylinder. Each pass either fills
// at least one small request or divides the remainder in one go.
share_oil :: proc(rail: Oil_Rail, available, dt: f64, asks: []Oil_Demand, grants: []Oil_Grant) -> f64 {
	left := available
	for left > 0 {
		weight := 0.0
		for a, i in asks {
			if a.rail == rail && grants[i].volume < abs(a.speed)*a.displacement*dt do weight += oil_weight(a)
		}
		if weight <= 0 do break
		level := left / weight
		filled := false
		for a, i in asks {
			if a.rail != rail do continue
			need := abs(a.speed)*a.displacement*dt - grants[i].volume
			if need <= 0 do continue
			share := level * oil_weight(a)
			paid := min(need, share, left)
			grants[i].volume += paid
			left -= paid
			filled ||= need <= share && paid > 0
		}
		if !filled do break
	}
	return available - left
}

// Stance has first call on delivery. Its torque must be available even
// at the end of a full draw. A closed valve holds up to relief for free.
oil_plan :: proc(p: ^Oil, d: ^Oil_Def, low, dt: f64, asks: []Oil_Demand, grants: []Oil_Grant) {
	assert(len(asks) == len(grants) && low > 0 && low <= d.relief && dt > 0)
	for &g in grants do g = {}
	total := d.delivery * dt
	high := share_oil(.High, min(p.oil, total), dt, asks, grants)
	end, _ := oil_store(d, max(0, p.oil-high))
	budget := min(d.shaft*dt, p.shaft) * d.efficiency
	share_oil(.Low, min(total-high, d.pump*dt, budget/low), dt, asks, grants)
	for a, i in asks {
		g := &grants[i]
		if a.rail == .Closed {
			g.most = d.relief*a.displacement
		} else if g.volume > 0 {
			g.most = (end if a.rail == .High else low)*a.displacement
			g.speed = min(abs(a.speed), g.volume/(dt*a.displacement))
			if a.speed < 0 do g.speed = -g.speed
		}
	}
}

// Charge only as far as both the remaining pump time and shaft reserve
// allow. The pressure rises during the stroke. Charge for the integral.
oil_charge :: proc(p: ^Oil, d: ^Oil_Def, target, seconds: f64) {
	assert(target >= 0 && target < d.gas)
	if target <= p.oil || seconds <= 0 || p.shaft <= 0 do return
	budget := min(seconds*d.shaft, p.shaft)*d.efficiency
	_, start := oil_store(d, p.oil)
	lo, hi := p.oil, min(target, p.oil + seconds*d.pump)
	pressure, energy := oil_store(d, hi)
	if pressure <= d.relief && energy-start <= budget do lo = hi
	for lo < hi {
		mid := (lo+hi)*0.5
		if mid == lo || mid == hi do break
		pm, em := oil_store(d, mid)
		if pm <= d.relief && em-start <= budget do lo = mid
		else do hi = mid
	}
	_, finish := oil_store(d, lo)
	input := min(p.shaft, (finish-start)/d.efficiency)
	p.shaft -= input
	p.book.lost[.Pump] += input - (finish-start)
	p.oil = lo
}

// Settle actual travel. Return false without altering the book on an
// overdraw. Oil forced backwards vents to return, with no regeneration.
oil_settle :: proc(p: ^Oil, d: ^Oil_Def, low, target, dt: f64, asks: []Oil_Demand, grants: []Oil_Grant, uses: []Oil_Use) -> bool {
	assert(len(asks) == len(grants) && len(uses) == len(asks))
	high, direct, work, relief := 0.0, 0.0, 0.0, 0.0
	for a, i in asks {
		u, g := uses[i], grants[i]
		if u.work > abs(u.travel)*g.most + 1e-9 do return false
		work += u.work
		if a.rail == .Closed || u.travel*g.speed <= 0 {
			if u.work > 0 do return false
			relief -= u.work
			continue
		}
		volume := abs(u.travel)*a.displacement
		if volume > g.volume + 1e-15 do return false
		if a.rail == .High do high += volume
		else do direct += volume
	}
	seconds := max(direct/d.pump, direct*low/(d.shaft*d.efficiency))
	cost := direct*low/d.efficiency
	if high > p.oil+1e-15 || seconds > dt+1e-12 || cost > p.shaft+1e-9 do return false
	_, before := oil_store(d, p.oil)
	next := max(0, p.oil-high)
	_, after := oil_store(d, next)
	heat := before-after + direct*low - work - relief
	if heat < -1e-9 do return false
	p.book.work += work
	p.book.lost[.Relief] += relief
	p.book.lost[.Valve_Oil] += max(0, heat)
	p.book.lost[.Pump] += cost-direct*low
	p.shaft = max(0, p.shaft-cost)
	p.oil = next
	oil_charge(p, d, target, dt-seconds)
	return true
}
