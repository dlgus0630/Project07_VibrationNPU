"""Focused hazard sequences in addition to the frozen M1 ISA regression."""
from programs import DATA_BASE, EBREAK, FENCE, WORDS, branch, i, load, r, store, suite, u


def cases():
    base = u(20, DATA_BASE)
    outside = u(21, DATA_BASE + WORDS * 4)
    return {
        **suite(),
        "raw_chain": [i(1, 0, 1), i(1, 1, 4), r(2, 1, 1, 0), r(3, 1, 2, 0),
                      base, store(20, 3, 0), load(3, 20, 0), r(4, 3, 1, 0), store(20, 4, 4),
                      load(5, 20, 4), branch(5, 4, 0, 8), store(20, 0, 4), EBREAK],
        "mem_wait_branch": [base, i(1, 0, 99), store(20, 1, 0), load(2, 20, 0),
                            branch(1, 1, 0, 8), store(20, 0, 0), load(3, 20, 0), EBREAK],
        "older_load_fault": [base, outside, load(2, 21, 0), branch(0, 0, 0, 8),
                             store(20, 0, 0), store(20, 0, 4), EBREAK],
        "store_fault": [base, outside, store(21, 0, 0), store(20, 0, 0), EBREAK],
        "wb_retained_during_wait": [base, store(20, 0, 0), i(1, 0, 33), load(2, 20, 0),
                                    store(20, 1, 4), FENCE, load(3, 20, 4), EBREAK],
    }
