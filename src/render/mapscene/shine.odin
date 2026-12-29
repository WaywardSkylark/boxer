// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strconv"

// Only BSP materials can opt in. The path is local to maps/ and borrows
// the entity string for the lifetime of the scene.
shine_name :: proc(entities:string)->string {
	text:=entities
	if token(&text).kind!=.Open do return ""
	for {
		key:=token(&text)
		if key.kind!=.Word do return ""
		v:=token(&text)
		if v.kind!=.Word do return ""
		if key.text!="_shine" do continue
		for c in v.text {
			if !(c>='a' && c<='z' || c>='A' && c<='Z' || c>='0' && c<='9' || c=='_' || c=='-') do return ""
		}
		return v.text
	}
}

// Bits 9..15 are free between depth write and depth test. Keep these in
// the draw key so two materials with the same image cannot batch together.
SHINE :: 1<<27
shine_flags :: proc(body:string)->u32 {
	text:=body
	if token(&text).kind!=.Open do return 0
	for {
		key:=token(&text)
		if key.kind!=.Word do return 0
		if key.text!="q3map_shine" do continue
		a,ok:=strconv.parse_f32(token(&text).text)
		b,ok2:=strconv.parse_f32(token(&text).text)
		if !(ok && ok2 && a>0 && a<=1 && b>=0 && b<=1) do return 0
		return SHINE | max(1,u32(a*15+0.5))<<9 | u32(b*7+0.5)<<13
	}
}
