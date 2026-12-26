# SPDX-License-Identifier: GPL-2.0-or-later
"""Small collision-only BSP with six independent lanes, no game data."""
import struct
import sys

lumps = [bytearray() for _ in range(17)]
def add(i, fmt, *args):
    lumps[i].extend(struct.pack("<" + fmt, *args))

def box(lo, hi, shader=0, slope=False):
    start = len(lumps[2]) // 16
    add(6, "i", len(lumps[8]) // 12)
    for i in range(6):
        normal = [0, 0, 0]
        normal[i // 2] = 1 if i % 2 else -1
        add(2, "4f", *normal, hi[i//2] if i%2 else -lo[i//2])
        add(9, "ii", start+i, shader)
    if slope:
        add(2, "4f", -0.6, 0, 0.8, -60)
        add(9, "ii", start+6, shader)
    add(8, "iii", start, 6+int(slope), shader)

lumps[0].extend(b'{"classname" "worldspawn"}\n{"classname" "info_player_start" "origin" "0 0 24"}\0')
for name, bits in [(b"ground",1),(b"pool",32)]:
    add(1,"64sii",name,0,bits)
box((-1024,-1024,-96),(2048,2048,0))
for i in range(5):
    box((100+i*48,400,0),(720,620,12+i*12))
box((100,660,0),(420,860,120),slope=True)
box((100,912,42),(155,1140,100))
box((-64,1170,0),(360,1400,96),shader=1)
# Waist-deep water at a ledge. Fall facing away, then turn to climb out.
box((-100,1440,0),(100,1640,38),shader=1)
box((22,1440,0),(110,1640,40))
count = len(lumps[8])//12
bounds = (-1024,)*3 + (2048,)*3
add(3,"9i",1,-1,-2,*bounds)
for i in range(2):
    add(4,"12i",i,0,*bounds,0,0,0,count)
add(7,"6f4i",*bounds,0,0,0,count)
header = bytearray(struct.pack("<4si", b"IBSP", 46))
data = bytearray()
for block in lumps:
    header.extend(struct.pack("<ii",144+len(data),len(block)))
    data.extend(block)
    data.extend(bytes(-len(data)%4))
with open(sys.argv[1],"wb") as f:
    f.write(header+data)
