// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

// A tree of boxes around things. It only says what may touch: every answer is checked afterwards, so its
// shape, which depends on the order of the calls, never shows in a result.

NONE :: i32(-1)

Node :: struct {
	lo, hi: V3,
	parent: i32,    // in a free node: the next free one
	leaf:   b32,
	a, b:   i32,    // the children. In a leaf: the caller's two numbers
}

Tree :: struct {
	nodes:      [dynamic]Node,
	root, free: i32,
	left:       int,    // free nodes
}

tree_init :: proc(t: ^Tree, allocator := context.allocator) {
	t^ = {root = NONE, free = NONE}
	t.nodes.allocator = allocator
}

// After this, `leaves` calls of tree_add can't fail.
tree_reserve :: proc(t: ^Tree, leaves: int) -> bool {
	need := 2 * leaves - t.left
	if need <= 0 || len(t.nodes) + need <= cap(t.nodes) do return true
	return reserve(&t.nodes, max(len(t.nodes) + need, 2 * cap(t.nodes))) == nil
}

@(private = "file")
take :: proc(t: ^Tree) -> i32 {
	if t.free != NONE {
		i := t.free
		t.free = t.nodes[i].parent
		t.left -= 1
		return i
	}
	append(&t.nodes, Node{})
	return i32(len(t.nodes) - 1)
}

@(private = "file")
give :: proc(t: ^Tree, i: i32) {
	t.nodes[i].parent = t.free
	t.free = i
	t.left += 1
}

area :: #force_inline proc "contextless" (lo, hi: V3) -> f32 {
	d := hi - lo
	return d.x * d.y + d.y * d.z + d.z * d.x
}
low :: #force_inline proc "contextless" (a, b: V3) -> V3 {return {min(a.x, b.x), min(a.y, b.y), min(a.z, b.z)}}
high :: #force_inline proc "contextless" (a, b: V3) -> V3 {return {max(a.x, b.x), max(a.y, b.y), max(a.z, b.z)}}

@(private = "file")
fit :: proc(t: ^Tree, i: i32) {
	n := &t.nodes[i]
	a, b := t.nodes[n.a], t.nodes[n.b]
	n.lo, n.hi = low(a.lo, b.lo), high(a.hi, b.hi)
}

@(private = "file")
swap_child :: proc(t: ^Tree, parent, old, new: i32) {
	if parent == NONE do t.root = new
	else if t.nodes[parent].a == old do t.nodes[parent].a = new
	else do t.nodes[parent].b = new
	t.nodes[new].parent = parent
}

// Changes a child of i with a child of its sibling, if that makes the sibling's box smaller.
@(private = "file")
improve :: proc(t: ^Tree, i: i32) {
	n := t.nodes[i]
	best := f32(0)
	from, up, down := NONE, NONE, NONE
	for pair in ([2][2]i32{{n.a, n.b}, {n.b, n.a}}) {
		child, other := pair[0], pair[1]
		o := t.nodes[other]
		if o.leaf do continue
		now := area(o.lo, o.hi)
		c := t.nodes[child]
		for swap in ([2][2]i32{{o.a, o.b}, {o.b, o.a}}) {
			stays := t.nodes[swap[1]]
			if won := now - area(low(c.lo, stays.lo), high(c.hi, stays.hi)); won > best do best, from, up, down = won, other, swap[0], child
		}
	}
	if from == NONE do return
	swap_child(t, i, down, up)
	swap_child(t, from, up, down)
	fit(t, from)
}

@(private = "file")
refit :: proc(t: ^Tree, from: i32) {
	for i := from; i != NONE; i = t.nodes[i].parent {
		improve(t, i)
		fit(t, i)
	}
}

@(private = "file")
hang :: proc(t: ^Tree, leaf: i32) {
	n := t.nodes[leaf]
	if t.root == NONE {
		t.root = leaf
		t.nodes[leaf].parent = NONE
		return
	}
	// Down to where the boxes grow least.
	at := t.root
	for !t.nodes[at].leaf {
		here := t.nodes[at]
		joined := area(low(here.lo, n.lo), high(here.hi, n.hi))
		stop, pass := 2 * joined, 2 * (joined - area(here.lo, here.hi))
		cost: [2]f32
		for c, k in ([2]i32{here.a, here.b}) {
			child := t.nodes[c]
			cost[k] = pass + area(low(child.lo, n.lo), high(child.hi, n.hi))
			if !child.leaf do cost[k] -= area(child.lo, child.hi)
		}
		if stop < cost[0] && stop < cost[1] do break
		at = here.a if cost[0] <= cost[1] else here.b
	}
	joint := take(t)
	swap_child(t, t.nodes[at].parent, at, joint)
	t.nodes[joint].a, t.nodes[joint].b = at, leaf
	t.nodes[at].parent, t.nodes[leaf].parent = joint, joint
	refit(t, joint)
}

@(private = "file")
unhang :: proc(t: ^Tree, leaf: i32) {
	joint := t.nodes[leaf].parent
	if joint == NONE {
		t.root = NONE
		return
	}
	other := t.nodes[joint].b if t.nodes[joint].a == leaf else t.nodes[joint].a
	up := t.nodes[joint].parent
	swap_child(t, up, joint, other)
	give(t, joint)
	refit(t, up)
}

tree_add :: proc(t: ^Tree, lo, hi: V3, a, b: i32) -> i32 {
	leaf := take(t)
	t.nodes[leaf] = {lo = lo, hi = hi, a = a, b = b, leaf = true}
	hang(t, leaf)
	return leaf
}
tree_remove :: proc(t: ^Tree, leaf: i32) {
	unhang(t, leaf)
	give(t, leaf)
}
tree_move :: proc(t: ^Tree, leaf: i32, lo, hi: V3) {
	unhang(t, leaf)
	t.nodes[leaf].lo, t.nodes[leaf].hi = lo, hi
	hang(t, leaf)
}

// Walks the leaves near a box, or near the way of a box that moves. `part` may be made smaller while walking.
Walk :: struct {
	nodes:       []Node,
	middle, arm: V3,     // of the box
	move:        V3,
	part:        f32,    // of the move that still matters
	at:          i32,    // the next node to look at
}

walk :: proc(t: ^Tree, lo, hi: V3, move: V3 = 0) -> (w: Walk) {
	w.nodes, w.move, w.part = t.nodes[:], move, 1
	w.middle, w.arm = (lo + hi) / 2, (hi - lo) / 2
	w.at = t.root
	return
}

next :: proc(w: ^Walk) -> (leaf: ^Node, ok: bool) {
	for w.at != NONE {
		node := &w.nodes[w.at]
		found := near(w, node)
		if found && !node.leaf {
			w.at = node.a
			continue
		}
		// On to the next branch that hasn't been looked at.
		from, up := w.at, node.parent
		for up != NONE && w.nodes[up].b == from do from, up = up, w.nodes[up].parent
		w.at = w.nodes[up].b if up != NONE else NONE
		if found do return node, true
	}
	return nil, false
}

@(private = "file")
near :: #force_inline proc "contextless" (w: ^Walk, node: ^Node) -> bool {
	// Both as one box around the node, met by a line. A little is added: rounding must not lose anything.
	m, arm := (node.lo + node.hi) / 2, (node.hi - node.lo) / 2 + w.arm
	half := w.move * (w.part / 2)
	d := w.middle + half - m
	h := V3{abs(half.x), abs(half.y), abs(half.z)}
	arm += (V3{abs(m.x), abs(m.y), abs(m.z)} + arm + h) * 1e-6
	if abs(d.x) > arm.x + h.x || abs(d.y) > arm.y + h.y || abs(d.z) > arm.z + h.z do return false
	if h == 0 do return true
	c := cross(half, d)
	return abs(c.x) <= arm.y * h.z + arm.z * h.y && abs(c.y) <= arm.x * h.z + arm.z * h.x && abs(c.z) <= arm.x * h.y + arm.y * h.x
}
