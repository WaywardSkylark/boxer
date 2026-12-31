// SPDX-License-Identifier: GPL-2.0-or-later
package updates

import ed "core:crypto/ed25519"
import "core:crypto/sha2"
import "core:encoding/hex"
import "core:os"

// Ed25519 over SHA-256(domain || header || label || all records and data).
// Include the signature length. The signature itself is the only excluded part.
DOMAIN :: "Pakdin update 1\x00"

message_hash :: proc(f:^os.File,n:int,header,label:[]byte)->(d:Digest,ok:bool) {
	h:sha2.Context_256
	sha2.init_256(&h)
	sha2.update(&h,transmute([]byte)string(DOMAIN))
	sha2.update(&h,header)
	sha2.update(&h,label)
	buf:=make([]byte,256<<10)
	defer delete(buf)
	for at:=len(header)+len(label);at<n;at+=len(buf) {
		part:=buf[:min(n-at,len(buf))]
		if !read(f,at,part) do return
		sha2.update(&h,part)
	}
	sha2.final(&h,d[:])
	return d,true
}

authenticate :: proc(p:^Patch,key:string)->bool {
	if !p.signed || len(key)!=64 do return false
	b:[32]byte
	_,valid:=hex.decode_into_buffer(transmute([]byte)key,b[:])
	pub:ed.Public_Key
	if !valid || !ed.public_key_set_bytes(&pub,b[:]) do return false
	defer ed.public_key_clear(&pub)
	// Hash the actual header bytes used by open_patch, never a second read
	// of the expected digest. apply verifies that digest after reconstruction.
	d,ok:=message_hash(p.file,p.length,p.header[:],p.label)
	sig:[64]byte
	return ok && read(p.file,p.length,sig[:]) && ed.verify(&pub,d[:],sig[:])
}
