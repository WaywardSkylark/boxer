// SPDX-License-Identifier: GPL-2.0-or-later
package core

// Three injection points on one call path. A VM boundary cannot return
// an engine error in its integer result slot.
Depth :: enum { Frame, VM, Syscall }

Probe :: struct {
	at: Depth,
	kind: Kind,
	active, completed: int,
}

run_frame :: proc(engine: ^Engine, probe: ^Probe) -> Kind {
	return enter(engine, probe, .Frame)
}

enter :: proc(engine: ^Engine, probe: ^Probe, depth: Depth) -> Kind {
	if engine.errors.pending != .None do return engine.errors.pending
	before := [2]int{engine.hunk.ends[0].temp, engine.hunk.ends[1].temp}
	buf, err := reserve(engine, 16, true)
	if err != .None do return err
	// The temporary bank cannot switch while this reservation is live.
	side := 1-engine.hunk.perm
	probe.active += 1
	defer {
		engine.hunk.ends[side].temp = before[side]
		probe.active -= 1
	}
	if depth == probe.at && probe.kind != .None {
		return raise_error(&engine.errors, probe.kind, "level interrupted")
	}
	switch depth {
	case .Frame:
		enter(engine, probe, .VM) or_return
	case .VM:
		value := syscall(engine, probe)
		if engine.errors.pending != .None do return engine.errors.pending
		buf[0] = byte(value)
	case .Syscall:
	}
	probe.completed += 1
	return .None
}

syscall :: proc(engine: ^Engine, probe: ^Probe) -> int {
	if enter(engine, probe, .Syscall) != .None do return 0
	return 1
}
