#!/usr/bin/env python3
"""Deterministic host coverage of refresh gating and fixed-2x overload recovery."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class LsfgBudgetTest(unittest.TestCase):
    def test_refresh_and_overload_pause_recovery(self):
        source = r'''
#include <assert.h>
#include "lsfg_budget.h"
int main(void) {
    LsfgBudget b = {0};
    assert(lsfg_budget_step(&b, 1, 0, 1.0/30) == LSFG_BUDGET_REFRESH);
    b = (LsfgBudget){0};
    assert(lsfg_budget_step(&b, 2, 60, 1.0/60) == LSFG_BUDGET_REFRESH);
    b = (LsfgBudget){0};
    double now = 10;
    for (int i = 0; i < 40; i++) {
        assert(lsfg_budget_step(&b, now, 60, 1.0/30) == LSFG_BUDGET_READY);
        b.generated = 1;
        now += 1.0/30;
    }
    int state = 0;
    for (int i = 0; i < 3; i++) {
        b.generated = 1;
        now += 0.050;
        state = lsfg_budget_step(&b, now, 60, 1.0/30);
    }
    assert(state == LSFG_BUDGET_PAUSED);
    assert(!b.generated);
    for (int i = 0; i < 120; i++) {
        now += 1.0/30;
        assert(lsfg_budget_step(&b, now, 60, 1.0/30) == LSFG_BUDGET_PAUSED);
    }
    now += 1.1;
    assert(lsfg_budget_step(&b, now, 60, 1.0/30) == LSFG_BUDGET_READY);
    b = (LsfgBudget){0};
    assert(lsfg_budget_step(&b, now, 120, 1.0/60) == LSFG_BUDGET_READY);
    return 0;
}
'''
        with tempfile.TemporaryDirectory(prefix="las-lsfg-budget-") as work:
            src, binary = Path(work) / "test.c", Path(work) / "test"
            src.write_text(source)
            subprocess.run(["cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-I",
                            str(ROOT / "runtime/nvn/vulkan"), str(src), "-o", str(binary)], check=True)
            subprocess.run([str(binary)], check=True)


if __name__ == "__main__": unittest.main()
