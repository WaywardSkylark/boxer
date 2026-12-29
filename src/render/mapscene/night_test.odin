// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"

@(test)
night_keys :: proc(t:^testing.T) {
	for text in ([]string{`{ "classname" "worldspawn" }`,`{ _exposure 1 _mist 0 _glow 0 }`,
		`{ _exposure broken _glow -1 _mist 50 }`,`{ boxerDusk 1 } { _glow 1 }`}) {
		n:=night_settings(text)
		testing.expect(t,!n.enabled && n.exposure==1)
	}
	n:=night_settings(`{ "_mist" "0.5" "_glow" "1" "_exposure" "1.2" "_cones" "1" "_grass" "textures/field" }
	{ _cone 1 origin "0 0 0" _aim "0 0 0" _radius 12 }
	{ _cone 1 origin "0 0 70" _aim "2 3" _radius 12 }
	{ origin "0 0 70" _aim "1 2 3" _radius 12 }
	{ origin "10 3 5" _radius 12 _cone 1 _aim "5 3 -7" }`)
	testing.expect(t,n.enabled && n.exposure==1.2 && n.mist==0.5 && n.glow==1 && n.grass=="textures/field")
	testing.expect(t,n.count==1 && n.lights[0]==Beam{{10,3,5},{5,3,-7},12})
}
