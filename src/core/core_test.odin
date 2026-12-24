// SPDX-License-Identifier: GPL-2.0-or-later
package core

import "core:testing"

@(test)
all_errors_at_every_depth :: proc(t: ^testing.T) {
	for kind in Kind {
		if kind == .None do continue
		for at in Depth {
			e: Engine
			defer destroy(&e)
			testing.expect(t, start(&e, 256) == .None)
			testing.expect(t, load_map(&e) == .None)
			p := Probe{at = at, kind = kind}
			testing.expect(t, run_frame(&e, &p) == kind)
			testing.expect(t, p.active == 0 && p.completed == 0)
			testing.expect(t, e.hunk.ends[0].temp == 64 && e.hunk.ends[1].temp == 0 && e.level != nil)
			// C Hunk_SwapBanks compares signed differences. After a 64-byte
			// permanent allocation, 0 > -64 swaps temporary use to low.
			peaks := [Depth]int{.Frame = 88, .VM = 112, .Syscall = 136}
			testing.expect(t, e.hunk.ends[0].peak == peaks[at] && e.hunk.ends[1].peak == 0)
			testing.expect(t, finish_frame(&e, 1000) == kind)
			if kind == .Fatal {
				testing.expect(t, e.errors.pending == .Fatal)
				testing.expect(t, run_frame(&e, &p) == .Fatal && p.active == 0)
				continue
			}
			testing.expect(t, e.errors.pending == .None && e.level == nil && e.clients == nil)
			testing.expect(t, e.settings != nil && e.hunk.ends[0].permanent == 0)
			testing.expect(t, load_map(&e) == .None)
			p = {}
			testing.expect(t, run_frame(&e, &p) == .None && p.completed == 3)
		}
	}
}

@(test)
promotion_and_recursion :: proc(t: ^testing.T) {
	e: Engine
	for i in 0..<5 {
		raise_error(&e.errors, .Disconnect, "disconnect")
		want: Kind = i == 4 ? .Fatal : .Disconnect
		testing.expect(t, finish_frame(&e, 100+i*99) == want)
	}
	testing.expect(t, e.errors.pending == .Fatal)
	e = {}
	for i in 0..<6 {
		raise_error(&e.errors, .Drop, "drop")
		testing.expect(t, finish_frame(&e, 100+i*100) == .Drop)
	}
	e.errors.build_script = true
	raise_error(&e.errors, .Drop, "drop")
	testing.expect(t, finish_frame(&e, 900) == .Fatal)
	e = {}
	raise_error(&e.errors, .Disconnect, "startup")
	testing.expect(t, finish_frame(&e, 1000, true) == .Fatal)
	e = {}
	msg := [2]byte{'V','M'}
	raise_error(&e.errors, .Drop, string(msg[:]))
	msg[0] = 0
	testing.expect(t, raise_error(&e.errors, .Drop, "secondary") == .Fatal)
	testing.expect(t, finish_frame(&e, 1000) == .Fatal)
	testing.expect(t, string(e.errors.message[:e.errors.length]) == "VM")
}

@(test)
map_lifetimes :: proc(t: ^testing.T) {
	e := Engine{dedicated = true}
	defer destroy(&e)
	testing.expect(t, start(&e, 256) == .None)
	testing.expect(t, load_map(&e) == .None)
	e.clients[0] = 7
	e.level[0] = 8
	e.settings[0] = 9
	testing.expect(t, load_map(&e) == .None)
	testing.expect(t, e.clients[0] == 7 && e.level[0] == 0)
	raise_error(&e.errors, .Drop, "dedicated")
	testing.expect(t, finish_frame(&e, 1000) == .Drop)
	testing.expect(t, e.clients == nil && e.level == nil && e.settings[0] == 9)
	testing.expect(t, e.hunk.ends[0].permanent == 64)
	testing.expect(t, load_map(&e) == .None && e.hunk.ends[0].permanent == 64)
}

@(test)
two_ends_and_marks :: proc(t: ^testing.T) {
	e: Engine
	defer destroy(&e)
	_, early := reserve(&e, 1)
	testing.expect(t, early == .Fatal)
	e = {}
	testing.expect(t, start(&e, 192) == .None)
	low, a := reserve(&e, 1)
	testing.expect(t, a == .None && e.hunk.ends[0].permanent == 32)
	low[0] = 1
	tmp, b := reserve(&e, 41, true)
	testing.expect(t, b == .None && e.hunk.ends[0].temp == 88)
	tmp[0] = 2
	_, c := reserve(&e, 8)
	testing.expect(t, c == .None && e.hunk.perm == 1 && tmp[0] == 2)
	testing.expect(t, e.hunk.ends[1].temp == 32)
	e.hunk.ends[0].temp = e.hunk.ends[0].permanent
	next, d := reserve(&e, 1)
	testing.expect(t, d == .None && e.hunk.perm == 0)
	next[0] = 3
	mark(&e.hunk)
	extra, f := reserve(&e, 96)
	testing.expect(t, f == .None)
	if f != .None do return
	extra[0] = 4
	_, full := reserve(&e, 1)
	testing.expect(t, full == .Drop)
	restore(&e.hunk)
	testing.expect(t, low[0] == 1 && next[0] == 3)
	testing.expect(t, e.hunk.ends[0].temp == 64 && e.hunk.ends[1].temp == 32)
	testing.expect(t, e.hunk.ends[0].peak == 88)
	clear_hunk(&e.hunk)
	testing.expect(t, e.hunk.ends[0] == Bank{} && e.hunk.ends[1] == Bank{} && e.hunk.perm == 0)
}

@(test)
scratch_exhaustion_unwinds_syscall :: proc(t: ^testing.T) {
	e: Engine
	defer destroy(&e)
	// 64 permanent bytes and two 24-byte calls fit. The third cannot.
	testing.expect(t, start(&e, 128) == .None)
	testing.expect(t, load_map(&e) == .None)
	p: Probe
	testing.expect(t, run_frame(&e, &p) == .Drop)
	testing.expect(t, p.active == 0 && p.completed == 0)
	testing.expect(t, e.hunk.ends[0].temp == 64 && e.hunk.ends[0].peak == 112)
	testing.expect(t, finish_frame(&e, 1000) == .Drop)
	testing.expect(t, run_frame(&e, &p) == .None && p.completed == 3)
}
