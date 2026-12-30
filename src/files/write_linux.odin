// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:strings"
import l "core:sys/linux"

// Resolve one component at a time relative to an already-open directory.
// Never truncate a user-supplied inode, even if the final name is a hard link.
replace_home :: proc(home, path: string, data: []byte) -> bool {
	dir,rest,ok_dir := parent(home,path)
	if !ok_dir { return false }
	defer l.close(dir)
	name := strings.clone_to_cstring(rest)
	defer delete(name)
	info: l.Stat
	stat := l.fstatat(dir, name, &info, {.SYMLINK_NOFOLLOW})
	if stat == .NONE {
		if info.mode & l.S_IFMT != l.S_IFREG { return false }
	} else if stat != .ENOENT { return false }
	tmp := save_sibling()
	defer delete(tmp)
	temp := strings.clone_to_cstring(tmp)
	defer delete(temp)
	f, e := l.openat(dir, temp, {.WRONLY, .CREAT, .EXCL, .NOFOLLOW, .CLOEXEC}, {.IRUSR, .IWUSR})
	if e != .NONE { return false }
	ok := false
	defer if !ok do l.unlinkat(dir, temp, {})
	n := 0
	for n < len(data) {
		written, write_err := l.write(f, data[n:])
		if write_err != .NONE || written <= 0 { break }
		n += written
	}
	if l.close(f) != .NONE || n != len(data) { return false }
	ok = l.renameat(dir, temp, dir, name) == .NONE
	return ok
}

parent :: proc(home,path:string,create:=true)->(result:l.Fd,rest:string,ok:bool) {
	root := strings.clone_to_cstring(home)
	defer delete(root)
	flags := l.Open_Flags{.DIRECTORY, .NOFOLLOW, .CLOEXEC}
	dir, err := l.open(root, flags)
	if err != .NONE { return 0,"",false }
	defer if !ok do l.close(dir)
	rest = path
	for {
		slash := strings.index_byte(rest, '/')
		if slash < 0 { break }
		part := strings.clone_to_cstring(rest[:slash])
		defer delete(part)
		if create {
			made := l.mkdirat(dir, part, {.IRUSR, .IWUSR, .IXUSR})
			if made != .NONE && made != .EEXIST { return 0,"",false }
		}
		child, e := l.openat(dir, part, flags)
		if e != .NONE { return 0,"",false }
		l.close(dir)
		dir = child
		rest = rest[slash+1:]
	}
	return dir,rest,true
}

Append_File :: l.Fd
append_file :: proc(home,path:string,exclusive:bool)->(Append_File,bool) {
    dir,rest,ok:=parent(home,path)
    if !ok do return 0,false
    defer l.close(dir)
    name:=strings.clone_to_cstring(rest)
    defer delete(name)
    info:l.Stat
    status:=l.fstatat(dir,name,&info,{.SYMLINK_NOFOLLOW})
    if status!=.ENOENT && (status!=.NONE || info.mode & l.S_IFMT!=l.S_IFREG || info.nlink!=1) do return 0,false
    flags:=l.Open_Flags{.WRONLY,.APPEND,.CREAT,.NOFOLLOW,.NONBLOCK,.CLOEXEC}
    if exclusive do flags+={.EXCL}
    f,err:=l.openat(dir,name,flags,{.IRUSR,.IWUSR})
    if err!=.NONE do return 0,false
    if l.fstat(f,&info)!=.NONE || info.mode & l.S_IFMT!=l.S_IFREG || info.nlink!=1 {
        l.close(f)
        return 0,false
    }
    return f,true
}
write_block :: proc(f:Append_File,data:[]byte,flush:bool)->bool {
    for n:=0;n<len(data); {
        size,err:=l.write(f,data[n:])
        if err==.EINTR do continue
        if err!=.NONE || size<=0 do return false
        n+=size
    }
    return !flush || l.fsync(f)==.NONE
}
close_writer :: proc(f:Append_File)->bool { return l.close(f)==.NONE }

Download_Target :: struct {
    dir:l.Fd,
    tmp,dest:cstring,
}
begin_target :: proc(d:^Download,home,path:string)->(ok:bool) {
    dir,name,valid:=parent(home,path)
    if !valid do return false
    defer if !ok do l.close(dir)
    tmp:=save_sibling()
    defer delete(tmp)
    target:=Download_Target{dir,strings.clone_to_cstring(tmp),strings.clone_to_cstring(name)}
    defer if !ok { delete(target.tmp); delete(target.dest) }
    info:l.Stat
    if l.fstatat(dir,target.dest,&info,{.SYMLINK_NOFOLLOW})!=.ENOENT do return false
    f,e:=l.openat(dir,target.tmp,{.WRONLY,.CREAT,.EXCL,.NOFOLLOW,.CLOEXEC},{.IRUSR,.IWUSR})
    if e!=.NONE do return false
    d.target,d.file=target,f
    d.temp=strings.concatenate({home,"/",path[:len(path)-len(name)],tmp})
    return true
}

end_target :: proc(d:^Download,publish:bool)->bool {
    t:=d.target
    defer l.close(t.dir)
    defer delete(t.tmp)
    defer delete(t.dest)
    if publish && l.renameat2(t.dir,t.tmp,t.dir,t.dest,{.NOREPLACE})==.NONE do return true
    l.unlinkat(t.dir,t.tmp,{})
    return false
}

@(private)
remove_regular :: proc(home,path:string)->bool {
    dir,rest,ok:=parent(home,path,false)
    if !ok do return false
    defer l.close(dir)
    name:=strings.clone_to_cstring(rest)
    defer delete(name)
    info:l.Stat
    if l.fstatat(dir,name,&info,{.SYMLINK_NOFOLLOW})!=.NONE || info.mode & l.S_IFMT!=l.S_IFREG || info.nlink!=1 { return false }
    return l.unlinkat(dir,name,{})==.NONE
}
