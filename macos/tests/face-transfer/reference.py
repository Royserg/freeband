"""Independent vectors for MiWatchFace, built from docs/WATCH-FACES.md with the stdlib alone.

Prints `name hex` lines: a synthetic face file, every command the phone must send, every part of
the upload for several slice lengths, and the band's answers of the main paths. main.swift reads
the lines and compares what the Swift code produced; nothing here comes from Swift.

    python3 reference.py > vectors.txt
"""
import hashlib
import struct
import zlib

FACE_ID = "123456789"
OTHER_ID = "987654321"


def varint(value):
    out = bytearray()
    while value >= 0x80:
        out.append(value & 0x7F | 0x80)
        value >>= 7
    out.append(value)
    return bytes(out)


def number(field, value):
    return varint(field << 3) + varint(value)


def blob(field, value):
    return varint(field << 3 | 2) + varint(len(value)) + value


def text(field, value):
    return blob(field, value.encode())


def command(kind, subtype, payload=b""):
    """Section 2: Command{type 1, subtype 2, payload}; the payload field is type + 2."""
    return number(1, kind) + number(2, subtype) + (blob(kind + 2, payload) if payload else b"")


def face_file(face_id, size):
    """Section 6: magic, version 1.2.3 at offset 4, the id at 0x28, then bytes of a fixed sequence."""
    data = bytearray(size)
    data[0:4] = b"\x5a\xa5\x34\x12"
    data[4:8] = struct.pack("<I", 1 << 16 | 2 << 8 | 3)
    data[0x28:0x28 + len(face_id)] = face_id.encode()
    state = 0x2545F491
    for i in range(0x68, size):
        state = (state * 1103515245 + 12345) & 0x7FFFFFFF
        data[i] = state >> 16 & 0xFF
    return bytes(data)


def upload_buffer(data):
    """Section 5.1."""
    head = b"\x00\x10" + hashlib.md5(data).digest() + struct.pack("<I", len(data)) + data
    return head + struct.pack("<I", zlib.crc32(head))


def parts(data, slice_length):
    """Section 5.2: the frame payload is slice_length bytes at most, 6 of them the part's header."""
    buffer = upload_buffer(data)
    step = slice_length - 6
    total = -(-len(buffer) // step)
    return [b"\x02\x01" + struct.pack("<HH", total, i + 1) + buffer[i * step:(i + 1) * step] for i in range(total)]


def item(face_id, name, active):
    return text(1, face_id) + text(2, name) + number(3, int(active)) + number(4, 1) + number(5, 65536)


def face_list(*items):
    return command(4, 0, blob(1, b"".join(blob(1, i) for i in items)))


def show(name, value):
    print(name, value.hex())


package = face_file(FACE_ID, 5000)
md5 = hashlib.md5(package).digest()

show("id", FACE_ID.encode())
show("other", OTHER_ID.encode())
show("package", package)
show("buffer", upload_buffer(package))

# What the phone sends (sections 4.1, 4.2, 4.3, 4.5).
show("list", command(4, 0))
show("prepare", command(4, 4, blob(6, text(1, FACE_ID) + number(2, len(package)) + number(3, 0x010203))))
show("open", command(22, 0, blob(1, number(1, 16) + blob(2, md5) + number(3, len(package)))))
show("set", command(4, 1, text(2, FACE_ID)))
for length in (64, 300, 2048, 4096):
    print("parts.%d" % length, ",".join(p.hex() for p in parts(package, length)))

# What the band answers.
builtin = item("100000001", "Built in", True)
show("band.list.absent", face_list(builtin, item(OTHER_ID, "Other", False)))
show("band.list.present", face_list(builtin, item(FACE_ID, "Pixel", False)))
show("band.list.active", face_list(item("100000001", "Built in", False), item(FACE_ID, "Pixel", True)))
show("band.prepare.status", command(4, 4, number(5, 0)))
show("band.prepare.reply", command(4, 4, blob(9, text(1, FACE_ID) + number(2, 0) + number(3, 0) + number(4, 300))))
show("band.open.4096", command(22, 0, blob(2, blob(1, md5) + number(2, 0) + number(5, 4096))))
show("band.open.bare", command(22, 0, blob(2, blob(1, md5) + number(2, 0))))
show("band.result", command(4, 5, blob(7, text(1, FACE_ID) + number(2, 2))))
show("band.set", command(4, 1, number(4, 1)))

# Section 8 of the notes.
small = bytearray(64)
small[0:8] = b"\x5a\xa5\x34\x12\x00\x00\x01\x00"
small[0x28:0x31] = FACE_ID.encode()
show("example.md5", hashlib.md5(small).digest())
show("example.prepare", command(4, 4, blob(6, text(1, FACE_ID) + number(2, 64) + number(3, 0x010000))))
show("example.open", command(22, 0, blob(1, number(1, 16) + blob(2, hashlib.md5(small).digest()) + number(3, 64))))
show("example.part", parts(bytes(small), 2048)[0])
