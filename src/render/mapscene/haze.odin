// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strconv"
import "core:strings"

Atmosphere :: struct {
	enabled: bool,
	dusk: f32,
}

// Only an explicit worldspawn setting opts into the valley lighting model.
atmosphere :: proc(text: string) -> Atmosphere {
	src := text
	if token(&src).kind != .Open do return {}
	for {
		key := token(&src)
		if key.kind != .Word do return {}
		value := token(&src)
		if value.kind != .Word do return {}
		if strings.equal_fold(key.text, "boxerDusk") {
			t, ok := strconv.parse_f32(value.text)
			if ok && t >= 0 && t <= 1 do return {true, t}
			return {}
		}
	}
}
