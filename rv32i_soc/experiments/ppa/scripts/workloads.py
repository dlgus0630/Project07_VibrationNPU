"""Workloads for the M1/M2 cycle comparison.

Reuses the encoders of verification/isa/programs.py (unchanged). Adds three
representative kernels and three short waveform scenarios.
"""

import ppa_common as pc  # noqa: F401  (sets sys.dont_write_bytecode first)
import sys

sys.path.insert(0, str(pc.ROOT / "verification" / "isa"))
sys.path.insert(0, str(pc.ROOT / "verification" / "pipeline"))

from programs import DATA_BASE, EBREAK, WORDS, branch, i, jump, load, r, store, suite, u  # noqa: E402
from programs_m2 import cases  # noqa: E402

MASK32 = 0xFFFFFFFF
BEQ, BNE, BLT, BGE, BLTU, BGEU = 0, 1, 4, 5, 6, 7
ADD, SLL, XOR, SRL, OR = 0, 1, 4, 5, 6


class Asm:
    """Minimal label resolver on top of the existing encoders."""

    def __init__(self):
        self.items, self.labels = [], {}

    def label(self, name):
        self.labels[name] = len(self.items)

    def emit(self, *words):
        self.items.extend(words)

    def li(self, rd, value):
        value &= MASK32
        upper = (value + 0x800) & 0xFFFFF000
        lower = (value - upper) & 0xFFF
        self.emit(u(rd, upper), i(rd, rd, lower))

    def b(self, left, right, funct, target):
        self.items.append(("b", left, right, funct, target))

    def assemble(self):
        words = []
        for index, item in enumerate(self.items):
            if isinstance(item, tuple):
                _, left, right, funct, target = item
                words.append(branch(left, right, funct, (self.labels[target] - index) * 4))
            else:
                words.append(item)
        if len(words) > WORDS:
            raise ValueError("Program does not fit the bench IMEM")
        return words


def fill_words(asm, base_reg, count, seed, step, cursor=22, value=6, constant=7, counter=5, tag="fill"):
    """Store `count` words value, value+step, ... starting at base_reg (init loop)."""
    asm.emit(i(cursor, base_reg, 0))
    asm.li(value, seed)
    asm.li(constant, step)
    asm.emit(i(counter, 0, count))
    asm.label(tag)
    asm.emit(store(cursor, value, 0), r(value, value, constant, ADD), i(cursor, cursor, 4), i(counter, counter, -1))
    asm.b(counter, 0, BNE, tag)


MEMCPY_WORDS = 64
CHECKSUM_WORDS = 64
SORT_WORDS = 16


def kernel_memcpy():
    """Word copy loop: init 64 source words, then lw/sw copy (load-use on the store)."""
    asm = Asm()
    asm.li(20, DATA_BASE)
    asm.li(21, DATA_BASE + 0x400)
    fill_words(asm, 20, MEMCPY_WORDS, 0x12345678, 0x9E3779B9)
    asm.emit(i(5, 0, MEMCPY_WORDS))
    asm.label("copy")
    asm.emit(load(8, 20, 0), store(21, 8, 0), i(20, 20, 4), i(21, 21, 4), i(5, 5, -1))
    asm.b(5, 0, BNE, "copy")
    asm.emit(EBREAK)
    return asm.assemble()


def kernel_checksum():
    """Fletcher-style sums plus a rotate-xor over 64 words; results stored at +0x200."""
    asm = Asm()
    asm.li(20, DATA_BASE)
    asm.li(21, DATA_BASE + 0x200)
    fill_words(asm, 20, CHECKSUM_WORDS, 0x0BADF00D, 0x6C078965)
    asm.emit(i(5, 0, CHECKSUM_WORDS), i(9, 0, 0), i(10, 0, 0), i(11, 0, 0))
    asm.label("sum")
    asm.emit(load(8, 20, 0), r(9, 9, 8, ADD), r(10, 10, 9, ADD), r(11, 11, 8, XOR),
             i(12, 11, 5, SLL), i(13, 11, 27, SRL), r(11, 12, 13, OR),
             i(20, 20, 4), i(5, 5, -1))
    asm.b(5, 0, BNE, "sum")
    asm.emit(store(21, 9, 0), store(21, 10, 4), store(21, 11, 8), EBREAK)
    return asm.assemble()


def kernel_bubble_sort():
    """Signed bubble sort of 16 xorshift words: data-dependent taken/not-taken branches."""
    asm = Asm()
    asm.li(20, DATA_BASE)
    asm.emit(i(22, 20, 0))
    asm.li(6, 0x2545F491)
    asm.emit(i(5, 0, SORT_WORDS))
    asm.label("fill")
    asm.emit(i(12, 6, 13, SLL), r(6, 6, 12, XOR), i(12, 6, 17, SRL), r(6, 6, 12, XOR),
             i(12, 6, 5, SLL), r(6, 6, 12, XOR), store(22, 6, 0), i(22, 22, 4), i(5, 5, -1))
    asm.b(5, 0, BNE, "fill")
    asm.emit(i(14, 0, SORT_WORDS - 1))
    asm.label("outer")
    asm.emit(i(23, 20, 0), i(15, 14, 0))
    asm.label("inner")
    asm.emit(load(8, 23, 0), load(9, 23, 4))
    asm.b(9, 8, BGE, "noswap")
    asm.emit(store(23, 9, 0), store(23, 8, 4))
    asm.label("noswap")
    asm.emit(i(23, 23, 4), i(15, 15, -1))
    asm.b(15, 0, BNE, "inner")
    asm.emit(i(14, 14, -1))
    asm.b(14, 0, BNE, "outer")
    asm.emit(EBREAK)
    return asm.assemble()


KERNELS = {
    "k_memcpy": kernel_memcpy,
    "k_checksum": kernel_checksum,
    "k_bubble_sort": kernel_bubble_sort,
}


def _words(data, offset, count):
    return [int.from_bytes(data[offset + 4 * n: offset + 4 * n + 4], "little") for n in range(count)]


def _signed(value):
    return value - (1 << 32) if value & 0x80000000 else value


def check_kernel(name, machine):
    """Functional sanity of the kernel itself on the golden model's final state."""
    data = machine.data
    if name == "k_memcpy":
        source = _words(data, 0, MEMCPY_WORDS)
        expected = [(0x12345678 + n * 0x9E3779B9) & MASK32 for n in range(MEMCPY_WORDS)]
        assert source == expected, "memcpy source init mismatch"
        assert _words(data, 0x400, MEMCPY_WORDS) == source, "memcpy destination mismatch"
    elif name == "k_checksum":
        values = [(0x0BADF00D + n * 0x6C078965) & MASK32 for n in range(CHECKSUM_WORDS)]
        s1 = s2 = rot = 0
        for value in values:
            s1 = (s1 + value) & MASK32
            s2 = (s2 + s1) & MASK32
            rot ^= value
            rot = ((rot << 5) | (rot >> 27)) & MASK32
        assert _words(data, 0x200, 3) == [s1, s2, rot], "checksum result mismatch"
    elif name == "k_bubble_sort":
        state, generated = 0x2545F491, []
        for _ in range(SORT_WORDS):
            state ^= (state << 13) & MASK32
            state ^= state >> 17
            state ^= (state << 5) & MASK32
            generated.append(state)
        result = _words(data, 0, SORT_WORDS)
        assert [_signed(v) for v in result] == sorted(_signed(v) for v in generated), "sort mismatch"
        assert result != generated, "sort input was already ordered"
    return True


def wave_scenarios():
    """Short programs for the waveform/cycle-table scenarios: (program, condition)."""
    return {
        "w_load_use": ([u(20, DATA_BASE), i(1, 0, 7), store(20, 1, 0), load(2, 20, 0),
                        r(3, 2, 2, ADD), i(4, 3, 1), EBREAK], "C0"),
        "w_taken_branch": ([i(1, 0, 1), i(2, 0, 1), branch(1, 2, BEQ, 12), i(3, 0, 0x111),
                            i(4, 0, 0x222), i(5, 0, 5), i(6, 5, 1), EBREAK], "C0"),
        "w_data_wait": ([u(20, DATA_BASE), i(1, 0, 42), store(20, 1, 0), load(2, 20, 0),
                         i(3, 0, 3), r(4, 2, 3, ADD), EBREAK], "C1"),
    }


def performance_workloads():
    """All programs runnable on both cores, in report order, with their group."""
    isa = suite()
    m2 = cases()
    workloads = {name: ("isa_m1", program) for name, program in isa.items()}
    for name, program in m2.items():
        if name not in workloads:
            workloads[name] = ("hazard_m2", program)
    for name, build in KERNELS.items():
        workloads[name] = ("kernel", build())
    return workloads
