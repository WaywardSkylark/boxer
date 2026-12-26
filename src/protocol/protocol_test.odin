// SPDX-License-Identifier: GPL-2.0-or-later
package protocol

import "core:testing"

@(test)
message_bounds :: proc(t: ^testing.T) {
    buf: [4096]u8
    for width in ([?]int{-32,0,33}) {
        m := Message{data=buf[:]}
        testing.expect(t, !write_bits(&m, 0, width))
        testing.expect(t, !write_bits(&m, 7, 3))
    }
    for n in 0..<4 {
        m := Message{data=buf[:n], oob=true}
        testing.expect(t, !write_bits(&m, 123, 32))
        m = Message{data=buf[:n], oob=true}
        _, ok := read_bits(&m, 32)
        testing.expect(t, !ok)
    }
    m := Message{data=buf[:4], oob=true}
    testing.expect(t, write_bits(&m, 0x12345678, 32))
    testing.expect(t, buf[0] == 0x78 && buf[3] == 0x12)
    m = Message{data=buf[:]}
    testing.expect(t, write_string(&m, "a%\xff"))
    out: [3]u8
    r := Message{data=buf[:size(&m)]}
    s, ok := read_string(&r, out[:])
    testing.expect(t, ok && s == "a..")
    r = Message{data=buf[:size(&m)-1]}
    _, ok = read_string(&r, out[:])
    testing.expect(t, !ok)
    // Eight raw bits still require a ninth bit of capacity.
    m = Message{data=buf[:1]}
    testing.expect(t, write_bits(&m, 0, 7))
    testing.expect(t, !write_bits(&m, 0, 1))
    // Reading has no such limit: the last bit can be read, the one after it can't.
    m = Message{data=buf[:1]}
    _, ok = read_bits(&m, 7)
    testing.expect(t, ok)
    _, ok = read_bits(&m, 1)
    testing.expect(t, ok)
    _, ok = read_bits(&m, 1)
    testing.expect(t, !ok)
}

@(test)
delta_bounds :: proc(t: ^testing.T) {
    buf: [2048]u8
    a: Entity
    m := Message{data=buf[:]}
    testing.expect(t, write_entity(&m, &a, &a) && size(&m) == 0)
    write_bits(&m, 2, 2)
    write_bits(&m, 52, 8)
    r := Message{data=buf[:size(&m)]}
    _, ok := read_entity(&r, &a, 1)
    testing.expect(t, !ok)
    m = Message{data=buf[:]}
    write_bits(&m, 49, 8)
    r = Message{data=buf[:size(&m)]}
    _, ok = read_player(&r, nil)
    testing.expect(t, !ok)
    b := Entity{number=55, origin={1.5,-4096,4096},frame=65535}
    player := Player{viewheight=-10, weaponTime=-300, origin={-1,5,12.25}}
    player.powerups[15] = -1
    cmd := Command{serverTime=256,angles={45,99,5},weapon=7}
    m = Message{data=buf[:]}
    testing.expect(t, write_entity(&m,&a,&b))
    testing.expect(t, write_player(&m,nil,&player))
    testing.expect(t, write_command(&m,7,{},cmd))
    for n in 0..=size(&m) {
        r = Message{data=buf[:n]}
        num,_ := read_bits(&r,10)
        e,_ := read_entity(&r,&a,num)
        p,_ := read_player(&r,nil)
        c,success := read_command(&r,7,{})
        testing.expect(t, success == (n == size(&m)))
        if success { testing.expect(t, e == b && p == player && c == cmd) }
    }
}

@(test)
fragment_bounds :: proc(t: ^testing.T) {
    data,storage: [2600]u8
    packet: [MAX_PACKET]u8
    sender := Channel{client=true,challenge=444,outgoing=4}
    receiver := Channel{challenge=444,storage=storage[:]}
    for i in 0..<3 {
        d,status := transmit(&sender,data[:],packet[:])
        for n in 0..<len(d) {
            _,s := receive(&receiver,d[:n])
            testing.expect(t, s == .Rejected)
        }
        for j in ([?]int{6,10,13}) {
            d[j] ~= 1
            _,s := receive(&receiver,d)
            testing.expect(t, s == .Rejected)
            d[j] ~= 1
        }
        result,s := receive(&receiver,d)
        testing.expect(t, s == status && (s == .Complete) == (i == 2))
        if i == 2 { testing.expect(t, len(result) == len(data) && receiver.dropped == 3) }
        _,s = receive(&receiver,d)
        testing.expect(t, s == .Rejected)
    }
}

@(test)
adaptive_bounds :: proc(t: ^testing.T) {
    h: Adaptive
    data,encoded,output: [2048]u8
    for &b,i in data[:256] { b = u8(i) }
    stream,ok := compress(&h,data[:],encoded[:])
    testing.expect(t, ok)
    if !ok { return }
    result,valid := decompress(&h,stream,output[:])
    testing.expect(t, valid && len(result) == len(data) && output == data)
    _,valid = decompress(&h,stream,output[:2047])
    testing.expect(t, !valid)
    for n in 1..<len(stream) {
        _,valid = decompress(&h,stream[:n],output[:])
        testing.expect(t, !valid)
    }
    _,ok = compress(&h,data[:256],encoded[:])
    testing.expect(t, !ok)
}

@(test)
message_values :: proc(t: ^testing.T) {
    data: [512]u8
    m := Message{data=data[:]}
    write_bits(&m, 255, 8)
    write_float(&m, -3.25)
    write_angle(&m, 270, true)
    write_bits(&m, -32768, -16)
    write_string(&m, "one\ntwo")
    r := Message{data=data[:size(&m)]}
    b,valid := peek_byte(&r)
    testing.expect(t, valid && b == 255 && r.bit == 0)
    v,_ := read_bits(&r,8)
    x,_ := read_float(&r)
    angle,_ := read_angle16(&r)
    signed,_ := read_bits(&r,-16)
    testing.expect(t, v == 255 && x == -3.25 && angle == -90 && signed == -32768)
    buf: [8]u8
    line,ok := read_string(&r,buf[:],true)
    testing.expect(t, ok && line == "one")
    rest,success := read_string(&r,buf[:])
    testing.expect(t, success && rest == "two" && r.bit == m.bit)
    testing.expect(t, hash_key("a%\xff",3) == hash_key("a..extra",3))
}

@(test)
legacy_fragments :: proc(t:^testing.T) {
    storage:[MAX_MESSAGE]byte
    tx:=Channel{legacy=true,client=true,qport=44,outgoing=1}
    rx:=Channel{legacy=true,storage=storage[:]}
    packet:[MAX_PACKET]byte
    payload:[FRAGMENT]byte
    payload[19]=42
    legacy_message(payload[:],12,393,"print %")
    part,more:=transmit(&tx,payload[:],packet[:])
    testing.expect(t,more==.More && len(part)==FRAGMENT+10)
    _,pending:=receive(&rx,part)
    testing.expect(t,pending==.More)
    tail,last:=transmit(&tx,payload[:],packet[:])
    testing.expect(t,last==.Complete && len(tail)==10)
    data,ok:=receive(&rx,tail)
    testing.expect(t,ok==.Complete && len(data)==FRAGMENT)
    legacy_message(data,12,393,"print %")
    testing.expect(t,data[19]==42)
}

@(test)
changed_fields :: proc(t:^testing.T) {
    a,b:Entity
    b.pos.trTime=45
    counts:[256]int
    count_changes(&a,&b,&counts)
    count_changes(&b,&b,&counts)
    testing.expect(t,counts[0]==1)
}
