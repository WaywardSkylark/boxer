// SPDX-License-Identifier: GPL-2.0-or-later
// What is inside a type: whether it can be saved as it lies in memory, where its unused bytes are, and whether bytes
// from a file are a value of it.
package ecs

import "base:runtime"
import "core:mem"

@(private)
Gap :: struct {
	from, to: int,
}

// `ranged` becomes true when some bytes would be no value of the type.
@(private)
is_plain :: proc(info: ^runtime.Type_Info, ranged: ^bool) -> bool {
	if info.id == Handle || info.id == uintptr do return false
	#partial switch v in info.variant {
	case ^runtime.Type_Info_Named:
		return is_plain(v.base, ranged)
	case ^runtime.Type_Info_Integer, ^runtime.Type_Info_Rune, ^runtime.Type_Info_Float, ^runtime.Type_Info_Complex, ^runtime.Type_Info_Quaternion:
		return true
	case ^runtime.Type_Info_Boolean:
		ranged^ = true
		return true
	case ^runtime.Type_Info_Enum:
		ranged^ = true
		return is_little(v.base)
	case ^runtime.Type_Info_Bit_Set:
		ranged^ = true
		return info.size <= 16 && (v.underlying == nil || is_little(v.underlying))
	case ^runtime.Type_Info_Array:
		return is_plain(v.elem, ranged)
	case ^runtime.Type_Info_Enumerated_Array:
		return is_plain(v.elem, ranged)
	case ^runtime.Type_Info_Matrix:
		return is_plain(v.elem, ranged)
	case ^runtime.Type_Info_Simd_Vector:
		return is_plain(v.elem, ranged)
	case ^runtime.Type_Info_Struct:
		if .raw_union in v.flags do return false
		for i in 0 ..< v.field_count do if !is_plain(v.types[i], ranged) do return false
		return true
	}
	return false
}

// in_range reads the bits of an enum or a bit set as one little-endian number.
@(private)
is_little :: proc(info: ^runtime.Type_Info) -> bool {
	#partial switch v in runtime.type_info_base(info).variant {
	case ^runtime.Type_Info_Integer: return v.endianness != .Big
	case ^runtime.Type_Info_Rune:    return true
	}
	return false
}

// Calls `visit` for every number, boolean, enum and bit set inside, until one says false. The type is plain.
@(private)
each_part :: proc(info: ^runtime.Type_Info, at: int, data: rawptr, visit: proc(info: ^runtime.Type_Info, at: int, data: rawptr) -> bool) -> bool {
	elem: ^runtime.Type_Info
	count, stride: int
	#partial switch v in info.variant {
	case ^runtime.Type_Info_Named:
		return each_part(v.base, at, data, visit)
	case ^runtime.Type_Info_Struct:
		for i in 0 ..< v.field_count do each_part(v.types[i], at + int(v.offsets[i]), data, visit) or_return
		return true
	case ^runtime.Type_Info_Matrix:
		rows, columns := v.row_count, v.column_count
		if v.layout == .Row_Major do rows, columns = columns, rows
		for c in 0 ..< columns do for r in 0 ..< rows do each_part(v.elem, at + (c * v.elem_stride + r) * v.elem_size, data, visit) or_return
		return true
	case ^runtime.Type_Info_Array:
		elem, count, stride = v.elem, v.count, v.elem_size
	case ^runtime.Type_Info_Enumerated_Array:
		elem, count, stride = v.elem, v.count, v.elem_size
	case ^runtime.Type_Info_Simd_Vector:
		elem, count, stride = v.elem, v.count, v.elem_size
	case:
		return visit(info, at, data)
	}
	for i in 0 ..< count do each_part(elem, at + i * stride, data, visit) or_return
	return true
}

// The bytes that belong to nothing: whatever was in memory before.
@(private)
find_gaps :: proc(info: ^runtime.Type_Info, allocator: runtime.Allocator) -> (gaps: []Gap, err: Error) {
	used, alloc_err := make([]bool, info.size, allocator)
	if alloc_err != nil do return nil, .Out_Of_Memory
	defer delete(used, allocator)
	each_part(info, 0, raw_data(used), proc(info: ^runtime.Type_Info, at: int, data: rawptr) -> bool {
		for &b in ([^]bool)(data)[at:][:info.size] do b = true
		return true
	})
	n := 0
	for b, i in used do n += int(!b && (i == 0 || used[i - 1]))
	if n == 0 do return
	gaps, alloc_err = make([]Gap, n, allocator)
	if alloc_err != nil do return nil, .Out_Of_Memory
	n = 0
	for b, i in used {
		if b do continue
		if i == 0 || used[i - 1] {
			gaps[n].from = i
			n += 1
		}
		gaps[n - 1].to = i + 1
	}
	return
}

// Whether the booleans, enums and bit sets inside are values of their types.
@(private)
in_range :: proc(info: ^runtime.Type_Info, value: rawptr) -> bool {
	return each_part(info, 0, value, proc(info: ^runtime.Type_Info, at: int, data: rawptr) -> bool {
		bits: u128
		mem.copy_non_overlapping(&bits, rawptr(uintptr(data) + uintptr(at)), min(info.size, 16))
		#partial switch v in info.variant {
		case ^runtime.Type_Info_Boolean:
			return bits <= 1
		case ^runtime.Type_Info_Enum:
			return named(v^, bits, info.size)
		case ^runtime.Type_Info_Bit_Set:
			elem := runtime.type_info_base(v.elem)
			for i in uint(0) ..< 128 {
				if bits >> i & 1 == 0 do continue
				n := i64(i) if v.explicit_underlying else v.lower + i64(i)
				if n < v.lower || n > v.upper do return false
				if e, is_enum := elem.variant.(^runtime.Type_Info_Enum); is_enum && !named(e^, u128(u64(n)), 8) do return false
			}
		}
		return true
	})
}

@(private)
named :: proc(e: runtime.Type_Info_Enum, bits: u128, size: int) -> bool {
	mask := u64(1) << uint(size * 8) - 1 if size < 8 else max(u64)
	for v in e.values do if u64(v) & mask == u64(bits) do return true
	return false
}
