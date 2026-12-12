"""Exercise the explicit Character invitation-action line protocol through the real CLI."""
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import threading

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from typed.local_http_provider import LocalHTTPProvider, ProviderBridge

prompts = []
active = 0
max_active = 0
lock = threading.Lock()


class ModelFixture(BaseHTTPRequestHandler):
    def do_POST(self):
        global active, max_active
        assert self.path == '/completion'
        assert self.headers.get('Authorization') == 'Bearer test-only-token'
        request = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        prompt = request['prompt']
        with lock:
            active += 1
            max_active = max(max_active, active)
        try:
            prompts.append(prompt)
            if 'Write the next public café beat' in prompt:
                content = 'The café has a little brass bell above the door.'
            elif 'coffee on Saturday' in prompt:
                content = "ACTION=ACCEPT|I'd love to join you for coffee."
            elif 'art gallery opening' in prompt:
                content = "ACTION=DECLINE|Thanks for asking, but galleries are not for me."
            elif 'live jazz' in prompt:
                content = 'I need to check what my week looks like.'
            elif 'weekend hike' in prompt:
                content = 'ACTION=OPEN|I need to check if I can make that.'
            elif 'garden walk' in prompt:
                content = 'ACTION=JUMP|Sure, that sounds fun.'
            else:
                self.send_error(400)
                return
            raw = json.dumps({'content': content}).encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
        finally:
            with lock:
                active -= 1

    def log_message(self, *_args):
        pass


server = ThreadingHTTPServer(('127.0.0.1', 0), ModelFixture)
thread = threading.Thread(target=server.serve_forever, daemon=True)
thread.start()
db_path = None
try:
    host, port = server.server_address
    provider = LocalHTTPProvider(f'http://{host}:{port}', 'test-only-token', 2.0)
    with ProviderBridge(provider) as bridge:
        env = os.environ.copy()
        env['SCENESIM_PROVIDER_BRIDGE_URL'] = bridge.url
        commands = '\n'.join([
            '/invite mina coffee on Saturday',
            '/invite ren visit the art gallery opening',
            '/invite ren listen to live jazz',
            '/invite mina go on a weekend hike',
            '/invite mina take a garden walk',
            '/room PUBLIC_INVITATION_ROOM_CHECK',
            '/roomlog',
            '/invitations',
            '/quit',
            '',
        ])
        run = subprocess.run(['/usr/bin/lua', 'scripts/play_fixture.lua'], cwd=ROOT,
                             input=commands, text=True, capture_output=True,
                             timeout=20, env=env, check=False)
        assert run.returncode == 0, run.stderr
        assert 'Invitation accepted | coffee on Saturday' in run.stdout
        assert 'Invitation declined | visit the art gallery opening' in run.stdout
        assert 'Invitation open | listen to live jazz' in run.stdout
        assert 'Invitation open | go on a weekend hike' in run.stdout
        assert 'Invitation open | take a garden walk' in run.stdout
        assert 'Mina: I am listening. Tell me a little more.' in run.stdout
        assert 'visit the art gallery opening' not in run.stdout.split('Room turn')[1].split('\n')[0]
        match = re.search(r'SQLite session: (.+)', run.stdout)
        assert match
        db_path = Path(match.group(1))

    assert len(prompts) == 6, len(prompts)
    scene_prompts = [p for p in prompts if 'Write the next public café beat' in p]
    character_prompts = [p for p in prompts if 'You are Mina (' in p or 'You are Ren (' in p]
    assert len(scene_prompts) == 1 and len(character_prompts) == 5
    roles = ['Scene' if 'Write the next public café beat' in p else
             ('Character:mina' if 'You are Mina (' in p else 'Character:ren') for p in prompts]
    assert roles == ['Scene', 'Character:mina', 'Character:ren', 'Character:ren',
                     'Character:mina', 'Character:mina'], roles
    for prompt in scene_prompts:
        for marker in ('coffee on Saturday', 'art gallery opening', 'live jazz', 'weekend hike', 'garden walk', 'Would you like to'):
            assert marker not in prompt
    assert 'coffee on Saturday' in character_prompts[0]
    assert 'art gallery opening' in character_prompts[1]
    assert 'live jazz' in character_prompts[2]
    assert 'weekend hike' in character_prompts[3]
    assert 'garden walk' in character_prompts[4]
    assert max_active == 1, max_active

    with sqlite3.connect(db_path) as db:
        events = db.execute('SELECT kind,character,text,fact,fact_value FROM events ORDER BY seq').fetchall()
        room = db.execute("SELECT text FROM outbox WHERE channel='room'").fetchall()
    invitations = [e for e in events if e[0] == 'invitation']
    decisions = [e for e in events if e[0] == 'invitation_decision']
    assert sum(e[0] == 'scene_beat' for e in events) == 1
    assert [row[4] for row in invitations] == ['open'] * 5
    assert [(row[1], row[4]) for row in decisions] == [('mina', 'accepted'), ('ren', 'declined')]
    assert room == [('mina is listening in the café.',)]
    assert all(activity not in room[0][0] for activity in
               ('coffee on Saturday', 'art gallery opening', 'live jazz', 'weekend hike', 'garden walk'))

    reopened = subprocess.run(['/usr/bin/lua', 'scripts/play_fixture.lua', '--db', str(db_path)],
                              cwd=ROOT, input='/invitations\n/roomlog\n/quit\n', text=True,
                              capture_output=True, timeout=10, check=False)
    assert reopened.returncode == 0, reopened.stderr
    for status, activity in (('accepted', 'coffee on Saturday'), ('declined', 'visit the art gallery opening'),
                             ('open', 'listen to live jazz'), ('open', 'go on a weekend hike'),
                             ('open', 'take a garden walk')):
        assert f'| {status} | {activity}' in reopened.stdout
    roomlog = reopened.stdout.split('Room turn')
    assert len(roomlog) == 2
    assert all(activity not in roomlog[1] for activity in
               ('coffee on Saturday', 'art gallery opening', 'live jazz', 'weekend hike', 'garden walk'))
    print('PASS: model-provider invitation accept/decline/open parsing, untagged and malformed fallback, privacy and SQLite replay')
finally:
    server.shutdown()
    server.server_close()
    thread.join(timeout=2)
    if db_path:
        for suffix in ('', '-wal', '-shm'):
            Path(str(db_path) + suffix).unlink(missing_ok=True)
