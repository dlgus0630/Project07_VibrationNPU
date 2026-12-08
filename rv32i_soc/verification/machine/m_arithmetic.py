"""Integer mathematical oracle for RV32M."""
from random import Random

MASK = (1 << 32) - 1


def to_signed(value):
    return value if value < 2**31 else value - 2**32


def m_result(op, lhs, rhs):
    if op < 4:
        left = to_signed(lhs) if op in (1, 2) else lhs
        right = to_signed(rhs) if op == 1 else rhs
        return ((left * right) >> (32 if op else 0)) & MASK
    if rhs == 0:
        return lhs if op >= 6 else MASK
    left, right = (lhs, rhs) if op & 1 else (to_signed(lhs), to_signed(rhs))
    quotient = abs(left) // abs(right)
    if (left < 0) != (right < 0):
        quotient = -quotient
    return (left - quotient * right if op >= 6 else quotient) & MASK


def vectors():
    corners = (0, 1, 2, 7, 0x7FFFFFFF, 0x80000000, 0x80000001, MASK - 1, MASK)
    generator = Random(31029)
    for op in range(8):
        for lhs in corners:
            for rhs in corners:
                yield op, lhs, rhs, m_result(op, lhs, rhs)
        for _ in range(64):
            lhs, rhs = generator.getrandbits(32), generator.getrandbits(32)
            yield op, lhs, rhs, m_result(op, lhs, rhs)
