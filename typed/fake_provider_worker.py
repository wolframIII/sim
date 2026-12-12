"""Tiny offline provider child. Input/output are fixed typed tab records."""
import argparse
import sys
import time

parser = argparse.ArgumentParser(add_help=False)
parser.add_argument("--mode", choices=("success", "delay", "error"), required=True)
parser.add_argument("--role", choices=("Scene", "Character"), required=True)
args = parser.parse_args()
fields = sys.stdin.readline().rstrip("\n").split("\t")
if len(fields) != 2:
    raise SystemExit(64)
turn, recipient = int(fields[0]), fields[1]
if args.mode == "delay":
    time.sleep(2.0)
if args.mode == "error":
    print("SYNTHETIC_RAW_CHILD_DIAGNOSTIC_DO_NOT_FORWARD", file=sys.stderr)
    raise SystemExit(37)
if args.role == "Scene":
    print(f"OK\tscene_beat\t{turn}\t\tThe café is quiet and warm, with rain at the windows.")
else:
    lines = {"mina": "I am listening. Tell me a little more.", "ren": "I would like to hear more about that."}
    if recipient not in lines:
        raise SystemExit(65)
    print(f"OK\tspeech\t{turn}\t{recipient}\t{lines[recipient]}")
