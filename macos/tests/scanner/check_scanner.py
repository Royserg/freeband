"""Independent recomputation of MacScanner's decoders (stdlib only).

Reads what macos/tests/scanner/main.swift printed and decodes every input again from the layouts
in findings.md section 6.3. It also builds the list of inputs that must be there, so a harness
that prints too little fails.
"""
import struct
import sys


def heart_rate(b):
    """Flags, then uint8 or (bit 0) uint16 LE. Bit 2: contact is reported, bit 1: contact detected."""
    if not b:
        return None
    wide = b[0] & 0x01
    if len(b) < (3 if wide else 2):
        return None
    bpm = struct.unpack_from("<H", b, 1)[0] if wide else b[1]
    contact = bool(b[0] & 0x02) if b[0] & 0x04 else None
    reading = None if contact is False or bpm == 0 else bpm
    return bpm, contact, reading


def battery(b):
    """One byte of percent; above 100 is reserved."""
    return b[0] if b and b[0] <= 100 else None


def beacon_suffix(b):
    """Frame control (2), product (2), counter (1), address (6, low byte first) when control bit 4 is set."""
    if len(b) < 11 or not b[0] & 0x10:
        return None
    address = b[5:11][::-1]
    return "%02X%02X" % (address[4], address[5])


def show(v):
    return "-" if v is None else str(v)


def expected(kind, b):
    if kind == "hr":
        got = heart_rate(b)
        if got is None:
            return ["-", "-", "-"]
        bpm, contact, reading = got
        return [str(bpm), "-" if contact is None else str(int(contact)), show(reading)]
    if kind == "battery":
        return [show(battery(b))]
    if kind == "beacon":
        return [show(beacon_suffix(b))]
    raise ValueError(kind)


def required():
    need = set()
    tail = bytes([0x48, 0x01, 0x2C, 0x01])
    for flags in range(256):
        for n in range(len(tail) + 1):
            need.add(("hr", bytes([flags]) + tail[:n]))
    need |= {("hr", bytes.fromhex(h)) for h in ["", "0000", "00ff", "01ff00", "010001", "01ffff", "010000", "0450", "0650", "0250", "0600", "012c01"]}
    need |= {("battery", bytes([v])) for v in range(256)}
    need |= {("battery", bytes.fromhex(h)) for h in ["", "64ff", "ff64", "2e"]}
    address = bytes.fromhex("AABBCCDD5E6F")[::-1]
    for control in (0x00, 0x03, 0x10, 0x13, 0x30, 0xEF, 0xFF):
        frame = bytes([control, 0x59, 0x34, 0x12, 0x07]) + address + bytes(range(1, 7))
        for n in (0, 1, 5, 10, 11, 12, 17):
            need.add(("beacon", frame[:n]))
    need.add(("beacon", bytes.fromhex("1359341207") + bytes.fromhex("0A0500000000")))
    return need


def main():
    seen, bad, roster = set(), 0, None
    for line in sys.stdin.read().splitlines():
        parts = line.split()
        if not parts:
            continue
        if parts[0] == "FAIL":
            print(line)
            bad += 1
        elif parts[0] == "roster":
            roster = (int(parts[1]), int(parts[2]))
        else:
            kind, data = parts[0], bytes.fromhex("" if parts[1] == "-" else parts[1])
            want = expected(kind, data)
            seen.add((kind, data))
            if parts[2:] != want:
                print(f"FAIL {kind} {parts[1]}: Swift {' '.join(parts[2:])}, reference {' '.join(want)}")
                bad += 1
    missing = required() - seen
    for kind, data in sorted(missing)[:10]:
        print(f"FAIL missing {kind} {data.hex() or '-'}")
    bad += len(missing)
    if roster is None or roster[0] == 0:
        print("FAIL the device list checks did not run")
        bad += 1
    print(f"decoders: {len(seen)} inputs, device list: {roster[0] if roster else 0} checks passed, {bad} failed")
    sys.exit(1 if bad else 0)


main()
