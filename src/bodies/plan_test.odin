// SPDX-License-Identifier: GPL-2.0-or-later
package bodies

import "core:strings"
import "core:testing"

@(private = "file")
EIGHT :: `{name: "eight", mass: 10, source: {kind: "battery"}, parts: [
	{name: "middle", box: [1, 0.5, 0.2], share: 0.2},
	{name: "upper", of: "middle", at: [0, 0.25, 0], to: [0, 0.5, 0.2], thick: 0.05, share: 0.06, mirror: true,
		copies: [{name: "1", at: [0.4, 0, 0], turn: -45}, {name: "2", at: [0.1, 0, 0]}, {name: "3", at: [-0.1, 0, 0]}, {name: "4", at: [-0.4, 0, 0], turn: 45}],
		joint: {name: "hip", turn: [-40, 40], sideways: [-60, 60]}},
	{name: "lower", of: "upper", to: [0, 0.3, -0.6], thick: 0.03, share: 0.04, joint: {name: "knee", sideways: [-90, 40]}, touches: [[0, 0.3, -0.6]], grip: 1},
], drives: [{name: "stretch", kind: "fluid", over: ["knee.sideways"], lever: [0.03], force: 900, speed: 1},
	{name: "bend", kind: "motor", over: ["knee.sideways"], torque: 40, speed: 9}]}`

@(test)
one_leg_written_makes_eight :: proc(t: ^testing.T) {
	b: Body
	problem := read(&b, transmute([]byte)string(EIGHT))
	defer destroy(&b)
	testing.expect_value(t, problem.text, "")
	testing.expect_value(t, b.plan.pace, 1.4)
	testing.expect_value(t, len(b.bones), 17)
	mass: f64
	sides: [3]f64
	for bone in b.bones {
		mass += bone.mass
		sides += bone.end
		testing.expect(t, bone.of < 0 || bone.root == b.bones[bone.of].end || bone.of == 0, bone.name)
	}
	testing.expect(t, abs(mass - 10) < 1e-9 && abs(sides.y) < 1e-9 && abs(sides.x) < 1e-9)
	testing.expect_value(t, b.bones[1].name, "upper.1.left")
	testing.expect_value(t, b.bones[1].root, [3]f64{0.4, 0.25, 0})
	testing.expect_value(t, b.bones[8].root, [3]f64{-0.4, -0.25, 0})
	testing.expect_value(t, b.bones[16].name, "lower.4.right")
	testing.expect(t, b.bones[1].end.x > b.bones[1].root.x + 0.3, "turned to the right a left leg points ahead")
}

@(test)
a_plan_may_say_how_it_balances :: proc(t: ^testing.T) {
	b: Body
	problem := read(&b, transmute([]byte)string(EIGHT))
	testing.expect_value(t, problem.text, "")
	testing.expect_value(t, b.plan.balance, NATURE)
	destroy(&b)
	text, _ := strings.replace(EIGHT, "mass: 10,", "mass: 10, balance: {late: 0.2},", 1, context.temp_allocator)
	problem = read(&b, transmute([]byte)text)
	defer destroy(&b)
	wanted := NATURE
	wanted.late = 0.2
	testing.expect_value(t, problem.text, "")
	testing.expect_value(t, b.plan.balance, wanted)
}

@(test)
a_plan_may_say_how_it_steps :: proc(t: ^testing.T) {
	text, _ := strings.replace(EIGHT, "mass: 10,", "mass: 10, habits: {stays: [2.1, 0.7], clears: 0.05},", 1, context.temp_allocator)
	b: Body
	problem := read(&b, transmute([]byte)text)
	defer destroy(&b)
	wanted := HABITS
	wanted.stays[0], wanted.clears = 2.1, 0.05
	testing.expect_value(t, problem.text, "")
	testing.expect_value(t, b.plan.habits, wanted)
}

@(test)
a_wrong_plan_says_what :: proc(t: ^testing.T) {
	wrong := [?][3]string{
		{`share: 0.04, joint`, `share: 0.14, joint`, "make 1.800"},
		{`of: "upper"`, `of: "uper"`, `"uper"`},
		{`thick: 0.03`, `thik: 0.03`, `lower: there is no field "thik"`},
		{`mass: 10,`, `mass: 10, balance: {lat: 0.2},`, `there is no field "lat"`},
		{`mass: 10,`, `mass: 10, habits: {keeps: 0},`, "every habit must be a positive finite number"},
		{`mass: 10,`, `mass: 10, habits: {stays: [-1, 0.7]},`, "every habit must be a positive finite number"},
		{`mass: 10,`, `mass: 10, habits: {straight: 1.01},`, "straight and rolls are at most 1"},
		{`mass: 10,`, `mass: 10, habits: {rises: 1},`, "rises is below 1"},
		{`over: ["knee.sideways"], torque`, `over: ["knee"], torque`, `no joint is called "knee"`},
		{`sideways: [-90, 40]`, `sideways: [10, 40]`, "knee, sideways"},
	}
	for w in wrong {
		text, _ := strings.replace(EIGHT, w[0], w[1], 1, context.temp_allocator)
		b: Body
		problem := read(&b, transmute([]byte)text)
		testing.expectf(t, strings.contains(problem.text, w[2]), "%s: %s", w[1], problem.text)
		destroy(&b)
	}
}
