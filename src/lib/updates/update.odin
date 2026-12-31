// SPDX-License-Identifier: GPL-2.0-or-later
package updates

import "core:compress/deflate"
import ed "core:crypto/ed25519"
import "core:os"
import "core:strings"

MAGIC :: "PakUpd01"
Result :: enum { OK, Invalid, Different, Current, Write, Mismatch }
message :: proc(r:Result)->string {
	switch r {
	case .OK: return ""
	case .Invalid: return "The update or game is incomplete or damaged."
	case .Different: return "This update belongs to another game or platform."
	case .Current: return "This version or a newer one is already installed."
	case .Write: return "Could not write the update. Check the folder and free space."
	case .Mismatch: return "The update does not match the installed files."
	}
	return ""
}

Patch :: struct {
	file:^os.File,
	length,at,total,raw,packed,count:int,
	expected:Digest,
	header:[64]byte,
	signed:bool,
	name,version:string,
	windows:bool,
	label:[]byte,
}

close_patch :: proc(p:^Patch) {
	if p.file!=nil do os.close(p.file)
	delete(p.label)
	p^={}
}

take :: proc(p:^Patch,b:[]byte)->bool {
	if len(b)>p.length-p.at || !read(p.file,p.at,b) { return false }
	p.at+=len(b)
	return true
}

open_patch :: proc(p:^Patch,path:string)->bool {
	return select_patch(p,path,"")==.OK
}

// In a shared download folder, ignore unrelated files and games. Identify
// the game before checking payload lengths so a partial download still
// reports damage. Keep the selected file open through authentication.
select_patch :: proc(p:^Patch,path,game:string)->(result:Result) {
	defer if result!=.OK do close_patch(p)
	f,e:=os.open(path)
	if e!=nil { return .Invalid }
	p.file=f
	size,err:=os.file_size(f)
	if err!=nil { return .Invalid }
	b:=p.header[:]
	if size<8 || !read(f,0,b[:8]) || string(b[:8])!=MAGIC { return .Different }
	if size<64 || size>MAX_FILE || !read(f,8,b[8:]) { return .Invalid }
	p.length=int(size)
	p.at=64
	n,v:=word(b,26),word(b,28)
	if n==0 || v==0 || n+v>2048 { return .Invalid }
	p.label=make([]byte,n+v)
	if !take(p,p.label) { return .Invalid }
	p.name,p.version=string(p.label[:n]),string(p.label[n:])
	if game!="" && p.name!=game { return .Different }
	if !valid_identity(p.name,p.version) || long(b,8)>1 { return .Invalid }
	switch word(b,30) {
	case 0:
	case 64: p.signed=true; p.length-=64
	case: return .Invalid
	}
	p.windows=long(b,8)==1
	p.total,p.raw,p.packed=long(b,12),long(b,16),long(b,20)
	p.count=word(b,24)
	copy(p.expected[:],b[32:])
	if p.count==0 || p.count>=65535 || p.raw<2 || p.raw>LIMIT || p.packed<=0 || p.packed>LIMIT ||
	   p.total>MAX_FILE || p.raw+p.count*78+34>p.total ||
	   p.at+p.packed+p.count*17>p.length { return .Invalid }
	return .OK
}

compatible :: proc(g:^Game,p:^Patch)->Result {
	if g.windows!=p.windows || g.name!=p.name do return .Different
	if !newer(p.version,g.version) do return .Current
	return .OK
}

matches :: proc(m,n:Member)->bool {
	return m.method==n.method && m.size==n.size && m.packed==n.packed && m.crc==n.crc
}

// Compare one old release at a time. A changed compressed stream with equal
// uncompressed CRC must also ship, or the result would not be byte-identical.
compare :: proc(old,next:^Game,reuse:[]bool)->Result {
	if old.name!=next.name || old.windows!=next.windows do return .Different
	if !newer(next.version,old.version) do return .Current
	a,b:=make([]byte,65536),make([]byte,65536)
	defer delete(a)
	defer delete(b)
	for m,i in next.entries {
		if !reuse[i] do continue
		j,ok:=old.index[m.name]
		if !ok || !matches(m,old.entries[j]) { reuse[i]=false; continue }
		for off:=0;off<m.packed;off+=len(a) {
			k:=min(len(a),m.packed-off)
			d:=30+len(m.name)+off
			if !read(old.file,old.entries[j].offset+d,a[:k]) || !read(next.file,m.offset+d,b[:k]) do return .Invalid
			if string(a[:k])!=string(b[:k]) { reuse[i]=false;break }
		}
	}
	return .OK
}

create :: proc(bases:[]string,next:^Game,path:string,key:^ed.Private_Key=nil)->(result:Result) {
	if len(bases)==0 do return .Invalid
	reuse:=make([]bool,len(next.entries))
	defer delete(reuse)
	for &x in reuse do x=true
	for base in bases {
		g:Game
		if !open_game(&g,base) do return .Invalid
		defer close_game(&g)
		if r:=compare(&g,next,reuse);r!=.OK do return r
	}
	d,ok:=digest(next.file)
	if !ok do return .Invalid
	host:=make([]byte,next.program)
	defer delete(host)
	packed:[dynamic]byte
	defer delete(packed)
	if !read(next.file,0,host) || deflate.compress_raw_to_dynamic(&packed,host)!=nil || len(packed)>LIMIT do return .Invalid
	h:[64]byte
	copy(h[:8],transmute([]byte)string(MAGIC))
	set32(h[:],8,int(next.windows))
	set32(h[:],12,next.length)
	set32(h[:],16,next.program)
	set32(h[:],20,len(packed))
	set16(h[:],24,len(next.entries))
	set16(h[:],26,len(next.name))
	set16(h[:],28,len(next.version))
	if key!=nil do set16(h[:],30,ed.SIGNATURE_SIZE)
	copy(h[32:],d[:])
	f,e:=os.open(path,{.Create,.Excl,.Read,.Write},{.Read_User,.Write_User})
	if e!=nil { return .Write }
	defer {
		if os.close(f)!=nil do result=.Write
		if result!=.OK do os.remove(path)
	}
	if !write(f,h[:]) || !write(f,transmute([]byte)next.name) ||
	   !write(f,transmute([]byte)next.version) || !write(f,packed[:]) { return .Write }
	for m,i in next.entries {
		b:[16]byte
		b[0],b[1]=byte(len(m.name)),byte(m.method)
		set16(b[:],2,int(reuse[i]))
		set32(b[:],4,m.crc)
		set32(b[:],8,m.packed)
		set32(b[:],12,m.size)
		if !write(f,b[:]) || !write(f,transmute([]byte)m.name) { return .Write }
		if !reuse[i] && !transfer(next.file,f,m.offset+30+len(m.name),m.packed,host[:min(len(host),262144)]) { return .Write }
	}
	n,err:=os.file_size(f)
	if err!=nil || n>MAX_FILE { return .Write }
	if key!=nil {
		sum,good:=message_hash(f,int(n),nil,nil)
		if !good || n+ed.SIGNATURE_SIZE>MAX_FILE { return .Write }
		sig:[ed.SIGNATURE_SIZE]byte
		ed.sign(key,sum[:],sig[:])
		if !write(f,sig[:]) { return .Write }
	}
	if os.sync(f)!=nil { return .Write }
	return .OK
}

Progress :: proc(done,total:int,user:rawptr)->bool

verify :: proc(path:string,p:^Patch)->bool {
	g:Game
	if !open_game(&g,path) { return false }
	defer close_game(&g)
	if g.length!=p.total || g.program!=p.raw || g.name!=p.name ||
	   g.version!=p.version || g.windows!=p.windows { return false }
	d,ok:=digest(g.file)
	return ok && d==p.expected
}

// The output is always created exclusively. Never truncate or remove an
// existing path, even if the caller accidentally supplied the installed game.
apply :: proc(g:^Game,p:^Patch,path:string,progress:Progress=nil,user:rawptr=nil)->(result:Result) {
	if r:=compatible(g,p); r!=.OK do return r
	p.at=64+len(p.label)
	packed:=make([]byte,p.packed)
	defer delete(packed)
	host:[dynamic]byte
	defer delete(host)
	if !take(p,packed) || deflate.decompress_raw(&host,packed,p.raw,{max_output_size=p.raw})!=nil do return .Invalid
	f,e:=os.open(path,{.Create,.Excl,.Write},{.Read_User,.Write_User,.Execute_User})
	if e!=nil { return .Write }
	defer {
		if f!=nil do os.close(f)
		if result!=.OK do os.remove(path)
	}
	w:Writer
	defer delete(w.dir)
	if !start(&w,f,host[:]) { return .Write }
	names:=make(map[string]bool)
	defer delete(names)
	defer { for name in names do delete(name) }
	buf:=make([]byte,256<<10)
	defer delete(buf)
	for _ in 0..<p.count {
		b:[16]byte
		key:[255]byte
		if !take(p,b[:]) || word(b[:],2)>1 || !take(p,key[:b[0]]) do return .Invalid
		name:=string(key[:b[0]])
		m:=Member{name,int(b[1]),long(b[:],4),long(b[:],8),long(b[:],12),0}
		if name<=w.last || !valid(m) || w.at+30+len(name)+m.packed>p.total do return .Invalid
		for c,i in name do if c=='/' && name[:i] in names do return .Invalid
		m.name=strings.clone(name)
		names[m.name]=true
		if !begin(&w,m) { return .Write }
		src,at:=p.file,p.at
		if word(b[:],2)==1 {
			i,found:=g.index[name]
			if !found || !matches(m,g.entries[i]) do return .Mismatch
			src,at=g.file,g.entries[i].offset+30+len(name)
		} else {
			if m.packed>p.length-p.at do return .Invalid
			p.at+=m.packed
		}
		for off:=0;off<m.packed;off+=len(buf) {
			part:=buf[:min(m.packed-off,len(buf))]
			if !read(src,at+off,part) do return .Invalid
			if !write(f,part) { return .Write }
			if progress!=nil && !progress(w.at-m.packed+off+len(part),p.total,user) { return .Write }
		}
	}
	if p.at!=p.length || w.at+len(w.dir)+34!=p.total do return .Invalid
	// Report the end of copying before the final sync and read-back.
	if progress!=nil && !progress(p.total,p.total,user) { return .Write }
	if !permissions(g,f) || !finish(&w) { return .Write }
	err:=os.close(f)
	f=nil
	if err!=nil { return .Write }
	if !verify(path,p) do return .Mismatch
	return .OK
}
