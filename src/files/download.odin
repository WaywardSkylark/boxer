// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:os"
import "core:strings"
import "core:strconv"

DOWNLOAD_LIMIT :: 512<<20

// One game directory and a literal archive name. The name must also fit
// in a reliable command and an HTTP request without quoting.
download_name :: proc(path:string)->bool {
    if !safe_path(path) || !suffix(path,".pk3") do return false
    slash:=strings.index_byte(path,'/')
    if slash<=0 || slash>=len(path)-5 || strings.last_index_byte(path,'/')!=slash do return false
    for b in transmute([]byte)path {
        if (b>='0' && b<='9') || (b>='a' && b<='z') || (b>='A' && b<='Z') do continue
        if b!='.' && b!='-' && b!='_' && b!='/' && b!='+' do return false
    }
    return !stock_pak(path[:len(path)-4])
}

stock_pak :: proc(name:string)->bool {
    for base,i in ([]string{"baseq3/pak","missionpack/pak"}) {
        if len(name)==len(base)+1 && same(name[:len(base)],base) {
            n:=name[len(base)]
            if n>='0' && n<=(i==0 ? '8' : '3') do return true
        }
    }
    return false
}

// The names and checksums are parallel, space-separated lists.
next_reference :: proc(names,sums:^string)->(name:string,sum:i32,ok:bool) {
    a:=strings.trim_space(names^)
    b:=strings.trim_space(sums^)
    if a=="" || b=="" do return
    i,j:=strings.index_byte(a,' '),strings.index_byte(b,' ')
    if i<0 do i=len(a)
    if j<0 do j=len(b)
    names^,sums^=a[i:],b[j:]
    v,valid:=strconv.parse_int(b[:j],10)
    if !valid || v<int(min(i32)) || v>int(max(i32)) do return
    return a[:i],i32(v),true
}

// Only serve the already-open archive corresponding to the exact advertised
// name and checksum. A request never opens a path supplied by a client.
download_source :: proc(fs:^System,path,listed,checksums:string)->(pak:^Pak,size:int) {
    if !download_name(path) do return
    names,sums:=listed,checksums
    for {
        name,sum,ok:=next_reference(&names,&sums)
        if !ok do return
        if !same(name,path[:len(path)-4]) do continue
        slash:=strings.index_byte(name,'/')
        for m in fs.order {
            if m.pak==nil || m.pak.mapping!=nil || !same(m.game,name[:slash]) || !same(m.name,name[slash+1:]) || m.pak.sum!=sum do continue
            n,err:=os.file_size(m.pak.file)
            if err==nil && n>0 && n<=DOWNLOAD_LIMIT do return m.pak,int(n)
        }
        return
    }
}

verify_download :: proc(path:string,sum:i32)->bool {
    p:Pak
    if !open_pak(&p,path,0) do return false
    defer close_pak(&p)
    return p.sum==sum
}

Download :: struct {
    target:Download_Target,
    file:Append_File,
    temp:string,
    sum:i32,
    written:int,
}

begin_download :: proc(fs:^System,path:string,sum:i32)->^Download {
    if fs.home=="" || !download_name(path) do return nil
    d:=new(Download)
    d.sum=sum
    if !begin_target(d,fs.home,path) { free(d); return nil }
    return d
}

write_download :: proc(d:^Download,data:[]byte)->bool {
    if d==nil || len(data)>DOWNLOAD_LIMIT-d.written || !write_block(d.file,data,false) do return false
    d.written+=len(data)
    return true
}

// Passing zero cancels. No final name exists until the exact byte count
// and the package checksum have both been checked.
end_download :: proc(d:^Download,expected:=0)->bool {
    if d==nil do return false
    defer free(d)
    defer delete(d.temp)
    valid:=close_writer(d.file) && expected>0 && d.written==expected && verify_download(d.temp,d.sum)
    return end_target(d,valid)
}
