// SPDX-License-Identifier: GPL-2.0-or-later
package memory

import "core:testing"

// Two sets of tests. The first is a crossing that can go wrong: what could be lost costs 10, 8 or 4 by what is carried, the way
// round costs 5. The second is somebody's leanings, side by side.

HERE :: Key{7, 3, 1, 2, 1, 1}        // who, where, which way, wet, soles, load
LOSS, ROUND :: 10, 5

@(private = "file")
after :: proc(events: []bool, loss := LOSS, key := HERE) -> (Belief, Verdict) {
	m := start()
	for happened, i in events do learn(&m, key, u64(i + 1), u64(100 * i), happened)
	b := believe(&m, key, 1000)
	return b, weigh(b, loss, ROUND)
}

@(test)
the_table_of_one_crossing :: proc(t: ^testing.T) {
	Row :: struct {events: []bool, part, of: int, verdict: Verdict}
	rows := []Row {
		{{}, 1, 2, .No_Evidence},
		{{true}, 2, 3, .Warn},
		{{true, false}, 2, 4, .Quiet},              // a tie favours whoever decides
		{{true, false, false}, 2, 5, .Quiet},
		{{true, true, false}, 3, 5, .Warn},
	}
	for row in rows {
		b, verdict := after(row.events)
		part, of := estimate(b)
		testing.expectf(t, part == row.part && of == row.of && verdict == row.verdict, "%v: %d/%d, %v", row.events, part, of, verdict)
	}
}

@(test)
what_is_at_stake_changes_the_warning_not_the_belief :: proc(t: ^testing.T) {
	// After one slip: a fragile load and an ordinary one warn, a sturdy one does not; the estimate is 2/3 for all three.
	for c in ([]struct {loss: int, verdict: Verdict}{{10, .Warn}, {8, .Warn}, {4, .Quiet}}) {
		b, verdict := after({true}, c.loss)
		part, of := estimate(b)
		testing.expect(t, part == 2 && of == 3)
		testing.expect_value(t, verdict, c.verdict)
	}
	// Costs are held within 0 and MOST.
	b, _ := after({true})
	testing.expect_value(t, weigh(b, 1000000, MOST), Verdict.Quiet)
	testing.expect_value(t, weigh(b, -5, 0), Verdict.Quiet)
}

@(test)
other_circumstances_start_fresh :: proc(t: ^testing.T) {
	m := start()
	learn(&m, HERE, 1, 10, true)
	// Each number of the key changed by itself: nothing is carried over.
	for i in 0 ..< KEY {
		other := HERE
		other[i] += 1
		b := believe(&m, other, 20)
		testing.expect(t, !b.known && weigh(b, LOSS, ROUND) == .No_Evidence)
	}
	// And the first is as it was.
	testing.expect_value(t, weigh(believe(&m, HERE, 20), LOSS, ROUND), Verdict.Warn)
	// Another mind knows nothing of it.
	fresh := start()
	testing.expect_value(t, weigh(believe(&fresh, HERE, 20), LOSS, ROUND), Verdict.No_Evidence)
}

@(test)
an_event_told_twice_counts_once :: proc(t: ^testing.T) {
	m := start()
	testing.expect(t, learn(&m, HERE, 5, 10, true))
	testing.expect(t, !learn(&m, HERE, 5, 10, true))
	testing.expect(t, !learn(&m, HERE, 4, 11, false))       // nor one from before
	b := believe(&m, HERE, 20)
	testing.expect(t, b.happened == 1 && b.not == 0 && b.rests_on[0] == 5)
}

@(test)
it_keeps_so_much_and_no_more :: proc(t: ^testing.T) {
	m := start()
	id: u64
	// 33 events in one context: the first, the only one that happened, is gone.
	for i in 0 ..< KEPT + 1 {
		id += 1
		learn(&m, HERE, id, id, i == 0)
	}
	b := believe(&m, HERE, id)
	testing.expect(t, b.happened == 0 && b.not == KEPT && b.rests_on[0] == 2)
	// 65 contexts: the one not met for longest goes, which is HERE's neighbour 1 here; HERE itself was met before all of them.
	for i in 1 ..= CONTEXTS {
		id += 1
		learn(&m, Key{u32(i), 0, 0, 0, 0, 0}, id, id, true)
	}
	testing.expect(t, !believe(&m, HERE, id).known)
	testing.expect(t, believe(&m, Key{1, 0, 0, 0, 0, 0}, id).known)
	id += 1
	learn(&m, HERE, id, id, true)
	testing.expect(t, !believe(&m, Key{1, 0, 0, 0, 0, 0}, id).known && believe(&m, Key{2, 0, 0, 0, 0, 0}, id).known)

	// Saved and read again it is the same mind, value for value.
	bytes := make([]u8, save(&m, nil))
	defer delete(bytes)
	testing.expect_value(t, save(&m, bytes), len(bytes))
	again := new(Mind)
	defer free(again)
	testing.expect_value(t, load(again, bytes), Problem.None)
	for c in m.contexts {
		a, b2 := believe(&m, c.key, id), believe(again, c.key, id)
		testing.expect(t, a == b2)
	}
	testing.expect_value(t, again.last, m.last)
	// A file cut short, from another version or not a memory at all leaves what was there.
	was := again.last
	testing.expect_value(t, load(again, bytes[:len(bytes) - 3]), Problem.Too_Short)
	bytes[4] = 99
	testing.expect_value(t, load(again, bytes), Problem.Unknown_Version)
	bytes[0] = 0
	testing.expect_value(t, load(again, bytes), Problem.Not_A_Memory)
	testing.expect_value(t, again.last, was)
}

@(test)
a_damaged_file_is_refused :: proc(t: ^testing.T) {
	m := start()
	learn(&m, HERE, 1, 10, true)
	learn(&m, Key{2, 0, 0, 0, 0, 0}, 2, 11, false)
	bytes: [256]u8
	size := save(&m, bytes[:])
	kept := new(Mind)
	defer free(kept)
	learn(kept, HERE, 77, 1, true)
	// Byte 28 begins the first key, 28 + 24 + 8 + 4 its first event's number; the second context begins 17 bytes after that.
	second := 28 + 24 + 8 + 4 + 17
	same := bytes
	copy(same[second:], same[28:][:24])
	testing.expect_value(t, load(kept, same[:size]), Problem.Damaged)       // the same key twice
	late := bytes
	late[28 + 24 + 8 + 4] = 200
	testing.expect_value(t, load(kept, late[:size]), Problem.Damaged)       // an event numbered above the last taken
	testing.expect_value(t, kept.last, 77)
	testing.expect_value(t, load(kept, bytes[:size]), Problem.None)
	testing.expect_value(t, kept.last, 2)
}

@(test)
the_same_age_goes_by_the_smaller_key :: proc(t: ^testing.T) {
	m := start()
	for i in 0 ..< CONTEXTS do learn(&m, Key{u32(CONTEXTS - i), 0, 0, 0, 0, 0}, u64(i + 1), 50, true)     // all met at the same tick
	learn(&m, Key{1000, 0, 0, 0, 0, 0}, 500, 60, true)
	testing.expect(t, !believe(&m, Key{1, 0, 0, 0, 0, 0}, 60).known && believe(&m, Key{2, 0, 0, 0, 0, 0}, 60).known)
}

@(test)
it_says_why :: proc(t: ^testing.T) {
	buffer: [512]u8
	b, _ := after({})
	testing.expect_value(t, explain(buffer[:], b, "the wet bridge", LOSS, ROUND), "the wet bridge: never met. Quiet, no evidence.")
	b, _ = after({true})
	testing.expect_value(t, explain(buffer[:], b, "the wet bridge", LOSS, ROUND), "the wet bridge: it happened 1 of 1 times (event 1). Estimate 2/3. 2 x 10 = 20 > 3 x 5 = 15: warn.")
	b, _ = after({true, false})
	testing.expect_value(t, explain(buffer[:], b, "the wet bridge", LOSS, ROUND), "the wet bridge: it happened 1 of 2 times (events 1 2). Estimate 2/4. 2 x 10 = 20 = 4 x 5 = 20: quiet, a tie leaves it to whoever decides.")
	b, _ = after({true, false, false})
	testing.expect_value(t, explain(buffer[:], b, "the wet bridge", LOSS, ROUND), "the wet bridge: it happened 1 of 3 times (events 1 2 3). Estimate 2/5. 2 x 10 = 20 < 5 x 5 = 25: quiet.")
}

// ---- Leanings side by side: four of them in one mind, each its own key. An act speaks for a leaning or against it.

@(test)
leanings_side_by_side :: proc(t: ^testing.T) {
	leaning :: proc(which: u32) -> Key {return {1, which, 0, 0, 0, 0}}
	m := start()
	id: u64
	act :: proc(m: ^Mind, id: ^u64, which: u32, speaks_for: bool) {
		id^ += 1
		learn(m, leaning(which), id^, id^, speaks_for)
	}
	for _ in 0 ..< 5 do act(&m, &id, 0, true)             // steadily one way
	for i in 0 ..< 6 do act(&m, &id, 1, i % 2 == 0)       // now this, now that
	for _ in 0 ..< 4 do act(&m, &id, 2, false)            // steadily the other way
	steady, torn, against, unseen := believe(&m, leaning(0), id), believe(&m, leaning(1), id), believe(&m, leaning(2), id), believe(&m, leaning(3), id)
	part, of := estimate(steady)
	testing.expect(t, part == 6 && of == 7)
	part, of = estimate(torn)
	testing.expect(t, part == 4 && of == 8)               // contradiction stays at one half, however much of it there is
	part, of = estimate(against)
	testing.expect(t, part == 1 && of == 6)
	testing.expect(t, !unseen.known)
	// Even stakes: only the steady one tips.
	testing.expect(t, weigh(steady, 1, 1) == .Quiet && weigh(steady, 7, 6) == .Quiet && weigh(steady, 8, 6) == .Warn)
	testing.expect(t, weigh(torn, 2, 1) == .Quiet && weigh(against, 5, 1) == .Quiet && weigh(unseen, 100, 1) == .No_Evidence)
	// One leaning's acts never move another's.
	act(&m, &id, 1, true)
	testing.expect(t, believe(&m, leaning(0), id) == steady)
}

@(test)
fading_is_a_setting :: proc(t: ^testing.T) {
	// One bad day long ago, then nothing. Without fading it warns for ever; with it the day is forgotten, though the place is known.
	for fades in ([]u64{0, 1000}) {
		m := start(fades)
		learn(&m, HERE, 1, 100, true)
		soon, late := believe(&m, HERE, 600), believe(&m, HERE, 5000)
		testing.expect_value(t, weigh(soon, LOSS, ROUND), Verdict.Warn)
		testing.expect_value(t, weigh(late, LOSS, ROUND), Verdict.Warn if fades == 0 else Verdict.No_Evidence)
		testing.expect(t, late.known)
		buffer: [256]u8
		if fades > 0 do testing.expect_value(t, explain(buffer[:], late, "here", LOSS, ROUND), "here: met, but nothing that still counts. Quiet, no evidence.")
	}
}
