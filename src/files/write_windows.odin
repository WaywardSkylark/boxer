// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:os"
import "core:strings"
import w "core:sys/windows"

// Hold a folder without delete sharing, so it cannot be moved or replaced.
// Sharing is only enforced for handles with some data access, and the final
// rename needs write sharing. Inspect the handle itself, never the target of
// a junction.
hold :: proc(path: string) -> (h: w.HANDLE, ok: bool) {
	wide := w.utf8_to_utf16(path, context.allocator)
	defer delete(wide)
	if len(wide) == 0 { return nil, false }
	h = w.CreateFileW(w.wstring(raw_data(wide)), w.FILE_LIST_DIRECTORY,
	                  w.FILE_SHARE_READ | w.FILE_SHARE_WRITE, nil, w.OPEN_EXISTING,
	                  w.FILE_FLAG_OPEN_REPARSE_POINT | w.FILE_FLAG_BACKUP_SEMANTICS, nil)
	if h == w.INVALID_HANDLE_VALUE { return nil, false }
	info: w.BY_HANDLE_FILE_INFORMATION
	if !w.GetFileInformationByHandle(h, &info) ||
	   info.dwFileAttributes & w.FILE_ATTRIBUTE_REPARSE_POINT != 0 ||
	   info.dwFileAttributes & w.FILE_ATTRIBUTE_DIRECTORY == 0 {
		w.CloseHandle(h)
		return nil, false
	}
	return h, true
}

release :: proc(h: w.HANDLE) {
	w.CloseHandle(h)
}

// Every ancestor stays held until the replacement completes.
replace_home :: proc(home, path: string, data: []byte) -> bool {
	h, held := hold(home)
	if !held { return false }
	defer release(h)
	if slash := strings.index_byte(path, '/'); slash >= 0 {
		child := strings.join([]string{home, path[:slash]},"\\")
		defer delete(child)
		_ = os.make_directory(child)
		return replace_home(child, path[slash+1:], data)
	}
	name := strings.join([]string{home, path},"\\")
	defer delete(name)
	dest := w.utf8_to_utf16(name, context.allocator)
	defer delete(dest)
	if len(dest) == 0 { return false }
	attr := w.GetFileAttributesW(w.wstring(raw_data(dest)))
	if attr != w.INVALID_FILE_ATTRIBUTES && attr & w.FILE_ATTRIBUTE_REPARSE_POINT != 0 { return false }
	leaf := save_sibling()
	defer delete(leaf)
	tmp := strings.join([]string{home, leaf},"\\")
	defer delete(tmp)
	f, err := os.open(tmp, {.Write, .Create, .Excl})
	if err != nil { return false }
	n, write_err := os.write(f, data)
	closed := os.close(f)
	if write_err != nil || n != len(data) || closed != nil || os.rename(tmp, name) != nil {
		_ = os.remove(tmp)
		return false
	}
	return true
}

Append_File :: w.HANDLE
append_file :: proc(home,path:string,exclusive:bool)->(Append_File,bool) {
    h,held:=hold(home)
    if !held do return nil,false
    defer release(h)
    if slash:=strings.index_byte(path,'/'); slash>=0 {
        child:=strings.join([]string{home,path[:slash]},"\\")
        defer delete(child)
        _=os.make_directory(child)
        return append_file(child,path[slash+1:],exclusive)
    }
    name:=strings.join([]string{home,path},"\\")
    defer delete(name)
    dest:=w.utf8_to_utf16(name,context.allocator)
    defer delete(dest)
    if len(dest)==0 do return nil,false
    f:=w.CreateFileW(w.wstring(raw_data(dest)),w.GENERIC_WRITE|w.FILE_READ_ATTRIBUTES,
        w.FILE_SHARE_READ,nil,w.CREATE_NEW if exclusive else w.OPEN_ALWAYS,w.FILE_FLAG_OPEN_REPARSE_POINT,nil)
    if f==w.INVALID_HANDLE_VALUE do return nil,false
    info:w.BY_HANDLE_FILE_INFORMATION
    if !w.GetFileInformationByHandle(f,&info) || info.nNumberOfLinks!=1 ||
       info.dwFileAttributes & (w.FILE_ATTRIBUTE_DIRECTORY|w.FILE_ATTRIBUTE_REPARSE_POINT)!=0 ||
       !w.SetFilePointerEx(f,0,nil,w.FILE_END) {
        w.CloseHandle(f)
        return nil,false
    }
    return f,true
}
write_block :: proc(f:Append_File,data:[]byte,flush:bool)->bool {
    written:w.DWORD
    return bool(w.WriteFile(f,raw_data(data),u32(len(data)),&written,nil)) && int(written)==len(data) &&
           (!flush || bool(w.FlushFileBuffers(f)))
}
close_writer :: proc(f:Append_File)->bool { return bool(w.CloseHandle(f)) }

Download_Target :: struct {
    root,dir:w.HANDLE,
    dest:[]u16,
}
begin_target :: proc(d:^Download,home,path:string)->(ok:bool) {
    root,held:=hold(home)
    if !held do return false
    defer if !ok do release(root)
    slash:=strings.index_byte(path,'/')
    child:=strings.concatenate({home,"\\",path[:slash]})
    defer delete(child)
    _=os.make_directory(child)
    dir,locked:=hold(child)
    if !locked do return false
    defer if !ok do release(dir)
    name:=strings.concatenate({child,"\\",path[slash+1:]})
    defer delete(name)
    dest:=w.utf8_to_utf16(name,context.allocator)
    defer if !ok do delete(dest)
    if len(dest)==0 || w.GetFileAttributesW(w.wstring(raw_data(dest)))!=w.INVALID_FILE_ATTRIBUTES do return false
    leaf:=save_sibling()
    defer delete(leaf)
    temp:=strings.concatenate({child,"\\",leaf})
    defer if !ok do delete(temp)
    wide:=w.utf8_to_utf16(temp,context.allocator)
    defer delete(wide)
    if len(wide)==0 do return false
    f:=w.CreateFileW(w.wstring(raw_data(wide)),w.GENERIC_WRITE,0,nil,w.CREATE_NEW,w.FILE_ATTRIBUTE_NORMAL,nil)
    if f==w.INVALID_HANDLE_VALUE do return false
    d.target,d.file,d.temp=Download_Target{root,dir,dest},f,temp
    return true
}

end_target :: proc(d:^Download,publish:bool)->bool {
    t:=d.target
    defer release(t.root)
    defer release(t.dir)
    defer delete(t.dest)
    if publish {
        src:=w.utf8_to_utf16(d.temp,context.allocator)
        defer delete(src)
        if len(src)>0 && w.MoveFileExW(w.wstring(raw_data(src)),w.wstring(raw_data(t.dest)),0) do return true
    }
    os.remove(d.temp)
    return false
}

@(private)
remove_regular :: proc(home,path:string)->bool {
    root,ok:=hold(home)
    if !ok do return false
    defer release(root)
    if slash:=strings.index_byte(path,'/'); slash>=0 {
        child:=strings.join([]string{home,path[:slash]},"\\")
        defer delete(child)
        return remove_regular(child,path[slash+1:])
    }
    name:=strings.join([]string{home,path},"\\")
    defer delete(name)
    wide:=w.utf8_to_utf16(name,context.allocator)
    defer delete(wide)
    if len(wide)==0 do return false
    leaf:=w.wstring(raw_data(wide))
    f:=w.CreateFileW(leaf,w.FILE_READ_ATTRIBUTES,w.FILE_SHARE_READ|w.FILE_SHARE_DELETE,nil,w.OPEN_EXISTING,w.FILE_FLAG_OPEN_REPARSE_POINT,nil)
    if f==w.INVALID_HANDLE_VALUE do return false
    defer w.CloseHandle(f)
    info:w.BY_HANDLE_FILE_INFORMATION
    if !w.GetFileInformationByHandle(f,&info) || info.nNumberOfLinks!=1 ||
       info.dwFileAttributes & (w.FILE_ATTRIBUTE_DIRECTORY|w.FILE_ATTRIBUTE_REPARSE_POINT)!=0 { return false }
    return bool(w.DeleteFileW(leaf))
}
