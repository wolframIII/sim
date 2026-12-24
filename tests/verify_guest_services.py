"""Exercise guest startup with fake commands; never touch host services."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / 'deploy/guest-services.sh'


class GuestServices(unittest.TestCase):
    def run_fixture(self, failure=''):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            log = root / 'calls'
            fake = '#!/bin/sh\ncall="$(basename "$0") $*"\nprintf "%s\\n" "$call" >> "$CALL_LOG"\n[ "$call" != "$FAIL_CALL" ]\n'
            for name in ('prosodyctl', 'systemctl'):
                path = root / name
                path.write_text(fake)
                path.chmod(0o700)
            env = dict(os.environ, PATH=f'{root}:/usr/bin:/bin', CALL_LOG=str(log), FAIL_CALL=failure)
            result = subprocess.run(['/bin/bash', str(SCRIPT)], env=env, text=True, capture_output=True)
            return result, log.read_text().splitlines()

    def test_start_order(self):
        result, calls = self.run_fixture()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, ['prosodyctl check config', 'systemctl enable prosody.service',
                                 'systemctl restart prosody.service', 'systemctl is-active --quiet prosody.service'])

    def test_fail_closed_at_each_stage(self):
        for call, stage, count in [('prosodyctl check config', 'configuration', 1),
                                   ('systemctl enable prosody.service', 'enable', 2),
                                   ('systemctl restart prosody.service', 'start', 3),
                                   ('systemctl is-active --quiet prosody.service', 'active', 4)]:
            with self.subTest(stage=stage):
                result, calls = self.run_fixture(call)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(len(calls), count)
                self.assertIn(f'failed at {stage}', result.stderr)


if __name__ == '__main__':
    unittest.main()
