from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class Composition(unittest.TestCase):
    def test_render_preserves_prosody_configuration(self):
        with tempfile.TemporaryDirectory() as td:
            config = Path(td) / 'prosody.lua'
            config.write_text('VirtualHost "sim.invalid"\n')
            result = subprocess.run(
                ['python3', str(ROOT / 'tests/prosody/render-fixture-config.py'), str(config)],
                capture_output=True, text=True, check=True)
            self.assertEqual(result.stdout, config.read_text())


if __name__ == '__main__':
    unittest.main()
