// SPDX-License-Identifier: GPL-2.0-or-later
package upgrade

KEY :: #config(UPDATE_KEY,"")

// The recursive specializations take constant substrings, so invalid keys
// are diagnosed even by odin check and cost nothing at startup.
validate_hex :: proc($s:string) {
    when len(s)>0 {
        c :: s[0]
        #assert((c>='0' && c<='9') || (c>='a' && c<='f') || (c>='A' && c<='F'),"UPDATE_KEY must be hexadecimal")
        validate_hex(s[1:])
    }
}
when KEY!="" {
    #assert(len(KEY)==64,"UPDATE_KEY must contain 64 hexadecimal characters")
    validate :: proc() { validate_hex(KEY) }
}
