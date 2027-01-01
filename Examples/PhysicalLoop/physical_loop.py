#!/usr/bin/env python3
"""Reads the text of an app on a real device, taps a text when it is there, and repeats. No model, no other package.

    python3 physical_loop.py DEVICE_UUID BUNDLE_ID TEXT [--rounds 3] [--server /path/to/gesturectl --owner my-loop mcp]

It only uses a device that a person approved before, and a runner that is already alive. It never approves a device and
never makes the device ask. It taps a text only when exactly one text on the screen is equal to TEXT, except for case and
for the way that accents and Hangul are stored.
The contract is docs/INTEGRATION.md.
"""
import argparse
import contextlib
import itertools
import json
import os
import select
import subprocess
import sys
import time
import unicodedata

LONGEST_LINE = 4 << 20  # No answer that this script asks for comes near 4 MiB.


class Refused(Exception):
    def __init__(self, code, message):
        super().__init__(f"{code}: {message}")
        self.code = code


class GestureHub:
    """One connection. The device selection ends with it. Leaving the `with` block always ends the child process."""

    def __init__(self, command, seconds):
        self.seconds, self.buffer, self.ids = seconds, b"", itertools.count(1)
        try:
            self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
        except FileNotFoundError:
            raise SystemExit(f"{command[0]} is not there. Give its path after --server. docs/INTEGRATION.md says how to find it.")
        os.set_blocking(self.process.stdin.fileno(), False)  # A server that stops reading must not hold a write.

    def __enter__(self):
        return self

    def __exit__(self, *_):
        with contextlib.suppress(OSError):
            self.process.stdin.close()
        # The end of its input asks gesturectl to finish. A process that does not is stopped.
        for stop in (lambda: None, self.process.terminate, self.process.kill):
            stop()
            with contextlib.suppress(subprocess.TimeoutExpired):
                self.process.wait(timeout=min(10, self.seconds))
                break
        self.process.stdout.close()

    def hello(self):
        deadline = time.monotonic() + self.seconds
        hello = self.request("initialize", deadline, protocolVersion="2025-06-18", capabilities={},
                             clientInfo={"name": "physical_loop", "version": "1"})
        contract = hello["capabilities"].get("experimental", {}).get("gesturehub", {}).get("contract")
        if contract != 1:
            raise SystemExit(f"This script knows contract 1, and GestureHub has {contract}.")
        self.send({"method": "notifications/initialized"}, deadline)

    def left(self, deadline):
        """The seconds that are left. Asked before every write and read and before an answer counts."""
        left = deadline - time.monotonic()
        if left <= 0:
            raise Refused("no_answer", f"No answer in {self.seconds:g} seconds. If this was an input, it may have gone out.")
        return left

    def send(self, message, deadline):
        data, pipe = json.dumps({"jsonrpc": "2.0", **message}).encode() + b"\n", self.process.stdin.fileno()
        while data:
            if not select.select([], [pipe], [], self.left(deadline))[1]:
                continue
            try:
                data = data[os.write(pipe, data):]
            except BlockingIOError:
                time.sleep(0.01)  # There is room, but not for this piece.
            except OSError:
                raise Refused("closed", "GestureHub closed the connection.")

    def line(self, deadline):
        while True:
            left = self.left(deadline)
            end = self.buffer.find(b"\n")
            if (len(self.buffer) if end < 0 else end) > LONGEST_LINE:
                raise Refused("too_long", "GestureHub sent a line of more than 4 MiB. If this was an input, it may have gone out.")
            if end >= 0:
                line, self.buffer = self.buffer[:end], self.buffer[end + 1:]
                return line
            if not select.select([self.process.stdout], [], [], left)[0]:
                continue
            more = os.read(self.process.stdout.fileno(), 65536)
            if not more:
                raise Refused("closed", "GestureHub closed the connection.")
            self.buffer += more

    def request(self, method, deadline=None, **params):
        number, deadline = next(self.ids), deadline or time.monotonic() + self.seconds
        self.send({"id": number, "method": method, "params": params}, deadline)
        while True:
            reply = json.loads(self.line(deadline))
            self.left(deadline)  # Decoding takes time too.
            if reply.get("id") == number:
                if "error" in reply:
                    raise Refused("protocol", reply["error"]["message"])
                return reply["result"]

    def call(self, tool, action, deadline=None, **arguments):
        result = self.request("tools/call", deadline, name=tool, arguments={"action": action, **arguments})
        fields = result.get("structuredContent", {})
        if result.get("isError"):
            raise Refused(fields["error"]["code"], fields["error"]["message"])
        return fields


def wait_until_ready(hub):
    deadline = time.monotonic() + hub.seconds  # One for all answers together.
    try:
        while hub.call("physical", "xctest_status", deadline)["state"] != "ready":
            time.sleep(min(0.5, max(0, deadline - time.monotonic())))
    except Refused as error:
        if error.code != "no_answer":
            raise
        raise Refused("not_ready", f"The runner was not ready in {hub.seconds:g} seconds.")


def plain(text):
    """Lower case, then NFC. `casefold` would also make "Maße" and "Masse" equal."""
    return unicodedata.normalize("NFC", text.strip().lower())


def find(words, text):
    """The one word that is equal to the text. "Discontinue" is not "Continue", and of two equal ones nobody knows which."""
    same = [w for w in words if plain(w["text"]) == plain(text)]
    if len(same) > 1:
        raise Refused("ambiguous", f"{len(same)} texts on the screen are {text!r}. Nothing was tapped.")
    return same[0] if same else None


def run(hub, options):
    listing = hub.call("physical", "list")
    if not listing["approvals_shared"]:
        raise SystemExit("GestureHub.app does not run, so this connection does not know its approvals and runners. Open the app first.")
    device = next((d for d in listing["devices"] if d["identifier"] == options.device.upper()), {})
    if device.get("in_use"):
        print("in use by", device["in_use"]["by"], file=sys.stderr)
    # Never without `approved_only`: that would approve a device that no person chose.
    # The program decides how long its work takes. After an hour this loop ends with `work_time_ended`.
    hub.call("physical", "allow", device=options.device, approved_only=True, ttl_seconds=3600,
             purpose=f'Tap "{options.text}" in {options.bundle}')
    started = hub.call("physical", "xctest_start", bundle_id=options.bundle, reuse_only=True)
    print("reused", started["reused"])
    wait_until_ready(hub)
    # A runner that was still starting has not brought the app forward, and `xctest_ocr` needs the app in front.
    hub.call("physical", "xctest_activate")
    for _ in range(options.rounds):
        hit = find(hub.call("physical", "xctest_ocr")["items"], options.text)
        if hit is None:
            print("not there")
            time.sleep(options.pause)
            continue
        hub.call("physical", "xctest_tap", x=hit["center_x"], y=hit["center_y"])
        print("tapped", hit["text"])
    # The runner stays alive for the next agent or script. After an error the end of the connection releases the device.
    hub.call("physical", "release")


def seconds(least):
    def parse(text):
        value = float(text)
        if not least <= value <= 86400:  # Also refuses nan.
            raise argparse.ArgumentTypeError(f"{text} is not between {least} and 86400")
        return value
    return parse


def main():
    parser = argparse.ArgumentParser(description="Taps a text in an app on a real device.")
    parser.add_argument("device")
    parser.add_argument("bundle")
    parser.add_argument("text")
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--pause", type=seconds(0), default=1)
    parser.add_argument("--seconds", type=seconds(0.001), default=240, help="longest wait for one answer, and for the runner to be ready")
    parser.add_argument("--server", nargs=argparse.REMAINDER, default=["gesturectl", "--owner", "physical-loop", "mcp"])
    options = parser.parse_args()
    try:
        with GestureHub(options.server, options.seconds) as hub:
            hub.hello()
            run(hub, options)
    except Refused as error:
        print("refused", error)
        # `not_approved`: a person must choose the device in an agent. `approval_revoked`: a person took it back, so ask that
        # person and nobody else. `no_runner`: let an agent or a person start one.
        # Never repeat an input after `unconfirmed` or `no_answer`.
        sys.exit(2)


if __name__ == "__main__":
    main()
