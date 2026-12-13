"""Exercise the actual café CLI with the Lua DBI store in a cached container."""

import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
IMAGE = os.environ.get("SCENESIM_PROSODY_IMAGE", "docker.io/prosodyim/prosody:13.0")
CONTAINERS: list[str] = []


def podman(args, **kwargs):
    return subprocess.run(["podman", *args], check=True, text=True,
                          capture_output=True, timeout=30, **kwargs)


def run_cli(commands: str, host_db: Path, container_number: int,
            seed_db: Path | None = None) -> str:
    name = f"scenesim-dbi-cli-{os.getpid()}-{container_number}"
    CONTAINERS.append(name)
    podman([
        "create", "--interactive", "--pull=never", "--network", "none",
        "--name", name,
        "--workdir", "/tmp", "--env", "SCENESIM_STORE_BACKEND=lua-dbi",
        "--entrypoint", "lua", IMAGE, "/tmp/scripts/play_fixture.lua",
        "--db", "/tmp/session.sqlite3",
    ])
    podman(["cp", str(ROOT / "scripts"), f"{name}:/tmp"])
    podman(["cp", str(ROOT / "typed"), f"{name}:/tmp"])
    if seed_db:
        podman(["cp", str(seed_db), f"{name}:/tmp/session.sqlite3"])
    result = subprocess.run(["podman", "start", "--attach", "--interactive", name],
                            input=commands, text=True, capture_output=True,
                            timeout=30, check=False)
    if result.returncode != 0:
        raise RuntimeError("DBI CLI container failed")
    podman(["cp", f"{name}:/tmp/session.sqlite3", str(host_db)])
    return result.stdout


try:
    subprocess.run(["podman", "image", "exists", IMAGE], check=True, timeout=10)
    with tempfile.TemporaryDirectory(prefix="scenesim-dbi-cli-") as temp:
        temp_path = Path(temp)
        first_db = temp_path / "first.sqlite3"
        first = run_cli(
            "/remember mina secret=MINA_DBI_CLI_PRIVATE\n"
            "/remember ren secret=REN_DBI_CLI_PRIVATE\n"
            "/privacy\n"
            "/dm mina What are you sketching?\n"
            "/dm ren May I see the sketch?\n"
            "/room Hello from the public room\n"
            "/roomlog\n/quit\n",
            first_db, 1,
        )
        assert "Store: Lua DBI SQLite" in first
        assert "PRIVACY PASS:" in first
        assert "Mina:" in first and "Ren:" in first and "café: " in first
        assert "MINA_DBI_CLI_PRIVATE" not in first
        assert "REN_DBI_CLI_PRIVATE" not in first

        with sqlite3.connect(first_db) as db:
            assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
            assert db.execute("SELECT count(*) FROM events WHERE kind='speech'").fetchone() == (2,)
            room = db.execute(
                "SELECT e.text,o.text FROM events e JOIN outbox o ON o.input_id=e.input_id "
                "WHERE e.kind='input' AND e.channel='room'"
            ).fetchone()
            assert room == ("Hello from the public room", "mina is listening in the café.")
            assert "MINA_DBI_CLI_PRIVATE" not in room[1]
            assert "REN_DBI_CLI_PRIVATE" not in room[1]

        reopened = temp_path / "reopened.sqlite3"
        second = run_cli("/state\n/privacy\n/roomlog\n/quit\n", reopened, 2, first_db)
        assert "Store: Lua DBI SQLite" in second
        assert "Turn 3 | café" in second
        assert "PRIVACY PASS:" in second
        assert "Room turn 3 | You: Hello from the public room" in second
        assert "What are you sketching?" not in second
        assert "May I see the sketch?" not in second
        assert "MINA_DBI_CLI_PRIVATE" not in second
        assert "REN_DBI_CLI_PRIVATE" not in second
        with sqlite3.connect(reopened) as db:
            assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
    print("PASS: actual café CLI on Lua DBI, private projection, room filtering and new-process SQLite reopen")
finally:
    for name in CONTAINERS:
        subprocess.run(["podman", "rm", "--force", name], check=False,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=15)
