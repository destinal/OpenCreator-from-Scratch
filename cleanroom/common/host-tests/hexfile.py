# SPDX-License-Identifier: MIT
"""Intel HEX writer for the tests (record types 00, 01, 04), 16 data bytes a record."""


def _record(rtype, addr, data):
    body = bytes([len(data), (addr >> 8) & 0xFF, addr & 0xFF, rtype]) + data
    return ":" + (body + bytes([(-sum(body)) & 0xFF])).hex().upper()


def hexfile(segments):
    """segments: {address: bytes}. Returns the text of an Intel HEX file."""
    lines = []
    upper = None
    for base in sorted(segments):
        data = segments[base]
        for off in range(0, len(data), 16):
            a = base + off
            chunk = data[off:off + 16]
            # a record must not cross a 64 KiB boundary
            room = 0x10000 - (a & 0xFFFF)
            parts = [(a, chunk)] if len(chunk) <= room else [(a, chunk[:room]), (a + room, chunk[room:])]
            for pa, pc in parts:
                if pa >> 16 != upper:
                    upper = pa >> 16
                    lines.append(_record(4, 0, upper.to_bytes(2, "big")))
                lines.append(_record(0, pa & 0xFFFF, pc))
    lines.append(_record(1, 0, b""))
    return "\n".join(lines) + "\n"
