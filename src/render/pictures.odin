// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:strings"
import "core:image"
import "core:image/png"
import "core:image/tga"
import "core:image/jpeg"
import vk "vendor:vulkan"
import fs "../files"
import engine "../core"

Pixels :: struct {
	width, height: int,
	rgba: []byte,
}
Texture :: struct { image: Image, set: vk.DescriptorSet, levels: u32, edge:bool }

grid :: proc() -> Pixels {
	p := Pixels{64, 64, make([]byte, 64*64*4)}
	for y in 0..<64 {
		for x in 0..<64 {
			cell := (x/8 + y/8)%2
			color := [4]byte{47, 24, 60, 255}
			if cell == 0 { color = {228, 63, 143, 255} }
			if x%16 == 0 || y%16 == 0 { color = {255, 193, 97, 255} }
			copy(p.rgba[4*(64*y+x):], color[:])
		}
	}
	return p
}

decode :: proc(bytes: []byte, ext: string) -> (Pixels, bool) {
	loader: image.Loader_Proc
	switch ext {
	case "tga": loader = tga.load_from_bytes
	case "jpg", "jpeg": loader = jpeg.load_from_bytes
	case "png": loader = png.load_from_bytes
	case: return {}, false
	}
	header, header_err := loader(bytes, {.do_not_decompress_image}, context.allocator)
	if header_err != nil || header == nil { return {}, false }
	w, h := header.width, header.height
	image.destroy(header)
	if w < 1 || h < 1 || w > 8192 || h > 8192 || w*h > 4096*4096 { return {}, false }
	img, err := loader(bytes, {.alpha_add_if_missing}, context.allocator)
	if err != nil || img == nil { return {}, false }
	defer image.destroy(img)
	if w != img.width || h != img.height || img.channels != 4 { return {}, false }
	n := w*h*4
	if img.depth == 8 && len(img.pixels) == n {
		dst := make([]byte, n)
		copy(dst, img.pixels[:])
		return {w, h, dst}, true
	}
	if img.depth == 16 && len(img.pixels) == 2*n {
		dst := make([]byte, n)
		for &b, i in dst do b = img.pixels[2*i+1]
		return {w, h, dst}, true
	}
	return {}, false
}

try_picture :: proc(files: ^fs.System, path, ext: string) -> (p: Pixels, ok: bool, kind: engine.Kind) {
	f, found := fs.open(files, path)
	if !found { return {}, false, .None }
	defer fs.close(&f)
	bytes := fs.read(files, &f) or_return
	defer delete(bytes)
	p, ok = decode(bytes[:], ext)
	return
}

// renderergl1/tr_image.c R_LoadImage. An unknown extension stays in the
// stem. Only a recognized extension is stripped after the exact try fails.
load_picture :: proc(files: ^fs.System, name: string) -> (p: Pixels, found: bool, kind: engine.Kind) {
	exts := [4]string{"tga", "jpg", "jpeg", "png"}
	path := name[:min(63, len(name))]
	dot := strings.last_index_byte(path, '.')
	skip := -1
	if dot > strings.last_index_byte(path, '/') {
		for ext, i in exts {
			if !strings.equal_fold(path[dot+1:], ext) { continue }
			p, found = try_picture(files, path, ext) or_return
			if found { return }
			path, skip = path[:dot], i
			break
		}
	}
	for ext, i in exts {
		if i == skip { continue }
		test := strings.concatenate({path, ".", ext})
		defer delete(test)
		p, found = try_picture(files, test, ext) or_return
		if found { return }
	}
	return grid(), false, .None
}

// R_MipMap2 uses wrapped power-of-two input. Keep the row sums
// unrounded and write to a separate level so the last tap can wrap.
weighted_mip :: proc(data:[]byte,w,h:int) -> (int,int) {
	nw,nh:=w/2,h/2
	// The original copies zero bytes at a one-dimensional tail.
	// Upload32 still halves the longer axis and uploads the prefix.
	if nw==0 || nh==0 {return max(nw,1),max(nh,1)}
	out:=make([]byte,4*nw*nh)
	defer delete(out)
	for y in 0..<nh {
		for x in 0..<nw {
			left,right:=4*((2*x-1)&(w-1)),4*((2*x+2)&(w-1))
			total:[4]int
			for j in 0..<4 {
				row:=data[4*w*((2*y+j-1)&(h-1)):]
				weight:=j==1 || j==2 ? 2 : 1
				for k in 0..<4 {
					pair:=int(row[8*x+k])+int(row[8*x+4+k])
					total[k]+=weight*(int(row[left+k])+2*pair+int(row[right+k]))
				}
			}
			for v,k in total do out[4*(y*nw+x)+k]=byte(v/36)
		}
	}
	copy(data,out)
	return nw,nh
}

// Box-filter in place, including the final row/column on odd-sized levels.
reduce :: proc(bytes: []byte, w, h: int, truncate:=false, weighted:=false) -> (int, int) {
	if weighted && w&(w-1)==0 && h&(h-1)==0 {return weighted_mip(bytes,w,h)}
	nw, nh := max(1, w/2), max(1, h/2)
	for y in 0..<nh {
		for x in 0..<nw {
			sums: [4]int
			n := 0
			for j := y*h/nh; j < (y+1)*h/nh; j += 1 {
				for i := x*w/nw; i < (x+1)*w/nw; i += 1 {
					for k in 0..<4 do sums[k] += int(bytes[(j*w+i)*4+k])
					n += 1
				}
			}
			// The classic renderer shifts its integer sum without rounding.
			bias:=truncate ? 0 : n/2
			for k in 0..<4 do bytes[(y*nw+x)*4+k] = byte((sums[k]+bias)/n)
		}
	}
	return nw, nh
}

add_picture :: proc(r: ^Renderer, p: Pixels, mipmaps := true, edge := false) -> (id: int, kind: engine.Kind) {
	w, h := p.width, p.height
	if w <= 0 || h <= 0 || w > 8192 || h > 8192 || len(p.rgba) != w*h*4 ||
	   u32(max(w,h)) > r.properties.limits.maxImageDimension2D {
		return 0, fail(r, "Invalid picture dimensions")
	}
	id = len(r.pictures)
	append(&r.pictures, Texture{})
	t := &r.pictures[id]
	for n := max(w,h); n > 0; n /= 2 do t.levels += 1
	if !mipmaps do t.levels = 1
	make_image(r, &r.images, &t.image, {u32(w), u32(h)}, .R8G8B8A8_UNORM,
	           {.SAMPLED, .TRANSFER_DST}, {.COLOR}, t.levels) or_return
	// Staging takes a copy immediately. Only filtering subsequent mips
	// needs mutable storage (cinematics always have a single level).
	scratch := p.rgba
	if t.levels > 1 {
		scratch = make([]byte, len(p.rgba))
		copy(scratch, p.rgba)
	}
	defer if t.levels > 1 do delete(scratch)
	for level in 0..<t.levels {
		upload_level(r, t.image.handle, level, w, h, scratch) or_return
		if level+1 < t.levels { w, h = reduce(scratch, w, h,r.level.scene!=nil,r.textures.weighted_mips) }
	}
	if r.sets_left == 0 { grow_pool(r) or_return }
	info := vk.DescriptorSetAllocateInfo{sType = .DESCRIPTOR_SET_ALLOCATE_INFO, descriptorPool = r.pools[len(r.pools)-1],
		descriptorSetCount = 1, pSetLayouts = &r.set_layout}
	check(r, vk.AllocateDescriptorSets(r.device, &info, &t.set), "AllocateDescriptorSets") or_return
	r.sets_left -= 1
	t.edge=edge
	bind_texture(r,t)
	return
}

picture_sampler :: proc(r:^Renderer,t:^Texture) -> vk.Sampler {
	if t.levels==1 {return t.edge ? r.linear_edge : r.linear}
	return t.edge ? r.edge : r.sampler
}

bind_texture :: proc(r:^Renderer,t:^Texture) {
	image_info := vk.DescriptorImageInfo{sampler = picture_sampler(r,t), imageView = t.image.view, imageLayout = .SHADER_READ_ONLY_OPTIMAL}
	write := vk.WriteDescriptorSet{sType = .WRITE_DESCRIPTOR_SET, dstSet = t.set, descriptorCount = 1,
		descriptorType = .COMBINED_IMAGE_SAMPLER, pImageInfo = &image_info}
	vk.UpdateDescriptorSets(r.device, 1, &write, 0, nil)
	return
}

// GL1 rounds dimensions down before applying picmip. Both source rows
// and columns are at or ahead of the destination, so reuse the pixel buffer.
round_picture :: proc(p:^Pixels) {
	w,h:=1,1
	for 2*w<=p.width do w*=2
	for 2*h<=p.height do h*=2
	if w==p.width && h==p.height {return}
	step:=(p.width<<16)/w
	for y in 0..<h {
		a:=4*p.width*((4*y+1)*p.height/(4*h))
		b:=4*p.width*((4*y+3)*p.height/(4*h))
		for x in 0..<w {
			l:=4*((x*step+(step>>2))>>16)
			r:=4*((x*step+3*(step>>2))>>16)
			for k in 0..<4 {
				sum:=int(p.rgba[a+l+k])+int(p.rgba[a+r+k])+int(p.rgba[b+l+k])+int(p.rgba[b+r+k])
				p.rgba[4*(y*w+x)+k]=byte(sum>>2)
			}
		}
	}
	p.width,p.height=w,h
	p.rgba=p.rgba[:4*w*h]
}

picture_base :: proc(p:Pixels,round:bool,picmip:int,weighted:=false) -> (base:Pixels) {
	base=p
	if round do round_picture(&base)
	for i in 0..<picmip {
		if base.width==1 && base.height==1 {break}
		base.width,base.height=reduce(base.rgba,base.width,base.height,true,weighted)
		base.rgba=base.rgba[:4*base.width*base.height]
	}
	return
}
