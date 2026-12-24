// SPDX-License-Identifier: GPL-2.0-or-later
package main
import "core:fmt"
import "core:os"
import "core:strings"
import engine "../../../src/core"
import fs "../../../src/files"
import "../../../src/render/md3"
import world "../../../src/world"

vec :: proc(v:md3.Vec) {for x in v do fmt.printf(" %08x",transmute(u32)x)}
record :: proc(id:int,m:^md3.Model,table:^md3.Sines) {
	if !md3.drawable(m) {fmt.printf("oversize\t%d\t1\n",id);return}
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
	fmt.eprintln(count,"MD3,",other,"MDR/IQM,",bad,"rejected")
	return count>0 && bad==0 ? .None : .Drop
}
main :: proc() {
	if len(os.args)<2 || run(os.args[1],len(os.args)>2)!=.None do os.exit(1)
}
