// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"

@(test)
world_haze :: proc(t: ^testing.T) {
	testing.expect(t, atmosphere(`{ "classname" "worldspawn" }`) == Atmosphere{})
	testing.expect(t, !atmosphere(`{} { "boxerDusk" "1" }`).enabled)
	testing.expect(t, !atmosphere(`{ boxerDusk invalid }`).enabled)
	testing.expect(t, !atmosphere(`{ boxerDusk 1.1 }`).enabled)
	testing.expect(t, !atmosphere(`{ boxerDusk -1 }`).enabled)
	testing.expect(t, atmosphere(`{ "classname" "worldspawn" "boxerDusk" "0" }`) == Atmosphere{true, 0})
	testing.expect(t, atmosphere(`{ boxerDusk 0.5 }`) == Atmosphere{true, 0.5})
	testing.expect(t, atmosphere(`{ boxerDusk 1 }`) == Atmosphere{true, 1})
}
