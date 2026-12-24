// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:strings"

// FS_FileIsInPAK ignores loose overrides and does not mark any references.
pak_for :: proc(fs: ^System, name: string) -> (^Pak, bool) {
	key: [256]byte
	path := name
	if len(path) > 0 && (path[0] == '/' || path[0] == '\\') { path = path[1:] }
	if len(path) >= len(key) || strings.contains(path, "..") || strings.contains_any(path, ":\x00") {
		return nil, false
	}
	for i in 0..<len(path) do key[i] = path[i] == '\\' ? '/' : lower(path[i])
	for m in fs.order {
		if m.allowed && m.pak != nil && string(key[:len(path)]) in m.pak.index {
			return m.pak, true
		}
	}
	return nil, false
}

Pure_Result :: enum { Reject, Accept, Stale }

// The command layer splits "cp id cgame ui @ sums... check" and passes the
// fields here. A stale client message must not change authorization.
check_client :: proc(fs: ^System, current_id, id, cgame, ui: i32, sums: []i32, check: i32) -> Pure_Result {
	if id < current_id { return .Stale }
	cg, has_cg := pak_for(fs, "vm/cgame.qvm")
	interface_pak, has_ui := pak_for(fs, "vm/ui.qvm")
	if !has_cg || !has_ui || cg.pure != cgame || interface_pak.pure != ui ||
	   len(sums) > len(fs.order) {
		return .Reject
	}
	total := fs.feed ~ i32(len(sums))
	for sum, i in sums {
		for previous in sums[:i] {
			if previous == sum { return .Reject }
		}
		found := false
		for m in fs.order {
			if m.pak != nil && m.pak.pure == sum {
				found = true
				break
			}
		}
		if !found { return .Reject }
		total ~= sum
	}
	return total == check ? .Accept : .Reject
}

// Server-referenced paks describe missing content independently of the
// allowlist. Only a safe, non-stock name can become a download candidate.
needs_pak :: proc(fs: ^System, name: string, sum: i32) -> bool {
	if !safe_path(name) || strings.contains(name, "@") { return false }
	for base, i in ([]string{"baseq3/pak","missionpack/pak"}) {
		if len(name) == len(base)+1 && same(name[:len(base)], base) {
			n := name[len(base)]
			if n >= '0' && n <= (i == 0 ? '8' : '3') { return false }
		}
	}
	for m in fs.order {
		if m.pak != nil && m.pak.sum == sum { return false }
	}
	return true
}
