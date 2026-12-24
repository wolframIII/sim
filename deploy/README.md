# Guest service startup

`guest-services.sh` checks Prosody configuration, enables and restarts the service, and verifies that it is active. Run it inside the dedicated guest after installing packages, configuration and certificates. It reports the failing stage and exits on error.

The offline test `python3 tests/verify_guest_services.py` substitutes command fixtures and checks ordering and failure propagation. It does not verify a real guest, TLS, XMPP delivery or Gajim. The existing VM seed has not been changed to invoke this script. Integrating it requires a reviewed seed update and the existing authorized guest recovery procedure.
