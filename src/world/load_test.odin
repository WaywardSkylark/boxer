// SPDX-License-Identifier: GPL-2.0-or-later
package world

import "core:testing"
import engine "../core"
import bsp "../lib/bsp/q3bsp"

view :: proc(b: []byte, $T: typeid) -> []T {
	return (cast([^]T)raw_data(b))[:len(b)/size_of(T)]
}

// One split, two leaves, a six-sided brush in the front leaf.
fixture :: proc() -> []byte {
	h:=Header{magic={'I','B','S','P'},version=46}
	lengths:=[17]int{4,72,96,36,96,0,4,40,12,48,0,0,0,0,0,0,12}
	n:=size_of(Header)
	for size,i in lengths {
		h.lumps[i]={i32(n),i32(size)}
		n+=size
	}
	b:=make([]byte,n)
	copy(b,(cast([^]byte)&h)[:size_of(Header)])
	view(b[h.lumps[1].offset:],Shader)[0].contents=1
	for i in 0..<6 {
		p:=&view(b[h.lumps[2].offset:],Disk_Plane)[i]
		p.normal[i/2]=i%2==0 ? -1 : 1
		p.dist=1
		view(b[h.lumps[9].offset:],Side)[i].plane=i32(i)
	}
	view(b[h.lumps[3].offset:],Node)[0]=Node{plane=1,children={-1,-2}}
	leaves:=view(b[h.lumps[4].offset:],Leaf)
	leaves[0].brushes=1
	leaves[1].cluster=1
	leaves[1].area=1
	view(b[h.lumps[7].offset:],Model)[0].brushes=1
	view(b[h.lumps[8].offset:],Disk_Brush)[0].count=6
	vis:=view(b[h.lumps[16].offset:],i32)
	vis[0],vis[1]=2,2
	return b
}

@(test)
checked_lumps :: proc(t:^testing.T) {
	data:=fixture()
	defer delete(data)
	e:engine.Errors
	w:World
	defer destroy(&w)
	testing.expect(t,load(&w,data,&e)==.None)
	testing.expect(t,point_contents(&w,{1,0,0})==1)
	testing.expect(t,point_contents(&w,{1.01,0,0})==0)
	for n in 0..<len(data) {
		e={}
		testing.expect(t,load(&w,data[:n],&e)==.Drop && e.pending==.Drop)
	}
	h:=&view(data,Header)[0]
	for &l in h.lumps {
		old:=l
		l.offset=0x7fffffff
		e={}
		testing.expect(t,load(&w,data,&e)==.Drop)
		l=old
	}
	node:=&view(data[h.lumps[3].offset:],Node)[0]
	for child in ([3]i32{0,-2147483648,23}) {
		node.children[0]=child
		e={}
		testing.expect(t,load(&w,data,&e)==.Drop)
	}
	node.children[0]= -1
	for i in ([5]int{6,8,9,16,4}) {
		p:=&view(data[h.lumps[i].offset:],i32)[0]
		old:=p^
		p^=0x7fffffff
		e={}
		testing.expect(t,load(&w,data,&e)==.Drop)
		p^=old
	}
	testing.expect(t,point_contents(&w,{1,0,0})==1)
}

@(test)
queries :: proc(t:^testing.T) {
	data:=fixture()
	defer delete(data)
	e:engine.Errors
	w:World
	defer destroy(&w)
	testing.expect(t,load(&w,data,&e)==.None)
	list:[1]i32
	n,last,overflow:=box_leafnums(&w,{{0,0,0},{2,2,2}},list[:])
	testing.expect(t,n==1 && last==1 && overflow && list[0]==0)
	testing.expect(t,len(cluster_pvs(&w,-1))==2)
	row:=[1]byte{8}
	for i in 0..<4 {
		testing.expect(t,adjust_portal(&w,0,1,i<2,&e)==.None)
		ok,k:=areas_connected(&w,1,0,&e)
		testing.expect(t,k==.None && ok==(i!=3))
		testing.expect(t,write_area_bits(&w,row[:],0)==1 && row[0]==11)
	}
	testing.expect(t,adjust_portal(&w,0,1,false,&e)==.Drop)
	hit:=trace(&w,{3,0,0},{0,0,0},{},0,1)
	testing.expect(t,hit.fraction==f32(1.875/3) && hit.plane.normal.x==1)
	fixed:=trace(&w,{1,0,0},{1,0,0},{},0,1)
	testing.expect(t,fixed.startsolid && fixed.allsolid && fixed.fraction==0)
	b:=Bounds{{-2,-2,-4},{2,2,4}}
	model:=temp_model(&w,b,false)
	testing.expect(t,transformed_contents(&w,{6,0,0},model,{5,0,0},{})==BODY)
	cap:=temp_model(&w,b,true)
	r:=trace(&w,{10,0,0},{0,0,0},b,cap,-1,true)
	testing.expect(t,r.fraction>0 && r.fraction<1 && r.contents==BODY)
}

@(test)
curved_grid :: proc(t:^testing.T) {
	w:World
	defer destroy(&w)
	vertices:[9]Vertex
	for &v,i in vertices {
		v.xyz={f32(i%3)*64,f32(i/3)*64,i==4 ? 128 : 0}
	}
	surfaces:=[1]Surface{{kind=2,columns=3,rows=3,vertices=9}}
	shaders:=[1]Shader{{contents=1}}
	w.surfaces,w.shaders,w.vertices=surfaces[:],shaders[:],vertices[:]
	level:=bsp.Map{surfaces=w.surfaces,shaders=w.shaders,vertices=w.vertices}
	testing.expect(t,bsp.check_surfaces(&level)=="BSP surface")
	surfaces[0].fog= -1
	surfaces[0].lightmap= -1
	testing.expect(t,bsp.check_surfaces(&level)=="")
	testing.expect(t,build_patches(&w))
	testing.expect(t,len(w.patches[0].facets)>1)
	surfaces[0].columns=4
	testing.expect(t,bsp.check_surfaces(&level)=="BSP patch")
}

@(test)
fallback_and_flare :: proc(t:^testing.T) {
	base:=fixture()
	defer delete(base)
	data:=make([]byte,len(base)+size_of(Surface))
	defer delete(data)
	copy(data,base)
	h:=&view(data,Header)[0]
	h.lumps[16]={}
	h.lumps[13]={i32(len(base)),size_of(Surface)}
	s:=&view(data[len(base):],Surface)[0]
	s.kind=4
	s.lightmap= -1
	e:engine.Errors
	w:World
	defer destroy(&w)
	testing.expect(t,load(&w,data,&e)==.None)
	testing.expect(t,w.surfaces[0].fog== -1 && view(w.data[len(base):],Surface)[0].fog==0)
	row:=cluster_pvs(&w,1)
	testing.expect(t,len(row)==32 && row[0]==255 && row[31]==255)
	s.kind=2
	s.columns,s.rows=3,3
	testing.expect(t,load(&w,data,&e)==.Drop)
	testing.expect(t,w.surfaces[0].kind==4)
}

@(test)
modern_lump_sizes :: proc(t:^testing.T) {
	base:=fixture()
	defer delete(base)
	w:World
	defer destroy(&w)
	// Keep the original references valid while padding each table independently.
	for spec in ([6][2]int{{2,131073*16},{10,524289*44},{11,524289*4},
	                       {14,171*49152},{15,1048577*8},{7,257*40}}) {
		data:=make([]byte,len(base)+spec[1])
		defer delete(data)
		copy(data,base)
		l:=&view(data,Header)[0].lumps[spec[0]]
		copy(data[len(base):],base[l.offset:l.offset+l.size])
		l^={i32(len(base)),i32(spec[1])}
		e:engine.Errors
		expected:engine.Kind=spec[0]==7 ? .Drop : .None
		testing.expect(t,load(&w,data,&e)==expected)
		destroy(&w)
	}
}

@(test)
unused_nodes :: proc(t:^testing.T) {
	base:=fixture()
	defer delete(base)
	data:=make([]byte,len(base)+2*size_of(Node))
	defer delete(data)
	copy(data,base)
	h:=&view(data,Header)[0]
	h.lumps[3]={i32(len(base)),2*size_of(Node)}
	nodes:=view(data[len(base):],Node)
	nodes[0]=Node{plane=1,children={-1,-2}}
	nodes[1]=nodes[0]
	w:World
	defer destroy(&w)
	e:engine.Errors
	testing.expect(t,load(&w,data,&e)==.None)
	nodes[1].children[0]=1
	testing.expect(t,load(&w,data,&e)==.None)
	nodes[1]=nodes[0]
	nodes[0].children={1,1}
	testing.expect(t,load(&w,data,&e)==.Drop)
}

@(test)
terminated_names :: proc(t:^testing.T) {
	base:=fixture()
	defer delete(base)
	data:=make([]byte,len(base)+size_of(Fog))
	defer delete(data)
	copy(data,base)
	h:=&view(data,Header)[0]
	h.lumps[12]={i32(len(base)),size_of(Fog)}
	shader:=data[h.lumps[1].offset:][:64]
	fog:=data[len(base):][:64]
	for &b in shader do b='x'
	for &b in fog do b='y'
	copy(shader,"stone\x00")
	copy(fog,"mist\x00")
	w:World
	defer destroy(&w)
	e:engine.Errors
	testing.expect(t,load(&w,data,&e)==.None)
	if len(w.shaders)==0 || len(w.fogs)==0 do return
	s:=name(w.shaders[0].name[:])
	f:=name(w.fogs[0].name[:])
	testing.expect(t,s=="stone" && f=="mist")
	shader[5]='x'
	testing.expect(t,load(&w,data,&e)==.Drop)
	shader[63]=0
	fog[4]='y'
	e={}
	testing.expect(t,load(&w,data,&e)==.Drop)
	fog[63]=0
	e={}
	testing.expect(t,load(&w,data,&e)==.None)
}

// Values left by other map compilers in fields Quake III never reads.
@(test)
foreign_maps :: proc(t:^testing.T) {
	nan:=transmute(f32)u32(0x7fc00000)
	w:bsp.Map
	w.shaders=make([]Shader,1)
	w.vertices=make([]Vertex,9)
	w.indices=make([]i32,3)
	w.surfaces=make([]Surface,2)
	w.brushes=make([]Disk_Brush,1)
	w.fogs=make([]Fog,1)
	defer {delete(w.shaders);delete(w.vertices);delete(w.indices);delete(w.surfaces);delete(w.brushes);delete(w.fogs)}
	w.vertices[0].light={nan,1}
	w.fogs[0].visible= -1880496
	w.surfaces[0]=Surface{kind=2,fog= -1,vertices=9,columns=3,rows=3,first_index=99,indices=6,lightmap=4,origin={nan,0,0}}
	w.surfaces[1]=Surface{kind=1,fog= -1,vertices=9,indices=3,lightmap= -1,axes={2={0,0,1}}}
	testing.expect_value(t,bsp.check_surfaces(&w),"")
	testing.expect(t,w.vertices[0].light=={} && w.fogs[0].visible== -1)
	testing.expect(t,w.surfaces[0].indices==0 && w.surfaces[0].lightmap== -3 && w.surfaces[0].origin=={})
	testing.expect(t,w.surfaces[1].axes[2]==Vec{0,0,1})
	w.indices[1]=9
	testing.expect_value(t,bsp.check_surfaces(&w),"BSP triangle index")
	w.indices[1]=0
	w.vertices[0].xyz.x=nan
	testing.expect_value(t,bsp.check_surfaces(&w),"BSP vertex")
}

@(test)
portal_lifetime :: proc(t:^testing.T) {
	data:=fixture()
	defer delete(data)
	e:engine.Errors
	w:World
	defer destroy(&w)
	testing.expect(t,load(&w,data,&e)==.None)
	for _ in 0..<2 do testing.expect(t,adjust_portal(&w,0,1,true,&e)==.None)
	reset_portals(&w)
	row:[1]byte
	testing.expect(t,write_area_bits(&w,row[:],0)==1 && row[0]==1)
	// Portal views accumulate into one snapshot. Area -1 admits every room.
	testing.expect(t,write_area_bits(&w,row[:],1)==1 && row[0]==3)
	testing.expect(t,write_area_bits(&w,row[:],-1)==1 && row[0]==255)
	testing.expect(t,adjust_portal(&w,1,0,true,&e)==.None)
	testing.expect(t,adjust_portal(&w,0,1,false,&e)==.None)
	connected,_:=areas_connected(&w,0,1,&e)
	testing.expect(t,!connected)
}

@(test)
trace_options :: proc(t:^testing.T) {
    data:=fixture()
    defer delete(data)
    e:engine.Errors
    w:World
    defer destroy(&w)
    testing.expect(t,load(&w,data,&e)==.None)
    options(&w,true,true,true,true)
    testing.expect(t,w.no_curves && w.no_point_curves && w.no_areas)
    point_contents(&w,{1,0,0})
    trace(&w,{2,0,0},{0,0,0},{},0,1)
    testing.expect(t,w.counters.points==1 && w.counters.traces==1 && w.counters.brushes>0)
    options(&w,false,false,false,false)
    point_contents(&w,{1,0,0})
    testing.expect(t,w.counters==Counters{})
}

@(test)
watched_patch_lifetime :: proc(t:^testing.T) {
	w:=World{scratch=new(Intersections)}
	p:=Patch{planes=[]Plane{{normal={1,0,0}}},facets=[]Facet{{}}}
	for watch in ([]bool{false,true}) {
		w.debug.watch=watch
		move:=Work{point=true,start={2,0,0},end={-2,0,0}}
		move.r.fraction=1
		patch_trace(&w,&move,&p)
		testing.expect(t,move.r.fraction<1 && (w.debug.hit==&p)==watch)
	}
	destroy(&w)
	testing.expect(t,w.debug.hit==nil)
}
