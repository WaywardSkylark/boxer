// SPDX-License-Identifier: GPL-2.0-or-later

// Bodies that stand and move, each from one text file: people, animals, machines. The file says what the body is made of, all that
// can be worked out from it is. The format: docs/bodies.md.
//
// Metres, kilograms, newtons, watts, joules; degrees in the file and radians here. x is ahead, y left and z up.
package bodies

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:mem"
import "core:strings"

// ---- As written

Plan :: struct {
	name:   string,
	mass:   f64,
	pace:   f64, // requested speed in m/s at full stick
	source: Source,
	parts:  []Part,
	drives: []Drive,
	balance: Nature,         // how it catches itself. What is left out is as in NATURE
	habits: Habits,          // how it steps. What is left out is as in HABITS
}
Source :: struct {
	kind:   Source_Kind,
	energy: f64,       // joules when full
	power:  f64,       // watts, the most it gives at once
	back:   f64,       // the part of braking work it takes back
}
Source_Kind :: enum u8 {battery, food, engine}

Part :: struct {
	name:   string,
	of:     string,          // the part it hangs on. Empty: this is the trunk, there is one
	at:     Maybe([3]f64),   // its joint, from the joint of the part it hangs on; from the middle of the trunk. Left out: at that part's end
	to:     [3]f64,          // from its joint to its end, as the body is drawn
	share:  f64,             // of the whole mass, for each copy
	box:    [3]f64,          // whole sizes, around its middle. The trunk needs it
	thick:  f64,             // or a rod from joint to end, this thick
	joint:  Joint,
	mirror: bool,            // this and all that hangs on it, on the other side too
	copies: []Copy,          // or in several places, each turned
	touches: [][3]f64,       // where it stands on the ground, from its joint
	grip:   f64,             // of what touches
	claws:  f64,             // newton it holds beyond that, on ground that gives in
}
Copy :: struct {
	name: string,
	at:   [3]f64,            // added to the part's own `at`
	turn: f64,               // degrees to the left, seen from above
}
Joint :: struct {
	name:     string,
	forward:  Maybe([2]f64), // what hangs goes ahead with more
	sideways: Maybe([2]f64), // out, away from the middle
	turn:     Maybe([2]f64), // its front goes out
}
Drive :: struct {
	name:   string,
	kind:   Drive_Kind,
	over:   []string,        // joints: "knee", which is its forward axis, or "hip.sideways"
	lever:  []f64,           // metres for each of them. Above 0 it turns the joint to more degrees
	force:  f64,             // newton at most
	speed:  f64,             // metres a second at which nothing is left of it; for a motor radians a second
	torque: f64,             // of a motor or a spring, newton metres, instead of lever and force
	rest:   f64,             // of a spring, degrees where it is loose
	wind:   f64,             // and the degrees from there to its torque
	clutch: bool,            // a spring that can be hooked in at any angle
	tendon: Tendon,
	cost:   f64,             // watts that holding the most costs
}
// muscle and fluid only pull or only push. A motor turns both ways.
Drive_Kind :: enum u8 {muscle, fluid, motor, spring}
Tendon :: struct {
	stretch: f64,            // metres at the most force
	back:    f64,            // the part of its work that comes back
}

// ---- Laid out: every part there is

AXES :: 3
Axis :: enum u8 {sideways, turn, forward}        // in this order from the body outwards

Bone :: struct {
	name:    string,          // "shin.left", "femur.2.right"
	part:    int,             // in the plan
	of:      int,             // before this one in the list. The trunk has -1
	root, end, middle: [3]f64,       // as drawn, from the middle of the trunk
	frame:   matrix[3, 3]f64, // of its joint as drawn: ahead, out to the left, up
	mirrored: bool,
	mass:    f64,
	half:    [3]f64,          // of a box, or
	thick:   f64,             // of a rod
	free:    bit_set[Axis],
	limits:  [Axis][2]f64,    // radians
	touches: [][3]f64,        // as drawn
}
Body :: struct {
	plan:  Plan,
	bones: []Bone,
	arena: mem.Dynamic_Arena, // of all of it
}

Problem :: struct {text: string}     // empty: none. Lives as long as the allocator it came from

// Reads a file's text. `destroy` it, also after a problem.
read :: proc(b: ^Body, text: []byte, allocator := context.allocator) -> (problem: Problem) {
	b^ = {}
	mem.dynamic_arena_init(&b.arena, allocator, allocator)
	context.allocator = mem.dynamic_arena_allocator(&b.arena)
	say :: proc(format: string, args: ..any) -> Problem {return {fmt.aprintf(format, ..args)}}

	tree, wrong := json.parse(text, .JSON5, true)
	if wrong != nil do return say("the text can't be read: %v", wrong)
	if stranger, where_ := unknown(tree, type_info_of(Plan), "the plan"); stranger != "" do return say("%s: there is no field \"%s\"", where_, stranger)
	b.plan.balance = NATURE
	b.plan.habits = HABITS
	if err := json.unmarshal(text, &b.plan, .JSON5); err != nil do return say("a value has the wrong kind: %v", err)
	if fields, ok := tree.(json.Object); ok && "pace" not_in fields do b.plan.pace = 1.4
	if !(b.plan.pace > 0) || math.is_inf(b.plan.pace) do return say("pace must be a positive finite speed")
	h := b.plan.habits
	for v in ([?]f64{h.stays[0], h.stays[1], h.swings[0], h.swings[1], h.keeps, h.gathers, h.rolls, h.straight, h.rises, h.clears}) {
		if !(v > 0) || math.is_inf(v) do return say("every habit must be a positive finite number")
	}
	if h.straight > 1 || h.rolls > 1 || h.rises >= 1 do return say("habits: straight and rolls are at most 1, rises is below 1")
	return lay_out(b)
}
destroy :: proc(b: ^Body) {
	mem.dynamic_arena_destroy(&b.arena)
	b^ = {}
}

// A misspelt field would otherwise be left out without a word.
@(private = "file")
unknown :: proc(v: json.Value, type: ^runtime.Type_Info, place: string) -> (name, where_: string) {
	info := runtime.type_info_base(type)
	#partial switch kind in info.variant {
	case ^runtime.Type_Info_Union: return unknown(v, kind.variants[0], place)
	case ^runtime.Type_Info_Slice:
		list, ok := v.(json.Array)
		if !ok do return
		for item, i in list {
			at := fmt.tprintf("%s, %d", place, i + 1)
			if fields, is := item.(json.Object); is do if called, has := fields["name"].(json.String); has do at = called
			if name, where_ = unknown(item, kind.elem, at); name != "" do return
		}
	case ^runtime.Type_Info_Struct:
		fields, ok := v.(json.Object)
		if !ok do return
		for key, value in fields {
			found := false
			for i in 0 ..< kind.field_count do if kind.names[i] == key {
				found = true
				if name, where_ = unknown(value, kind.types[i], place); name != "" do return
			}
			if !found do return key, place
		}
	}
	return
}

@(private = "file")
lay_out :: proc(b: ^Body) -> Problem {
	say :: proc(format: string, args: ..any) -> Problem {return {fmt.aprintf(format, ..args)}}
	p := &b.plan
	if p.name == "" do return say("the plan has no name")
	if !(p.mass > 0) do return say("%s: mass has to be above 0", p.name)
	if len(p.parts) == 0 || p.parts[0].of != "" do return say("%s: the first part is the trunk, which hangs on nothing", p.name)
	bones := make([dynamic]Bone)
	for part, number in p.parts {
		if part.name == "" do return say("part %d has no name", number + 1)
		for other in p.parts[:number] do if other.name == part.name do return say("%s: two parts have this name", part.name)
		if !(part.share > 0) do return say("%s: share has to be above 0", part.name)
		if part.box != 0 && part.thick != 0 do return say("%s: box or thick, not both", part.name)
		if number == 0 {
			if min(part.box.x, part.box.y, part.box.z) <= 0 do return say("%s: the trunk needs a box", part.name)
			append(&bones, Bone{name = part.name, of = -1, half = part.box / 2, mass = part.share * p.mass, frame = 1, touches = part.touches})
			continue
		}
		if part.of == "" do return say("%s: only the first part hangs on nothing", part.name)
		if part.thick <= 0 && min(part.box.x, part.box.y, part.box.z) <= 0 do return say("%s: needs thick or box", part.name)
		if part.thick > 0 && linalg.length(part.to) < 0.001 do return say("%s: a rod needs its end in \"to\"", part.name)
		if len(part.touches) > 0 && !(part.grip > 0) do return say("%s: touches the ground without grip", part.name)
		above := -1
		for other, i in p.parts[:number] do if other.name == part.of do above = i
		if above < 0 do return say("%s hangs on \"%s\", and there is none before it", part.name, part.of)
		if len(part.copies) > 0 || part.mirror do if above != 0 do return say("%s: copies and mirror belong to the part on the trunk", part.name)

		free: bit_set[Axis]
		limits: [Axis][2]f64
		for limit, axis in ([Axis]Maybe([2]f64){.sideways = part.joint.sideways, .turn = part.joint.turn, .forward = part.joint.forward}) {
			l := limit.? or_continue
			if l[0] > 0 || l[1] < 0 || l[0] == l[1] do return say("%s, %v: from %v to %v doesn't have 0, as it is drawn, in it", part.joint.name, axis, l[0], l[1])
			free += {axis}
			limits[axis] = {math.to_radians(l[0]), math.to_radians(l[1])}
		}
		if free != {} && part.joint.name == "" do return say("%s: its joint has no name", part.name)

		// On each copy of the part it hangs on, and there as often as it says itself.
		once := [?]Copy{{}}
		copies := part.copies if len(part.copies) > 0 else once[:]
		upper := len(bones)
		for i in 0 ..< upper {
			on := bones[i]
			if on.part != above do continue
			for copy in copies do for side in 0 ..< (2 if part.mirror else 1) {
				frame := on.frame
				s, c := math.sincos(math.to_radians(copy.turn))
				if copy.turn != 0 do frame = frame * matrix[3, 3]f64{c, -s, 0, s, c, 0, 0, 0, 1}
				mirrored := on.mirrored
				flip := matrix[3, 3]f64{1, 0, 0, 0, -1, 0, 0, 0, 1}
				at := on.frame * ((part.at.? or_else p.parts[above].to) + copy.at)
				if side == 1 {
					frame, at, mirrored = flip * frame, flip * at, true
				}
				name := part.name
				if above == 0 {
					if copy.name != "" do name = strings.concatenate({name, ".", copy.name})
					if part.mirror do name = strings.concatenate({name, ".left" if side == 0 else ".right"})
				} else if dot := strings.index(on.name, "."); dot >= 0 do name = strings.concatenate({name, on.name[dot:]})
				bone := Bone{name = name, part = number, of = i, root = on.root + at, frame = frame, mirrored = mirrored, mass = part.share * p.mass, half = part.box / 2, thick = part.thick, free = free, limits = limits}
				bone.end = bone.root + frame * part.to
				bone.middle = (bone.root + bone.end) / 2
				bone.touches = make([][3]f64, len(part.touches))
				for t, j in part.touches do bone.touches[j] = bone.root + frame * t
				append(&bones, bone)
			}
		}
	}
	b.bones = bones[:]
	sum: f64
	for bone in b.bones do sum += bone.mass / p.mass
	if abs(sum - 1) > 0.02 do return say("%s: the shares of all parts, copies too, make %.3f and not 1", p.name, sum)
	for &bone in b.bones do bone.mass /= sum

	for d in p.drives {
		if len(d.over) == 0 do return say("%s: is over no joint", d.name)
		for name in d.over do if _, _, ok := joint_named(b, name); !ok do return say("%s: no joint is called \"%s\"", d.name, name)
		switch d.kind {
		case .muscle, .fluid:
			if len(d.lever) != len(d.over) do return say("%s: needs one lever for each joint", d.name)
			if !(d.force > 0 && d.speed > 0) do return say("%s: needs force and speed", d.name)
		case .motor:
			if len(d.over) != 1 || !(d.torque > 0 && d.speed > 0) do return say("%s: a motor needs one joint, torque and speed", d.name)
		case .spring:
			if len(d.over) != 1 || !(d.torque > 0 && d.wind != 0) do return say("%s: a spring needs one joint, torque and wind", d.name)
		}
	}
	return {}
}

// "hip.sideways", or "knee" for its forward axis. Gives the part in the plan.
joint_named :: proc(b: ^Body, name: string) -> (part: int, axis: Axis, ok: bool) {
	joint, _, which := strings.partition(name, ".")
	axis = .forward
	switch which {
	case "", "forward":
	case "sideways": axis = .sideways
	case "turn":     axis = .turn
	case: return
	}
	for p, i in b.plan.parts do if p.joint.name == joint {
		there := axis == .forward && p.joint.forward != nil || axis == .sideways && p.joint.sideways != nil || axis == .turn && p.joint.turn != nil
		return i, axis, there
	}
	return
}
@(private)
arena_of :: proc(b: ^Body) -> mem.Allocator {return mem.dynamic_arena_allocator(&b.arena)}
