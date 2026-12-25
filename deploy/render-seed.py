"""Add reviewed startup assets to a SceneSim cloud-config template."""
import argparse
from pathlib import Path
import yaml

HERE = Path(__file__).resolve().parent
START = 'prosodyctl check config\n'
SERVICE = ('systemctl enable prosody.service\n'
           'systemctl restart prosody.service\n'
           'systemctl is-active --quiet prosody.service\n')
HELPER = '/usr/local/sbin/scenesim-guest-services'
PROBE = '/usr/local/sbin/scenesim-guest-health'


def render(source):
    data = yaml.safe_load(source)
    files = data['write_files']
    boot = [f for f in files if f.get('path') == '/usr/local/sbin/scenesim-firstboot']
    if len(boot) != 1 or any(f.get('path') in (HELPER, PROBE) for f in files):
        raise ValueError('unexpected or already rendered seed')
    script = boot[0]['content']
    if script.count(START) != 1 or script.count(SERVICE) != 1:
        raise ValueError('unrecognized firstboot service sequence')
    if script.index(START) > script.index(SERVICE):
        raise ValueError('unexpected startup order')
    script = script.replace(START, '', 1).replace(SERVICE, f'{HELPER}\n{PROBE}\n', 1)
    boot[0]['content'] = script
    for target, name in ((HELPER, 'guest-services.sh'), (PROBE, 'guest-health.sh')):
        files.append(dict(path=target, owner='root:root', permissions='0755',
                          content=(HERE / name).read_text()))
    return '#cloud-config\n' + yaml.safe_dump(data, sort_keys=False)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('template', type=Path)
    args = parser.parse_args()
    print(render(args.template.read_text()), end='')
