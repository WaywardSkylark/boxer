// SPDX-License-Identifier: GPL-2.0-or-later
package console

import "core:strings"
import "core:testing"
import engine "../core"

@(private="file")
Fixture :: struct {
	voice, refusals: int,
}

@(private="file")
fixture :: proc(t: ^testing.T, e: ^engine.Errors, f: ^Fixture) -> ^Console {
	c := new(Console)
	init(c,e)
	c.host = f
	get(c,"secret","0",ARCHIVE|PROTECTED)
	c.print = proc(host: rawptr, text: string) {
		if strings.contains(text,"is protected") do (cast(^Fixture)host).refusals += 1
	}
	c.read = proc(host: rawptr, name: string) -> (string,bool,bool) {
		return "seta secret 5\nset ran yes",name == "package.cfg",true
	}
	register(c,"+voice",proc(c: ^Console, _: []string) -> engine.Kind {
		if !c.untrusted do (cast(^Fixture)c.host).voice += 1
		return .None
	})
	return c
}

@(private="file")
drop :: proc(c: ^Console) {
	destroy(c)
	free(c)
}

@(private="file")
module :: proc(c: ^Console, text: string, first := false) {
	c.untrusted = true
	if first { insert(c,text) } else { add(c,text) }
	c.untrusted = false
}

@(private="file")
run :: proc(c: ^Console) -> engine.Kind {
	for c.used > 0 do execute(c) or_return
	return .None
}

@(test)
module_text_is_refused :: proc(t: ^testing.T) {
	e: engine.Errors
	f: Fixture
	c := fixture(t,&e,&f)
	defer drop(c)
	secret := find(c,"secret")
	set(c,"alias","set secret 1; +voice")
	for line in ([]string{"set secret 1","seta secret 1","sets secret 1","toggle secret","secret 1","SECRET 1",
	                      "toggle secret 0 1","vstr alias","wait 3;secret 1","exec mine.cfg","untrusted secret 1"}) {
		f.refusals = 0
		module(c,line)
		testing.expectf(t,run(c) == .None && secret.value == "0" && f.refusals == 1,"%s",line)
	}
	testing.expect(t,secret.flags == ARCHIVE|PROTECTED && f.voice == 0 && !c.untrusted)
	// The player may do all of it.
	for line in ([]string{"set secret 1","reset secret","toggle secret","reset secret","secret 1","reset secret","vstr alias"}) {
		add(c,line)
		add(c,"\n")
	}
	testing.expect(t,run(c) == .None && secret.value == "1" && f.voice == 1)
	module(c,"reset secret;cvar_restart")
	testing.expect(t,run(c) == .None && secret.value == "1")
	add(c,"cvar_restart")
	testing.expect(t,run(c) == .None && secret.value == "0")
	// A package's script is not the player's. Their own is.
	add(c,"exec package")
	testing.expect(t,run(c) == .None && secret.value == "0" && find(c,"ran").value == "yes")
	add(c,"exec mine")
	testing.expect(t,run(c) == .None && secret.value == "5")
}

// Neighbours in the queue keep their own rights and cannot join up.
@(test)
module_text_beside_the_players :: proc(t: ^testing.T) {
	e: engine.Errors
	f: Fixture
	c := fixture(t,&e,&f)
	defer drop(c)
	secret := find(c,"secret")
	for text in ([]string{"echo ","echo \"","/* ","// ","secret ","set x ","wait;","vstr nothing;"}) {
		set(c,"secret","0")
		module(c,text)
		add(c,"set y 1\nsecret 2\n")
		module(c,"secret 3\n")
		testing.expectf(t,run(c) == .None && secret.value == "2" && find(c,"y").value == "1","after %s",text)
	}
	add(c,"secret ")
	module(c,"4\n")
	testing.expect(t,run(c) == .None && secret.value == "2")
	// Inserted before the player's own, and split over frames.
	add(c,"wait;secret 6\n")
	module(c,"secret 7;wait 2;secret 8",true)
	testing.expect(t,run(c) == .None && secret.value == "6")
	module(c,"wait 2;secret 9")
	insert(c,"secret 1")
	testing.expect(t,execute(c) == .None && secret.value == "1")
	module(c,"9\n")
	testing.expect(t,run(c) == .None && secret.value == "1")
}

// What a module leaves in a setting keeps its origin.
@(test)
module_values_stay_marked :: proc(t: ^testing.T) {
	e: engine.Errors
	f: Fixture
	c := fixture(t,&e,&f)
	defer drop(c)
	planted :: proc(c: ^Console, name: string) -> bool {
		add(c,"vstr ")
		add(c,name)
		return run(c) == .None && find(c,"secret").value == "0"
	}
	set(c,"alias","echo")
	set(c,"alias","secret 1",.Restricted)
	testing.expect(t,planted(c,"alias"))
	add_value(c,find(c,"alias"))
	testing.expect(t,run(c) == .None && find(c,"secret").value == "0")
	module(c,"set fresh \"secret 1\"")
	testing.expect(t,run(c) == .None && planted(c,"fresh"))
	server_set(c,"remote","secret 1")
	server_set(c,"fresh","secret 1")
	testing.expect(t,planted(c,"remote") && planted(c,"fresh"))
	// As a default that comes back later.
	add(c,"set mine \"echo\"")
	run(c)
	c.untrusted = true
	vm_register(c,nil,"mine","secret 1",0)
	c.untrusted = false
	set(c,"mine","echo")
	reset(c,"mine")
	testing.expect(t,find(c,"mine").value == "secret 1" && planted(c,"mine"))
	// Latched, then taken over.
	get(c,"late","echo",LATCH)
	module(c,"late \"secret 1\"")
	run(c)
	get(c,"late","echo",LATCH)
	testing.expect(t,find(c,"late").value == "secret 1" && planted(c,"late"))
	// The player's own choice is theirs again, even of the same text.
	add(c,"set alias \"secret 1\"; vstr alias")
	testing.expect(t,run(c) == .None && find(c,"secret").value == "1")
}

// A saved config must not make a module's text the player's.
@(test)
module_values_after_a_restart :: proc(t: ^testing.T) {
	e: engine.Errors
	f: Fixture
	c := fixture(t,&e,&f)
	defer drop(c)
	set(c,"secret","1")
	for pair in ([][2]string{{"plain","30"},{"alias","SeCrEt 7"},{"chain","vstr alias"},{"quote","x\"\nsecret 7\n\""},
	                         {"new\nsecret 7\nline","x"}}) {
		set(c,pair[0],pair[1],.Restricted)
		find(c,pair[0]).flags |= ARCHIVE
	}
	long := strings.concatenate({strings.repeat("x",1010,context.temp_allocator)," secret 7"},context.temp_allocator)
	set(c,"long",long,.Restricted)
	find(c,"long").flags |= ARCHIVE
	saved := archive(c)
	defer delete(saved)
	testing.expect(t,strings.contains(saved,"\nuntrusted seta alias \"SeCrEt 7\"\n") || strings.has_prefix(saved,"untrusted seta alias"))
	testing.expect(t,strings.contains(saved,"seta secret \"1\"\n") && !strings.contains(saved,"untrusted seta plain"))
	testing.expect(t,!strings.contains(saved,"quote") && !strings.contains(saved,"long") && !strings.contains(saved,"line"))
	next := fixture(t,&e,&f)
	defer drop(next)
	add(next,saved)
	testing.expect(t,run(next) == .None && find(next,"secret").value == "1" && find(next,"plain").value == "30")
	add(next,"vstr alias; vstr chain")
	testing.expect(t,run(next) == .None && find(next,"alias").value == "SeCrEt 7" && find(next,"secret").value == "1")
}
