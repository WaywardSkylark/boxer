// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import sh "../script"

@(test)
marked_world_stage :: proc(t:^testing.T) {
	testing.expect_value(t,shine_name(`{ "classname" "worldspawn" "_shine" "old_town" }`),"old_town")
	testing.expect_value(t,shine_name(`{ "_shine" "../other" }`),"")
	testing.expect_value(t,shine_name(`{} { "_shine" "light" }`),"")
	body:="{\ncull none\nq3map_shine 0.8 0.3\n{\n map $whiteimage\n rgbGen exactVertex\n alphaGen vertex\n}\n}"
	p:sh.Shader
	testing.expect(t,sh.parse(body,&p))
	sh.finish(&p,false)
	testing.expect_value(t,p.stages[0].state,u32(sh.DEPTH_WRITE))
	testing.expect_value(t,shine_flags(body),u32(SHINE | 12<<9 | 2<<13))
	for invalid in ([]string{"{}","{ q3map_shine 1 }","{ q3map_shine 2 1 }","{ { q3map_shine 1 0 } }","{ q3map_shine 1 -1 }"}) {
		testing.expect_value(t,shine_flags(invalid),u32(0))
	}
}
