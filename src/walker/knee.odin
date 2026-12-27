// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// Legs that bend at a knee, forward or backward, whichever way the design lets it turn further. With a hock below the knee the part
// under it stays level with the upper leg, as if two rods joined them. So one length from hip to ankle is always one bend.
//
// math.sincos, acos and atan2 are written out in Odin and give the same bits on every system. math.sin and math.cos don't.

// The two lengths that a triangle is made of. The shank below a hock counts to the upper leg, as they are level.
@(private = "file")
bones :: proc "contextless" (d: ^Design) -> (upper, lower, side: f64) {
	upper, lower = d.knee, d.ankle - d.knee
	if .Hock in d.has do upper, lower = d.knee + d.ankle - d.hock, d.hock - d.knee
	k := d.joints[.Knee]
	return upper, lower, 1 if k.high > -k.low else -1
}

// at[.Forward] is for a straight leg. Afterwards the ankle is in the same direction, this far from the hip or as near as the leg
// can, with the foot level.
@(private)
bend :: proc "contextless" (d: ^Design, long, pitch: f64, at: ^[Joint]f64) {
	a, b, side := bones(d)
	l := clamp(long, d.reach[0], d.reach[1])
	at[.Forward] -= side * math.acos(clamp((a * a + l * l - b * b) / (2 * a * l), -1, 1))
	at[.Knee] = side * math.acos(clamp((l * l - a * a - b * b) / (2 * a * b), -1, 1))
	if .Hock in d.has do at[.Hock] = -at[.Knee]
	at[.Ankle] = -(pitch + at[.Forward] + at[.Knee] + at[.Hock])
}

// Where a part and its joint are when the leg is bent like that: `joint` and `middle` are their places in the straight leg. Goes down
// the leg, with what came out for the joint above.
@(private)
Hanging :: struct {
	straight, at: [3]f64,
	angle:        f64,
	turn:         quaternion128,
}
@(private)
hang :: proc "contextless" (h: ^Hanging, joint, middle: [3]f64, angle: f64) -> (at: [3]f64) {
	h.at += around(h.angle, joint - h.straight)
	h.straight = joint
	h.angle += angle
	s, c := math.sincos(h.angle / 2)
	h.turn = quaternion(x = 0, y = f32(s), z = 0, w = f32(c))
	return h.at + around(h.angle, middle - joint)
}
// Turned around y, which points left: above 0 what hangs down goes back.
@(private = "file")
around :: proc "contextless" (angle: f64, v: [3]f64) -> [3]f64 {
	s, c := math.sincos(angle)
	return {v.x * c + v.z * s, v.y, v.z * c - v.x * s}
}

// Newton out of the ground on this foot, and the middle of that push, in metres.
@(private)
on_foot :: proc(m: ^Machine, w: ^physics.World, leg: int, metre: f32) -> (load: f64, at: [3]f64) {
	foot, _ := physics.find(w, body_number(m, leg, .Foot))
	found: [32]physics.Pressing
	count := physics.pressing(w, foot, found[:])
	for p in found[:min(count, len(found))] {
		number, _ := physics.number_of(w, p.other)
		if number < m.first || number >= m.first + BODIES {
			push := f64(p.push / metre)
			load += push
			at += [3]f64{f64(p.at.x), f64(p.at.y), f64(p.at.z)} * (push / f64(metre))
		}
	}
	at /= max(load, 1)
	return
}

// The torque with which the knee presses the ground away with this much more than half the weight, while hip and ankle turn with
// what `pose` has for them. The leg is a spring too, around the length it stands with.
@(private)
hold_up :: proc(m: ^Machine, w: ^physics.World, d: ^Design, leg: int, weight, more: f64, metre: f32, pose: ^Pose) {
	a, b, _ := bones(d)
	bends := physics.state_of(w, joint_number(m, leg, .Knee)) or_else {}
	s, c := math.sincos(f64(bends.position))
	l := math.sqrt(max(a * a + b * b + 2 * a * b * c, 0.01))
	force := max(weight / LEGS + more + d.stiff * (d.stands - l) + d.damping * a * b * s / l * f64(bends.speed), 0)
	press_down(m, w, d, leg, force, pose)
}

// The torque with which the knee presses the ground away with this force along the leg.
@(private)
press_down :: proc(m: ^Machine, w: ^physics.World, d: ^Design, leg: int, force: f64, pose: ^Pose) {
	STEP :: 1.0 / 60
	is: [Joint]f64
	for joint in m.has do is[joint] = f64((physics.state_of(w, joint_number(m, leg, joint)) or_else {}).position)
	forward, knee, hock := is[.Forward], is[.Knee], is[.Hock]

	// From the ankle up, in the plane of the leg. What a joint has to turn with is what the ankle does, less what the ground's push
	// does at that distance.
	shank := around(forward + knee + hock, {0, 0, d.hock - d.ankle}) if .Hock in m.has else {}
	shin := around(forward + knee, {0, 0, d.knee - (d.hock if .Hock in m.has else d.ankle)})
	whole := around(forward, {0, 0, -d.knee}) + shin + shank
	long := max(linalg.length(whole), 0.1)
	along := whole / long
	push := along * -force + [3]f64{along.z, 0, -along.x} * ((pose.torque[.Ankle] - pose.torque[.Forward]) / long)
	at_knee := shin + shank
	pose.torque[.Knee] = pose.torque[.Ankle] - (at_knee.z * push.x - at_knee.x * push.z)
	pose.free += {.Knee}
	if .Hock not_in m.has do return
	// Two joints could fold with the ankle staying where it is. So the hock's motor carries its part, and rods hold it to the knee.
	// Their damper is on the hock alone: it lags by as much as is added here.
	turns := f64((physics.state_of(w, joint_number(m, leg, .Knee)) or_else {}).speed)
	pose.torque[.Hock] = pose.torque[.Ankle] - (shank.z * push.x - shank.x * push.z)
	pose.free += {.Hock}
	pose.at[.Hock] = -(knee + (STEP + RODS_DAMPING / RODS) * turns)
	pose.tied = true
}

// Of the rods between knee and hock: newton metres for each radian, and for each radian a second. With 5000 it still falls.
@(private)
RODS, RODS_DAMPING :: 60e3, 1e3
