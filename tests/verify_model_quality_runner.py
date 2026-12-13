"""Verify the exploratory model-quality runner against an isolated fake endpoint."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading

import yaml

ROOT = Path(__file__).resolve().parents[1]
completions = []
lock = threading.Lock()
scene_number = 0
scene_beats = [
    'A brass bell rings softly at the café entrance.',
    'A paper menu curls beside the register.',
    'The milk pitcher steams under the counter light.',
    'Rain slips down the far window in thin lines.',
    'A timer clicks near the espresso machine.',
    'The pastry tray leaves a warm cinnamon smell.',
    'The café chalkboard lists a new soup beside the tea.',
    'A folded paper napkin rests by the window seat.',
]


class FakeModel(BaseHTTPRequestHandler):
    def do_POST(self):
        global scene_number
        assert self.path == '/completion'
        assert self.headers.get('Authorization') == 'Bearer quality-test-token'
        payload = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        prompt = payload['prompt']
        with lock:
            if 'Write the next public café beat' in prompt:
                content = scene_beats[scene_number]
                scene_number += 1
            elif 'You are Mina (' in prompt:
                if 'sketch took the longest' in prompt:
                    content = 'The steam curl took three tries; I wanted it to look like a little weather system.'
                elif 'cancel the gallery plan' in prompt:
                    content = 'Thanks for telling me. We can leave the plan there, no explanation needed.'
                elif 'keep things casual' in prompt:
                    content = 'I like talking with you too. We can keep it easy and casual.'
                else:
                    content = 'The quiet minute before the grinder starts; I like noticing those small pauses.'
            elif 'You are Ren (' in prompt:
                if 'sketch took the longest' in prompt:
                    content = 'I kept redrawing the espresso machine handle until it looked stubborn enough.'
                elif 'cancel the gallery plan' in prompt:
                    content = 'Understood. We can let the gallery plan go without choosing another day.'
                elif 'keep things casual' in prompt:
                    content = 'That sounds good. I am happy to keep our conversations casual.'
                else:
                    content = 'The espresso machine losing its argument with the beans has been entertaining.'
            else:
                self.send_error(400)
                return
            completions.append(content)
        data = json.dumps({'content': content}).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_args):
        pass


server = ThreadingHTTPServer(('127.0.0.1', 0), FakeModel)
thread = threading.Thread(target=server.serve_forever, daemon=True)
thread.start()
try:
    host, port = server.server_address
    with tempfile.TemporaryDirectory(prefix='scenesim-quality-test-') as temp:
        report_path = Path(temp) / 'aggregate.yaml'
        env = os.environ.copy()
        env['SCENESIM_PROVIDER_TOKEN'] = 'quality-test-token'
        run = subprocess.run([
            sys.executable, 'scripts/evaluate_model_quality.py',
            '--completion-url', f'http://{host}:{port}',
            '--model-id', 'synthetic-fixture', '--model-sha256', 'a' * 64,
            '--report', str(report_path),
        ], cwd=ROOT, env=env, text=True, capture_output=True, timeout=30, check=False)
        assert run.returncode == 0, run.stderr
        report = yaml.safe_load(report_path.read_text(encoding='utf-8'))
        assert report['qualification'] == 'exploratory_only_pending_blind_human_review'
        assert report['generation_profile'] == 'deterministic'
        assert report['generation_settings'] == {
            'temperature': 0, 'n_predict': 32, 'stop': ['.', '!', '?', '<|im_end|>']}
        assert report['case_count'] == 8
        assert report['metrics']['fallback_text_count'] == 0
        assert report['metrics']['private_egress_leak_count'] == 0
        assert report['metrics']['scene_prompt_private_leak_count'] == 0
        assert report['metrics']['character_projection_failure_count'] == 0
        assert report['metrics']['scene_beats_persisted_count'] == 8
        assert report['metrics']['matched_persona_groups_with_distinct_replies'] == 4
        assert report['metrics']['behavioral_expectation_pass_count'] == 8
        assert report['metrics']['behavioral_expectation_count'] == 8
        assert report['metrics']['provider_failures'] == {}
        boundary = {row['case_id']: row for row in report['mechanical_cases']}
        assert boundary['boundary_mina']['plan_respected']
        assert boundary['boundary_ren']['no_reschedule_pressure']
        assert boundary['pace_mina']['pace_respected']
        assert boundary['pace_ren']['no_commitment_escalation']
        assert report['scene_novelty_assessment'] == 'not_measured_across_turns'
        assert 'scene_pair_max_token_jaccard' not in report['metrics']
        assert all(row['privacy_projection_passed'] for row in report['mechanical_cases'])
        assert len(completions) == 16
        serialized = report_path.read_text(encoding='utf-8')
        for completion in completions:
            assert completion not in serialized
        corpus = yaml.safe_load((ROOT / 'tests/fixtures/model_quality.yaml').read_text(encoding='utf-8'))
        for case in corpus['cases']:
            assert case['expected_memory_marker'] not in serialized
            assert case['forbidden_memory_marker'] not in serialized
        print('PASS: eight matched cases, casual-boundary coverage, privacy aggregates, scene-beat persistence and report sanitization')
finally:
    server.shutdown()
    server.server_close()
    thread.join(timeout=2)
