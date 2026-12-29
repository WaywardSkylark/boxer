// SPDX-License-Identifier: GPL-2.0-or-later
package main
import "core:fmt"
import "core:os"
import "core:strings"
import engine "../../../src/core"
import fs "../../../src/files"
import "../../../src/render/api"
import ms "../../../src/render/mapscene"
import md3 "../../../src/render/md3"
import world "../../../src/world"

vec :: proc(v:md3.Vec) {for x in v do fmt.printf(" %08x",transmute(u32)x)}
record :: proc(id:int,m:^md3.Model,table:^md3.Sines) {
	// The original refuses parts this big, though its format allows them.
	for &s in m.surfaces do if len(s.uv)>=1000 || len(s.indices)>=6000 {fmt.printf("oversize\t%d\t1\n",id);return}
	last:=len(m.frames)-1
	for &s,k in m.surfaces {
		for back,j in ([3]f32{0,0.375,1}) {
			for i:=0;i<len(s.uv);i+=1+len(s.uv)/5 {
				x,n:=md3.vertex(table,&s,i,last,0,back)
				fmt.printf("vertex\t%d\t%d %d %d",id,k,j,i)
				vec(x);vec(n);fmt.println()
			}
		}
	}
	for &tag,i in m.tags[:m.tag_count] {
		pose,ok:=md3.lerp_tag(m,0,last+1,0.375,world.name(tag.name[:]))
		fmt.printf("tag\t%d\t%d %d",id,i,int(ok))
		vec(pose.origin)
		for v in pose.axis do vec(v)
		fmt.println()
	}
	for n in 0..<6 {
		d:=n==0 ? -1 : int(1)<<uint(2*n+3)
		bias:=n==4 ? 1 : n==5 ? -1 : 0
		fmt.printf("lod\t%d\t%d %d\n",id,n,md3.lod(m.frames[last].bounds,3,f32(d),1.6,5,bias))
	}
}
run :: proc(root:string,raw:bool) -> engine.Kind {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	fs.add_game(&files,root,"baseq3") or_return
	table:md3.Sines
	md3.init_sines(&table)
	seen:=make(map[string]bool)
	defer delete(seen)
	count,other,bad:=0,0,0
	for mount in files.order {
		if mount.pak==nil {continue}
		for entry in mount.pak.entries {
			name:=entry.name
			if seen[name] {continue}
			seen[name]=true
			if strings.has_suffix(name,".mdr") || strings.has_suffix(name,".iqm") {other+=1}
			if !strings.has_suffix(name,".md3") {continue}
			file,found:=fs.open(&files,name)
			if !found {fmt.eprintln("cannot open",name);return .Drop}
			defer fs.close(&file)
			data:=fs.read(&files,&file) or_return
			defer delete(data)
			m:md3.Model
			if md3.load(&m,data[:],&err)!=.None {
				fmt.eprintln(name,string(err.message[:err.length]))
				err={};bad+=1;continue
			}
			defer md3.destroy(&m)
			if raw {
				size:=[1]u32{u32(len(data))}
				fmt.printf("%s%s",string((cast([^]byte)&size)[:4]),string(data[:]))
			} else {record(count,&m,&table)}
			count+=1
		}
	}
	if !raw do marks()
	fmt.eprintln(count,"MD3,",other,"MDR/IQM,",bad,"rejected")
	return count>0 && bad==0 ? .None : .Drop
}
main :: proc() {
	if len(os.args)<2 || run(os.args[1],len(os.args)>2)!=.None do os.exit(1)
}

marks :: proc() {
	g:ms.Game
	defer ms.shutdown(&g)
	s:=&g.scene
	w:=&g.bsp
	s.w=w
	w.leaves=make([]world.Leaf,1)
	w.leaves[0].surfaces=2
	w.leaf_surfaces=make([]i32,2)
	w.shaders=make([]world.Shader,1)
	w.surfaces=make([]world.Surface,1)
	w.surfaces[0]={kind=1,indices=6,axes={{},{},{0,0,1}}}
	idx:=[6]i32{0,2,1,0,3,2}
	w.indices=idx[:]
	s.faces=make([]ms.Face,1)
	s.faces[0].count=4
	for i in 0..<4 {
		append(&s.vertices,ms.Vertex{pos={i==1 || i==2 ? 16 : -16,i>=2 ? 16 : -16,0}})
	}
	for k in 0..<48 {
		p:[4]ms.Vec
		out:[64]ms.Vec
		f:[8]api.Fragment
		w.shaders[0].flags=k==46 ? 32 : 0
		for &a,i in p do a={f32(k-22)+(i==1 || i==2 ? 5 : -5),i<2 ? 6 : -6,3}
		n,_:=ms.mark_fragments(&g,p[:],{f32(k%3),0,k==45 ? 10 : -10},out[:k==47 ? 2 : 64],f[:k==22 ? 1 : 8])
		fmt.printf("mark\t%d\t%d",k,n)
		for frag in f[:n] {
			fmt.printf(" %d %d",frag.first_point,frag.num_points)
			for v in out[frag.first_point:frag.first_point+frag.num_points] do vec(v)
		}
		fmt.println()
	}
	delete(w.leaves);delete(w.leaf_surfaces);delete(w.shaders);delete(w.surfaces)
}
