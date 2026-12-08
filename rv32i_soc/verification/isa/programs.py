"""Instruction images for unit-independent architectural regression."""

from random import Random

WORDS = 1024  # TB depth. Production interface specifies the initial 16-KiB regions.
DATA_BASE = 0x10000000
EBREAK = 0x00100073
ECALL = 0x00000073
FENCE = 0x0FF0000F


def i(rd, rs1, value, funct=0, opcode=0x13):
    return (value & 0xFFF) << 20 | rs1 << 15 | funct << 12 | rd << 7 | opcode


def r(rd, rs1, rs2, funct, upper=0):
    return upper << 25 | rs2 << 20 | rs1 << 15 | funct << 12 | rd << 7 | 0x33


def u(rd, value, opcode=0x37):
    return value & 0xFFFFF000 | rd << 7 | opcode


def store(rs1, rs2, offset, funct=2):
    offset &= 0xFFF
    return offset >> 5 << 25 | rs2 << 20 | rs1 << 15 | funct << 12 | (offset & 31) << 7 | 0x23


def load(rd, rs1, offset, funct=2):
    return i(rd, rs1, offset, funct, 0x03)


def branch(left, right, funct, displacement):
    bits = displacement & 0x1FFF
    return ((bits >> 12) << 31 | ((bits >> 5) & 63) << 25 | right << 20 | left << 15 |
            funct << 12 | ((bits >> 1) & 15) << 8 | ((bits >> 11) & 1) << 7 | 0x63)


def jump(rd, displacement):
    bits = displacement & 0x1FFFFF
    return (bits >> 20 << 31 | ((bits >> 1) & 0x3FF) << 21 | ((bits >> 11) & 1) << 20 |
            bits & 0xFF000 | rd << 7 | 0x6F)


def directed():
    # x1 = -1, x2 = 1, x3 = INT_MIN. x20 points to data memory.
    code = [i(1, 0, -1), i(2, 0, 1), u(3, 0x80000000), u(20, DATA_BASE),
            i(0, 1, 5), i(4, 0, 0), u(5, -4096, 0x17)]
    code.extend(r(6 + fn, 3, 2, fn) for fn in range(8))
    code.extend([r(14, 0, 2, 0, 32), r(15, 3, 2, 5, 32)])
    code.extend(i(6 + fn, 3, 31 if fn in (1, 5) else -16, fn) for fn in range(8))
    code.append(i(15, 3, 0x41F, 5))
    code.extend([store(20, 3, 0), store(20, 1, 1, 0), store(20, 1, 2, 1), FENCE])
    code.extend(load(6 + fn, 20, 0 if fn == 2 else (1 if fn in (0, 4) else 2), fn)
                for fn in (0, 1, 2, 4, 5))
    code.extend([u(21, DATA_BASE + WORDS * 4),
                 store(21, 1, -1, 0), load(16, 21, -1, 4), load(0, 20, 0)])

    # Each predicate runs both ways. Poison stores detect wrong-path execution.
    for fn, tests in {
        0: ((2, 2), (1, 2)), 1: ((1, 2), (2, 2)),
        4: ((1, 2), (2, 1)), 5: ((2, 1), (1, 2)),
        6: ((2, 1), (1, 2)), 7: ((1, 2), (2, 1)),
    }.items():
        taken, not_taken = tests
        code.extend([branch(*taken, fn, 8), store(20, 1, 4),
                     branch(*not_taken, fn, 8), i(17, 17, 1)])
    code.extend([i(18, 0, 3), i(18, 18, -1), branch(18, 0, 1, -4)])
    code.extend([jump(19, 8), store(20, 1, 4), u(22, 0, 0x17),
                 i(23, 22, 13, opcode=0x67), store(20, 1, 4), i(24, 23, 0),
                 EBREAK])
    return code


def randomized(seed):
    rng = Random(seed)
    code = [u(20, DATA_BASE), *(i(rd, 0, rng.randrange(-2048, 2048)) for rd in range(1, 20))]
    for offset in range(0, 64, 4):
        code.append(store(20, rng.randrange(1, 20), offset))
    for _ in range(160):
        fn = rng.randrange(8)
        rd, left, right = [rng.randrange(20) for _ in range(3)]
        operation = rng.randrange(4)
        if operation == 0:
            upper = 32 if fn in (0, 5) and rng.randrange(2) else 0
            code.append(r(rd, left, right, fn, upper))
        elif operation == 1:
            immediate = rng.randrange(-2048, 2048)
            if fn in (1, 5):
                immediate = rng.randrange(32)
                if fn == 5 and rng.randrange(2):
                    immediate += 0x400
            code.append(i(rd, left, immediate, fn))
        elif operation == 2:
            width = rng.randrange(3)
            offset = rng.randrange(64) & ~((1 << width) - 1)
            code.append(store(20, right, offset, width))
        else:
            width = rng.choice([0, 1, 2, 4, 5])
            offset = rng.randrange(64) & ~((1 << (width & 3)) - 1)
            code.append(load(rd, 20, offset, width))
    return [*code, ECALL]


def suite():
    base = u(20, DATA_BASE)
    outside = u(20, DATA_BASE + WORDS * 4)
    return {
        "directed": directed(),
        "random_42": randomized(42),
        "random_2026": randomized(2026),
        "ecall": [ECALL],
        "illegal": [0xFFFFFFFF],
        "illegal_shift": [i(1, 0, 0x400, 1)],
        "fence_i": [0x0000100F],
        "branch_align": [branch(0, 0, 0, 2)],
        "untaken_unaligned": [branch(0, 0, 1, 2), EBREAK],
        "jal_align": [jump(1, 2)],
        "jalr_align": [i(1, 0, 3, opcode=0x67)],
        "load_align": [base, load(1, 20, 1, 1)],
        "store_align": [base, store(20, 0, 2)],
        "load_access": [outside, load(1, 20, 0)],
        "x0_load_access": [outside, load(0, 20, 0)],
        "store_access": [outside, store(20, 0, 0)],
        "fetch_access": [jump(1, WORDS * 4)],
    }
