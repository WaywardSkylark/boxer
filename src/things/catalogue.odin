// SPDX-License-Identifier: GPL-2.0-or-later
package things

import "core:math"
import "../lib/physics"

// What there is, and what it stands on. A game brings its own. Without one they are those below, for Boxer's test valley.
Lists :: struct {
	things:  []Entry,          // 1 to MOST. The place in it is saved: never take one out or change the order, only add at the end
	rooted:  []Rooted,
	grounds: []Ground,         // those that aren't PLAIN
	solids:  proc(w: ^physics.World) -> physics.Error,      // adds the hulls that `things` and `rooted` name. Nil: they name none
}
MOST :: 256

BOXER := Lists{CATALOGUE[:], ROOTED[:], GROUNDS[:], add_solids}

// shortcut: a table in the code, a file when somebody other than a programmer adds things.
Entry :: struct {
	name:   string,
	kind:   physics.Kind,      // .Free gets a Loose, .Driven a Mover
	count:  int,               // of its shapes
	shapes: [2]physics.Shape,
}

WOOD :: 0.02         // mass of a cubic unit: a crate of 1 metre weighs 655, only the ratios matter
BARREL :: 1          // number of the hull

@(rodata)
CATALOGUE := [?]Entry{
	{"crate", .Free, 1, {0 = {solid = physics.Box{{16, 16, 16}}, place = {turn = 1}, density = WOOD, friction = 0.6}}},
	{"barrel", .Free, 1, {0 = {solid = physics.Hull{BARREL}, place = {turn = 1}, density = WOOD, friction = 0.5}}},
	{"post", .Fixed, 1, {0 = {solid = physics.Box{{4, 4, 32}}, place = {turn = 1}, friction = 0.6}}},
	{"lift", .Driven, 1, {0 = {solid = physics.Box{{48, 48, 4}}, place = {turn = 1}, friction = 0.8}}},
	{"pine", .Free, 1, {0 = {solid = physics.Box{{16, 16, 16}}, place = {turn = 1}, density = 18.0/32768, friction = 0.6}}},
	{"case", .Free, 1, {0 = {solid = physics.Box{{16, 16, 16}}, place = {turn = 1}, density = 40.0/32768, friction = 0.6}}},
	{"steel", .Free, 1, {0 = {solid = physics.Box{{16, 16, 16}}, place = {turn = 1}, density = 160.0/32768, friction = 0.6}}},
	{"drum", .Free, 1, {0 = {solid = physics.Hull{BARREL}, place = {turn = 1}, density = 0.003, friction = 0.6}}},
	{"plank", .Free, 1, {0 = {solid = physics.Box{{18, 76, 4}}, place = {turn = 1}, density = 24.0/43776, friction = 0.6}}},
}

// What is rooted in a cell's ground: more shapes of the ground's own body, no object, no record, nothing to draw. Not saved, so
// the order is free. Trunks only, as wide and high as what stops the walk. The origin is where they leave the ground.
Rooted :: struct {
	name:  string,
	shape: physics.Shape,
}

@(rodata)
ROOTED := [?]Rooted{
	{"cedar", {solid = physics.Box{{10, 10, 108}}, place = {at = {0, 0, 92}, turn = 1}, friction = 0.6}},
	{"broad_tree", {solid = physics.Box{{11, 11, 78}}, place = {at = {0, 0, 62}, turn = 1}, friction = 0.6}},
	{"fruit_tree", {solid = physics.Box{{7, 7, 38}}, place = {at = {0, 0, 22}, turn = 1}, friction = 0.6}},
}

// The material of a cell's ground, and how well it holds.
Ground :: struct {
	name:     string,
	friction: f32,
}
PLAIN :: 0.8

@(rodata)
GROUNDS := [?]Ground{
	{"textures/ground/gravel", 0.25},
	{"textures/ground/wet_earth", 0.17},
}

friction_of :: proc(name: string, lists: ^Lists = nil) -> f32 {
	for g in or_boxer(lists).grounds do if g.name == name do return g.friction
	return PLAIN
}

@(private)
or_boxer :: proc(lists: ^Lists) -> ^Lists {return lists if lists != nil else &BOXER}

find_rooted :: proc(name: string, lists: ^Lists = nil) -> (number: u32, ok: bool) {
	for e, i in or_boxer(lists).rooted do if e.name == name do return u32(i), true
	return 0, false
}

find_entry :: proc(name: string, lists: ^Lists = nil) -> (number: u32, ok: bool) {
	for e, i in or_boxer(lists).things do if e.name == name do return u32(i), true
	return 0, false
}

// Eight sides: it rolls, and comes to rest.
@(private)
add_solids :: proc(w: ^physics.World) -> physics.Error {
	points: [16][3]f32
	for &p, i in points {
		a := f32(i / 2) * math.TAU / 8
		p = {12 * math.cos(a), 12 * math.sin(a), 16 if i % 2 == 0 else -16}
	}
	return physics.add_hull(w, BARREL, points[:])
}
