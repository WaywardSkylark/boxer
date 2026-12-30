// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:encoding/endian"
import "core:hash"
import "core:os"
import "core:strings"
import "core:testing"
import "core:sync"
import engine "../core"

@(test)
home_boundary :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("","home-*", context.allocator)
	testing.expect(t, err == nil)
	if err != nil { return }
	defer delete(root)
	defer os.remove_all(root)
	s: System
	errors: engine.Errors
	init(&s, &errors, root)
	defer destroy(&s)
	for path in ([]string{"","..","../x","a/../../x","a//b","./x","/etc/x","a/",
	                      "a/./x","c:/x","C:x","\\\\server\\x","a\\..\\x","a\x00b",
	                      "a:b","t /x",".. /x","a/NUL.txt","COM1","lpt².cfg","con .txt",
	                      "x.pk3","x.QvM","x.so.1.2","x.dll","x.dylib","x.exe"}) {
		testing.expect(t, write_home(&s, path, nil) == .Drop, path)
		testing.expect(t, errors.pending == .Drop)
		errors = {}
	}
	testing.expect(t, write_home(&s, "baseq3/cfg/a.cfg", transmute([]byte)string("old")) == .None)
	testing.expect(t, write_home(&s, "baseq3/cfg/a.cfg.writing", transmute([]byte)string("cut off")) == .None)
	testing.expect(t, write_home(&s, "baseq3/cfg/a.cfg", transmute([]byte)string("new")) == .None)
	target := strings.concatenate({root, "/baseq3/cfg/a.cfg"})
	sibling:=strings.concatenate({target,".writing"})
	defer delete(sibling)
	testing.expect(t,os.exists(sibling))
	defer delete(target)
	when ODIN_OS == .Linux {
		outside, other_err := os.make_directory_temp("","outside-*", context.allocator)
		testing.expect(t, other_err == nil)
		if other_err != nil { return }
		defer delete(outside)
		defer os.remove_all(outside)
		link := strings.concatenate({root, "/link"})
		defer delete(link)
		testing.expect(t, os.symlink(outside, link) == nil)
		testing.expect(t, write_home(&s, "link/escape", nil) == .Drop)
		errors = {}
		testing.expect(t, os.remove(link) == nil)
		testing.expect(t, os.symlink(target, link) == nil)
		testing.expect(t, write_home(&s, "link", nil) == .Drop)
		errors = {}
		testing.expect(t, os.remove(link) == nil)
		redirect := strings.concatenate({root, "/baseq3/redirect"})
		defer delete(redirect)
		testing.expect(t, os.symlink(target, redirect) == nil)
		testing.expect(t, add_game(&s, root, "baseq3") == .None)
		probe, opened := open(&s, "redirect")
		if opened do close(&probe)
		testing.expect(t, !opened)
		testing.expect(t, os.link(target, link) == nil)
		testing.expect(t, write_home(&s, "link", nil) == .None)
	}
	data, read_err := os.read_entire_file(target, context.allocator)
	defer delete(data)
	testing.expect(t, read_err == nil && string(data) == "new")
}

// Single-member archive built entirely from synthetic bytes.
fixture :: proc(name: string, plain, packed: []byte, method: u16) -> []byte {
	start := 30+len(name)+len(packed)
	length := 46+len(name)
	buf := make([]byte, start+length+22)
	d, tail := buf[start:], buf[start+length:]
	put :: endian.unchecked_put_u32le
	short :: endian.unchecked_put_u16le
	put(buf, 0x04034b50)
	short(buf[4:], 20)
	short(buf[8:], method)
	put(buf[14:], hash.crc32(plain))
	put(buf[18:], u32(len(packed)))
	put(buf[22:], u32(len(plain)))
	short(buf[26:], u16(len(name)))
	copy(buf[30:], name)
	copy(buf[30+len(name):], packed)
	put(d, 0x02014b50)
	copy(d[6:], buf[4:30])
	copy(d[46:], name)
	put(tail, 0x06054b50)
	short(tail[8:], 1)
	short(tail[10:], 1)
	put(tail[12:], u32(length))
	put(tail[16:], u32(start))
	return buf
}

@(test)
damaged_archives :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("","pak-*", context.allocator)
	testing.expect(t, err == nil)
	if err != nil { return }
	defer delete(root)
	defer os.remove_all(root)
	path := strings.concatenate({root, "/a.pk3"})
	defer delete(path)
	payload := []byte{'a','b','c'}
	stream := []byte{0x4b, 0x4c, 0x4a, 0x06, 0}
	buf := fixture("X", payload, stream, 8)
	defer delete(buf)
	for n in 0..<len(buf) {
		testing.expect(t, os.write_entire_file(path, buf[:n]) == nil)
		p: Pak
		ok := open_pak(&p, path, 0)
		testing.expect(t, !ok)
		if ok do close_pak(&p)
	}
	// Include an invalid local header, raw stream, central sizes, offsets,
	// entry count, end record and declared payload CRC.
	for at in ([]int{-1, 0, 14, 18, 26, 28, 31, 36, 36+20, 36+24, 36+28, 36+42, len(buf)-12, len(buf)-6}) {
		if at >= 0 { buf[at] ~= 0xff }
		testing.expect(t, os.write_entire_file(path, buf) == nil)
		if at >= 0 { buf[at] ~= 0xff }
		p: Pak
		if !open_pak(&p, path, 0) {
			testing.expect(t, at >= 0)
			continue
		}
		defer close_pak(&p)
		content, ok := extract(&p, p.entries[0])
		defer delete(content)
		testing.expect(t, ok == (at == -1))
		if ok { testing.expect(t, string(content[:]) == "abc") }
	}
}

@(test)
order_and_pure :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("","order-*", context.allocator)
	testing.expect(t, err == nil)
	if err != nil { return }
	defer delete(root)
	defer os.remove_all(root)
	game := strings.concatenate({root, "/baseq3"})
	defer delete(game)
	testing.expect(t, os.make_directory(game) == nil)
	for name, i in ([]string{"pak1.pk3","PAK2.pk3","pak3.pk3"}) {
		data := []byte{byte(i)}
		path := strings.concatenate({game, "/", name})
		defer delete(path)
		buf := fixture(i == 2 ? "vm/ui.qvm" : "vm/cgame.qvm", data, data, 0)
		defer delete(buf)
		testing.expect(t, os.write_entire_file(path, buf) == nil)
	}
	errors: engine.Errors
	s: System
	init(&s, &errors, root)
	defer destroy(&s)
	testing.expect(t, write_home(&s, "baseq3/test.cfg", nil) == .None)
	testing.expect(t, write_home(&s, "baseq3/test.txt", nil) == .None)
	testing.expect(t, write_home(&s, "baseq3/z.pk3dir/other", nil) == .None)
	testing.expect(t, add_game(&s, root, "baseq3") == .None)
	testing.expect(t, add_game(&s, root, "baseq3") == .None)
	testing.expect(t, len(s.order) == 5)
	if len(s.order) != 5 { return }
	first, second := s.order[4].pak, s.order[3].pak
	testing.expect(t, s.order[2].name == "pak3")
	old := first.pure
	restart(&s, 123, []i32{first.sum, second.sum})
	testing.expect(t, len(s.order) == 4 && s.order[0].pak == first && s.order[1].pak == second)
	testing.expect(t, old != first.pure && !s.order[3].allowed)
	for name, i in ([]string{"test.cfg","test.txt","other"}) {
		f, ok := open(&s, name)
		testing.expect(t, ok == (i == 0))
		if ok do close(&f)
	}
	f, ok := open(&s, "vm/cgame.qvm")
	testing.expect(t, ok && f.pak == first && first.refs == {.General, .CGame})
	testing.expect(t, foreign_script(&s, "vm/cgame.qvm", "") && !foreign_script(&s, "test.cfg", ""))
	testing.expect(t, foreign_script(&s, "test.cfg", MODULE_MARK))
	if ok {
		defer close(&f)
		data, kind := read(&s, &f)
		defer delete(data)
		testing.expect(t, kind == .None && len(data) == 1 && data[0] == 0)
	}
	names := list(&s, "vm",".QVM")
	defer free_list(names)
	testing.expect(t, len(names) == 1 && names[0] == "cgame.qvm")
	clear_references(&s, {.General})
	testing.expect(t, first.refs == {.CGame})
	set_pure(&s, nil)
	testing.expect(t, len(s.order) == 5 && s.order[1].expanded)
	ui := s.order[2].pak.pure
	cg := second.pure
	total := s.feed ~ ui ~ cg ~ 2
	testing.expect(t, check_client(&s, 5, 4, cg, ui, nil, 0) == .Stale)
	testing.expect(t, check_client(&s, 5, 5, cg, ui, []i32{ui, cg}, total) == .Accept)
	testing.expect(t, check_client(&s, 5, 5, cg, ui, []i32{ui, cg}, total+1) == .Reject)
	testing.expect(t, check_client(&s, 5, 5, cg, ui, []i32{ui, ui}, s.feed ~ 2) == .Reject)
	testing.expect(t, check_client(&s, 5, 5, cg, ui, []i32{0}, s.feed ~ 1) == .Reject)
	testing.expect(t, !needs_pak(&s, "../bad", 0) && !needs_pak(&s, "baseq3/pak0", 0))
	testing.expect(t, needs_pak(&s, "mod/extra", 0) && !needs_pak(&s, "mod/extra", first.sum))
	buf: [64]byte
	testing.expect(t, file_list(&s, "vm",".qvm", buf[:]) == 2)
	testing.expect(t, file_list(&s, "vm",".qvm", buf[:8]) == 0)
	other, found := open(&s, "other")
	testing.expect(t, found)
	if found do close(&other)
}

@(test)
whole_file_lifetime :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("","files-*", context.allocator)
	testing.expect(t, err == nil)
	if err != nil { return }
	defer delete(root)
	defer os.remove_all(root)
	e: engine.Engine
	defer engine.destroy(&e)
	s: System
	init(&s, &e.errors, root)
	defer destroy(&s)
	testing.expect(t, write_home(&s, "baseq3/a.cfg", []byte{1, 2}) == .None)
	testing.expect(t, write_home(&s, "baseq3/b.cfg", nil) == .None)
	testing.expect(t, add_game(&s, root, "baseq3") == .None)
	testing.expect(t, write_home(&s, "mod/test.pk3dir/data", nil) == .None)
	testing.expect(t, write_home(&s, "mod/description.txt", []byte{'M'}) == .None)
	mods: [32]byte
	testing.expect(t, file_list(&s, "$modlist","", mods[:]) == 1 && string(mods[:6]) == "mod\x00M\x00")
	a, found, kind := read_file(&s, &e, "a.cfg")
	testing.expect(t, found && kind == .None && len(a.bytes) == 2)
	testing.expect(t, free_file(&s, &a) == .None)
	testing.expect(t, engine.start(&e, 256) == .None)
	a, found, kind = read_file(&s, &e, "a.cfg")
	testing.expect(t, found && kind == .None)
	b, found_b, kind_b := read_file(&s, &e, "b.cfg")
	testing.expect(t, found_b && kind_b == .None && len(b.bytes) == 0)
	testing.expect(t, free_file(&s, &a) == .None && s.borrows == 1)
	testing.expect(t, free_file(&s, &b) == .None && s.borrows == 0)
	for bank in e.hunk.ends do testing.expect(t, bank.temp == bank.permanent)
}

@(test)
bounded_append :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","append-*",context.allocator)
    if err!=nil { testing.expect(t,false); return }
    defer delete(root)
    defer os.remove_all(root)
    e:engine.Errors
    fs:System
    init(&fs,&e,root)
    defer destroy(&fs)
    for bad in ([]string{"../outside","baseq3/data.pk3","baseq3/test.so"}) {
        testing.expect(t,open_append(&fs,bad)==nil)
    }
    name:="baseq3/nested/out.log"
    path:=strings.concatenate({root,"/",name})
    defer delete(path)
    for i in 0..<3 {
        a:=open_append(&fs,name,i==2)
        testing.expect(t,a!=nil)
        if a==nil do return
        for _ in 0..<100 do testing.expect(t,append_bytes(a,transmute([]byte)string("ab")))
        testing.expect(t,append_bytes(a,transmute([]byte)string("!"),true))
        sync.mutex_lock(&a.mutex)
        testing.expect(t,a.used==0 && !a.flush)
        sync.mutex_unlock(&a.mutex)
        live,read_live:=os.read_entire_file(path,context.allocator)
        defer delete(live)
        testing.expect(t,read_live==nil && len(live)==(i==1 ? 402 : 201))
        testing.expect(t,close_append(a))
        data,read_err:=os.read_entire_file(path,context.allocator)
        defer delete(data)
        testing.expect(t,read_err==nil && len(data)==(i==1 ? 402 : 201) && data[200]=='!')
    }
    a:=open_append(&fs,name)
    testing.expect(t,open_append(&fs,name,exclusive=true)==nil)
    big:=make([]byte,256*1024+1)
    defer delete(big)
    testing.expect(t,!append_bytes(a,big) && !close_append(a) && e.pending==.None)
    testing.expect(t,!remove_home(&fs,"baseq3/../nested/out.log") && os.exists(path))
    testing.expect(t,remove_home(&fs,name) && !os.exists(path) && !remove_home(&fs,name))
}

@(test)
dedicated_profile :: proc(t:^testing.T) {
	root,err := os.make_directory_temp("","profile-*",context.allocator)
	testing.expect(t,err==nil)
	if err!=nil do return
	defer delete(root)
	defer os.remove_all(root)
	errors:engine.Errors
	s:System
	init(&s,&errors,root)
	defer destroy(&s)
	s.dedicated=true
	game:=strings.concatenate({root,"/baseq3"})
	defer delete(game)
	testing.expect(t,os.make_directory(game)==nil)
	for name,i in ([]string{"q3config.cfg","q3config_server.cfg","autoexec.cfg","default.cfg"}) {
		path:=strings.concatenate({game,"/",name,".pk3"})
		defer delete(path)
		data:=[]byte{byte(i)}
		buf:=fixture(name,data,data,0)
		defer delete(buf)
		testing.expect(t,os.write_entire_file(path,buf)==nil)
	}
	testing.expect(t,add_game(&s,root,"baseq3")==.None)
	testing.expect(t,which(&s,"default.cfg")!="")
	for name in ([]string{"q3config.cfg","/Q3CONFIG.CFG","q3config_server.cfg","autoexec.cfg"}) {
		testing.expect(t,which(&s,name)=="")
	}
	testing.expect(t,try_write_home(&s,"baseq3/q3config.cfg",[]byte{42}))
	testing.expect(t,which(&s,"q3config.cfg")==game)
}

when ODIN_OS==.Linux {
	@(test)
	linked_game :: proc(t: ^testing.T) {
		root,err := os.make_directory_temp("","linked-*",context.allocator)
		testing.expect(t,err==nil)
		if err!=nil do return
		defer delete(root)
		defer os.remove_all(root)
		real := strings.concatenate({root,"/real"})
		defer delete(real)
		pak := strings.concatenate({root,"/data"})
		defer delete(pak)
		linked := strings.concatenate({real,"/pak0.pk3"})
		defer delete(linked)
		game := strings.concatenate({root,"/baseq3"})
		defer delete(game)
		buf := fixture("vm/ui.qvm",{1},{1},0)
		defer delete(buf)
		testing.expect(t,os.make_directory(real)==nil && os.write_entire_file(pak,buf)==nil)
		testing.expect(t,os.symlink(pak,linked)==nil && os.symlink(real,game)==nil)
		errors: engine.Errors
		s: System
		init(&s,&errors,"")
		defer destroy(&s)
		testing.expect(t,add_game(&s,root,"baseq3")==.None)
		f,ok := open(&s,"vm/ui.qvm")
		testing.expect(t,ok)
		if ok do close(&f)
	}
}

@(test)
download_install :: proc(t:^testing.T) {
    for bad in ([]string{"file.pk3","../a.pk3","mod/path/a.pk3","baseq3/pak0.pk3","MISSIONPACK/PAK3.PK3","baseq3/a.cfg","mod/file;.pk3","mod/.pk3","a/b c.pk3"}) {
        testing.expect(t,!download_name(bad),bad)
    }
    root,err:=os.make_directory_temp("","pk3-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    s:System
    e:engine.Errors
    init(&s,&e,root)
    defer destroy(&s)
    data:=fixture("file.cfg",[]byte{1},[]byte{1},0)
    defer delete(data)
    crc:[4]byte
    endian.unchecked_put_u32le(crc[:],hash.crc32([]byte{1}))
    sum:=i32(block_checksum(crc[:]))
    install_download :: proc(fs:^System,path:string,data:[]byte,check:i32)->bool {
        d:=begin_download(fs,path,check)
        if d==nil do return false
        if !write_download(d,data) { end_download(d); return false }
        return end_download(d,len(data))
    }
    path:="mod/map.pk3"
    partial:=begin_download(&s,path,sum)
    testing.expect(t,write_download(partial,data[:4]) && !end_download(partial))
    partial=begin_download(&s,path,sum)
    testing.expect(t,write_download(partial,data) && !end_download(partial,len(data)+1))
    testing.expect(t,!install_download(&s,path,data,sum~1))
    testing.expect(t,!install_download(&s,path,data[:len(data)-1],sum))
    testing.expect(t,install_download(&s,path,data,sum))
    testing.expect(t,!install_download(&s,path,data,sum))
    testing.expect(t,add_game(&s,root,"mod")==.None)
    list,readerr:=os.read_all_directory_by_path(strings.concatenate({root,"/mod"},context.temp_allocator),context.allocator)
    defer os.file_info_slice_delete(list,context.allocator)
    testing.expect(t,readerr==nil && len(list)==1)
}

@(test)
filtered_paths :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","fdir-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    s:System
    e:engine.Errors
    init(&s,&e,root)
    defer destroy(&s)
    testing.expect(t,write_home(&s,"baseq3/maps/one/Map.bsp",[]byte{1})==.None)
    testing.expect(t,add_game(&s,root,"baseq3")==.None)
    names:=filtered(&s,"*map*.bsp")
    defer free_list(names)
    testing.expect(t,len(names)==1 && names[0]=="maps/one/Map.bsp")
    s.pure=true
    hidden:=filtered(&s,"*")
    defer free_list(hidden)
    testing.expect(t,len(hidden)==0)
}

@(test)
attached_archive :: proc(t:^testing.T) {
    testing.expect(t,!attached())
    root,err:=os.make_directory_temp("","attached-*",context.allocator)
    if err!=nil { testing.expect(t,false);return }
    defer delete(root)
    defer os.remove_all(root)
    path:=strings.concatenate({root,"/program"})
    defer delete(path)
    plain:=[]byte{1,2,3}
    zip:=fixture("a",plain,plain,0)
    defer delete(zip)
    prefix:=8
    data:=make([]byte,prefix+len(zip)+12)
    defer delete(data)
    copy(data[prefix:],zip)
    end:=data[len(data)-34:]
    dir:=data[prefix+34:len(data)-34]
    endian.unchecked_put_u32le(dir[42:],u32(prefix))
    endian.unchecked_put_u32le(end[16:],u32(prefix+34))
    endian.unchecked_put_u16le(end[20:],12)
    copy(end[22:],transmute([]byte)string("Pakdin01"))
    endian.unchecked_put_u32le(end[30:],hash.crc32(dir))
    for i in 0..<4 {
        b:=data
        if i==1 do b=data[:prefix]
        if i==2 do b=data[:len(data)-1]
        if i==3 do dir[46]='b'
        testing.expect(t,os.write_entire_file(path,b)==nil)
        p:Pak
        ok:=open_pak(&p,path,0,prefix)
        testing.expect(t,ok==(i==0))
        if !ok do continue
        defer close_pak(&p)
        testing.expect(t,len(p.mapping)==len(data))
        member,valid:=extract(&p,p.entries[0])
        defer delete(member)
        testing.expect(t,valid && string(member[:])==string(plain))
    }
}
