import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
import yaml

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('seed', ROOT / 'deploy/render-seed.py')
seed = importlib.util.module_from_spec(spec)
spec.loader.exec_module(seed)
BOOT = ('#!/bin/bash\nset -e\ninstall-config\n' + seed.START + 'configure-firewall\n' + seed.SERVICE)


class SeedStartup(unittest.TestCase):
    def template(self, boot=BOOT):
        return yaml.safe_dump({'write_files': [{'path': '/usr/local/sbin/scenesim-firstboot',
                                                'content': boot}], 'runcmd': [['/usr/local/sbin/scenesim-firstboot']]})

    def test_render_order_and_repeatability(self):
        rendered = seed.render(self.template())
        self.assertEqual(rendered, seed.render(self.template()))
        config = yaml.safe_load(rendered)
        files = {f['path']: f for f in config['write_files']}
        boot = files['/usr/local/sbin/scenesim-firstboot']['content']
        self.assertLess(boot.index('configure-firewall'), boot.index(seed.HELPER))
        self.assertLess(boot.index(seed.HELPER), boot.index(seed.PROBE))
        self.assertEqual(files[seed.HELPER]['content'], (ROOT / 'deploy/guest-services.sh').read_text())
        self.assertEqual(config['runcmd'], [['/usr/local/sbin/scenesim-firstboot']])
        with self.assertRaises(ValueError):
            seed.render(rendered)

    def test_unknown_sequence_rejected(self):
        with self.assertRaises(ValueError):
            seed.render(self.template('unexpected'))

    def test_health_failure_and_repeat(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            log = root / 'calls'
            for command in ('systemctl', 'timeout'):
                p = root / command
                p.write_text('#!/bin/sh\nprintf "%s\\n" "$(basename "$0") $*" >> "$CALL_LOG"\n'
                             '[ "$(basename "$0")" != "$FAIL_COMMAND" ]\n')
                p.chmod(0o700)
            for failure in ('', 'systemctl', 'timeout', ''):
                log.unlink(missing_ok=True)
                env = dict(os.environ, PATH=f'{root}:/usr/bin:/bin', CALL_LOG=str(log), FAIL_COMMAND=failure)
                result = subprocess.run(['bash', str(ROOT / 'deploy/guest-health.sh')], env=env, capture_output=True)
                calls = log.read_text()
                self.assertEqual(result.returncode == 0, not failure)
                self.assertEqual('timeout ' in calls, failure != 'systemctl')
                if failure != 'systemctl':
                    for flag in ('-starttls xmpp', '-verify_hostname sim.prd.inet', '-verify_return_error', '-CAfile'):
                        self.assertIn(flag, calls)


if __name__ == '__main__':
    unittest.main()
