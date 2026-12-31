// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:compress/deflate"
import "core:encoding/endian"
import "core:hash"
import "core:os"

MAX_MEMBER :: 256 << 20
MAX_DIRECTORY :: 32 << 20

Entry :: struct {
	name, alias: string,
	offset, packed, size: int,
	method, flags: u16,
	crc: u32,
	depth, last: int,
}

Pak :: struct {
	file: ^os.File,
	mapping: []byte,
	directory: []byte,
	start: int,
	entries: []Entry,
	index: map[string]int,
	crcs: []byte,
	crc_end: int,
	sum, pure: i32,
	refs: References,
}

close_pak :: proc(p: ^Pak) {
	if p.mapping != nil do unmap_program(p.mapping)
	if p.file != nil do os.close(p.file)
	delete(p.directory)
	for e in p.entries {
		if e.alias != "" do delete(e.alias)
	}
	delete(p.entries)
	delete(p.index)
	delete(p.crcs)
	p^ = {}
}

// All offsets below are widened to int before arithmetic. ZIP64 is unsupported.
word :: proc(b: []byte, at: int) -> u16 {
	return endian.unchecked_get_u16le(b[at:at+2])
}

long :: proc(b: []byte, at: int) -> u32 {
	return endian.unchecked_get_u32le(b[at:at+4])
}

read_at :: proc(f: ^os.File, at: int, dst: []byte) -> bool {
	if len(dst) == 0 { return true }
	n, err := os.read_at(f, dst, i64(at))
	return err == nil && n == len(dst)
}

open_pak :: proc(p: ^Pak, path: string, feed: i32, prefix := 0) -> (ok: bool) {
	defer if !ok do close_pak(p)
	f, err := os.open(path)
	if err != nil { return false }
	p.file = f
	size, size_err := os.file_size(f)
	if size_err != nil || size < 22 || size > 0xffff_ffff { return false }
	tail := make([]byte, min(int(size), 65535+22))
	defer delete(tail)
	if !read_at(f, int(size)-len(tail), tail) { return false }
	for i := len(tail)-22; i >= 0; i -= 1 {
		end := tail[i:]
		if long(end, 0) != 0x06054b50 || int(word(end, 20))+22 != len(end) { continue }
		count := int(word(end, 10))
		length := int(long(end, 12))
		p.start = int(size) - len(end) - length
		base := p.start - int(long(end, 16))
		if base < 0 || long(end, 4) != 0 || int(word(end, 8)) != count ||
		   length > MAX_DIRECTORY || count*46 > length { return false }
		p.directory = make([]byte, length)
		if !read_at(f, p.start, p.directory) { return false }
		if prefix != 0 {
			if prefix < 1 || prefix+30 > p.start || base != 0 || len(end)!=34 ||
			   string(end[22:30])!="Pakdin01" || hash.crc32(p.directory)!=long(end,30) { return false }
			p.mapping=map_program(f,int(size))
			if p.mapping==nil || long(p.mapping,prefix)!=0x04034b50 { return false }
            // A file mapping survives closing the handle. On Windows the
            // ordinary read handle would otherwise prevent a self-rename.
            os.close(p.file)
            p.file=nil
		}
		if !parse_directory(p,count,base,feed) do return false
		if prefix!=0 {
			for e in p.entries do if e.offset<prefix do return false
		}
		return true
	}
	return false
}

parse_directory :: proc(p: ^Pak, count, base: int, feed: i32) -> bool {
	p.entries = make([]Entry, count)
	p.index = make(map[string]int, count)
	p.crcs = make([]byte, 4+count*4)
	cursor := 4
	dir := p.directory
	for &e, i in p.entries {
		if len(dir) < 46 || long(dir, 0) != 0x02014b50 || word(dir, 34) != 0 { return false }
		n := int(word(dir, 28))
		next := 46+n+int(word(dir, 30))+int(word(dir, 32))
		if n < 1 || n >= 256 || next > len(dir) { return false }
		e.offset = base + int(long(dir, 42))
		e.packed = int(long(dir, 20))
		e.size = int(long(dir, 24))
		e.crc = long(dir, 16)
		e.flags = word(dir, 8)
		e.method = word(dir, 10)
		if e.offset+30+n+e.packed > p.start || e.size > MAX_MEMBER ||
		   e.packed > MAX_MEMBER || e.flags&1 != 0 ||
		   (e.method != 0 && e.method != 8) ||
		   (e.method == 0 && e.size != e.packed) { return false }
		// Names and map keys borrow the directory until close_pak.
		for &b in dir[46:46+n] {
			if b == 0 { return false }
			b = lower(b)
		}
		e.name = string(dir[46:46+n])
		e.depth, e.last = path_depth(e.name)
		key := e.name
		for j in 0..<n {
			if key[j] != '\\' { continue }
			buf := make([]byte, n)
			for &c, k in buf do c = key[k] == '\\' ? '/' : key[k]
			e.alias = string(buf)
			key = e.alias
			break
		}
		p.index[key] = i
		if e.size != 0 {
			endian.unchecked_put_u32le(p.crcs[cursor:], e.crc)
			cursor += 4
		}
		dir = dir[next:]
	}
	p.crc_end = cursor
	p.sum = i32(block_checksum(p.crcs[4:cursor]))
	set_feed(p, feed)
	return len(dir) == 0
}

set_feed :: proc(p: ^Pak, feed: i32) {
	endian.unchecked_put_u32le(p.crcs, u32(feed))
	p.pure = i32(block_checksum(p.crcs[:p.crc_end]))
}

// No shared seek cursor. Only the packed range preceding the central directory
// reaches the inflater, with an independent bound on its output.
extract :: proc(p: ^Pak, e: Entry) -> (data: [dynamic]byte, ok: bool) {
	h: [30]byte
	if e.offset < 0 || e.offset+30 > p.start { return nil, false }
    if p.mapping!=nil { copy(h[:],p.mapping[e.offset:e.offset+30]) } else if !read_at(p.file,e.offset,h[:]) { return nil,false }
	if long(h[:], 0) != 0x04034b50 || word(h[:], 8) != e.method ||
	   word(h[:], 6)&1 != 0 || int(word(h[:], 26)) != len(e.name) { return nil, false }
	if word(h[:], 6)&8 == 0 && (long(h[:], 14) != e.crc ||
	   int(long(h[:], 18)) != e.packed || int(long(h[:], 22)) != e.size) { return nil, false }
	at := e.offset+30+len(e.name)+int(word(h[:], 28))
	if at+e.packed > p.start { return nil, false }
	owned: [dynamic]byte
	defer if e.method != 0 || !ok do delete(owned)
	src: []byte
	if p.mapping!=nil {
		src=p.mapping[at:at+e.packed]
	} else {
		owned=make([dynamic]byte,e.packed)
		src=owned[:]
		if !read_at(p.file,at,src) do return nil,false
	}
	if e.method==0 {
		if hash.crc32(src)!=e.crc do return nil,false
		if p.mapping!=nil do append(&owned,..src)
		return owned,true
	}
	out: [dynamic]byte
	err := deflate.decompress_raw_from_bytes(&out, src[:], e.size, {max_output_size = max(1, e.size)})
	if err != nil || len(out) != e.size || hash.crc32(out[:]) != e.crc {
		delete(out)
		return nil, false
	}
	return out, true
}
