// SPDX-License-Identifier: GPL-2.0-or-later
// Writes packages for tools and tests. Of its own, so that a tool needs no other part of the engine.
package pack

import "core:compress/deflate"
import "core:hash"
import "core:os"

Member :: struct { name: string, data: []byte }

// A package as files.open_pak reads it. No dates: the same members give the same bytes. With `compress` each member that gets
// smaller by it is compressed, the others are stored.
write :: proc(path: string, members: []Member, compress := false) -> bool {
	out, dir, small: [dynamic]byte
	defer delete(small)
	defer delete(out)
	defer delete(dir)
	put :: proc(b: ^[dynamic]byte, values: []u32, sizes: string) {
		for v, i in values do for k in 0..<uint(sizes[i]-'0') do append(b, byte(v>>(8*k)))
	}
	if len(members) > 65534 { return false }
	for m in members {
		if len(m.name) < 1 || len(m.name) >= 256 || len(m.data) > 256 << 20 || len(out)+len(m.data)+len(dir) > 0x7fff_0000 { return false }
		at, size, name, crc := u32(len(out)), u32(len(m.data)), u32(len(m.name)), hash.crc32(m.data)
		data, method := m.data, u32(0)
		if compress {
			clear(&small)
			if deflate.compress_raw(&small, m.data) != nil { return false }
			if len(small) < len(data) { data, method = small[:], 8 }
		}
		packed := u32(len(data))
		put(&out, {0x04034b50, 20, 0, method, 0, 0, crc, packed, size, name, 0}, "42222244422")
		append(&out, m.name)
		append(&out, ..data)
		put(&dir, {0x02014b50, 20, 20, 0, method, 0, 0, crc, packed, size, name, 0, 0, 0, 0, 0, at}, "42222224442222244")
		append(&dir, m.name)
	}
	start, n := u32(len(out)), u32(len(members))
	append(&out, ..dir[:])
	put(&out, {0x06054b50, 0, 0, n, n, u32(len(dir)), start, 0}, "42222442")
	return os.write_entire_file(path, out[:]) == nil
}
