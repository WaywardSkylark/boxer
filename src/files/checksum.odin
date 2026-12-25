// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from md4.c. Copyright (C) 1997-1998 Andrew Tridgell
package files

import "core:encoding/endian"
import "core:math/bits"

// ioquake3 md4.c, for the legacy wire and package checksums only.
Checksum :: struct {
	state: [4]u32,
	total: u32,
	tail: [64]byte,
}

checksum_begin :: proc() -> Checksum {
	return {state = {0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476}}
}

checksum_block :: proc(ctx: ^Checksum, block: []byte) {
	x: [16]u32
	for &v, i in x do v = endian.unchecked_get_u32le(block[4*i:])
	a, b, c, d := ctx.state[0], ctx.state[1], ctx.state[2], ctx.state[3]
	r1, r2, r3 := [4]int{3, 7, 11, 19}, [4]int{3, 5, 9, 13}, [4]int{3, 9, 11, 15}
	for i in 0..<16 {
		v := a + ((b & c) | (~b & d)) + x[i]
		a, b, c, d = d, bits.rotate_left32(v, r1[i%4]), b, c
	}
	for i in 0..<16 {
		v := a + ((b & c) | (b & d) | (c & d)) + x[(i%4)*4+i/4] + 0x5a827999
		a, b, c, d = d, bits.rotate_left32(v, r2[i%4]), b, c
	}
	order :: [16]int{0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15}
	for k, i in order {
		v := a + (b ~ c ~ d) + x[k] + 0x6ed9eba1
		a, b, c, d = d, bits.rotate_left32(v, r3[i%4]), b, c
	}
	ctx.state += [4]u32{a, b, c, d}
}

checksum_update :: proc(c: ^Checksum, data: []byte) {
	data := data
	used := int(c.total % 64)
	c.total += u32(len(data))
	if used > 0 {
		n := copy(c.tail[used:], data)
		if n+used < 64 do return
		checksum_block(c, c.tail[:])
		data = data[n:]
	}
	for len(data) >= 64 {
		checksum_block(c, data[:64])
		data = data[64:]
	}
	copy(c.tail[:], data)
}

checksum_end :: proc(c: ^Checksum) -> u32 {
	// C pads empty input twice and only stores the low 32 bits of the bit count.
	n := int(c.total % 64)
	buf: [128]byte
	copy(buf[:n], c.tail[:n])
	buf[n] = 0x80
	end := n < 56 ? 64 : 128
	endian.unchecked_put_u32le(buf[end-8:], c.total*8)
	if c.total == 0 do checksum_block(c, buf[:64])
	for i := 0; i < end; i += 64 do checksum_block(c, buf[i:i+64])
	return c.state[0] ~ c.state[1] ~ c.state[2] ~ c.state[3]
}

block_checksum :: proc(data: []byte) -> u32 {
	c := checksum_begin()
	checksum_update(&c, data)
	return checksum_end(&c)
}
