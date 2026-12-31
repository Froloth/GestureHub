#!/usr/bin/env python3
"""Reads the text of an app on a real device, taps a text when it is there, and repeats. No model, no other package.

    python3 physical_loop.py DEVICE_UUID BUNDLE_ID TEXT [--rounds 3] [--server /path/to/gesturectl --owner my-loop mcp]

It only uses a device that a person approved before, and a runner that is already alive. It never makes the device ask.
The contract is docs/INTEGRATION.md.
"""
import argparse
import contextlib
import itertools
import json
import subprocess
import sys
import time


class Refused(Exception):
    def __init__(self, code, message):
        super().__init__(f"{code}: {message}")
        self.code = code


class GestureHub:
    """One connection. The device selection ends with it."""

    def __init__(self, command):
        try:
            self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, encoding="utf-8")
        except FileNotFoundError:
            raise SystemExit(f"{command[0]} is not there. Give its path after --server. docs/INTEGRATION.md says how to find it.")
        self.ids = itertools.count(1)
        hello = self.request("initialize", protocolVersion="2025-06-18", capabilities={},
                             clientInfo={"name": "physical_loop", "version": "1"})
        contract = hello["capabilities"].get("experimental", {}).get("gesturehub", {}).get("contract")
        if contract != 1:
            raise SystemExit(f"This script knows contract 1, and GestureHub has {contract}.")
        self.send({"method": "notifications/initialized"})

    def send(self, message):
        self.process.stdin.write(json.dumps({"jsonrpc": "2.0", **message}) + "\n")
        self.process.stdin.flush()

    def request(self, method, **params):
        number = next(self.ids)
        self.send({"id": number, "method": method, "params": params})
        for line in self.process.stdout:
            reply = json.loads(line)
            if reply.get("id") == number:
                if "error" in reply:
                    raise Refused("protocol", reply["error"]["message"])
                return reply["result"]
        raise SystemExit("GestureHub closed the connection.")

    def call(self, tool, action, **arguments):
        result = self.request("tools/call", name=tool, arguments={"action": action, **arguments})
        fields = result.get("structuredContent", {})
        if result.get("isError"):
            raise Refused(fields["error"]["code"], fields["error"]["message"])
        return fields

    def close(self):
        self.process.stdin.close()
        self.process.wait(timeout=30)


def run(hub, options):
    device = next((d for d in hub.call("physical", "list")["devices"] if d["identifier"] == options.device.upper()), None)
    if device is None or not device["approved"]:
        raise SystemExit("A person must choose this device once, in an agent, before a script uses it.")
    if device.get("in_use"):
        print("in use by", device["in_use"]["by"], file=sys.stderr)
    hub.call("physical", "allow", device=options.device)
    try:
        started = hub.call("physical", "xctest_start", bundle_id=options.bundle, reuse_only=True)
        print("reused", started["reused"])
        while hub.call("physical", "xctest_status")["state"] != "ready":
            time.sleep(0.5)
        for _ in range(options.rounds):
            words = hub.call("physical", "xctest_ocr")["items"]
            hit = next((w for w in words if options.text.lower() in w["text"].lower()), None)
            if hit is None:
                print("not there")
                time.sleep(options.pause)
                continue
            hub.call("physical", "xctest_tap", x=hit["center_x"], y=hit["center_y"])
            print("tapped", hit["text"])
    finally:
        # The runner stays alive for the next agent or script.
        with contextlib.suppress(Refused):
            hub.call("physical", "release")


def main():
    parser = argparse.ArgumentParser(description="Taps a text in an app on a real device.")
    parser.add_argument("device")
    parser.add_argument("bundle")
    parser.add_argument("text")
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--pause", type=float, default=1)
    parser.add_argument("--server", nargs=argparse.REMAINDER, default=["gesturectl", "--owner", "physical-loop", "mcp"])
    options = parser.parse_args()
    hub = GestureHub(options.server)
    try:
        run(hub, options)
    except Refused as error:
        print("refused", error)
        # `no_runner`: let an agent or a person start one. Never repeat an input after `unconfirmed`.
        sys.exit(2)
    finally:
        hub.close()


if __name__ == "__main__":
    main()
