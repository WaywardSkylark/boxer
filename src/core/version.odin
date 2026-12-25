// SPDX-License-Identifier: GPL-2.0-or-later
package core

VERSION :: "0.9.0" // the package scripts in tools read this line
when ODIN_OS==.Windows {
	BUILD :: "iOdinquake3 "+VERSION+" windows-x64"
} else {
	BUILD :: "iOdinquake3 "+VERSION+" linux-x86_64"
}
