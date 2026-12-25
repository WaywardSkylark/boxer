// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package protocol

// The connect packet uses a fresh adaptive tree, unlike regular messages.
// Node 1 is the escape leaf. Each new byte adds one leaf and one branch.
Adaptive :: struct {
    nodes: [514]Node,
    order: [513]int,
    leaf: [256]int,
    root, count: int,
}

@(private)
Node :: struct {
    parent, rank, weight: int,
    child: [2]int,
    symbol: u8,
}

@(private)
reset :: proc(h: ^Adaptive) {
    h^ = Adaptive{root=1, count=1}
    h.nodes[1].rank = 512
    h.order[512] = 1
}

@(private)
swap_rank :: proc(h: ^Adaptive, a, b: int) {
    x, y := h.nodes[a].rank, h.nodes[b].rank
    h.nodes[a].rank, h.nodes[b].rank = y, x
    h.order[x], h.order[y] = b, a
}

@(private)
increment :: proc(h: ^Adaptive, id: int) {
    if id == 0 { return }
    n := &h.nodes[id]
    // Find the highest-ranked member of the equal-weight block.
    r := n.rank
    for r < 512 && h.nodes[h.order[r+1]].weight == n.weight { r += 1 }
    other := h.order[r]
    if other != id {
        if other != n.parent {
            a, b := n.parent, h.nodes[other].parent
            i := int(h.nodes[a].child[1] == id)
            j := int(h.nodes[b].child[1] == other)
            h.nodes[a].child[i], h.nodes[b].child[j] = other, id
            n.parent, h.nodes[other].parent = b, a
        }
        swap_rank(h, id, other)
    }
    n.weight += 1
    increment(h, n.parent)
    if n.parent != 0 && h.nodes[n.parent].rank+1 == n.rank {
        swap_rank(h, id, n.parent)
    }
}

@(private)
observe :: proc(h: ^Adaptive, b: u8) {
    if h.leaf[b] != 0 {
        increment(h, h.leaf[b])
        return
    }
    leaf, branch := h.count+1, h.count+2
    h.count += 2
    parent, r := h.nodes[1].parent, h.nodes[1].rank
    if parent == 0 { h.root = branch }
    else { h.nodes[parent].child[0] = branch }
    h.nodes[branch] = Node{parent=parent, rank=r, weight=1, child={1,leaf}}
    h.nodes[leaf] = Node{parent=branch, rank=r-1, weight=1, symbol=b}
    h.nodes[1] = Node{parent=branch, rank=r-2}
    h.order[r], h.order[r-1], h.order[r-2] = branch, leaf, 1
    h.leaf[b] = leaf
    increment(h, parent)
}

// Pass only the suffix following the uncompressed header. Keep src and dst disjoint.
compress :: proc(h: ^Adaptive, src, dst: []u8) -> ([]u8, bool) {
    if len(src) == 0 { return dst[:0], true }
    if len(src) > 65535 || len(dst) < 3 { return nil, false }
    reset(h)
    dst[0], dst[1] = u8(len(src)>>8), u8(len(src))
    m := Message{data=dst, bit=16}
    path: [256]u32
    for b in src {
        id := max(1, h.leaf[b])
        depth := 0
        for id != h.root {
            parent := h.nodes[id].parent
            path[depth] = u32(h.nodes[parent].child[1] == id)
            depth += 1
            id = parent
        }
        // The reference limits prefix writes to the original bit count.
        // Return failure instead of emitting a clipped prefix.
        if depth > 0 && m.bit + depth > len(src)*8 { return nil, false }
        for depth > 0 {
            depth -= 1
            put(&m, path[depth], 1)
        }
        if h.leaf[b] == 0 {
            for i in 0..<8 { put(&m, u32(b >> uint(7-i)), 1) }
        }
        if m.failed { return nil, false }
        observe(h, b)
    }
    if m.bit%8 == 0 { dst[m.bit/8] = 0 }
    return dst[:size(&m)], true
}

decompress :: proc(h: ^Adaptive, src, dst: []u8) -> ([]u8, bool) {
    if len(src) == 0 { return dst[:0], true }
    if len(src) < 2 { return nil, false }
    count := int(src[0])*256 + int(src[1])
    if count > len(dst) { return nil, false }
    reset(h)
    m := Message{data=src, bit=16}
    for &b in dst[:count] {
        id := h.root
        for h.nodes[id].child[0] != 0 {
            id = h.nodes[id].child[take(&m, 1)]
            if m.failed { return nil, false }
        }
        b = h.nodes[id].symbol
        if id == 1 {
            for i in 0..<8 { b = (b << 1) | u8(take(&m, 1)) }
            if m.failed || h.leaf[b] != 0 { return nil, false }
        }
        observe(h, b)
    }
    return dst[:count], true
}
