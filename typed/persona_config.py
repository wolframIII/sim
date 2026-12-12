"""Validated YAML authoring data for the two adult café characters."""
from pathlib import Path
import re

import yaml

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "config/personas.yaml"
PERSONA_IDS = {"mina", "ren"}


def load_personas(path: Path = CONFIG) -> dict[str, dict]:
    data = yaml.safe_load(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or set(data) != {"schema", "characters"} or data["schema"] != 1:
        raise ValueError("unsupported persona authoring schema")
    characters = data["characters"]
    if not isinstance(characters, dict) or set(characters) != PERSONA_IDS:
        raise ValueError("persona configuration must define Mina and Ren only")
    validated = {}
    for persona_id, fields in characters.items():
        if not isinstance(fields, dict) or set(fields) != {"name", "age", "style", "initial_mood"}:
            raise ValueError("invalid persona field set")
        if not isinstance(fields["name"], str) or not re.fullmatch(r"[A-Z][a-z]{1,39}", fields["name"]):
            raise ValueError("invalid persona display name")
        if type(fields["age"]) is not int or not 18 <= fields["age"] <= 100:
            raise ValueError("all playable personas must be adults")
        for field, maximum in (("style", 200), ("initial_mood", 80)):
            value = fields[field]
            if not isinstance(value, str) or not value.strip() or len(value) > maximum \
                    or re.search(r"[\t\r\n\x00-\x1f\x7f]", value):
                raise ValueError("invalid persona voice field")
        validated[persona_id] = dict(fields)
    return validated
