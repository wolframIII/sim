"""Render the fixture's Prosody configuration through the cloud-init renderer."""
import importlib.util
from pathlib import Path
import sys
import yaml

root = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('seed', root / 'deploy/render-seed.py')
seed = importlib.util.module_from_spec(spec)
spec.loader.exec_module(seed)

config = Path(sys.argv[1]).read_text()
boot = '#!/bin/bash\nset -e\n' + seed.START + seed.SERVICE
template = yaml.safe_dump({'write_files': [
    {'path': '/etc/prosody/prosody.cfg.lua', 'content': config},
    {'path': '/usr/local/sbin/scenesim-firstboot', 'content': boot},
], 'runcmd': [['/usr/local/sbin/scenesim-firstboot']]})
rendered = yaml.safe_load(seed.render(template))
files = {item['path']: item['content'] for item in rendered['write_files']}
assert seed.HELPER in files and seed.PROBE in files
assert seed.PROBE in files['/usr/local/sbin/scenesim-firstboot']
sys.stdout.write(files['/etc/prosody/prosody.cfg.lua'])
