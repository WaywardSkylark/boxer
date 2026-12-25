// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:strings"
import video "../video"
import fs "../files"
import engine "../core"
import ms "mapscene"

// The viewer has no playback stream. Copy one frame before releasing
// decoder storage and never submit the audio events to a device.
first_frame :: proc(data:[]byte) -> (Pixels,bool) {
	d:=new(video.Decoder)
	defer free(d)
	defer video.close(d)
	if !video.open(d,data) {return {},false}
	for {
		switch video.next(d) {
		case .Samples:continue
		case .Frame:
			rgba:=make([]byte,len(d.rgba))
			copy(rgba,d.rgba)
			return {d.width,d.height,rgba},true
		case .Invalid,.End,.Held:return {},false
		}
	}
}

load_source :: proc(files:^fs.System,src:ms.Source) -> (p:Pixels,found:bool,kind:engine.Kind) {
	if src.name=="*default" {return grid(),true,.None}
	if !src.video {return load_picture(files,src.name)}
	path:=src.name
	if !strings.contains_any(path,"/\\") {
		path=strings.concatenate({"video/",src.name})
	}
	defer if path!=src.name do delete(path)
	f,ok:=fs.open(files,path)
	if ok {
		defer fs.close(&f)
		bytes:=fs.read(files,&f) or_return
		defer delete(bytes)
		p,found=first_frame(bytes[:])
		if found {return}
	}
	return grid(),false,.None
}

Video_Image :: struct { width,height,id:int }
Video_Cache :: struct { sizes:[8]Video_Image, used,current:int }

sync_video :: proc(r:^Renderer,g:^ms.Game) -> engine.Kind {
	l:=&r.level
	for &v,i in g.video {
		if v.handle==0 {continue}
		cache:=&l.video[i]
		if v.dirty || cache.used==0 {
			n:=0
			for n<cache.used && (cache.sizes[n].width!=v.width || cache.sizes[n].height!=v.height) do n+=1
			data:=v.pixels[:4*v.width*v.height]
			if n==cache.used {
				if n>=len(cache.sizes) {return fail(r,"Cinematic resolution limit")}
				id:=add_picture(r,Pixels{v.width,v.height,data},false,true) or_return
				cache.sizes[n]={v.width,v.height,id}
				cache.used+=1
			} else {
				image:=r.pictures[cache.sizes[n].id].image.handle
				upload_level(r,image,0,v.width,v.height,data,true) or_return
			}
			cache.current=cache.sizes[n].id
			v.dirty=false
		}
	}
	for &src,i in g.scene.sources {
		if !src.video {continue}
		l.pictures[i]=l.posters[i]
		for &v,k in g.video {
			if v.length!=0 && strings.equal_fold(ms.video_name(src.name),string(v.name[:v.length])) {
				l.pictures[i]=l.video[k].current
				break
			}
		}
	}
	return flush_uploads(r)
}
