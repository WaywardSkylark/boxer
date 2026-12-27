// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// A knee without a motor: a spring turns it, and a cam moves the angle at which that spring is loose. The shaft drives the cam.
// So the spring presses and the shaft winds it. On its way back the cam gives the shaft what it lets out of the spring.
//
// All the cam does is done between two steps of the world, while the knee stands still: so its work is to the bit what the spring got.

Cam_Def :: struct {
	stiff:   f64,          // newton metres for each radian
	fastest: f64,          // of the cam, radians a second
	calm:    f64,          // the part of the way it goes in a step while the leg carries
	gives:   f64,          // the part of the work that gets through, either way
}
// Plain values, part of the machine.
Cam :: struct {
	rest:     f64,         // where the spring is loose
	bend:     f64,         // of the knee, at the end of the last step
	given:    f64,         // joules, to the leg less what came back
	rounding: f64,
}

in_cam :: proc "contextless" (c: ^Cam, d: ^Cam_Def) -> f64 {return d.stiff * (c.bend - c.rest) * (c.bend - c.rest) / 2}

// To the place, or to the torque, that the pose has for this knee.
@(private)
turn_cam :: proc "contextless" (m: ^Machine, d: ^Design, leg: int, pose: ^Pose, bend, speed, dt: f64) {
	c := &m.cams[leg]
	had := in_cam(c, &d.cam)
	c.bend = bend
	c.rounding += had - in_cam(c, &d.cam)
	had = in_cam(c, &d.cam)
	torque := pose.torque[.Knee]
	if .Knee not_in pose.free {
		// What brings the part below the knee to the speed that brings it there.
		SOON, FIRMLY :: 0.45, 1.1          // of the way in a step, and of the change of speed
		aim := clamp(SOON * (pose.at[.Knee] - bend) / dt, -pose.speed, pose.speed)
		torque = FIRMLY * below_knee(d) * (aim - speed) / dt
	}
	most := d.joints[.Knee].motor.torque
	to := bend + speed * dt + clamp(torque, -most, most) / d.cam.stiff
	from := c.rest
	// Carrying, it follows calmly: each trembling of the wish would cost the shaft.
	if .Knee in pose.free && !pose.pushing do to = from + (to - from) * d.cam.calm
	way := clamp(to - from, -d.cam.fastest * dt, d.cam.fastest * dt)
	c.rest = from + way
	costs := in_cam(c, &d.cam) - had
	// As far as the shaft can.
	if spare := spare_in_shaft(&m.shaft, &d.shaft, d.cam.gives); costs > spare {
		c.rest = from + way * spare / costs
		costs = in_cam(c, &d.cam) - had
	}
	draw(&m.shaft, &d.shaft, costs, d.cam.gives)
}

// kg m² around the knee, the leg straight.
@(private = "file")
below_knee :: proc "contextless" (d: ^Design) -> (sum: f64) {
	for part in ([?]Part{.Shin, .Shank, .Foot}) {
		deep := d.parts[part].middle.z + d.knee
		sum += d.parts[part].mass * deep * deep
	}
	return
}

@(private)
after_cam :: proc "contextless" (c: ^Cam, d: ^Cam_Def, bend, work: f64) {
	had := in_cam(c, d)
	c.bend = bend
	c.given += work
	c.rounding += had - in_cam(c, d) - work
}
