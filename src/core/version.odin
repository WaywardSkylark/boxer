// SPDX-License-Identifier: GPL-2.0-or-later
package core

VERSION :: "0.1.0" // the package scripts in tools read this line
when ODIN_OS==.Windows {
	BUILD :: "Boxer "+VERSION+" windows-x64"
} else {
	BUILD :: "Boxer "+VERSION+" linux-x86_64"
}
