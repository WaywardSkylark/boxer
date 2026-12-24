// SPDX-License-Identifier: GPL-2.0-or-later
package script

import "core:testing"

@(test)
precedence :: proc(t:^testing.T) {
	lib:Library
	defer destroy(&lib)
	for text in ([3]string{
		"tile { { map first } }",
		"// comment\r\n TILE { { map later } } tile { { map duplicate } }",
		"tile { { map broken } } missing {",
	}) {
		buf: [dynamic]byte
		append(&buf,text)
		append(&lib.files,buf)
	}
	index_files(&lib)
	testing.expect(t,len(lib.definitions)==3 && len(lib.index)==1)
	body,found:=lookup(&lib,"Tile")
	s:Shader
	testing.expect(t,found && parse(body,&s) && s.stages[0].images[0]=="later")
}

@(test)
defaults :: proc(t:^testing.T) {
	s:=implicit("a",0)
	testing.expect(t,s.sort==3 && s.count==2 && s.stages[0].tc==.Lightmap && s.stages[1].state==0x13)
	s=implicit("a",-3)
	testing.expect(t,s.count==1 && s.stages[0].rgb==.Exact && s.stages[0].alpha==.Skip)
	testing.expect(t,parse("{ polygonOffset cull none { map a blendFunc GL_ONE GL_ZERO } }",&s))
	finish(&s)
	testing.expect(t,s.sort==4 && s.cull==.Both && s.stages[0].state==DEPTH_WRITE)
	testing.expect(t,parse("{ { map a blendFunc blend depthWrite } }",&s))
	finish(&s)
	testing.expect(t,s.sort==5 && s.stages[0].adjust==.Alpha)
}

@(test)
stage_lines :: proc(t:^testing.T) {
	s:Shader
	ok:=parse(`{
		surfaceparm trans
		deformVertexes wave 4 sin 0 1 0 2
		{
			animMap 3 a b c // end
			tcMod transform 1 2 3 4 5 6
			tcMod stretch triangle 1 0.2 0 1
			blendFunc add
			rgbGen vertex
			alphaFunc GE128
		}
	}`,&s)
	testing.expect(t,ok && s.contents==0x20000000 && s.deforms[0].spread==0.25)
	finish(&s)
	p:=&s.stages[0]
	testing.expect(t,p.animation==3 && p.images[2]=="c" && p.alpha==.Vertex && p.state==GE128|0x22)
	testing.expect(t,p.mod_count==2 && p.mods[0].transform[5]==6 && p.mods[1].wave.fn==.Triangle)
	testing.expect(t,!parse("{ { map x unknown } }",&s))
	testing.expect(t,!parse("{ { map\n x } }",&s))
}
