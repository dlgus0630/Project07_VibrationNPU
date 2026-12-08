"""Architectural RV32I model. Memory is byte-addressed and has no RTL timing."""

from dataclasses import dataclass

MASK32 = 0xFFFFFFFF
DATA_BASE = 0x10000000


def signed(value, bits):
    sign = 1 << (bits - 1)
    return (value ^ sign) - sign


class Trap(Exception):
    def __init__(self, cause):
        self.cause = cause


@dataclass
class Event:
    pc: int
    instruction: int
    trap: int = 0
    cause: int = 0
    destination: int = 0
    value: int = 0
    store_address: int = 0
    store_data: int = 0
    store_mask: int = 0

    def values(self):
        return tuple(vars(self).values())


class Machine:
    def __init__(self, program, words):
        self.program = program
        self.data = bytearray(words * 4)
        self.initialized_bytes = set()
        self.registers = [0] * 32
        self.pc = 0
        self.coverage = set()

    def integer_result(self, word, left, right, immediate_mode):
        funct = (word >> 12) & 7
        upper = word >> 25
        if immediate_mode:
            right = signed(word >> 20, 12) & MASK32
            if funct == 1 and upper != 0:
                raise Trap(2)
            if funct == 5 and upper not in (0, 32):
                raise Trap(2)
        elif upper != 0 and not (upper == 32 and funct in (0, 5)):
            raise Trap(2)
        shift = right % 32
        arithmetic = upper == 32
        if funct == 0:
            if not immediate_mode and arithmetic:
                return "SUB", left - right
            return ("ADDI" if immediate_mode else "ADD"), left + right
        if funct == 1:
            return ("SLLI" if immediate_mode else "SLL"), left << shift
        if funct == 2:
            return ("SLTI" if immediate_mode else "SLT"), int(signed(left, 32) < signed(right, 32))
        if funct == 3:
            return ("SLTIU" if immediate_mode else "SLTU"), int(left < right)
        if funct == 4:
            return ("XORI" if immediate_mode else "XOR"), left ^ right
        if funct == 5:
            if arithmetic:
                return ("SRAI" if immediate_mode else "SRA"), signed(left, 32) >> shift
            return ("SRLI" if immediate_mode else "SRL"), left >> shift
        if funct == 6:
            return ("ORI" if immediate_mode else "OR"), left | right
        return ("ANDI" if immediate_mode else "AND"), left & right

    def access(self, event, word, base, source):
        width_code = (word >> 12) & 7
        store = word & 0x7F == 0x23
        if store:
            names = {0: "SB", 1: "SH", 2: "SW"}
            displacement = ((word >> 25) << 5) | ((word >> 7) & 31)
        else:
            names = {0: "LB", 1: "LH", 2: "LW", 4: "LBU", 5: "LHU"}
            displacement = word >> 20
        if width_code not in names:
            raise Trap(2)

        size = 1 << (width_code & 3)
        address = (base + signed(displacement, 12)) & MASK32
        start = address - DATA_BASE
        if address % size:
            raise Trap(6 if store else 4)
        if start < 0 or start + size > len(self.data):
            raise Trap(7 if store else 5)

        offsets = range(start, start + size)
        if store:
            payload = source % (1 << (size * 8))
            self.data[start:start + size] = payload.to_bytes(size, "little")
            self.initialized_bytes.update(offsets)
            # Project the byte-level store into the observable bus trace.
            lane = address % 4
            event.store_address = address - lane
            event.store_mask = ((1 << size) - 1) << lane
            event.store_data = payload << (8 * lane)
            return names[width_code], 0

        if not all(index in self.initialized_bytes for index in offsets):
            raise ValueError(f"Test attempted an uninitialized read at {address:#x}")
        value = int.from_bytes(self.data[start:start + size], "little", signed=width_code < 4)
        return names[width_code], value

    def step(self):
        pc = self.pc
        event = Event(pc, 0)
        if pc % 4 or pc // 4 >= len(self.program):
            return Event(pc, 0, 1, 0 if pc % 4 else 1)
        word = self.program[pc // 4]
        event.instruction = word
        opcode = word & 0x7F
        funct = (word >> 12) & 7
        rd = (word >> 7) & 31
        left = self.registers[(word >> 15) & 31]
        right = self.registers[(word >> 20) & 31]
        next_pc = pc + 4
        value = 0

        try:
            if opcode in (0x13, 0x33):
                name, value = self.integer_result(word, left, right, opcode == 0x13)
            elif opcode == 0x37:
                name, value = "LUI", word & 0xFFFFF000
            elif opcode == 0x17:
                name, value = "AUIPC", pc + (word & 0xFFFFF000)
            elif opcode == 0x6F:
                displacement = ((word >> 31) << 20) | (word & 0xFF000)
                displacement |= ((word >> 20) & 1) << 11 | ((word >> 21) & 0x3FF) << 1
                name, next_pc, value = "JAL", pc + signed(displacement, 21), pc + 4
            elif opcode == 0x67 and funct == 0:
                name, next_pc, value = "JALR", (left + signed(word >> 20, 12)) & ~1, pc + 4
            elif opcode == 0x63:
                conditions = {
                    0: ("BEQ", left == right), 1: ("BNE", left != right),
                    4: ("BLT", signed(left, 32) < signed(right, 32)),
                    5: ("BGE", signed(left, 32) >= signed(right, 32)),
                    6: ("BLTU", left < right), 7: ("BGEU", left >= right),
                }
                if funct not in conditions:
                    raise Trap(2)
                name, taken = conditions[funct]
                self.coverage.add(f"{name}:{'taken' if taken else 'not-taken'}")
                if taken:
                    displacement = ((word >> 31) << 12) | (((word >> 7) & 1) << 11)
                    displacement |= ((word >> 25) & 63) << 5 | ((word >> 8) & 15) << 1
                    next_pc = pc + signed(displacement, 13)
                rd = 0
            elif opcode in (0x03, 0x23):
                name, value = self.access(event, word, left, right)
                if opcode == 0x23:
                    rd = 0
            elif opcode == 0x0F and funct == 0:
                name, rd = "FENCE", 0
            elif word in (0x00000073, 0x00100073):
                self.coverage.add("ECALL" if word == 0x00000073 else "EBREAK")
                raise Trap(11 if word == 0x00000073 else 3)
            else:
                raise Trap(2)

            if next_pc % 4:
                raise Trap(0)
            self.coverage.add(name)
        except Trap as error:
            return Event(pc, word, 1, error.cause)

        self.pc = next_pc & MASK32
        if rd:
            self.registers[rd] = value & MASK32
            event.destination = rd
            event.value = self.registers[rd]
        return event

    def run(self):
        events = []
        for _ in range(2000):
            event = self.step()
            events.append(event)
            if event.trap:
                return events
        raise ValueError("Test program exceeded the architectural step limit")
