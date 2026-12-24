// SPDX-License-Identifier: GPL-2.0-or-later
package core

Kind :: enum { None, Fatal, Drop, Server_Disconnect, Disconnect, Need_CD }

Errors :: struct {
	pending: Kind,
	message: [4096]byte,
	length: int,
	recursive: bool,
	build_script: bool,
	last_ms, burst: int,
}

raise_error :: proc(e: ^Errors, kind: Kind, message: string) -> Kind {
	if e.pending != .None {
		e.recursive = true
		return .Fatal
	}
	e.pending = kind
	e.length = copy(e.message[:len(e.message)-1], message)
	e.message[e.length] = 0
	return kind
}

finish_frame :: proc(engine: ^Engine, now_ms: int, initializing := false) -> Kind {
	e := &engine.errors
	kind := e.pending
	if kind == .None do return .None
	if e.recursive {
		e.pending = .Fatal
		return .Fatal
	}

	if now_ms - e.last_ms < 100 {
		e.burst += 1
	} else {
		e.burst = 0
	}
	e.last_ms = now_ms
	if e.build_script || e.burst > 3 || kind == .Fatal {
		e.pending = .Fatal
		return .Fatal
	}

	release(&engine.level)
	release(&engine.clients)
	// Dedicated CL_FlushMemory is a stub. The next full spawn clears the hunk.
	if !engine.dedicated do clear_hunk(&engine.hunk)
	if initializing {
		e.pending = .Fatal
		return .Fatal
	}
	e.pending = .None
	return kind
}
