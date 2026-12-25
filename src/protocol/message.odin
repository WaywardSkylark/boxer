// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package protocol

// Zero-initialize a new cursor over the exact input or output slice.
// Failures stick until reset. Discard output on failure.
Message :: struct {
    data: []u8,
    bit: int,
    oob: bool,
    failed: bool,
}

size :: proc(m: ^Message) -> int {
    if m.bit == 0 || m.oob { return m.bit / 8 }
    return m.bit / 8 + 1
}

@(private)
put :: proc(m: ^Message, v: u32, n: int) {
    if m.failed || m.bit < 0 || m.bit > len(m.data)*8 - n - int(!m.oob) {
        m.failed = true
        return
    }
    for i in 0..<n {
        j := m.bit / 8
        if m.bit % 8 == 0 { m.data[j] = 0 }
        m.data[j] |= u8((v >> uint(i)) & 1) << uint(m.bit % 8)
        m.bit += 1
    }
}

@(private)
take :: proc(m: ^Message, n: int) -> u32 {
    if m.failed || m.bit < 0 || m.bit > len(m.data)*8 - n {
        m.failed = true
        return 0
    }
    v: u32
    for i in 0..<n {
        v |= u32((m.data[m.bit/8] >> uint(m.bit%8)) & 1) << uint(i)
        m.bit += 1
    }
    return v
}

@(private)
valid :: proc(m: ^Message, width: int) -> bool {
    if width < -31 || width == 0 || width > 32 ||
       (m.oob && (m.bit%8 != 0 || (abs(width) != 8 && abs(width) != 16 && width != 32))) {
        m.failed = true
    }
    return !m.failed
}

write_bits :: proc(m: ^Message, value: i32, width: int) -> bool {
    if !valid(m, width) { return false }
    n := abs(width)
    if m.oob {
        put(m, u32(value), n)
    } else {
        // The low partial byte precedes the Huffman-coded whole bytes.
        put(m, u32(value), n%8)
        for i := n%8; i < n; i += 8 {
            code := CODES[u8(u32(value) >> uint(i))]
            put(m, u32(code.bits), code.width)
        }
    }
    return !m.failed
}

@(private)
get :: proc(m: ^Message, width: int) -> i32 {
    if !valid(m, width) { return 0 }
    n := abs(width)
    v: u32
    if m.oob {
        v = take(m, n)
        if n == 16 { return i32(i16(v)) }
    } else {
        v = take(m, n%8)
        for i := n%8; i < n; i += 8 {
            node := len(TREE)-1
            for node >= 0 {
                node = TREE[node][take(m, 1)]
                if m.failed { return 0 }
            }
            if node == -257 { m.failed = true; return 0 }
            v |= u32(-node-1) << uint(i)
        }
        // MSG_ReadBits subtracts the residual bits before sign extension.
        n -= n%8
    }
    if width < 0 && n > 0 && v & (1 << uint(n-1)) != 0 {
        v |= 0xffffffff << uint(n)
    }
    return i32(v)
}

read_bits :: proc(m: ^Message, width: int) -> (i32, bool) {
    v := get(m, width)
    return v, !m.failed
}

write_data :: proc(m: ^Message, data: []u8) -> bool {
    for b in data {
        if !write_bits(m, i32(b), 8) { return false }
    }
    return !m.failed
}

read_data :: proc(m: ^Message, data: []u8) -> bool {
    for &b in data {
        b = u8(get(m, 8))
        if m.failed { return false }
    }
    return !m.failed
}

@(private)
clean :: proc(b: u8) -> u8 {
    return b > 127 || b == '%' ? '.' : b
}

write_string :: proc(m: ^Message, s: string, big := false) -> bool {
    limit := big ? 8192 : 1024
    n := 0
    for n < len(s) && n < limit && s[n] != 0 { n += 1 }
    if n < limit {
        for i in 0..<n { write_bits(m, i32(clean(s[i])), 8) }
    }
    return write_bits(m, 0, 8)
}

read_string :: proc(m: ^Message, dst: []u8, line := false) -> (string, bool) {
    for i := 0; ; i += 1 {
        b := u8(get(m, 8))
        if m.failed { return "", false }
        if b == 0 || (line && b == '\n') { return string(dst[:i]), true }
        if i >= len(dst) { m.failed = true; return "", false }
        dst[i] = clean(b)
    }
}

hash_key :: proc(s: string, limit: int) -> i32 {
    h: i32
    for i in 0..<min(len(s), limit) {
        if s[i] == 0 { break }
        h += i32(clean(s[i])) * i32(119+i)
    }
    return h ~ (h >> 10) ~ (h >> 20)
}

read_float :: proc(m: ^Message) -> (f32, bool) {
    v := get(m, 32)
    return transmute(f32)v, !m.failed
}

write_float :: proc(m: ^Message, value: f32) -> bool {
    return write_bits(m, transmute(i32)value, 32)
}

peek_byte :: proc(m: ^Message) -> (u8, bool) {
    cursor := m^
    b := get(&cursor, 8)
    return u8(b), !cursor.failed
}

write_angle :: proc(m: ^Message, angle: f32, wide := false) -> bool {
    if wide { return write_bits(m, i32(angle*65536/360), 16) }
    return write_bits(m, i32(angle*256/360), 8)
}

read_angle16 :: proc(m: ^Message) -> (f32, bool) {
    v := get(m, -16)
    return f32(v)*(360.0/65536.0), !m.failed
}
