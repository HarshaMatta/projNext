import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest

SPEC = importlib.util.spec_from_file_location('native_checks', Path(__file__).resolve().parents[1] / 'native_checks.py')
n = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(n)


class NativeRunnerResults(unittest.TestCase):
    def test_failure_retains_output_and_cannot_be_hidden_by_other_successes(self):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / 'failed.log'
            result = n.run_logged([sys.executable, '-c', 'print("retained failure evidence"); raise SystemExit(65)'], log, 10)
            self.assertEqual(result['exit_code'], 65)
            self.assertIn('retained failure evidence', log.read_text())
            self.assertEqual(n.overall_exit([{'passed': True}, {'passed': False}]), 1)
            self.assertEqual(n.overall_exit([]), 1)

    def test_hanging_check_is_bounded_and_retains_partial_output(self):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / 'timeout.log'
            result = n.run_logged([sys.executable, '-c', 'import time; print("started", flush=True); time.sleep(30)'], log, 0.1)
            self.assertEqual(result['exit_code'], 124)
            self.assertTrue(result['timed_out'])
            self.assertIn('started', log.read_text())


if __name__ == '__main__':
    unittest.main()
