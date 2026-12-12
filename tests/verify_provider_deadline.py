from pathlib import Path
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from typed.subprocess_provider import complete, DEADLINE_SECONDS

start=time.monotonic()
success=complete("success","Character",1,"mina")
elapsed_success=time.monotonic()-start
assert success.status=="success" and success.proposal["character"]=="mina"
assert success.child_reaped and elapsed_success < 1.5

start=time.monotonic()
timeout=complete("delay","Scene",2,"scene")
elapsed_timeout=time.monotonic()-start
assert timeout.status=="timeout" and timeout.failure_code=="deadline_exceeded"
assert timeout.proposal is None and timeout.child_reaped
assert DEADLINE_SECONDS <= elapsed_timeout < 1.6

error=complete("error","Character",3,"ren")
assert error.status=="error" and error.failure_code=="provider_error"
assert error.proposal is None and error.child_reaped
assert "SYNTHETIC_RAW_CHILD_DIAGNOSTIC_DO_NOT_FORWARD" not in repr(error)
print(f"PASS: local child success, {DEADLINE_SECONDS:.1f}s timeout/cleanup, typed error containment")
