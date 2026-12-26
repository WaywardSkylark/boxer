// SPDX-License-Identifier: GPL-2.0-or-later
package network

import "core:fmt"
import ip "core:net"
import "core:strings"
import "../protocol"
import "../console"

Bucket :: struct { last, burst: int }
Source :: struct { address: ip.Address, bucket: Bucket }
Limits :: struct {
    sources: [16384]Source,
    outbound, bad_password: Bucket,
}

allow :: proc(b: ^Bucket, now, period: int) -> bool {
    interval := now-b.last
    expired := interval/period
    if expired > b.burst || interval < 0 {
        b^ = {now,0}
    } else {
        b.burst -= expired
        b.last = now - interval%period
    }
    if b.burst >= 10 do return false
    b.burst += 1
    return true
}

// Ports share a bucket. An expired slot may precede a live match in a probe chain.
admit :: proc(l: ^Limits, from: Address, now: int) -> bool {
    if from.address == nil do return true
    hash: u32
    switch a in from.address {
    case ip.IP4_Address: for b in a do hash = hash*16777619 ~ u32(b)
    case ip.IP6_Address: for w in a do hash = hash*16777619 ~ u32(w)
    }
    free: ^Source
    for i in 0..<len(l.sources) {
        slot := &l.sources[(int(hash)+i)%len(l.sources)]
        if slot.address == from.address do return allow(&slot.bucket,now,1000)
        if slot.address == nil { free = slot; break }
        age := now-slot.bucket.last
        if free == nil && (age < 0 || age > 1000*slot.bucket.burst) do free = slot
    }
    if free == nil do return false
    free^ = {from.address,{now,1}}
    return true
}

Kind :: enum { Invalid, Info, Status, Challenge, Connect, Rcon }
Request :: struct {
    kind: Kind,
    value, extra: string,
    authorized: bool,
}
Scratch :: struct {
    tree: protocol.Adaptive,
    text: [protocol.MAX_MESSAGE]byte,
}

connectionless :: proc(data: []byte) -> bool {
    return len(data) >= 4 && string(data[:4]) == "\xff\xff\xff\xff"
}

// Strings in the result borrow scratch. Only the three discovery queries share outbound capacity.
parse_query :: proc(l: ^Limits, s: ^Scratch, from: Address, now: int, data: []byte, password: string) -> Request {
    if !connectionless(data) || len(data) <= 4 || len(data) > protocol.MAX_MESSAGE { return {} }
    n := 0
    if len(data) >= 12 && string(data[4:12]) == "connect " {
        suffix,ok := protocol.decompress(&s.tree,data[12:],s.text[8:])
        if !ok || len(suffix) == 0 do return {}
        copy(s.text[:8],data[4:12])
        n = 8+len(suffix)
    } else {
        n = copy(s.text[:],data[4:])
    }
    for &b,i in s.text[:n] {
        if b == 0 || b == '\n' { n = i; break }
        if b > 127 || b == '%' do b = '.'
    }
    if n > 1023 do return {}
    text := string(s.text[:n])
    argv: [4]string
    args := console.tokenize(text,argv[:])
    if len(args) == 0 do return {}
    cmd := args[0]
    r := Request{value=argv[1],extra=argv[2]}
    if console.same(cmd,"getinfo") { r.kind = .Info }
    else if console.same(cmd,"getstatus") { r.kind = .Status }
    else if console.same(cmd,"getchallenge") { r.kind = .Challenge }
    else if cmd == "connect" && len(args) == 2 { r.kind = .Connect }
    else if console.same(cmd,"rcon") {
        if !admit(l,from,now) do return {}
        r.kind = .Rcon
        r.authorized = password != "" && password == r.value
        r.extra = ""
        if !r.authorized && !allow(&l.bad_password,now,1000) do return {}
        if r.authorized {
            rest := strings.trim_space(text[len(cmd):])
            i := strings.index_byte(rest,' ')
            r.extra = i >= 0 ? strings.trim_space(rest[i:]) : ""
        }
        r.value = ""
        return r
    } else { return {} }
    if r.kind == .Connect do return r
    if !admit(l,from,now) || !allow(&l.outbound,now,100) do return {}
    if (r.kind == .Info || r.kind == .Status) && len(r.value) > 128 do return {}
    return r
}

packet :: proc(buf: []byte, text: string) -> []byte {
    if len(text)+4 > min(len(buf),protocol.MAX_MESSAGE) do return nil
    for &b in buf[:4] do b = 255
    copy(buf[4:],text)
    return buf[:4+len(text)]
}

Info :: struct {
    legacy:bool,
    game, hostname, map_name, mod, voip: string,
    clients, humans, capacity, gametype, pure, needpass, min_ping, max_ping: int,
}

safe :: proc(value: string) -> bool {
    for i in 0..<len(value) {
        if value[i] < 32 || value[i] == '\\' || value[i] == ';' || value[i] == '"' do return false
    }
    return true
}

// Info_SetValueForKey prepends new keys.
set_key :: proc(buf: []byte, n: ^int, key, value: string) {
    size := len(key)+len(value)+2
    if len(value) == 0 || !safe(value) || size+n^ >= len(buf) do return
    copy(buf[size:],buf[:n^])
    buf[0] = '\\'
    copy(buf[1:],key)
    buf[1+len(key)] = '\\'
    copy(buf[2+len(key):],value)
    n^ += size
}

info_reply :: proc(out: []byte, info: Info, challenge: string) -> []byte {
    buf: [1024]byte
    num: [32]byte
    n := 0
    set_key(buf[:],&n,"challenge",challenge)
    set_key(buf[:],&n,"gamename",info.game)
    set_key(buf[:],&n,"protocol",info.legacy ? "68" : "71")
    set_key(buf[:],&n,"hostname",info.hostname)
    set_key(buf[:],&n,"mapname",info.map_name)
    set_key(buf[:],&n,"clients",fmt.bprint(num[:],info.clients))
    set_key(buf[:],&n,"g_humanplayers",fmt.bprint(num[:],info.humans))
    set_key(buf[:],&n,"sv_maxclients",fmt.bprint(num[:],info.capacity))
    set_key(buf[:],&n,"gametype",fmt.bprint(num[:],info.gametype))
    set_key(buf[:],&n,"pure",fmt.bprint(num[:],info.pure))
    set_key(buf[:],&n,"g_needpass",fmt.bprint(num[:],info.needpass))
    set_key(buf[:],&n,"voip",info.voip)
    if info.min_ping != 0 do set_key(buf[:],&n,"minPing",fmt.bprint(num[:],info.min_ping))
    if info.max_ping != 0 do set_key(buf[:],&n,"maxPing",fmt.bprint(num[:],info.max_ping))
    set_key(buf[:],&n,"game",info.mod)
    text: [1100]byte
    return packet(out,fmt.bprintf(text[:],"infoResponse\n%s",string(buf[:n])))
}

Player :: struct { score, ping: i32, name: string }
status_reply :: proc(out: []byte, info, challenge: string, players: []Player) -> []byte {
    buf: [1024]byte
    n := copy(buf[:1023],info)
    set_key(buf[:],&n,"challenge",challenge)
    text: [1100]byte
    header := packet(out,fmt.bprintf(text[:],"statusResponse\n%s\n",string(buf[:n])))
    if header == nil do return nil
    pos := len(header)
    for p in players {
        line := fmt.bprintf(text[:],"%d %d \"%s\"\n",p.score,p.ping,p.name)
        if pos+len(line) > min(len(out),protocol.MAX_MESSAGE) do break
        pos += copy(out[pos:],line)
    }
    return out[:pos]
}

challenge_reply :: proc(out: []byte, challenge, echo: i32, version:=71) -> []byte {
    buf: [96]byte
    return packet(out,fmt.bprintf(buf[:],"challengeResponse %d %d %d",challenge,echo,version))
}

connect_reply :: proc(out: []byte, challenge: i32) -> []byte {
    buf: [64]byte
    return packet(out,fmt.bprintf(buf[:],"connectResponse %d",challenge))
}

print_reply :: proc(out: []byte, msg: string) -> []byte {
    buf: [1024]byte
    return packet(out,fmt.bprintf(buf[:],"print\n%s",msg))
}
