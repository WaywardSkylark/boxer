// SPDX-License-Identifier: GPL-2.0-or-later

// How a body walks, as far as that is habit and not build: the numbers of its step that are nobody's measure. A body may bring its own
// in its file, `habits: {stays: [2.0, 0.7]}`; what is left out is as in HABITS. They change how it uses what it has, never what it has:
// no drive gets stronger by them.
package bodies

Habits :: struct {
	stays:    [2]f64,    // how long a foot stands, walking and running, in the time a leg of its length takes for everything
	swings:   [2]f64,    // and that with twice its time in the air: from a foot's coming down to the other's leaving
	keeps:    f64,       // the part of a wrong speed that one step takes away
	gathers:  f64,       // how fast it gets faster, of a g
	rolls:    f64,       // how much of the sole's length and width the carrying spot uses
	straight: f64,       // how far a leg stretches, of its reach
	rises:    f64,       // the part of a foot's way through the air after which it has been up and comes down
	clears:   f64,       // how high a walker lifts its feet, in hip heights
}
HABITS :: Habits{stays = {1.9, 0.7}, swings = {1.25, 0.85}, keeps = 0.5, gathers = 0.35, rolls = 0.8, straight = 0.985, rises = 0.55, clears = 0.06}
