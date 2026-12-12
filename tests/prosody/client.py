"""Tiny nbxmpp client used only by the disposable loopback Prosody check."""

import sys

from gi.repository import GLib
from nbxmpp.client import Client
from nbxmpp.const import ConnectionProtocol, ConnectionType, Mode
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
client.set_custom_host(f"127.0.0.1:{port}", ConnectionProtocol.TCP, ConnectionType.PLAIN)
client.set_mechs(["PLAIN"])
seen = {"dm": False, "trigger": False, "room": False, "joined": False}
failure = []
finished = False


def finish(ok, message):
    global finished
    if finished:
        return False
    finished = True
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


def on_stanza(_client, _signal, stanza):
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
        finish(True, "PASS: SQLite outbox recovery, two DMs and room reached nbxmpp after Prosody restart")


client.subscribe("connected", on_connected)
client.subscribe("connection-failed", on_failure)
client.subscribe("stanza-received", on_stanza)
GLib.timeout_add_seconds(
    12, lambda: finish(False, f"FAIL: timed out waiting for fixture replies; observed={seen}")
)
client.connect()
loop.run()
successful = (not seen["dm"]) if mode == "seed" else seen["dm"] and seen["trigger"] and seen["room"]
sys.exit(0 if successful and not failure else 1)
