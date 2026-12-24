# SPDX-License-Identifier: GPL-2.0-or-later
"""Stream one installed module or a generated fixture to stdout."""
import os
import pathlib
import struct
import sys
import zipfile


def installed(name):
    base = pathlib.Path(os.environ["Q3_ROOT"]) / "baseq3"
    for path in sorted(base.glob("pak[0-8].pk3"), reverse=True):
        with zipfile.ZipFile(path) as pak:
            try:
                return pak.read(f"vm/{name}.qvm")
            except KeyError:
                continue
    raise FileNotFoundError(name)


OPS = """
UNDEF IGNORE BREAK ENTER LEAVE CALL PUSH POP CONST LOCAL JUMP
EQ NE LTI LEI GTI GEI LTU LEU GTU GEU EQF NEF LTF LEF GTF GEF
LOAD1 LOAD2 LOAD4 STORE1 STORE2 STORE4 ARG BLOCK_COPY SEX8 SEX16
NEGI ADD SUB DIVI DIVU MODI MODU MULI MULU BAND BOR BXOR BCOM
LSH RSHI RSHU NEGF ADDF SUBF DIVF MULF CVIF CVFI
""".split()


def program(mode):
    instructions = []
    labels = {}

    def emit(op, arg=None):
        instructions.append((op, arg))

    def param(index):
        emit("LOCAL", 72 + 4 * index)
        emit("LOAD4")

    def record():
        emit("ARG", 8)
        emit("CONST", -43)
        emit("CALL")
        emit("POP")

    emit("ENTER", 64)
    if mode == "bench":
        # Ten instructions per iteration, with stack traffic and one branch.
        labels["loop"] = len(instructions)
        emit("LOCAL", 72)
        param(0)
        emit("CONST", 1)
        emit("SUB")
        emit("STORE4")
        param(0)
        emit("CONST", 0)
        emit("GTI", "loop")
        param(0)
        emit("LEAVE", 64)
    else:
        import random
        rng = random.Random(int(mode))
        emit("IGNORE")
        emit("BREAK")
        emit("PUSH")
        emit("POP")
        for width in (1, 2, 4):
            emit("CONST", 17)
            param(0)
            emit("STORE" + str(width))
            emit("CONST", 17)
            emit("LOAD" + str(width))
            record()
        # The generated image is 128 KiB. Mask only the starting byte.
        for width in (1, 2, 4):
            wild = rng.randrange(1, 1 << 13) * 131072 + rng.randrange(8192)
            for addr in (-1, -2, -3, 131071, 131072, -wild & ~65536, wild):
                emit("CONST", addr)
                param(0)
                emit("STORE" + str(width))
                emit("CONST", addr)
                emit("LOAD" + str(width))
                record()
        # sp == size - 124. Exercise spill bytes and wrapping in ARG too.
        for offset in (123, 128, 255):
            param(1)
            emit("ARG", offset)
            emit("CONST", offset - 124)
            emit("LOAD4")
            record()
        emit("CONST", 40)
        emit("CONST", 17)
        emit("BLOCK_COPY", 4)
        emit("CONST", 40)
        emit("LOAD4")
        record()
        operations = OPS[11:27] + OPS[35:]
        rng.shuffle(operations)
        for op in operations:
            param(0)
            if op in ("NEGF", "CVFI") or op.endswith("F") and op != "CVIF":
                emit("CVIF")
            if op not in ("SEX8", "SEX16", "NEGI", "BCOM", "NEGF", "CVIF", "CVFI"):
                param(0 if op in OPS[11:27] and int(mode) == 71 else 1)
                if op.endswith("F"):
                    emit("CVIF")
                if op in ("LSH", "RSHI", "RSHU"):
                    emit("CONST", 31)
                    emit("BAND")
            if op in OPS[11:27]:
                emit(op, op + "_true")
                emit("CONST", 0)
                emit("CONST", op + "_done")
                emit("JUMP")
                labels[op + "_true"] = len(instructions)
                emit("CONST", 1)
                labels[op + "_done"] = len(instructions)
            else:
                emit(op)
            record()
        param(1)
        emit("ARG", 8)
        emit("CONST", "helper")
        emit("CALL")
        emit("LEAVE", 64)
        labels["helper"] = len(instructions)
        emit("ENTER", 16)
        emit("LOCAL", 24)
        emit("LOAD4")
        emit("ARG", 8)
        emit("CONST", -43)
        emit("CALL")
        emit("LEAVE", 16)
        assert {op for op, _ in instructions} == set(OPS[1:])

    code = bytearray()
    for op, arg in instructions:
        code.append(OPS.index(op))
        if arg is not None:
            code.extend(struct.pack("<B" if op == "ARG" else "<i", labels.get(arg, arg)))
    code.extend(bytes(-len(code) % 4))
    return struct.pack("<8i", 0x12721444, len(instructions), 32, len(code),
                       32 + len(code), 0, 0, 65536 + 64) + code


if __name__ == "__main__":
    name = sys.argv[1]
    sys.stdout.buffer.write(installed(name) if name in ("qagame", "cgame", "ui") else program(name))
