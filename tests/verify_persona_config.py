#!/usr/bin/env python3
"""Validate authored persona data and the fixed Lua bridge contract."""
from pathlib import Path
import subprocess
import sys
import tempfile

import yaml

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from typed.persona_config import CONFIG, load_personas


def main() -> None:
    personas = load_personas()
    assert set(personas) == {"mina", "ren"}
    assert personas["mina"]["age"] == 26 and personas["ren"]["age"] == 28
    generator = subprocess.run(
        ["python3", "scripts/generate_persona_data.py", "--check"], cwd=ROOT,
        check=True, text=True, capture_output=True,
    )
    assert "PASS:" in generator.stdout

    original = yaml.safe_load(CONFIG.read_text(encoding="utf-8"))
    invalid_cases = []
    underage = yaml.safe_load(yaml.safe_dump(original))
    underage["characters"]["mina"]["age"] = 17
    invalid_cases.append(underage)
    extra = yaml.safe_load(yaml.safe_dump(original))
    extra["characters"]["third"] = dict(extra["characters"]["mina"])
    invalid_cases.append(extra)
    delimiter = yaml.safe_load(yaml.safe_dump(original))
    delimiter["characters"]["mina"]["style"] = "warm\tunexpected"
    invalid_cases.append(delimiter)
    for invalid in invalid_cases:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "personas.yaml"
            path.write_text(yaml.safe_dump(invalid), encoding="utf-8")
            try:
                load_personas(path)
            except ValueError:
                continue
            raise AssertionError("invalid persona configuration was accepted")
    print("PASS: YAML persona schema, adult/two-persona constraints, generated Lua parity")


if __name__ == "__main__":
    main()
