// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:os"
import "core:slice"
import "core:testing"
import "pack"

@(test)
packages_go_round :: proc(t: ^testing.T) {
	folder, oops := os.make_directory_temp("", "boxer-pack-*", context.temp_allocator)
	if !testing.expect(t, oops == nil) { return }
	defer os.remove_all(folder)
	path :: proc(folder, name: string) -> string { p, _ := os.join_path({folder, name}, context.temp_allocator); return p }
	even, noise := make([]byte, 100_000, context.temp_allocator), make([]byte, 5000, context.temp_allocator)
	for &b, i in even do b = byte(i/100)
	x := u32(1)
	for &b in noise { x = x*1664525+1013904223; b = byte(x>>24) }
	members := []pack.Member{{"even", even}, {"noise", noise}, {"nothing", nil}}

	sizes: [2]int
	for compress, k in ([]bool{false, true}) {
		one, two := path(folder, compress ? "c1" : "s1"), path(folder, compress ? "c2" : "s2")
		testing.expect(t, pack.write(one, members, compress) && pack.write(two, members, compress))
		a, _ := os.read_entire_file(one, context.temp_allocator)
		b, _ := os.read_entire_file(two, context.temp_allocator)
		testing.expect(t, slice.equal(a, b)) // the same every time
		sizes[k] = len(a)
		p: Pak
		if !testing.expect(t, open_pak(&p, one, 0)) { return }
		defer close_pak(&p)
		for m in members {
			e := p.entries[p.index[m.name]]
			// Only what gets smaller is compressed.
			testing.expect_value(t, e.method, compress && m.name == "even" ? 8 : 0)
			data, ok := extract(&p, e)
			defer delete(data)
			testing.expectf(t, ok && slice.equal(data[:], m.data), "%s", m.name)
		}
	}
	testing.expectf(t, sizes[1] < sizes[0]/5, "%v", sizes)

	// A bit turned in the stream, or its end missing, is refused and not half read.
	whole, _ := os.read_entire_file(path(folder, "c1"), context.temp_allocator)
	p: Pak
	if !testing.expect(t, open_pak(&p, path(folder, "c1"), 0)) { return }
	e := p.entries[p.index["even"]]
	close_pak(&p)
	first := e.offset+30+len(e.name)
	for at in ([]int{0, e.packed/2, e.packed-1}) {
		bad := slice.clone(whole, context.temp_allocator)
		bad[first+at] ~= 0x10
		name := path(folder, "bad")
		testing.expect(t, os.write_entire_file(name, bad) == nil)
		if !testing.expect(t, open_pak(&p, name, 0)) { return }
		defer close_pak(&p)
		data, ok := extract(&p, p.entries[p.index["even"]])
		testing.expectf(t, !ok && data == nil, "turned at %d of %d", at, e.packed)
	}
}
