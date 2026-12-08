#!/usr/bin/env python3
"""Fail unless PATH is a 1024x1024, 8-bit RGB PNG without alpha or transparency.

usage: check_icon.py PATH

Stdlib only: walks the PNG chunks (signature, IHDR, ..., IEND) and checks the
CRC of each, so a truncated or corrupted file fails too.
"""
import struct
import sys
import zlib

SIGNATURE = b"\x89PNG\r\n\x1a\n"


def check(path):
    with open(path, "rb") as handle:
        data = handle.read()
    if not data.startswith(SIGNATURE):
        return "not a PNG (bad signature)"
    pos = len(SIGNATURE)
    chunks = []
    while pos + 12 <= len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if len(body) != length or pos + 12 + length > len(data):
            return "truncated chunk %r" % kind
        (crc,) = struct.unpack(">I", data[pos + 8 + length:pos + 12 + length])
        if zlib.crc32(kind + body) & 0xFFFFFFFF != crc:
            return "bad CRC in chunk %r" % kind
        chunks.append((kind, body))
        pos += 12 + length
        if kind == b"IEND":
            break
    if not chunks or chunks[0][0] != b"IHDR" or len(chunks[0][1]) != 13:
        return "first chunk is not a valid IHDR"
    if chunks[-1][0] != b"IEND":
        return "missing IEND"
    width, height, depth, colour = struct.unpack(">IIBB", chunks[0][1][:10])
    problems = []
    if (width, height) != (1024, 1024):
        problems.append("size is %dx%d, need 1024x1024" % (width, height))
    if depth != 8:
        problems.append("bit depth is %d, need 8" % depth)
    if colour != 2:
        problems.append("colour type is %d, need 2 (RGB, no alpha)" % colour)
    if any(kind == b"tRNS" for kind, _ in chunks):
        problems.append("has a tRNS (transparency) chunk")
    if not any(kind == b"IDAT" for kind, _ in chunks):
        problems.append("no image data (IDAT)")
    return "; ".join(problems) or None


def main():
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    path = sys.argv[1]
    try:
        problem = check(path)
    except OSError as error:
        problem = str(error)
    if problem:
        print("%s: %s" % (path, problem), file=sys.stderr)
        return 1
    print("%s: OK (1024x1024, 8-bit RGB, no alpha)" % path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
