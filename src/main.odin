// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import engine "core"

demo :: proc() -> bool {
	e: engine.Engine
	defer engine.destroy(&e)
	if engine.start(&e, 1024) != .None || engine.load_map(&e) != .None do return false
	p := engine.Probe{at = .Syscall, kind = .Drop}
	if engine.run_frame(&e, &p) != .Drop || p.active != 0 do return false
	if engine.finish_frame(&e, 1000) != .Drop || e.level != nil do return false
	fmt.println("Dropped level after syscall. Starting another map.")
	if engine.load_map(&e) != .None do return false
	p = {}
	return engine.run_frame(&e, &p) == .None && p.completed == 3
}

main :: proc() {
	if !demo() do os.exit(1)
	fmt.println("Next frame completed. Engine storage released.")
}
