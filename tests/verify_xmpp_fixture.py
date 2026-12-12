from pathlib import Path
import sys
import unittest
from xml.etree import ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from typed.xmpp_fixture import CLIENT, SID, format_reply


class Fixture(unittest.TestCase):
    def test_address_and_privacy_boundaries(self):
        marker = "A private reply & a <book> at the café"
        dm = format_reply("dm", "player", "original:dm:player", marker)
        room = format_reply("room", "room", "public:room:room", "A shared reply")
        dm_msg, room_msg = ET.fromstring(dm), ET.fromstring(room)
        self.assertEqual((dm_msg.get("to"), dm_msg.get("type")),
                         ("player@sim.invalid", "chat"))
        self.assertEqual((room_msg.get("to"), room_msg.get("type")),
                         ("cafe@rooms.sim.invalid", "groupchat"))
        self.assertEqual(dm_msg.findtext(f"{{{CLIENT}}}body"), marker)
        self.assertEqual(room_msg.findtext(f"{{{CLIENT}}}body"), "A shared reply")
        self.assertNotIn(b"private reply", room)
        self.assertNotIn(b"original:dm:player", dm)
        self.assertEqual(len(dm_msg), 2)
        self.assertEqual(len(room_msg), 2)

    def test_stable_retry_id_not_delivery_confirmation(self):
        args = ("dm", "player", "input:dm:player", "Reply")
        first, retry = format_reply(*args), format_reply(*args)
        self.assertEqual(first, retry)
        message = ET.fromstring(first)
        self.assertEqual(message.find(f"{{{SID}}}origin-id").get("id"),
                         message.get("id"))
        other = ET.fromstring(format_reply("dm", "player", "other:dm:player", "Reply"))
        self.assertNotEqual(message.get("id"), other.get("id"))

    def test_reject_crossed_or_unsupported_routes(self):
        for args in (
            ("dm", "room", "input:dm:room", "Reply"),
            ("room", "player", "input:room:player", "Reply"),
            ("room", "room", "input:dm:player", "Reply"),
            ("dm", "other@sim.invalid", "input:dm:player", "Reply"),
            ("dm", "player", "input:dm:player", "Bad\x00body"),
        ):
            with self.subTest(args=args), self.assertRaises(ValueError):
                format_reply(*args)


if __name__ == "__main__":
    unittest.main()
