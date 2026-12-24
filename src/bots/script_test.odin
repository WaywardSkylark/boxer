// SPDX-License-Identifier: GPL-2.0-or-later
package bots

import "core:testing"
import "core:fmt"

fixture :: proc(host: rawptr,name: string) -> (string,bool) {
    switch name {
    case "main": return (cast(^string)host)^,true
    case "header": return "#ifndef ONCE\n#define ONCE\n#define JOIN(a,b) a ## b\n#define SAY(a) #a\n#endif",true
    case "cycle": return "#include \"main\"",true
    }
    return "",false
}

@(test)
precompiler :: proc(t: ^testing.T) {
    text := `#include "header"
#include <header>
#if defined(ONCE) && GLOBAL == 5
#define SUM(x,y) x + \
 y
JOIN(thing,7) $evalint(SUM(4, 5)*2) $evalfloat(-1.25 * 2)
SAY(abc + 3) "!"
#else
#error wrong branch
#endif
#undef ONCE
#ifdef ONCE
bad
#elif 4 << 2 == 16
#eval 0 ? 1 : 6
#else
bad
#endif`
    lib := Library{read=fixture,host=&text}
    defer shutdown(&lib)
    testing.expect(t,add_define(&lib,"GLOBAL 5"))
    s: Source
    defer destroy(&s)
    testing.expect(t,load(&s,&lib,"main"))
    for expected in ([]string{"thing7","14","-","2.50","\"abc+3!\"","6"}) {
        testing.expect(t,check(&s,expected))
    }
    testing.expect(t,s.cursor==len(s.tokens))
    clear_defines(&lib)
    testing.expect(t,!load(&s,&lib,"main"))
    text = "0x2AUL 0b101 077 0.5 .75 'c' \"a\\n\" /*join*/ \"b\""
    testing.expect(t,load(&s,&lib,"main",true))
    testing.expect(t,len(s.tokens)==7)
    if len(s.tokens)==7 {
        testing.expect(t,s.tokens[0].integer==42 && s.tokens[0].subtype==HEX|INTEGER|LONG|UNSIGNED)
        testing.expect(t,s.tokens[1].integer==5 && s.tokens[2].integer==63)
        testing.expect(t,s.tokens[3].subtype==OCTAL|FLOAT && s.tokens[4].number==0.75)
        testing.expect(t,s.tokens[5].kind==.Literal && s.tokens[6].text=="\"a\nb\"")
    }
}

@(test)
structures :: proc(t: ^testing.T) {
    inner := []Field{{name="kind",kind=.Char,unsigned=true}}
    fields := []Field{
        {name="label",kind=.String},
        {name="v",kind=.Float,count=3,offset=80,bounded=true,low= -2,high=2},
        {name="n",kind=.Int,offset=92},
        {name="sub",kind=.Struct,offset=96,size=1,fields=inner},
    }
    text := "{ label \"unit\" v { 1,-2,0.5 } n -3 sub { kind 254 } }"
    lib := Library{read=fixture,host=&text}
    s: Source
    defer destroy(&s)
    buf: [97]byte
    testing.expect(t,load(&s,&lib,"main") && read_structure(&s,fields,buf[:]))
    testing.expect(t,string(buf[:4])=="unit" && buf[96]==254)
    number := transmute([4]byte)i32(-3)
    for b,i in number do testing.expect(t,buf[92+i]==b)
    for bad in ([]string{"{ n 32768 }","{ v {1,2,1,0} }","{ bad 9 }","{ sub { kind -1 } }",
                         "{ v {3.5} }","{ v {1 2} }","{ n 1.5 }","{ n }","{ sub { kind 2 }"}) {
        text = bad
        testing.expect(t,load(&s,&lib,"main") && !read_structure(&s,fields,buf[:]))
    }
    text = "{ sub { kind 2 } }"
    testing.expect(t,load(&s,&lib,"main") && !read_structure(&s,fields,buf[:96]))
}

@(test)
state :: proc(t: ^testing.T) {
    a,b: Library
    defer shutdown(&a)
    defer shutdown(&b)
    v := variable(&a,"Speed","15.25")
    testing.expect(t,v.value==15.25 && v.modified && find(&b,"speed")==nil)
    v.modified = false
    testing.expect(t,variable(&a,"speed","65")==v && !v.modified)
    testing.expect(t,set(&a,"SPEED","-1")==v && v.modified && v.value==0)
    bytes := [9]byte{'1','2','3','4','5','6','7','8','9'}
    testing.expect(t,crc16(bytes[:])==0x29b1 && crc16(bytes[3:],crc16(bytes[:3]))==0x29b1)
}

chain :: proc(host: rawptr,name: string) -> (string,bool) {
    n := cast(^int)host
    n^ += 1
    return fmt.tprintf("#include \"file%d\"",n^),true
}

@(test)
malformed :: proc(t: ^testing.T) {
    text: string
    lib := Library{read=fixture,host=&text}
    s: Source
    defer destroy(&s)
    for bad in ([]string{
        "#include \"cycle\"","#include \"../secret\"","#include <nope>","#include \"\"",
        "#if 0","#else","#endif","#if 0\n#else\n#else\n#endif","#define A A",
        "#define A B\n#define B A\nA","#define F(x) x\nF(","#define F(a,a) 1",
        "#define D(x) x x\nD(","#define F(a) a ##\nF(1)","$evalint(1/0)",
        "$evalint(1<<64)","$evalint(1%0)","$evalint(0x8000000000000000/-1)",
        "$evalfloat(2/0.5)","$evalint(2 ?)","$evalint(defined())","$evalint(",
        "18446744073709551616","0x","0b","1.2.3","\"oops","/*oops","\"\\q\"","a\x00b","\"\\",
    }) {
        text = bad
        testing.expect(t,!load(&s,&lib,"main") && s.problem!="")
    }
    long: [1100]byte
    for &c in long do c = 'a'
    text = string(long[:])
    testing.expect(t,!load(&s,&lib,"main"))
    n := 0
    lib = Library{read=chain,host=&n}
    testing.expect(t,!load(&s,&lib,"main") && n==32)
}
