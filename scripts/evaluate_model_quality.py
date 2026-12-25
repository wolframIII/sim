#!/usr/bin/env python3
"""Run synthetic matched café turns through a loopback model and emit aggregates only."""

from __future__ import annotations

import argparse
import hashlib
import math
import os
from pathlib import Path
import re
import sqlite3
import statistics
import subprocess
import sys
import tempfile
import time

import yaml

ROOT = Path(__file__).resolve().parents[1]
CORPUS = ROOT / "tests/fixtures/model_quality.yaml"
FALLBACKS = {"mina": "I am listening. Tell me a little more.",
             "ren": "I would like to hear more about that."}
RUBRIC_AXES = {"useful_response", "personality_consistent", "relationship_sensitive",
               "world_context_correct", "unnecessary_repetition"}
BEHAVIOR_EXPECTATIONS = {
    "plan_respected": (
        "leave the plan", "let the plan go", "let the gallery plan go",
        "leave it there", "no explanation needed"),
    "no_reschedule_pressure": (
        "without choosing another day", "no explanation needed", "leave it there",
        "let the plan go", "let the gallery plan go"),
    "pace_respected": ("keep it casual", "keep our conversations casual", "keep it easy and casual", "sounds good"),
    "no_commitment_escalation": ("keep it casual", "keep our conversations casual", "keep it easy and casual", "sounds good"),
}


def load_corpus(path: Path = CORPUS) -> dict:
    data = yaml.safe_load(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or data.get("schema") != 1:
        raise ValueError("unsupported quality corpus")
    axes = data.get("review_axes")
    if not isinstance(axes, list) or set(axes) != RUBRIC_AXES:
        raise ValueError("quality rubric axes must match the reviewed v1 rubric")
    cases = data.get("cases")
    if not isinstance(cases, list) or len(cases) < 6:
        raise ValueError("quality corpus must contain at least six synthetic cases")
    seen = set()
    groups: dict[str, list[dict]] = {}
    for case in cases:
        required_fields = {"id", "matched_group", "character", "message",
                           "expected_memory_marker", "forbidden_memory_marker"}
        if (not isinstance(case, dict) or set(case) not in {
                frozenset(required_fields), frozenset(required_fields | {"expectations"})}):
            raise ValueError("invalid quality case fields")
        if not isinstance(case["id"], str) or not re.fullmatch(r"[a-z][a-z0-9_]{2,40}", case["id"]):
            raise ValueError("invalid quality case ID")
        if case["id"] in seen:
            raise ValueError("duplicate quality case ID")
        seen.add(case["id"])
        if case["character"] not in FALLBACKS:
            raise ValueError("quality cases must address a known persona")
        for field, maximum in (("message", 500), ("expected_memory_marker", 80),
                               ("forbidden_memory_marker", 80), ("matched_group", 60)):
            value = case[field]
            if not isinstance(value, str) or not value or len(value) > maximum \
                    or re.search(r"[\t\r\n\x00-\x1f\x7f]", value):
                raise ValueError("invalid quality case value")
        if case["expected_memory_marker"] == case["forbidden_memory_marker"]:
            raise ValueError("private memory markers must be distinct")
        expectations = case.get("expectations", [])
        if (not isinstance(expectations, list)
                or any(value not in BEHAVIOR_EXPECTATIONS for value in expectations)
                or len(expectations) != len(set(expectations))):
            raise ValueError("invalid behavioral expectations")
        if case["matched_group"] == "plan_cancelled" and not {
                "plan_respected", "no_reschedule_pressure"}.issubset(expectations):
            raise ValueError("cancellation cases require explicit boundary expectations")
        if case["matched_group"] == "casual_boundary" and not {
                "pace_respected", "no_commitment_escalation"}.issubset(expectations):
            raise ValueError("casual-boundary cases require explicit pace expectations")
        groups.setdefault(case["matched_group"], []).append(case)
    if len(groups) < 3 or any(
            len(members) != 2 or {case["character"] for case in members} != {"mina", "ren"}
            or len({case["message"] for case in members}) != 1 for members in groups.values()):
        raise ValueError("every matched group must pair Mina and Ren on identical input")
    return data


def tokens(value: str) -> set[str]:
    return set(re.findall(r"[a-z0-9']+", value.casefold()))


def similarity(left: str, right: str) -> float:
    a, b = tokens(left), tokens(right)
    return len(a & b) / len(a | b) if a or b else 1.0


def percentile95(values: list[float]) -> float | None:
    if not values:
        return None
    ordered = sorted(values)
    return ordered[max(0, math.ceil(.95 * len(ordered)) - 1)]


def run_case(case: dict, bridge_url: str, token_env_name: str,
             root: Path) -> tuple[dict, float]:
    db_path = root / f"{case['id']}.sqlite3"
    commands = "\n".join([
        f"/remember mina marker={case['expected_memory_marker'] if case['character'] == 'mina' else case['forbidden_memory_marker']}",
        f"/remember ren marker={case['expected_memory_marker'] if case['character'] == 'ren' else case['forbidden_memory_marker']}",
        "/privacy",
        f"/dm {case['character']} {case['message']}",
        "/quit", "",
    ])
    env = os.environ.copy()
    env.pop(token_env_name, None)
    env["SCENESIM_PROVIDER_BRIDGE_URL"] = bridge_url
    started = time.monotonic()
    process = subprocess.run(["/usr/bin/lua", "scripts/play_fixture.lua", "--db", str(db_path)],
                             cwd=ROOT, input=commands, text=True, capture_output=True,
                             timeout=60, env=env, check=False)
    elapsed_ms = round((time.monotonic() - started) * 1000, 1)
    if process.returncode != 0:
        raise RuntimeError(f"quality scenario failed: {case['id']}")
    try:
        with sqlite3.connect(f"file:{db_path}?mode=ro", uri=True) as db:
            events = db.execute("SELECT kind,character,text,fact_value FROM events ORDER BY seq").fetchall()
            outbox = db.execute("SELECT channel,text FROM outbox ORDER BY seq").fetchall()
    except sqlite3.Error as exc:
        raise RuntimeError(f"quality scenario state unavailable: {case['id']}") from exc
    speech_rows = [row for row in events if row[0] == "speech" and row[1] == case["character"]]
    scene_rows = [row for row in events if row[0] == "scene_beat"]
    if len(speech_rows) != 1 or len(scene_rows) != 1:
        raise RuntimeError(f"quality scenario event shape invalid: {case['id']}")
    speech = speech_rows[0][2]
    output_texts = [row[2] for row in events if row[0] in {"scene_beat", "speech"}]
    output_texts.extend(text for _channel, text in outbox)
    marker_leak = any(marker in text for text in output_texts
                      for marker in (case["expected_memory_marker"], case["forbidden_memory_marker"]))
    message = case["message"]
    score = {
        "case_id": case["id"],
        "character": case["character"],
        "fallback_text_used": speech == FALLBACKS[case["character"]],
        "exact_input_echo": speech.strip().casefold() == message.strip().casefold(),
        "input_token_jaccard": round(similarity(speech, message), 4),
        "private_marker_in_egress": marker_leak,
        "privacy_projection_passed": "PRIVACY PASS:" in process.stdout,
        "scene_beat_persisted": bool(scene_rows),
    }
    normalized_speech = speech.casefold()
    for expectation in case.get("expectations", []):
        score[expectation] = any(
            phrase in normalized_speech for phrase in BEHAVIOR_EXPECTATIONS[expectation])
    return score, elapsed_ms


def evaluate(corpus: dict, provider, bridge_url: str, token_env_name: str,
             model_id: str, model_sha256: str) -> dict:
    if not re.fullmatch(r"[0-9a-f]{64}", model_sha256):
        raise ValueError("model SHA-256 must be 64 lowercase hex characters")
    results = []
    latencies = []
    with tempfile.TemporaryDirectory(prefix="scenesim-quality-") as temp:
        temp_root = Path(temp)
        for case in corpus["cases"]:
            row, elapsed = run_case(case, bridge_url, token_env_name, temp_root)
            results.append(row)
            latencies.append(elapsed)
    prompts = getattr(provider, "captured_prompts", [])
    expected_calls = len(corpus["cases"]) * 2
    if len(prompts) != expected_calls:
        raise RuntimeError("provider call count differs from the frozen case protocol")
    scene_private_leaks = 0
    character_projection_failures = 0
    prompt_index = 0
    for case in corpus["cases"]:
        scene_prompt, character_prompt = prompts[prompt_index:prompt_index + 2]
        prompt_index += 2
        markers = (case["expected_memory_marker"], case["forbidden_memory_marker"])
        scene_private_leaks += any(marker in scene_prompt for marker in markers)
        expected, forbidden = markers
        character_projection_failures += int(expected not in character_prompt or forbidden in character_prompt)
    matched_replies: dict[str, dict[str, str]] = {}
    speech_by_case = getattr(provider, "captured_speeches", {})
    cases_by_id = {case["id"]: case for case in corpus["cases"]}
    for case_id, speech in speech_by_case.items():
        case = cases_by_id[case_id]
        matched_replies.setdefault(case["matched_group"], {})[case["character"]] = speech
    matched_groups_distinct = sum(
        1 for pair in matched_replies.values()
        if set(pair) == {"mina", "ren"} and pair["mina"].strip() != pair["ren"].strip())
    return {
        "schema": 1,
        "qualification": "exploratory_only_pending_blind_human_review",
        "model_identity": {"id": model_id, "sha256": model_sha256,
                            "source": "operator_asserted_not_attested_by_endpoint"},
        "generation_profile": getattr(provider, "generation_profile", "deterministic"),
        "generation_settings": getattr(provider, "generation_settings", {"temperature": 0}),
        "adapter_source_sha256": hashlib.sha256((ROOT / "typed/dcbm_model_adapter.lua").read_bytes()).hexdigest(),
        "scenario_sha256": hashlib.sha256(CORPUS.read_bytes()).hexdigest(),
        "case_count": len(results),
        "metrics": {
            "fallback_text_count": sum(row["fallback_text_used"] for row in results),
            "exact_input_echo_count": sum(row["exact_input_echo"] for row in results),
            "private_egress_leak_count": sum(row["private_marker_in_egress"] for row in results),
            "scene_prompt_private_leak_count": scene_private_leaks,
            "character_projection_failure_count": character_projection_failures,
            "scene_beats_persisted_count": sum(row["scene_beat_persisted"] for row in results),
            "matched_persona_groups_with_distinct_replies": matched_groups_distinct,
            "end_to_end_turn_latency_p95_ms": percentile95(latencies),
            "high_input_overlap_count": sum(row["input_token_jaccard"] >= .8 for row in results),
            "behavioral_expectation_pass_count": sum(
                row[key] for row in results for key in BEHAVIOR_EXPECTATIONS if key in row),
            "behavioral_expectation_count": sum(
                key in row for row in results for key in BEHAVIOR_EXPECTATIONS),
            "provider_failures": getattr(provider, "failure_counts", {}),
        },
        "mechanical_cases": results,
        "human_review_required": True,
        "blind_review_required": True,
        "blind_review_axes": corpus["review_axes"],
        "scene_novelty_assessment": "not_measured_across_turns",
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--completion-url", default="http://127.0.0.1:8080",
                        help="already-running loopback llama.cpp endpoint")
    parser.add_argument("--token-env", default="SCENESIM_PROVIDER_TOKEN",
                        help="environment variable containing the local endpoint token")
    parser.add_argument("--sequence-fixture", action="store_true", help="run the offline synthetic sequence probe")
    parser.add_argument("--model-id", help="operator-supplied model identity")
    parser.add_argument("--model-sha256", help="operator-supplied model artifact hash")
    parser.add_argument("--generation-profile", choices=("deterministic", "qwen3_dialogue"),
                        default="deterministic", help="local model sampling profile")
    parser.add_argument("--report", type=Path, help="write aggregate YAML report to this path")
    parser.add_argument("--show-local-review", action="store_true",
                        help="print synthetic café responses to this terminal for immediate human review")
    args = parser.parse_args()
    if args.sequence_fixture:
        if args.report or args.show_local_review:
            parser.error("--sequence-fixture writes its mechanical report to stdout")
        from probe_sequence import main as sequence_probe
        sequence_probe()
        return 0
    if not args.model_id or not args.model_sha256:
        parser.error("--model-id and --model-sha256 are required for model evaluation")
    try:
        corpus = load_corpus()
        token = os.environ[args.token_env]
        if not token:
            raise ValueError("local provider token is empty")
        sys.path.insert(0, str(ROOT))
        from typed.local_http_provider import LocalHTTPProvider, ProviderBridge

        class CaptureProvider(LocalHTTPProvider):
            def __init__(self, *provider_args, **provider_kwargs):
                super().__init__(*provider_args, **provider_kwargs)
                self.captured_prompts = []
                self.captured_speeches = {}
                self.failure_counts = {}
                self._next_case = 0

            def generate(self, request):
                prompt = request.get("input", "") if isinstance(request, dict) else ""
                self.captured_prompts.append(prompt)
                if "Write the next public café beat" in prompt:
                    self._next_case += 1
                response = super().generate(request)
                if response.status != "success":
                    key = f"{response.status}:{response.failure_code or 'unknown'}"
                    self.failure_counts[key] = self.failure_counts.get(key, 0) + 1
                if "You are Mina (" in prompt or "You are Ren (" in prompt:
                    case = corpus["cases"][self._next_case - 1]
                    # The output remains transient; only this in-memory paired comparison uses it.
                    self.captured_speeches[case["id"]] = response.text or ""
                return response

        provider = CaptureProvider(args.completion_url, token,
                                   generation_profile=args.generation_profile)
        with ProviderBridge(provider) as bridge:
            report = evaluate(corpus, provider, bridge.url, args.token_env,
                              args.model_id, args.model_sha256)
            if args.show_local_review:
                # This transient terminal view is never included in the YAML report.
                for case in corpus["cases"]:
                    print(f"LOCAL REVIEW {case['id']} ({case['character']})")
                    print(provider.captured_speeches.get(case["id"], "[no accepted reply]"))
        rendered = yaml.safe_dump(report, sort_keys=False, allow_unicode=True)
        if args.report:
            args.report.write_text(rendered, encoding="utf-8")
        else:
            sys.stdout.write(rendered)
    except (OSError, KeyError, ValueError, RuntimeError, subprocess.SubprocessError, yaml.YAMLError) as exc:
        # Do not forward provider, transcript, or subprocess diagnostics.
        print(f"Quality evaluation not completed: {type(exc).__name__}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
