// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:image"
import "core:image/jpeg"
import "core:image/tga"
import vk "vendor:vulkan"

// The swapchain image contains the final colour, including gamma. Restore
// its presentation layout before signaling the semaphore for this image.
capture_frame :: proc(t:^Target,cmd:vk.CommandBuffer,handle:vk.Image) {
	b:=vk.ImageMemoryBarrier{sType=.IMAGE_MEMORY_BARRIER,image=handle,
		srcQueueFamilyIndex=vk.QUEUE_FAMILY_IGNORED,dstQueueFamilyIndex=vk.QUEUE_FAMILY_IGNORED,
		subresourceRange={aspectMask={.COLOR},levelCount=1,layerCount=1},
		oldLayout=.PRESENT_SRC_KHR,newLayout=.TRANSFER_SRC_OPTIMAL,
		srcAccessMask={.COLOR_ATTACHMENT_WRITE},dstAccessMask={.TRANSFER_READ}}
	vk.CmdPipelineBarrier(cmd,{.COLOR_ATTACHMENT_OUTPUT},{.TRANSFER},{},0,nil,0,nil,1,&b)
	copy_info:=vk.BufferImageCopy{imageSubresource={aspectMask={.COLOR},layerCount=1},
		imageExtent={t.size.width,t.size.height,1}}
	vk.CmdCopyImageToBuffer(cmd,handle,.TRANSFER_SRC_OPTIMAL,t.readback.handle,1,&copy_info)
	b.oldLayout,b.newLayout=.TRANSFER_SRC_OPTIMAL,.PRESENT_SRC_KHR
	b.srcAccessMask,b.dstAccessMask={.TRANSFER_READ},{}
	host:=vk.MemoryBarrier{sType=.MEMORY_BARRIER,srcAccessMask={.TRANSFER_WRITE},dstAccessMask={.HOST_READ}}
	vk.CmdPipelineBarrier(cmd,{.TRANSFER},{.HOST,.BOTTOM_OF_PIPE},{},1,&host,0,nil,1,&b)
}

encode_frame :: proc(t:^Target,jpg:bool,quality:int,out:^[dynamic]byte)->bool {
	if t.readback.mapped==nil || !t.can_capture {return false}
	img:=image.Image{width=int(t.size.width),height=int(t.size.height),channels=3,depth=8}
	n:=img.width*img.height
	img.pixels=make([dynamic]byte,n*3)
	defer delete(img.pixels)
	bgr:=t.format==.B8G8R8A8_UNORM || t.format==.B8G8R8A8_SRGB
	for pixel,i in (cast([^][4]byte)t.readback.mapped)[:n] {
		img.pixels[3*i]=pixel[bgr ? 2 : 0]
		img.pixels[3*i+1]=pixel[1]
		img.pixels[3*i+2]=pixel[bgr ? 0 : 2]
	}
	if jpg {return jpeg.save_to_buffer(out,&img,quality=clamp(quality,1,100))==nil}
	return tga.save_to_buffer(out,&img)==nil
}
