#!/usr/bin/env python3
"""Check generation waits for three fresh alpha slots after a history break."""
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class LsfgHistoryTest(unittest.TestCase):
    def test_alpha_history_must_be_refilled_after_every_gap(self):
        source = r'''
#include <assert.h>
#include "lsfg.h"

int main(void) {
    uint32_t warm_frames = 0;
    const lsfg_plan cold = {0, 0};
    const lsfg_plan warm = {3, 1};
    assert(lsfg_history_generations(&warm_frames, cold) == 0);
    assert(lsfg_history_generations(&warm_frames, warm) == 0);
    assert(lsfg_history_generations(&warm_frames, warm) == 0);
    assert(lsfg_history_generations(&warm_frames, warm) == 3);
    assert(lsfg_history_generations(&warm_frames, warm) == 3);

    assert(lsfg_history_generations(&warm_frames, cold) == 0);
    assert(lsfg_history_generations(&warm_frames, warm) == 0);
    assert(lsfg_history_generations(&warm_frames, cold) == 0);
    assert(lsfg_history_generations(&warm_frames, warm) == 0);
    assert(lsfg_history_generations(&warm_frames, warm) == 0);
    assert(lsfg_history_generations(&warm_frames, warm) == 3);
    return 0;
}
'''
        with tempfile.TemporaryDirectory(prefix='totk-lsfg-history-') as directory:
            src, binary = Path(directory) / 'test.c', Path(directory) / 'test'
            src.write_text(source)
            subprocess.run(['cc', '-std=c11', '-Wall', '-Wextra', '-Werror', '-I',
                            str(ROOT / 'runtime/nvn/vulkan/lsfg'), str(src), '-o', str(binary)], check=True)
            subprocess.run([str(binary)], check=True)


if __name__ == '__main__':
    unittest.main()
