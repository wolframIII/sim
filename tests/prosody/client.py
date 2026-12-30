"""Tiny nbxmpp client used only by the disposable loopback Prosody check."""

import os
import sys

from gi.repository import Gio, GLib
from nbxmpp.client import Client
from nbxmpp.const import ConnectionProtocol, ConnectionType, Mode
from nbxmpp.namespaces import Namespace
from nbxmpp.protocol import Message, Presence


port = int(sys.argv[1])
mode = sys.argv[2]
loop = GLib.MainLoop()
client = Client(log_context="SceneSim loopback test")
client.set_domain("sim.invalid")
client.set_username("player")
client.set_resource("scenesim-e2e")
client.set_password("fixture-only-pass")
client.set_mode(Mode.CLIENT)
ca_file = os.environ.get("SCENESIM_FIXTURE_CA")
if ca_file:
    Gio.TlsBackend.get_default().set_default_database(Gio.TlsFileDatabase.new(ca_file))
client.set_custom_host(f"127.0.0.1:{port}", ConnectionProtocol.TCP,
                       ConnectionType.START_TLS if ca_file else ConnectionType.PLAIN)
client.set_mechs(["PLAIN"])
seen = {"dm": False, "trigger": False, "room": False, "joined": False}
failure = []
finished = False
sm_ack_h_values = []
sm_ack_progress = {"baseline": None, "wait_scheduled": False, "attempts": 0}
resume_state = {"expected": False, "reconnecting": False, "succeeded": False,
                "duplicate_baseline": None, "target_baseline": None, "replay_verified": False}
delivered_ids = set()
duplicate_deliveries = 0
duplicates_by_key = {}
replay_key = ("mina@sim.invalid", "xmpp-dm-mina-restart-seed:dm:player")
reply_bodies = {
    "I like how you notice the little things. What are you drawing?",
    "I'd enjoy that. Shall we pick a day together when we both know our schedules?",
    "mina is listening in the café.",
}

send_nonza = client.send_nonza


def observe_nonza(stanza, *args, **kwargs):
    if (hasattr(stanza, "getName") and stanza.getName() == "a"
            and stanza.getNamespace() == Namespace.STREAM_MGMT):
        sm_ack_h_values.append(stanza.getAttr("h"))
    return send_nonza(stanza, *args, **kwargs)


client.send_nonza = observe_nonza


def finish(ok, message):
    global finished
    if finished:
        return False
    finished = True
    if not ok:
        failure.append(message)
    print(message)

    def disconnect_and_quit():
        try:
            client.disconnect(immediate=True)
        except Exception:
            pass
        loop.quit()
        return False

    GLib.idle_add(disconnect_and_quit)
    return False


def on_connected(_client, _signal):
    if ca_file and not client.is_stream_secure:
        finish(False, "FAIL: TLS was not negotiated")
        return
    if mode == "seed":
        message = Message(to="mina@sim.invalid", body="LOOPBACK_PRIVATE_DM", typ="chat")
        message.setID("restart-seed")
        client.send_stanza(message)
        GLib.timeout_add_seconds(
            1, lambda: finish(not seen["dm"],
                              "PASS: input committed with no egress before restart"
                              if not seen["dm"] else "FAIL: reply escaped before restart")
        )
    else:
        trigger = Message(to="ren@sim.invalid", body="RECOVERY_TRIGGER", typ="chat")
        trigger.setID("restart-trigger")
        client.send_stanza(trigger)
        presence = Presence(to="cafe@rooms.sim.invalid/player")
        presence.addChild("x", namespace="http://jabber.org/protocol/muc")
        client.send_stanza(presence)


def on_failure(_client, _signal, *args):
    failure.append(str(args))
    finish(False, "FAIL: loopback XMPP connection failed")


def finish_recovery_after_ack():
    sm_ack_progress["attempts"] += 1
    baseline = sm_ack_progress["baseline"]
    if baseline is not None and len(sm_ack_h_values) > baseline:
        if len(delivered_ids) != 3 or duplicate_deliveries != 3:
            failure.append(
                f"expected three unique replies and three duplicate deliveries; got {len(delivered_ids)} and {duplicate_deliveries}"
            )
            finish(False, "FAIL: recipient stable-ID duplicate check did not match")
            return False
        if not client.resumeable:
            failure.append("nbxmpp did not receive a resumable stream session")
            finish(False, "FAIL: XMPP stream resumption was not offered")
            return False
        resume_state["expected"] = True
        client.disconnect(immediate=True)
        return False
    if sm_ack_progress["attempts"] >= 20:
        failure.append("nbxmpp did not acknowledge a server stanza after the first recovered DM")
        finish(False, "FAIL: no post-DM XMPP stream-management acknowledgment observed")
        return False
    return True


def reconnect_after_drop():
    if finished or not resume_state["expected"] or resume_state["reconnecting"]:
        return False
    resume_state["reconnecting"] = True
    client.connect()
    return False


def on_disconnected(_client, _signal):
    if resume_state["expected"] and not resume_state["reconnecting"]:
        GLib.timeout_add(100, reconnect_after_drop)


def finish_after_resume():
    if (len(delivered_ids) != 3
            or duplicate_deliveries != resume_state["duplicate_baseline"] + 1
            or duplicates_by_key.get(replay_key, 0) != resume_state["target_baseline"] + 1):
        failure.append(
            f"post-resume replay changed delivery counts: {len(delivered_ids)} unique and {duplicate_deliveries} duplicates"
        )
        finish(False, "FAIL: post-resume stable-ID repeat was not suppressed exactly once")
        return False
    resume_state["expected"] = False
    resume_state["replay_verified"] = True
    finish(True, "PASS: SQLite recovery, stable-ID dedupe, post-resume repeat, XEP-0198 acknowledgment and stream resumption")
    return False


def on_resume_successful(_client, _signal):
    if not resume_state["expected"]:
        failure.append("unexpected XMPP stream resumption")
        finish(False, "FAIL: unexpected XMPP stream resumption")
        return
    resume_state["succeeded"] = True
    resume_state["duplicate_baseline"] = duplicate_deliveries
    resume_state["target_baseline"] = duplicates_by_key.get(replay_key, 0)
    replay = Message(to="mina@sim.invalid", body="SCENESIM_FIXTURE_REPLAY:restart-seed", typ="chat")
    replay.setID("post-resume-replay-request")
    client.send_stanza(replay)
    GLib.timeout_add(250, finish_after_resume)


def on_resume_failed(_client, _signal):
    failure.append("XMPP stream resumption failed")
    finish(False, "FAIL: XMPP stream resumption failed")


def on_stanza(_client, _signal, stanza):
    global duplicate_deliveries
    joined_presence = (
        stanza.getName() == "presence"
        and stanza.getAttr("from") == "cafe@rooms.sim.invalid/player"
    )
    if joined_presence and not seen["joined"]:
        seen["joined"] = True
        message = Message(to="cafe@rooms.sim.invalid", body="PUBLIC_ROOM_MARKER", typ="groupchat")
        message.setID("restart-room")
        client.send_stanza(message)
    if stanza.getName() != "message":
        return
    body = stanza.getTagData("body") or ""
    kind = stanza.getAttr("type")
    if mode == "recover" and body in reply_bodies:
        origin_id = stanza.getTag("origin-id", namespace="urn:xmpp:sid:0")
        stable_id = origin_id.getAttr("id") if origin_id is not None else None
        if not stable_id or stable_id != stanza.getAttr("id"):
            failure.append("reply did not preserve its stable origin-id")
            finish(False, "FAIL: stable origin-id missing or changed")
            return
        delivery_key = (stanza.getAttr("from"), stable_id)
        if delivery_key in delivered_ids:
            duplicate_deliveries += 1
            duplicates_by_key[delivery_key] = duplicates_by_key.get(delivery_key, 0) + 1
            return
        delivered_ids.add(delivery_key)
    if mode == "seed" and kind == "chat" and body == "I like how you notice the little things. What are you drawing?":
        seen["dm"] = True
        return
    if mode != "recover":
        return
    if kind == "chat" and body == "I like how you notice the little things. What are you drawing?":
        if stanza.getAttr("id") != "xmpp-dm-mina-restart-seed:dm:player":
            failure.append("recovered delivery did not keep its stable ID")
            finish(False, "FAIL: recovered DM delivery ID changed")
            return
        seen["dm"] = True
        sm_ack_progress["baseline"] = len(sm_ack_h_values)
    if kind == "chat" and body == "I'd enjoy that. Shall we pick a day together when we both know our schedules?":
        if stanza.getAttr("id") != "xmpp-dm-ren-restart-trigger:dm:player":
            failure.append("new DM delivery did not keep its stable ID")
            finish(False, "FAIL: new DM delivery ID changed")
            return
        seen["trigger"] = True
    if kind == "groupchat":
        if any(marker in body for marker in (
            "LOOPBACK_PRIVATE_DM", "MINA_LOOPBACK_PRIVATE_MARKER", "REN_LOOPBACK_PRIVATE_MARKER",
        )):
            failure.append("private marker appeared in room output")
            finish(False, "FAIL: private marker appeared in room output")
            return
        if body == "mina is listening in the café.":
            seen["room"] = True
    if seen["dm"] and seen["trigger"] and seen["room"]:
        if not sm_ack_progress["wait_scheduled"]:
            sm_ack_progress["wait_scheduled"] = True
            GLib.timeout_add(100, finish_recovery_after_ack)


client.subscribe("connected", on_connected)
client.subscribe("connection-failed", on_failure)
client.subscribe("disconnected", on_disconnected)
client.subscribe("resume-successful", on_resume_successful)
client.subscribe("resume-failed", on_resume_failed)
client.subscribe("stanza-received", on_stanza)
GLib.timeout_add_seconds(
    12, lambda: finish(False, f"FAIL: timed out waiting for fixture replies; observed={seen}")
)
client.connect()
loop.run()
successful = ((not seen["dm"]) if mode == "seed" else
              seen["dm"] and seen["trigger"] and seen["room"] and resume_state["succeeded"]
              and resume_state["replay_verified"])
sys.exit(0 if successful and not failure else 1)
