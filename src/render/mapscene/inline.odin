// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strconv"
import "core:strings"
import world "../../world"

Inline_Instance :: struct {
	first,last:int,
	origin:Vec,
	axes:[3]Vec,
	bounds:world.Bounds,
}

rotate :: proc(m:^Inline_Instance,v:Vec) -> Vec {
	return m.axes[0]*v.x+m.axes[1]*v.y+m.axes[2]*v.z
}

instances :: proc(w:^world.World) -> (items:[dynamic]Inline_Instance) {
	src:=w.entities
	for token(&src).kind==.Open {
		name,class,height:string
		origin,angles:Vec
		flags:=0
		lip:f32=8
		for {
			k:=token(&src)
			if k.kind!=.Word {break}
			field:=token(&src)
			if field.kind!=.Word {break}
			v:=field.text
			switch k.text {
			case "classname":class=v
			case "model":name=v
			case "origin":origin=triple(v)
			case "angles":angles=triple(v)
			case "angle":angles.y,_=strconv.parse_f32(v)
			case "spawnflags":flags,_=strconv.parse_int(v)
			case "lip":lip,_=strconv.parse_f32(v)
			case "height":height=v
			}
		}
		if !strings.has_prefix(name,"*") || !strings.has_prefix(class,"func_") {continue}
		id,ok:=strconv.parse_int(name[1:],10)
		if !ok || id<=0 || id>=len(w.models) {continue}
		model:=w.models[id]
		size:=model.bounds[1]-model.bounds[0]
		switch class {
		case "func_door","func_button":
			if class=="func_door" && flags&1!=0 {
				dir:=camera(View{pitch=angles.x,yaw=angles.y},1).forward
				if angles.y== -1 do dir={0,0,1}
				if angles.y== -2 do dir={0,0,-1}
				origin+=dir*(world.dot(Vec{abs(dir.x),abs(dir.y),abs(dir.z)},size)-lip)
			}
			angles={}
		case "func_plat":
			dz:=size.z-lip
			if height!="" do dz,_=strconv.parse_f32(height)
			origin.z-=dz
			angles={}
		}
		a:=camera(View{pitch=angles.x,yaw=angles.y},1)
		r:=camera(View{yaw=angles.z},1).forward
		m:=Inline_Instance{origin=origin,axes={a.forward,-a.right*r.x+a.up*r.y,a.right*r.y+a.up*r.x}}
		for i in 0..<8 {
			corner:Vec
			for &x,k in corner do x=model.bounds[(i>>uint(k))&1][k]
			pos:=origin+rotate(&m,corner)
			for x,k in pos {
				if i==0 || x<m.bounds[0][k] do m.bounds[0][k]=x
				if i==0 || x>m.bounds[1][k] do m.bounds[1][k]=x
			}
		}
		m.first=int(model.first_surface)
		m.last=m.first+int(model.surfaces)
		append(&items,m)
	}
	return
}

mark_inline :: proc(s:^Scene,c:^Camera) {
	for &m in s.models {
		if !in_view(c,m.bounds) {continue}
		for i in m.first..<m.last {
			f:=&s.faces[i]
			if f.picture<0 || f.stamp==s.stamp {continue}
			f.stamp=s.stamp
			f.next=s.heads[f.picture]
			s.heads[f.picture]=i
		}
	}
}
