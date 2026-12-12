"""Offline-only serialization of approved outbox rows; no XMPP client."""
import hashlib
import re
from xml.etree import ElementTree as ET

CLIENT = "jabber:client"
SID = "urn:xmpp:sid:0"
FIXTURE_ROUTES = {
    ("dm", "player"): "player@sim.invalid",
    ("room", "room"): "cafe@rooms.sim.invalid",
}
REPLY_TYPE = {"dm": "chat", "room": "groupchat"}
DELIVERY = re.compile(r"[A-Za-z0-9._:-]{1,160}")


def format_reply(channel, recipient, delivery_id, body):
    """Return one XML stanza, or raise without emitting invalid data."""
    address = FIXTURE_ROUTES.get((channel, recipient))
    if address is None:
        raise ValueError("unsupported fixture route")
    suffix = ":" + channel + ":" + recipient
    if (not isinstance(delivery_id, str)
            or not DELIVERY.fullmatch(delivery_id)
            or not delivery_id.endswith(suffix)
            or len(delivery_id) <= len(suffix)):
        raise ValueError("invalid delivery identifier")
    if not isinstance(body, str) or not 1 <= len(body) <= 4096:
        raise ValueError("invalid reply body length")
    if any(ord(c) < 32 or 0xD800 <= ord(c) <= 0xDFFF
           or ord(c) in (0xFFFE, 0xFFFF) for c in body):
        raise ValueError("invalid reply body character")
    # Keep durable internal IDs out of the transport payload.
    stable_id = hashlib.sha256(
        ("scenesim-outbox-v1:" + delivery_id).encode("ascii")
    ).hexdigest()
    message = ET.Element("message", {
        "xmlns": CLIENT, "type": REPLY_TYPE[channel],
        "to": address, "id": stable_id,
    })
    ET.SubElement(message, "body").text = body
    ET.SubElement(message, "origin-id", {"xmlns": SID, "id": stable_id})
    return ET.tostring(message, encoding="utf-8")
