#!/usr/bin/env python3
"""Generate the complement of SagerNet's single IP-only country rule set."""

import ipaddress
import io
from pathlib import Path
import struct
import sys
import zlib


def read_ranges(path):
    data = path.read_bytes()
    if data[:4] != b"SRS\x01":
        raise ValueError("Expected a version 1 SRS file")
    stream = io.BytesIO(zlib.decompress(data[4:]))
    if stream.read(4) != b"\x01\x00\x06\x01":
        raise ValueError("Expected a single destination IP rule")
    (count,) = struct.unpack(">Q", stream.read(8))
    def address():
        size = stream.read(1)[0]
        return ipaddress.ip_address(stream.read(size))
    ranges = [(address(), address()) for _ in range(count)]
    if stream.read() != b"\xff\x00":
        raise ValueError("Unexpected rule items")
    if any(start.version != end.version or start > end for start, end in ranges):
        raise ValueError("Invalid IP ranges")
    return ranges


def complement(ranges):
    for kind in (ipaddress.IPv4Address, ipaddress.IPv6Address):
        cursor = 0
        last = (1 << kind(0).max_prefixlen) - 1
        matching = sorted((int(lo), int(hi)) for lo, hi in ranges if isinstance(lo, kind))
        if not matching:
            raise ValueError(f"Empty {kind.__name__} data")
        for lo, hi in matching:
            if cursor < lo:
                yield kind(cursor), kind(lo - 1)
            cursor = max(cursor, hi + 1)
        if cursor <= last:
            yield kind(cursor), kind(last)


def write_ranges(path, ranges):
    payload = bytearray(b"\x01\x00\x06\x01" + struct.pack(">Q", len(ranges)))
    for entry in ranges:
        for address in entry:
            payload.append(len(address.packed))
            payload.extend(address.packed)
    payload.extend(b"\xff\x00")
    path.write_bytes(b"SRS\x01" + zlib.compress(payload, level=9))


if __name__ == "__main__":
    write_ranges(Path(sys.argv[2]), list(complement(read_ranges(Path(sys.argv[1])))))
