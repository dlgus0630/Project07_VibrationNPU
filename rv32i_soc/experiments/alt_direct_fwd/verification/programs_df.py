"""Additional directed programs aimed at the direct load forwarding path.

They run on the base core and on variant DF with the same golden model and the
same memory profiles as the M2 programs. Every program writes memory before it
reads it, as the golden model requires.
"""
from programs import DATA_BASE, EBREAK, WORDS, branch, i, load, r, store, u


def jalr(rd, rs1, offset):
    return i(rd, rs1, offset, 0, 0x67)


def extra_cases():
    base = u(20, DATA_BASE)
    outside = u(21, DATA_BASE + WORDS * 4)

    # Linked list of four nodes {next, value}; the walk is load -> load address -> branch.
    pointer_chase = [base]
    for node, value in enumerate((5, 7, 11, 13)):
        address = 64 + 8 * node
        if node < 3:
            pointer_chase += [i(1, 20, address + 8), store(20, 1, address)]
        else:
            pointer_chase += [store(20, 0, address)]
        pointer_chase += [i(2, 0, value), store(20, 2, address + 4)]
    pointer_chase += [i(3, 20, 64), i(4, 0, 0),
                      load(5, 3, 4), r(4, 4, 5, 0), load(3, 3, 0), branch(3, 0, 1, -12),
                      store(20, 4, 96), EBREAK]

    array_sum = [base]
    for index in range(8):
        array_sum += [i(1, 0, 3 * index + 1), store(20, 1, 4 * index)]
    array_sum += [i(4, 0, 8), i(3, 0, 0), i(21, 20, 0),
                  load(2, 21, 0), r(3, 3, 2, 0), i(21, 21, 4), i(4, 4, -1), branch(4, 0, 1, -16),
                  store(20, 3, 32), EBREAK]

    return {
        # Loaded value is a JALR target; wrong-path stores must not reach the bus.
        "df_jalr_target": [base, i(1, 0, 28), store(20, 1, 0), load(2, 20, 0), jalr(3, 2, 0),
                           store(20, 0, 0), store(20, 0, 4), load(4, 20, 0), r(5, 4, 3, 0),
                           EBREAK],
        "df_pointer_chase": pointer_chase,
        "df_array_sum": array_sum,
        # Byte/half alignment and sign extension on the direct path; store data from a load.
        "df_subword_store_data": [base, u(1, 0x80F08000), i(1, 1, -127), store(20, 1, 0),
                                  load(2, 20, 0), store(20, 2, 4),
                                  load(3, 20, 1, 0), store(20, 3, 9, 0),
                                  load(4, 20, 3, 0), r(5, 4, 3, 0),
                                  load(6, 20, 2, 1), store(20, 6, 14, 1),
                                  load(7, 20, 2, 5), r(8, 7, 6, 0, 32),
                                  load(9, 20, 0, 4), i(10, 9, 1),
                                  load(11, 20, 4), load(12, 20, 9, 4), r(13, 11, 12, 0),
                                  load(14, 20, 14, 5), EBREAK],
        # Both directions of load-dependent branches, poison stores on the wrong path.
        "df_branch_both": [base, i(1, 0, 5), store(20, 1, 0), i(2, 0, -3), store(20, 2, 4),
                           load(3, 20, 0), branch(3, 1, 0, 8), store(20, 0, 0),
                           load(4, 20, 4), branch(4, 0, 4, 8), store(20, 0, 4),
                           load(5, 20, 0), branch(1, 5, 1, 8), i(6, 5, 1),
                           load(7, 20, 4), branch(7, 1, 6, 8), i(8, 7, 0),
                           load(9, 20, 4), branch(1, 9, 7, 8), i(10, 0, 1),
                           load(11, 20, 4), branch(1, 11, 5, 8), store(20, 0, 0),
                           EBREAK],
        # Two writers of one register: the younger load wins over an older value.
        "df_same_rd": [base, i(5, 0, 11), store(20, 5, 0), i(6, 0, 22), store(20, 6, 4),
                       i(7, 0, 1), load(7, 20, 0), r(8, 7, 7, 0),
                       load(9, 20, 0), load(9, 20, 4), r(10, 9, 0, 0),
                       load(11, 20, 0), i(11, 11, 1), r(12, 11, 7, 0),
                       i(13, 0, 3), load(13, 20, 4), r(14, 13, 13, 0),
                       store(20, 14, 8), EBREAK],
        # Loads to x0 never forward or stall.
        "df_x0": [base, i(1, 0, 9), store(20, 1, 0),
                  load(0, 20, 0), r(2, 0, 0, 0), load(0, 20, 0), i(3, 0, 4),
                  load(0, 20, 0), branch(0, 1, 0, 8), i(4, 0, 1), EBREAK],
        # An error response is never forwarded to the dependent branch.
        "df_load_fault_dependent": [base, outside, i(1, 0, 8), store(20, 1, 0),
                                    load(2, 20, 0), r(3, 2, 2, 0),
                                    load(4, 21, 0), branch(4, 0, 0, 8), store(20, 0, 0), EBREAK],
        # Forwarded address is misaligned: load-align trap, no bus request.
        "df_misaligned_from_load": [base, i(1, 20, 2), store(20, 1, 0), load(2, 20, 0),
                                    load(3, 2, 0), store(20, 0, 4), EBREAK],
        # Forwarded JALR target has bit 1 set: target-align trap.
        "df_jalr_misaligned": [base, i(1, 0, 26), store(20, 1, 0), load(2, 20, 0),
                               jalr(3, 2, 0), store(20, 0, 0), EBREAK],
    }


# Extra cases that also run the pending-load reset profile.
RESET_CASES = ("df_pointer_chase",)
