// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strconv"
import "core:math/linalg"

Beam :: struct {
	origin, aim: Vec,
	radius: f32,
}

Night :: struct {
	enabled: bool,
	glow, mist, cones, exposure: f32,
	grass: string,
	lights: [8]Beam,
	count: int,
}

point_key :: proc(text:string) -> (p:Vec, ok:bool) {
	src:=text
	for &v in p {
		t:=token(&src)
		v,ok=strconv.parse_f32(t.text)
		if !ok || !(abs(v)<1e6) do return {},false
	}
	return p,token(&src).kind==.End
}

// Only maps that ask for the extra pass pay for the two small images.
// Lamp axes and radii are given in map units. The field name borrows the BSP.
night_settings :: proc(text:string) -> (n:Night) {
	src:=text
	n.exposure=1
	first:=true
	for token(&src).kind==.Open {
		b:Beam
		from,to,cone:=false,false,false
		for {
			k:=token(&src)
			if k.kind==.Close do break
			v:=token(&src)
			if k.kind!=.Word || v.kind!=.Word do return
			if first {
				if k.text=="_grass" { n.grass=v.text; continue }
				x,ok:=strconv.parse_f32(v.text)
				if !ok || !(x>=0 && x<=4) do continue
				switch k.text {
				case "_glow": n.glow=x
				case "_mist": n.mist=x
				case "_cones": n.cones=x
				case "_exposure": n.exposure=clamp(x,0.1,2)
				}
			} else {
				switch k.text {
				case "origin": b.origin,from=point_key(v.text)
				case "_aim": b.aim,to=point_key(v.text)
				case "_cone": cone=v.text=="1"
				case "_radius": b.radius,_=strconv.parse_f32(v.text)
				}
			}
		}
		if first {
			n.enabled=n.glow>0 || n.mist>0 || n.cones>0 || n.exposure!=1
			if n.cones==0 do return
			first=false
		} else if cone && from && to && b.radius>0 && b.radius<1e5 && linalg.length(b.aim-b.origin)>1 {
			n.lights[n.count]=b
			n.count+=1
			if n.count==len(n.lights) do return
		}
	}
	return
}
