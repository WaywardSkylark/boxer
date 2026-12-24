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
