#!/usr/bin/env python3
"""Classify explicit LiteAV .clog files in RAM; emit bounded metadata only.

Each JSON line contains a validated filename PID or positional index, decoded
byte count, cap/DEFLATE-end flags, and exact kick-prefix code counts. No raw
log, filename, path or exception text is emitted. An unfinished DEFLATE stream
is valid for a live/rotated log. Exit status 1 indicates an input/decode failure.
"""

import json
import os
from pathlib import Path
import re
import stat
import sys
import zlib


COMPRESSED_LIMIT = 8 * 1024 * 1024
DECODED_LIMIT = 32 * 1024 * 1024
CHUNK_SIZE = 64 * 1024
PREFIX = b"User kicked out|code:"
# ASCII punctuation/whitespace delimiters, excluding underscore and word bytes.
# Non-ASCII bytes cannot establish the end of a numeric SDK field.
_BOUNDARY = rb"[\x09\x0a\x0d\x20-\x2f\x3a-\x40\x5b-\x5e\x60\x7b-\x7e]"
_CODE = re.compile(re.escape(PREFIX) + rb"([0-9]{1,5})(?=" + _BOUNDARY + rb")")
_FINAL_CODE = re.compile(re.escape(PREFIX) + rb"([0-9]{1,5})\Z")
_TAIL_LENGTH = len(PREFIX) + 6 + 1
_PID = re.compile(r"LiteAV_C_[0-9]{8,20}-([0-9]{1,10})\.clog\Z")


class _KickCounter:
    def __init__(self):
        self._tail = b""
        self.codes = {}

    def _add(self, digits):
        code = int(digits)
        if 1 <= code <= 99999:
            self.codes[code] = self.codes.get(code, 0) + 1

    def feed(self, data):
        combined = self._tail + data
        cutoff = max(0, len(combined) - _TAIL_LENGTH)
        for match in _CODE.finditer(combined):
            if match.start() < cutoff:
                self._add(match.group(1))
        self._tail = combined[cutoff:]

    def finish(self, complete):
        for match in _CODE.finditer(self._tail):
            self._add(match.group(1))
        # A capped or unfinished log cannot prove that trailing digits ended.
        if complete:
            match = _FINAL_CODE.search(self._tail)
            if match is not None:
                self._add(match.group(1))
        self._tail = b""


def _label(path, index):
    match = _PID.fullmatch(path.name)
    if match is not None:
        pid = int(match.group(1))
        if 1 <= pid <= 2147483647:
            return {"pid": pid}
    return {"index": index}


def classify_file(path, index, *, compressed_limit=COMPRESSED_LIMIT, decoded_limit=DECODED_LIMIT):
    """Return (safe metadata, success); limits are injectable for small tests."""
    path = Path(path)
    result = {**_label(path, index), "decoded": 0, "capped": False, "eof": False, "codes": {}}
    if path.suffix.lower() != ".clog" or compressed_limit <= 0 or decoded_limit <= 0:
        return result, False

    counter = _KickCounter()
    decoder = zlib.decompressobj(-zlib.MAX_WBITS)
    success = True
    try:
        descriptor = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
        with os.fdopen(descriptor, "rb") as stream:
            metadata = os.fstat(stream.fileno())
            if not stat.S_ISREG(metadata.st_mode):
                return result, False
            result["capped"] = metadata.st_size > compressed_limit
            consumed = 0
            pending = b""
            drain = False
            while not decoder.eof:
                remaining = decoded_limit - result["decoded"]
                if remaining == 0:
                    result["capped"] = True
                    break
                if not pending and not drain:
                    budget = compressed_limit - consumed
                    if budget == 0:
                        result["capped"] |= os.fstat(stream.fileno()).st_size > consumed
                        break
                    pending = stream.read(min(CHUNK_SIZE, budget))
                    if not pending:
                        break
                    consumed += len(pending)
                output_limit = min(CHUNK_SIZE, remaining)
                decoded = decoder.decompress(pending, output_limit)
                pending = decoder.unconsumed_tail
                counter.feed(decoded)
                result["decoded"] += len(decoded)
                drain = not pending and len(decoded) == output_limit and not decoder.eof
            result["eof"] = decoder.eof
    except (OSError, ValueError, zlib.error):
        # Exception messages can contain private paths or data: never render one.
        success = False
    counter.finish(result["eof"] and not result["capped"] and success)
    result["codes"] = counter.codes
    return result, success


def main(arguments=None):
    arguments = list(sys.argv[1:] if arguments is None else arguments)
    if arguments == ["--help"]:
        print("Usage: classify-sdk-logs.py FILE.clog [FILE.clog ...]")
        return 0
    if arguments[:1] == ["--"]:
        arguments = arguments[1:]
    if not arguments:
        sys.stderr.write("Provide one or more explicit .clog files.\n")
        return 2
    failed = False
    for index, path in enumerate(arguments, 1):
        result, success = classify_file(path, index)
        print(json.dumps(result, sort_keys=True, separators=(",", ":")))
        failed |= not success
    return int(failed)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(130) from None
