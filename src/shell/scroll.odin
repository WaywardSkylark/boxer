// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package shell

import "core:strings"

Cell :: struct { glyph, color: byte }
Scroll :: struct {
    text: [32768]Cell,
    width, rows, current, display, x: int,
    times: [17]i32,
}

// Logical row numbers increase across ring wraps. Returned slices are
// borrowed until the next print or width change.
line :: proc(b:^Scroll, row:int) -> []Cell {
    if row<0 || row>b.current || row<=b.current-b.rows do return nil
    start := row%b.rows*b.width
    return b.text[start:start+b.width]
}

clear :: proc(b:^Scroll) {
    for &cell in b.text do cell={' ',7}
    b.display=b.current
}

resize :: proc(b:^Scroll,columns:int) {
    width := clamp(columns,1,len(b.text))
    if width==b.width do return
    old := b^
    b.width,b.rows=width,len(b.text)/width
    b.current=b.rows-1
    b.times={}
    clear(b)
    // The original retains the left edge of each physical line.
    for i in 0..<min(b.rows,old.rows) {
        copy(line(b,b.current-i),line(&old,old.current-i))
    }
    b.x=min(old.x,width-1)
}

feed :: proc(b:^Scroll,time:i32) {
    b.times[b.current%len(b.times)]=time
    b.x=0
    if b.display==b.current do b.display+=1
    b.current+=1
    for &cell in line(b,b.current) do cell={' ',7}
}

print_text :: proc(b:^Scroll,text:string,now:i32) {
    if b.width==0 do resize(b,78)
    skip := strings.has_prefix(text,"[skipnotify]")
    src := text
    if skip do src=src[12:]
    color:byte=7
    for len(src)>0 && src[0]!=0 {
        ch := src[0]
        if ch=='^' && len(src)>1 {
            v := src[1]
            if ('0'<=v && v<='9') || ('A'<=v && v<='Z') || ('a'<=v && v<='z') {
                color=v&7
                src=src[2:]
                continue
            }
        }
        count:=0
        for count<min(len(src),b.width) && src[count]>' ' && src[count]<128 do count+=1
        if count!=b.width && b.x+count>=b.width do feed(b,skip ? 0 : now)
        src=src[1:]
        switch ch {
        case '\n': feed(b,skip ? 0 : now)
        case '\r': b.x=0
        case:
            line(b,b.current)[b.x]={ch,color}
            b.x+=1
            if b.x>=b.width do feed(b,skip ? 0 : now)
        }
    }
    if skip {
        b.times[(b.current+len(b.times)-1)%len(b.times)]=0
    } else {
        b.times[b.current%len(b.times)]=now
    }
}

scroll :: proc(b:^Scroll,amount:int) {
    b.display=clamp(b.display+amount,b.current-b.rows+1,b.current)
}

notify_rows :: proc(b:^Scroll,now:i32,count:int,seconds:f32,out:[]int) -> []int {
    n:=0
    for i in max(0,b.current-min(count,len(b.times)-1),b.current-b.rows+1)..=b.current {
        time:=b.times[i%len(b.times)]
        if time==0 || f32(now-time)>seconds*1000 do continue
        if n==len(out) do break
        out[n]=i
        n+=1
    }
    return out[:n]
}
