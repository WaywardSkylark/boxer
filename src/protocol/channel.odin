// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package protocol

MAX_MESSAGE :: 16384
MAX_PACKET :: 1400
FRAGMENT :: 1300

// Initialize outgoing to 1. The receiver owns storage for partial messages.
// Use distinct slices for storage, outgoing payload and datagram.
Channel :: struct {
    client,legacy: bool,
    qport: u16,
    challenge: i32,
    outgoing, incoming: i32,
    dropped: i32,
    sent: int,
    storage: []u8,
    partial_sequence: i32,
    received: int,
}

Status :: enum {Rejected, More, Complete}

// Repeat with the same payload until Complete, including for a final empty fragment.
transmit :: proc(c: ^Channel, payload, packet: []u8) -> ([]u8, Status) {
    if len(payload) > MAX_MESSAGE || c.sent < 0 || c.sent > len(payload) ||
       c.sent%FRAGMENT != 0 || c.outgoing <= 0 { return nil, .Rejected }
    seq := c.outgoing
    fragmented := len(payload) >= FRAGMENT
    m := Message{data=packet, oob=true}
    write_bits(&m, fragmented ? seq | (-2147483648) : seq, 32)
    if c.client { write_bits(&m, i32(c.qport), 16) }
    if !c.legacy do write_bits(&m, c.challenge ~ (seq*c.challenge), 32)
    n := min(FRAGMENT, len(payload)-c.sent)
    if fragmented {
        write_bits(&m, i32(c.sent), 16)
        write_bits(&m, i32(n), 16)
    }
    header := size(&m)
    if m.failed || len(packet)-header < n { return nil, .Rejected }
    copy(packet[header:], payload[c.sent:c.sent+n])
    result := packet[:header+n]
    if n == FRAGMENT {
        c.sent += n
        return result, .More
    }
    c.sent = 0
    c.outgoing += 1
    return result, .Complete
}

// Complete returns just the payload, borrowing packet or storage until reused.
receive :: proc(c: ^Channel, packet: []u8) -> ([]u8, Status) {
    if len(packet) > MAX_PACKET { return nil, .Rejected }
    m := Message{data=packet, oob=true}
    raw := get(&m, 32)
    seq := raw & 0x7fffffff
    if !c.client { get(&m, 16) }
    if !c.legacy && get(&m,32)!=c.challenge ~ (seq*c.challenge) do return nil,.Rejected
    if m.failed || seq <= c.incoming {
        return nil, .Rejected
    }
    payload := packet[size(&m):]
    if raw >= 0 && len(payload) >= FRAGMENT { return nil, .Rejected }
    if raw < 0 {
        start := int(get(&m, 16))
        n := int(get(&m, 16))
        expected := seq == c.partial_sequence ? c.received : 0
        if m.failed || start < 0 || start != expected || n < 0 || n > FRAGMENT ||
           (start == 0 && n != FRAGMENT) ||
           n != len(packet)-size(&m) || start+n > min(MAX_MESSAGE, len(c.storage)) {
            return nil, .Rejected
        }
        copy(c.storage[start:], packet[size(&m):])
        c.partial_sequence = seq
        c.received = start+n
        if n == FRAGMENT { return nil, .More }
        payload = c.storage[:c.received]
        c.received = 0
    }
    c.dropped = seq - c.incoming - 1
    c.incoming = seq
    return payload, .Complete
}

// Protocol 68 mixes each complete message before fragmentation. The clear
// prefix carries the acknowledgement used to select the command string.
legacy_message :: proc(payload:[]byte,start:int,seed:i32,command:string) {
    key:=u8(seed)
    index:=0
    for i:=start;i<len(payload);i+=1 {
        if len(command)!=0 {
            if index==len(command) do index=0
            b:=command[index]
            if b>127 || b=='%' do b='.'
            key~=b<<uint(i&1)
            index+=1
        }
        payload[i]~=key
    }
}
