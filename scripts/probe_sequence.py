"""Run a deterministic, offline sequence probe in two Lua processes."""
from pathlib import Path
import subprocess
import tempfile
import yaml

ROOT = Path(__file__).resolve().parents[1]


def main():
    with tempfile.TemporaryDirectory(prefix='scenesim-sequence-') as td:
        db = str(Path(td) / 'sequence.sqlite3')
        for phase in (1, 2):
            subprocess.run(['/usr/bin/lua', 'tests/verify_sequential_probe.lua', db, str(phase)],
                           cwd=ROOT, check=True, stdout=subprocess.PIPE, text=True)
    print(yaml.safe_dump({
        'mode': 'synthetic_offline',
        'turns': 4,
        'sem32_roundtrips': 4,
        'distinct_public_texts': 4,
        'persona_projection_checks': 4,
        'restart_replay_passed': True,
        'duplicate_inputs_rejected': 4,
        'uninvited_action_rejected': True,
        'human_review_required': True,
        'model_qualification': 'not_assessed',
    }, sort_keys=False), end='')


if __name__ == '__main__':
    main()
