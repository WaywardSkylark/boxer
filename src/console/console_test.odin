// SPDX-License-Identifier: GPL-2.0-or-later
package console

import "core:testing"
import engine "../core"

@(test)
buffer_limits_and_scanner :: proc(t: ^testing.T) {
	e: engine.Errors
	c := new(Console)
	defer free(c)
	init(c,&e)
	defer destroy(c)
	large := make([]byte,len(c.queue))
	defer delete(large)
	for &b in large do b = 'x'
	testing.expect(t,!add(c,string(large)) && c.used == 0)
	testing.expect(t,insert(c,string(large[:len(large)-1])) && c.used == len(c.queue))
	testing.expect(t,!insert(c,"") && !add(c,"x"))
	c.used = 0
	add(c,"seta x \"a;b\";wait 2;set x after")
	testing.expect(t,execute(c)==.None && find(c,"x").value=="a;b" && c.wait==1)
	testing.expect(t,execute(c)==.None && c.wait==0 && c.used>0)
	testing.expect(t,execute(c)==.None && find(c,"x").value=="after")
	add(c,"set x before/* comment;wait\n*/set y later // ignored;set y no\rset z \"\"")
	testing.expect(t,execute(c)==.None)
	testing.expect(t,find(c,"x").value=="before" && find(c,"y").value=="later")
	testing.expect(t,find(c,"z").value=="")
	args: [16]string
	a := tokenize("one\"two words\" /* block */ three",args[:])
	testing.expect(t,len(a)==3 && a[1]=="two words")
	b := tokenize("one\"two words\"",args[:],true)
	testing.expect(t,len(b)==2 && b[0]=="one\"two")
	buf: [300]byte
	testing.expect(t,sanitize("a;b\rc\nd",buf[:])=="a b c d")
	testing.expect(t,len(sanitize(string(large),buf[:]))==255)
}

@(test)
settings_lifetimes_and_archive :: proc(t: ^testing.T) {
	e: engine.Errors
	c := new(Console)
	defer free(c)
	init(c,&e)
	defer destroy(c)
	v,err := get(c,"volume","1",ARCHIVE|LATCH|USERINFO)
	testing.expect(t,err==.None)
	check_range(c,v,0,10,true)
	add(c,"volume 18;seta cl_cdkey dummy;setu color blue;setu blank \"\";setu bad \"a;b\"")
	testing.expect(t,execute(c)==.None && v.value=="1" && v.pending=="10")
	s := archive(c)
	defer delete(s)
	testing.expect(t,s=="seta volume \"10\"\n")
	small,big := info(c,USERINFO),info(c,USERINFO,true)
	defer delete(small)
	defer delete(big)
	testing.expect(t,small=="\\volume\\1\\color\\blue")
	testing.expect(t,big=="\\blank\\\\color\\blue\\volume\\1")
	get(c,"VOLUME","1",0)
	testing.expect(t,v.value=="10" && !v.latched)
	reset(c,"volume")
	testing.expect(t,v.pending=="1")
	change(c,v,"10",false)
	testing.expect(t,!v.latched)
	restart(c,false)
	testing.expect(t,find(c,"color")==nil && v.latched)
}

@(test)
vm_limits_and_server_policy :: proc(t: ^testing.T) {
	e: engine.Errors
	c := new(Console)
	defer free(c)
	init(c,&e)
	defer destroy(c)
	vm: VM_Var
	testing.expect(t,vm_register(c,&vm,"game","5",ARCHIVE|ROM|PROTECTED|USER_CREATED|SERVER_CREATED|MODIFIED|NONEXISTENT)==.None)
	testing.expect(t,flags(find(c,"game"))==VM_CREATED|ARCHIVE|MODIFIED)
	testing.expect(t,vm.integer==5 && vm.number==5 && vm.changes==1)
	testing.expect(t,server_set(c,"game","7")==.None && find(c,"game").value=="5")
	testing.expect(t,server_set(c,"remote","8")==.None && find(c,"remote").flags==SERVER_CREATED|ROM)
	get(c,"locked","8",PROTECTED|SYSTEMINFO)
	vm_register(c,nil,"locked","0",USERINFO)
	testing.expect(t,find(c,"locked").flags==PROTECTED|SYSTEMINFO)
	testing.expect(t,server_set(c,"locked","1")==.Drop && e.pending==.Drop)
	e = {}
	restart(c,true)
	testing.expect(t,find(c,"game")==nil && vm_update(c,&vm)==.None)
	vm.handle = -1
	testing.expect(t,vm_update(c,&vm)==.Drop)
	e = {}
	buf: [256]byte
	for &b in buf do b='q'
	testing.expect(t,vm_register(c,&vm,"length",string(buf[:]),0)==.Drop)
	e = {}
	testing.expect(t,remove_command(c,"WAIT",true)==.Drop)
}

@(test)
expansion_and_filters :: proc(t: ^testing.T) {
	e: engine.Errors
	c := new(Console)
	defer free(c)
	init(c,&e)
	defer destroy(c)
	testing.expect(t,matches("g_*[a-z]?", "G_speed"))
	testing.expect(t,!matches("g_?","g_"))
	testing.expect(t,!matches("g_[","g_a"))
	testing.expect(t,set_number(c,"half",0.5)==.None)
	v := find(c,"half")
	describe(v,"first")
	describe(v,"second")
	testing.expect(t,v.value=="0.500000" && v.description=="second")
	c.read = proc(_: rawptr, _: string) -> (string,bool,bool) { return "execq loop",false,true }
	add(c,"execq loop")
	testing.expect(t,execute(c)==.Drop && e.pending==.Drop && c.used==0)
}

@(test)
lookup_after_removal :: proc(t:^testing.T) {
	e:engine.Errors
	c:=new(Console)
	defer free(c)
	init(c,&e)
	defer destroy(c)
	// These names share the same bucket in the original 256-entry index.
	a,_:=get(c,"var96","a",ARCHIVE)
	b,_:=get(c,"var121","b",USER_CREATED)
	d,_:=get(c,"var202","d",VM_CREATED)
	testing.expect(t,c.buckets[80]==d && d.hash_next==b && b.hash_next==a)
	slot:=b.handle
	unset(c,b)
	testing.expect(t,find(c,"VAR121")==nil && find(c,"Var96")==a)
	v,_:=get(c,"VAR121","replacement",USER_CREATED)
	testing.expect(t,v.handle==slot && find(c,"var121")==v)
	restart(c,true)
	testing.expect(t,find(c,"var121")==nil && find(c,"VAR202")==nil)
	testing.expect(t,c.buckets[80]==a && c.first==a && find(c,"var96")==a)
}

@(test)
listen_server :: proc(t:^testing.T) {
	e:engine.Errors
	local,server:=new(Console),new(Console)
	defer free(local)
	defer free(server)
	init(local,&e)
	defer destroy(local)
	init(server,&e,local)
	defer destroy(server)
	for name in ([]string{"com_protocol","com_legacyprotocol","pmove_fixed"}) {
		v,err:=set(local,name,"1")
		testing.expect(t,err==.None && find(server,name)==v)
	}
	vm:VM_Var
	testing.expect(t,vm_register(server,&vm,"pmove_fixed","0",SYSTEMINFO)==.None && vm.integer==1)
	testing.expect(t,vm_register(server,&vm,"mod_limit","5",ARCHIVE)==.None)
	add(local,"mod_limit 7")
	testing.expect(t,server.used==0 && execute(local)==.None)
	testing.expect(t,vm_update(server,&vm)==.None && vm.integer==7)
	forwarded:=false
	local.remote,local.host=true,&forwarded
	local.forward=proc(host:rawptr,line:string,args:[]string) {
		(cast(^bool)host)^=line=="mod_limit 8"
	}
	testing.expect(t,execute_line(local,"mod_limit 8")==.None && forwarded && find(local,"mod_limit").integer==7)
}
