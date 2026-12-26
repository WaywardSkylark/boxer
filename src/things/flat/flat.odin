// SPDX-License-Identifier: GPL-2.0-or-later

// Made-up level cells with a hundred objects each, for the tests and the benchmark of things.
package flat

import "core:fmt"
import "core:math/rand"
import "core:strings"
import "../../lib/cells"
import "../../lib/physics"

SIZE :: 4096       // 128 metres
OBJECTS :: 100

// Triangles of `side` x `side` squares, with those beyond the border that make_ground asks for. Free it with physics.delete_ground.
ground :: proc(cell: cells.Cell, side: int, allocator := context.allocator) -> physics.Ground {
	n := side + 3                    // points in a row, one square more on each side
	points := make([][3]f32, n * n, context.temp_allocator)
	corner := [3]f32{f32(cell.x), f32(cell.y), 0} * SIZE
	for &p, i in points do p = corner + {f32(i % n - 1), f32(i / n - 1), 0} * (SIZE / f32(side))
	triangles := make([dynamic][3]u32, 0, 2 * (side + 2) * (side + 2), context.temp_allocator)
	for outer in ([2]bool{false, true}) do for y in 0 ..< side + 2 do for x in 0 ..< side + 2 {
		if (x == 0 || y == 0 || x > side || y > side) != outer do continue
		a := u32(y * n + x)
		b, c, d := a + 1, a + u32(n) + 1, a + u32(n)
		append(&triangles, [3]u32{a, b, c}, [3]u32{a, c, d})
	}
	made, err := physics.make_ground(points, triangles[:], 2 * side * side, allocator)
	assert(err == .None)
	return made
}

// 45 posts, 5 lifts that go up and down for ever, and 10 heaps of three crates with two on top.
text :: proc(cell: cells.Cell, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	state := rand.create(u64(cells.number_of(cell)))
	context.random_generator = rand.default_random_generator(&state)
	sites: [64]int
	for &s, i in sites do s = i
	rand.shuffle(sites[:])
	number := 0
	put :: proc(b: ^strings.Builder, number: ^int, what: string, at: [3]f32, more := "") {
		number^ += 1
		fmt.sbprintf(b, "{{\n\"classname\" \"thing\"\n\"what\" \"%s\"\n\"number\" \"%d\"\n\"origin\" \"%g %g %g\"\n%s}}\n", what, number^, at.x, at.y, at.z, more)
	}
	for site, i in sites[:60] {
		at := [3]f32{f32(cell.x), f32(cell.y), 0} * SIZE + {f32(site % 8) * 512 + 256, f32(site / 8) * 512 + 256, 0}
		at += {f32(rand.int_max(129) - 64), f32(rand.int_max(129) - 64), 0}
		switch {
		case i < 45: put(&b, &number, "post", at + {0, 0, 32})
		case i < 50:
			more := fmt.tprintf("\"to\" \"%g %g 200\"\n\"travel\" \"%d\"\n\"loops\" \"1\"\n", at.x, at.y, 2 + rand.int_max(6))
			put(&b, &number, "lift", at + {0, 0, 4}, more)
		case:
			for x in 0 ..< 3 do put(&b, &number, "crate", at + {f32(x) * 34, 0, 16})
			for x in 0 ..< 2 do put(&b, &number, "crate", at + {17 + f32(x) * 34, 0, 48})
		}
	}
	assert(number == OBJECTS)
	return strings.to_string(b)
}
