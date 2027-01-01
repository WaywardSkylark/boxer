// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import engine "../../core"
import fs "../../files"
import "../api"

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

@(test)
mist_worldspawn :: proc(t:^testing.T) {
	m:=mist_settings(`{ "boxerDusk" "0.5" "boxerMist" "3200 19200 3200" }`)
	testing.expect(t,m==Mist{3200,19200,3200,1})
	for text in ([]string{`{}`,`{} { boxerMist "1 4 1" }`,`{ boxerMist "3 3 1" }`,`{ boxerMist "-1 10 1" }`,
		`{ boxerMist "0 100 0" }`,`{ boxerMist "1 2 3 4" }`,`{ boxerMist "0 100 NaN" }`,`{ boxerMist "0 100" }`}) {
		testing.expectf(t,mist_settings(text)==Mist{},"%s",text)
	}
}

@(test)
two_mist_cameras :: proc(t:^testing.T) {
	s:=new(Scene)
	defer free(s)
	a,b:Mist_Fade
	set_mist(s,&a,1,0)
	testing.expect(t,!a.ready)
	s.mist=Mist{0,4000,800,1}
	set_mist(s,&a,1,0)
	set_mist(s,&b,0.25,0)
	set_mist(s,&a,0.5,1.0/6)
	testing.expect(t,s.mist.strength==0.75)
	set_mist(s,&b,0.25,1.0/6)
	testing.expect(t,s.mist.strength==0.25)
	set_mist(s,&a,1,0)
	testing.expect(t,s.mist.strength==0.75)
	set_mist(s,&a,1,1.0/3)
	testing.expect(t,s.mist.strength==1)
}

@(test)
named_dome_only :: proc(t:^testing.T) {
	pics:=[]Source{{name="rock"},{name="sky.tga"}}
	testing.expect(t,mist_dome(`{ boxerDome "SKY.TGA" }`,pics)==1)
	testing.expect(t,mist_dome(`{ boxerDome "unknown" }`,pics)== -1)
	testing.expect(t,mist_dome(`{} { boxerDome "rock" }`,pics)== -1)
}

@(test)
submitted_mist_is_per_view :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	g:=Game{files=&files,config={width=640,height=480}}
	defer shutdown(&g)
	cfg:api.Config
	testing.expect(t,begin_level(&g,&cfg)==.None)
	testing.expect(t,end_level(&g)==.None)
	begin_frame(&g,0)
	r:=api.Refdef{width=320,height=480,view_axis={{1,0,0},{0,1,0},{0,0,1}},flags=api.RDF_NOWORLDMODEL,fov_x=80,fov_y=90}
	for strength,i in ([2]f32{0.35,1}) {
		g.scene.mist.strength=strength
		r.x=i32(i*320)
		testing.expect(t,render_scene(&g,&r)==.None)
	}
	testing.expect(t,len(g.scene.spans)==2)
	testing.expect(t,g.scene.spans[0].camera.mist_strength==0.35 && g.scene.spans[1].camera.mist_strength==1)
}
