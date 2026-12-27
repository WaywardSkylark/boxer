// SPDX-License-Identifier: GPL-2.0-or-later
package things

import "core:strconv"
import "core:strings"
import "../lib/cells"
import ms "../render/mapscene"

// An object as its cell's text has it.
Start :: struct {
	number, what: u32,          // what: place in the list of things, or of what is rooted
	rooted:       bool,         // stands in the ground for good, and only its place counts
	place:        Place,
	mover:        Mover,        // of a lift
	settle:       bool,         // of a loose thing: it falls into place when its cell is first active
}

// Reads the objects out of the entity text of a cell's map:
//
//	{ "classname" "thing" "what" "crate" "number" "17" "origin" "100 200 16" "angles" "0 90 0" }
//
// The number is the object's for good, from 1 up and once in a cell. A crate lies where it is until something touches it, so its place has to be right,
// or it has "settle" "1".
// A lift also has "to" (its other end), "travel" (seconds from end to end) and maybe "loops" "1".
// A tree ("cedar", "broad_tree", "fruit_tree") is part of the ground: it takes a number but never becomes an object, and "angles" may only turn it.
// Other classes are left alone. Only reads its arguments: for the loading thread. The caller frees the list.
// `at` is the entry with the error, from 0. `lists` as in the world's Def.
parse :: proc(text: string, cell: cells.Cell, size: f32, allocator := context.allocator, lists: ^Lists = nil) -> (starts: []Start, at: int, err: Error) {
	list := make([dynamic]Start, allocator)
	defer if err != .None do delete(list)
	src := text
	for ; true; at += 1 {
		open := ms.token(&src)
		if open.kind == .End && strings.trim_space(src) == "" do break
		if open.kind != .Open do return nil, at, .Bad_Text
		class, what: string
		s := Start{place = {turn = 1}}
		placed, goes, fine, ended: bool
		fine = true
		seconds: f32
		for {
			k := ms.token(&src)
			if k.kind == .Close {
				ended = true
				break
			}
			v := ms.token(&src)
			if k.kind != .Word || v.kind != .Word do break
			ok := true
			switch k.text {
			case "classname": class = v.text
			case "what":      what = v.text
			case "number":
				n, good := strconv.parse_uint(v.text, 10)
				if ok = good && n <= uint(max(u32)); ok do s.number = u32(n)
			case "origin":
				s.place.at, ok = three(v.text)
				placed = ok
			case "angles":
				angles: [3]f32
				angles, ok = three(v.text)
				s.place.turn = turn_of(angles)
			case "to":
				s.mover.to, ok = three(v.text)
				goes = ok
			case "settle":    s.settle = v.text == "1"
			case "travel":    seconds, ok = strconv.parse_f32(v.text)
			case "loops":     s.mover.loops = v.text == "1"
			}
			fine &&= ok
		}
		if !ended do return nil, at, .Bad_Text
		if class != "thing" do continue
		if !fine || !placed do return nil, at, .Bad_Text
		if s.number == 0 do return nil, at, .No_Number
		known: bool
		s.what, known = find_entry(what, lists)
		if !known {
			s.what, s.rooted = find_rooted(what, lists)
			if !s.rooted do return nil, at, .Unknown_Thing
		}
		if cells.from_world({}, s.place.at, size).cell != cell do return nil, at, .Outside
		if !s.rooted && or_boxer(lists).things[s.what].kind == .Driven {
			if !goes || !(seconds >= STEP && seconds <= 86400) do return nil, at, .Bad_Text
			s.mover.from, s.mover.travel = s.place.at, u32(seconds * STEPS_A_SECOND + 0.5)
		}
		for other in list do if other.number == s.number do return nil, at, .Number_Twice
		if _, e := append(&list, s); e != nil do return nil, at, .Out_Of_Memory
	}
	return list[:], at, .None
}

@(private)
three :: proc(text: string) -> (v: [3]f32, ok: bool) {
	rest := text
	for &x in v {
		x = strconv.parse_f32(strings.fields_iterator(&rest) or_return) or_return
		if x - x != 0 do return
	}
	return v, strings.trim_space(rest) == ""
}
