// SPDX-License-Identifier: GPL-2.0-or-later
package core

import "core:mem"

Bank :: struct {
	permanent, temp, peak, mark: int,
}

Hunk :: struct {
	data: []byte,
	ends: [2]Bank,
	perm: int,
}

Engine :: struct {
	errors: Errors,
	dedicated: bool,
	hunk: Hunk,
	// Representative zone owners with three different lifetimes.
	settings, clients, level: []byte,
}

acquire :: proc(dst: ^[]byte, size: int, e: ^Errors) -> Kind {
	buf, err := mem.alloc_bytes(size, 32)
	if err != nil do return raise_error(e, .Fatal, "zone allocation failed")
	dst^ = buf
	return .None
}

release :: proc(dst: ^[]byte) {
	if dst^ != nil {
		mem.free_bytes(dst^)
		dst^ = nil
	}
}

start :: proc(engine: ^Engine, capacity: int) -> Kind {
	if capacity <= 0 || capacity % 32 != 0 || engine.hunk.data != nil {
		return raise_error(&engine.errors, .Fatal, "invalid hunk initialization")
	}
	acquire(&engine.hunk.data, capacity, &engine.errors) or_return
	return acquire(&engine.settings, 32, &engine.errors)
}

destroy :: proc(engine: ^Engine) {
	release(&engine.level)
	release(&engine.clients)
	release(&engine.settings)
	release(&engine.hunk.data)
	engine^ = {}
}

clear_hunk :: proc(h: ^Hunk) {
	h^ = Hunk{data = h.data}
}

mark :: proc(h: ^Hunk) {
	for &b in h.ends do b.mark = b.permanent
}

restore :: proc(h: ^Hunk) {
	for &b in h.ends {
		b.permanent = b.mark
		b.temp = b.mark
	}
}

// Hunk_Alloc with h_dontcare, or Hunk_AllocateTempMemory.
// Offsets count inwards. Check the unrounded request before adding padding.
reserve :: proc(engine: ^Engine, size: int, temporary := false) -> ([]byte, Kind) {
	h := &engine.hunk
	if h.data == nil do return nil, raise_error(&engine.errors, .Fatal, "hunk unavailable")
	p, t := h.ends[h.perm], h.ends[1-h.perm]
	if t.temp == t.permanent && t.peak-t.permanent > p.peak-p.permanent {
		h.perm = 1-h.perm
	}
	side := temporary ? 1-h.perm : h.perm
	b := &h.ends[side]
	available := len(h.data) - h.ends[0].temp - h.ends[1].temp
	header := temporary ? 8 : 0
	align := temporary ? size_of(uintptr) : 32
	if size < 0 || size > available-header {
		return nil, raise_error(&engine.errors, .Drop, "hunk exhausted")
	}
	total := (size+align-1) / align * align + header
	if total > available do return nil, raise_error(&engine.errors, .Drop, "hunk exhausted")
	offset := side == 0 ? b.temp : len(h.data)-b.temp-total
	b.temp += total
	if temporary {
		b.peak = max(b.peak, b.temp)
	} else {
		b.permanent = b.temp
		for &v in h.data[offset:offset+total] do v = 0
	}
	return h.data[offset+header:offset+header+size], .None
}

load_map :: proc(engine: ^Engine) -> Kind {
	release(&engine.level)
	clear_hunk(&engine.hunk)
	if engine.clients == nil {
		acquire(&engine.clients, 64, &engine.errors) or_return
	}
	acquire(&engine.level, 32, &engine.errors) or_return
	_, err := reserve(engine, 64)
	if err != .None do return err
	mark(&engine.hunk)
	return .None
}
