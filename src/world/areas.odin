// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package world

import engine "../core"

cluster_pvs :: proc(w:^World, cluster:int) -> []byte {
	if len(w.visibility)==0 do return w.fallback
	i:=cluster<0 || cluster>=w.clusters ? 0 : cluster*w.stride
	return w.visibility[i:i+w.stride]
}

fill_area :: proc(w:^World, a:int, group:i32) {
	if w.flood[a]!= -1 do return
	w.flood[a]=group
	for count,b in w.portals[a*w.areas:][:w.areas] {
		if count>0 do fill_area(w,b,group)
	}
}

adjust_portal :: proc(w:^World,a,b:int,open:bool,e:^engine.Errors)->engine.Kind {
	if a<0 || b<0 do return .None
	if a>=w.areas || b>=w.areas do return engine.raise_error(e,.Drop,"bad portal area")
	i,j:=a*w.areas+b,b*w.areas+a
	d:i32=open ? 1 : -1
	if (!open && w.portals[i]==0) || (open && w.portals[i]>=0x7ffffffe) {
		return engine.raise_error(e,.Drop,"bad portal reference count")
	}
	w.portals[i]+=d
	w.portals[j]+=d
	for &f in w.flood do f= -1
	for _,k in w.flood do fill_area(w,k,i32(k))
	return .None
}

areas_connected :: proc(w:^World,a,b:int,e:^engine.Errors)->(bool,engine.Kind) {
	if w.no_areas do return true,.None
	if a<0 || b<0 do return false,.None
	if a>=w.areas || b>=w.areas do return false,engine.raise_error(e,.Drop,"bad area")
	return w.flood[a]==w.flood[b],.None
}

// OR the visible set into an existing union of viewpoints.
write_area_bits :: proc(w:^World,bits:[]byte,a:int)->int {
	n:=(w.areas+7)/8
	if len(bits)<n || a< -1 || a>=w.areas do return 0
	if w.no_areas || a== -1 {
		for &b in bits[:n] do b=255
	} else {
		for f,i in w.flood {
			if f==w.flood[a] do bits[i/8]|=1<<uint(i%8)
		}
	}
	return n
}

// Portal references belong to the game entities, even when the BSP is reused.
reset_portals :: proc(w:^World) {
	for &n in w.portals do n=0
	for &a,i in w.flood do a=i32(i)
}
