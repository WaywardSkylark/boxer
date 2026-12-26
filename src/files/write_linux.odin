// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:strings"
import l "core:sys/linux"

// Resolve one component at a time relative to an already-open directory.
// Never truncate a user-supplied inode, even if the final name is a hard link.
replace_home :: proc(home, path: string, data: []byte, download_sum:^i32=nil) -> bool {
	dir,rest,ok_dir := parent(home,path)
	if !ok_dir { return false }
	defer l.close(dir)
	name := strings.clone_to_cstring(rest)
	defer delete(name)
	info: l.Stat
	stat := l.fstatat(dir, name, &info, {.SYMLINK_NOFOLLOW})
	if stat == .NONE {
		if download_sum!=nil do return false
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
	if download_sum!=nil {
        sibling:=strings.concatenate({home,"/",path[:len(path)-len(rest)],tmp})
        defer delete(sibling)
        if !verify_download(sibling,download_sum^) do return false
        ok=l.renameat2(dir,temp,dir,name,{.NOREPLACE})==.NONE
    } else {
        ok = l.renameat(dir, temp, dir, name) == .NONE
    }
	return ok
}

parent :: proc(home,path:string)->(result:l.Fd,rest:string,ok:bool) {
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
		made := l.mkdirat(dir, part, {.IRUSR, .IWUSR, .IXUSR})
		if made != .NONE && made != .EEXIST { return 0,"",false }
		child, e := l.openat(dir, part, flags)
		if e != .NONE { return 0,"",false }
		l.close(dir)
		dir = child
		rest = rest[slash+1:]
	}
	return dir,rest,true
}

Append_File :: l.Fd
append_file :: proc(home,path:string)->(Append_File,bool) {
    dir,rest,ok:=parent(home,path)
    if !ok do return 0,false
    defer l.close(dir)
    name:=strings.clone_to_cstring(rest)
    defer delete(name)
    info:l.Stat
    status:=l.fstatat(dir,name,&info,{.SYMLINK_NOFOLLOW})
    if status!=.ENOENT && (status!=.NONE || info.mode & l.S_IFMT!=l.S_IFREG || info.nlink!=1) do return 0,false
    f,err:=l.openat(dir,name,{.WRONLY,.APPEND,.CREAT,.NOFOLLOW,.NONBLOCK,.CLOEXEC},{.IRUSR,.IWUSR})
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
