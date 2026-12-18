#!/usr/bin/env python3
"""Independent reader and checker of Freeband's pixel faces (the Band 10 Pro's native watch-face file).

Written from docs/PIXEL-FACES.md sections 2 to 4 only. It shares no code and no constants with the
Swift code: every expectation below is typed in here from that note. Python 3, standard library only.

    faces_ref.py check <folder>            read every <case>.bin of the Swift harness and check it
    faces_ref.py selftest <folder>         change one value at a time; every change must make check fail
    faces_ref.py sheet <folder> <out.png>  the three faces and their always-on faces in one picture
    faces_ref.py parse <file.bin>          print the tables of one file
"""
import binascii
import hashlib
import os
import struct
import sys
import zlib

W, H = 336, 480
GREYS = [0, 56, 96, 144, 200, 255]
# case: (ID, name, y of the digits)
FACES = {
    'plus': ('733648005', 'Moonrise Plus', 40),
    'moonrise': ('733648001', 'Moonrise', 48),
}
TIMES = [(0, 0), (10, 9), (12, 34), (23, 59), (7, 5), (18, 46)]
PREVIEW_TIME = (10, 9)
HOUR_X, MINUTE_X = 24, 184
CELL_W = 64
READINGS = [(0x21, 5, 76, '12864'), (0x22, 3, 184, '72'), (0x41, 3, 276, '86')]
TOP_STRIP = 36
GRID = 4

MAIN, FACE, DEF = 0xA8, 0x58, 16
# The ten (count, offset) pairs of a face header: the type of each table, and how many entries it has here.
TABLES = [(0, 3), (None, 0), (2, 1), (3, 1), (4, 0), (5, 0), (None, 0), (7, 2), (8, 0), (9, 0)]
HOUR_WIDGET = bytes([0x08, 0x11, 2, 0x15, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0])
MINUTE_WIDGET = bytes([0x10, 0x11, 2, 0x15, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0])


class Bad(Exception):
    pass


def need(condition, message):
    if not condition:
        raise Bad(message)


def u16(d, o):
    return struct.unpack_from('<H', d, o)[0]


def u32(d, o):
    return struct.unpack_from('<I', d, o)[0]


def zero(d, start, end, what):
    need(not any(d[start:end]), '%s: bytes 0x%x to 0x%x are not zero' % (what, start, end))


def unrle(data, expected, packets=None):
    """Run-length data of a palette image: c < 0x80 repeats the next byte c times, c >= 0x80 copies c - 0x80 bytes."""
    out = bytearray()
    i = 0
    while i < len(data):
        c = data[i]
        n = c & 0x7F
        need(n != 0, 'run-length: a count of zero at %d' % i)
        if c & 0x80:
            need(i + 1 + n <= len(data), 'run-length: a copy runs past the end')
            out += data[i + 1:i + 1 + n]
            if packets is not None:
                packets.append((i, 'copy', n))
            i += 1 + n
        else:
            need(i + 2 <= len(data), 'run-length: a repeat runs past the end')
            out += bytes([data[i + 1]]) * n
            if packets is not None:
                packets.append((i, 'repeat', n))
            i += 2
        need(len(out) <= expected, 'run-length: more than %d bytes' % expected)
    need(len(out) == expected, 'run-length: %d bytes, expected %d' % (len(out), expected))
    return bytes(out)


def palette_pixels(payload, w, h, what, packets=None, *, transparent=False):
    """A compressed palette payload -> the pixels as indices, after checking the palette."""
    need(payload[:4] == bytes([0xE0, 0x21, 0xA5, 0x5A]), '%s: no compression mark' % what)
    raw_length = 1024 + w * h
    need(u32(payload, 4) == (raw_length << 4 | 1), '%s: wrong length word 0x%x' % (what, u32(payload, 4)))
    raw = unrle(payload[8:], raw_length, packets)
    for i in range(256):
        entry = raw[i * 4:i * 4 + 4]
        alpha = 0 if transparent and i == 0 else 255
        want = bytes([GREYS[i]] * 3 + [alpha]) if i < len(GREYS) else bytes(4)
        need(entry == want, '%s: palette entry %d is %s' % (what, i, entry.hex()))
    pixels = raw[1024:]
    need(max(pixels) < len(GREYS), '%s: a pixel uses an empty palette entry' % what)
    return pixels


def read_image(d, offset, length, what, packets=None):
    need(offset + length <= len(d) and length >= 12, '%s: outside the file' % what)
    need(d[offset:offset + 4] == bytes([0x10, 4, 0, 0]), '%s: header %s' % (what, d[offset:offset + 4].hex()))
    w, h = u16(d, offset + 4), u16(d, offset + 6)
    need(u32(d, offset + 8) == length - 12, '%s: payload length %d in a block of %d' % (what, u32(d, offset + 8), length))
    if packets is not None:
        packets.append(offset + 12 + 8)
    return w, h, palette_pixels(d[offset + 12:offset + length], w, h, what, packets)


def read_list(d, offset, length, what, *, transparent=False):
    need(offset + length <= len(d) and length >= 12, '%s: outside the file' % what)
    count = d[offset + 1]
    need(d[offset] == 0x10 and d[offset + 2] == 4 and d[offset + 3] == 0, '%s: header %s' % (what, d[offset:offset + 4].hex()))
    w, h = u16(d, offset + 4), u16(d, offset + 6)
    need(u32(d, offset + 8) == length - 12, '%s: length %d in a block of %d' % (what, u32(d, offset + 8), length))
    lengths = [u32(d, offset + 12 + 4 * i) for i in range(count)]
    need(12 + 4 * count + sum(lengths) == length, '%s: the image lengths do not fill the block' % what)
    images = []
    at = offset + 12 + 4 * count
    for i, n in enumerate(lengths):
        images.append(palette_pixels(d[at:at + n], w, h, '%s[%d]' % (what, i), transparent=transparent))
        at += n
    return w, h, images


def parse(d):
    """The file as a dict, after checking every field against sections 2 and 4 of the note."""
    need(len(d) >= MAIN + 2 * FACE, 'shorter than its headers')
    need(d[0:4] == bytes([0x5A, 0xA5, 0x34, 0x12]), 'magic %s' % d[0:4].hex())
    zero(d, 0x04, 0x10, 'main header')
    need(u32(d, 0x10) == 0x800, '0x10 is 0x%x' % u32(d, 0x10))
    zero(d, 0x14, 0x1C, 'main header')
    faces = u16(d, 0x1C)
    need(faces == 2, '%d faces' % faces)
    need(u16(d, 0x1E) == 4, '0x1E is %d' % u16(d, 0x1E))
    preview_at = u32(d, 0x20)
    zero(d, 0x24, 0x28, 'main header')
    face_id = d[0x28:0x31]
    need(face_id.isdigit(), 'ID %r' % face_id)
    zero(d, 0x31, 0x68, 'main header')
    name = d[0x68:0xA8].split(b'\0')[0]
    zero(d, 0x68 + len(name), 0xA8, 'main header, after the name')
    need(len(name) <= 60, 'name longer than 60 bytes')

    parts = [(0, MAIN, 'main header'), (MAIN, 2 * FACE, 'face headers')]
    out = {'id': face_id.decode(), 'name': name.decode('utf-8'), 'preview_at': preview_at, 'faces': []}
    for f in range(faces):
        fh = MAIN + f * FACE
        need(u32(d, fh) == 0, 'face %d: header word 0 is not zero' % f)
        need(u32(d, fh + 4) == (preview_at if f == 0 else 0), 'face %d: preview offset 0x%x' % (f, u32(d, fh + 4)))
        tables_at = u32(d, fh + 8 + 4)
        at = tables_at
        defs = {}
        metrics = f == 0 and out['id'] == FACES['plus'][0]
        counts = {0: 6, 3: 2, 7: 5} if metrics else {}
        for pair, (kind, want) in enumerate(TABLES):
            want = counts.get(kind, want)
            count, offset = u32(d, fh + 8 + pair * 8), u32(d, fh + 12 + pair * 8)
            need(count == want, 'face %d: pair %d has %d entries, expected %d' % (f, pair, count, want))
            need(offset == at, 'face %d: pair %d is at 0x%x, expected 0x%x' % (f, pair, offset, at))
            for i in range(count):
                o = at + i * DEF
                need(o + DEF <= len(d), 'face %d: a definition is outside the file' % f)
                need(u16(d, o) == i and d[o + 2] == 0 and d[o + 3] == kind, 'face %d: definition %d of type %s is %s' % (f, i, kind, d[o:o + 4].hex()))
                zero(d, o + 4, o + 8, 'face %d: definition' % f)
                defs[(kind, i)] = (u32(d, o + 8), u32(d, o + 12))
            at += count * DEF
        tables_size = at - tables_at

        # The scene and one element per number widget.
        elements = []
        for i in range(6 if metrics else 3):
            o, n = defs[(0, i)]
            need(n == 16 and o == at, 'face %d: element %d is %d bytes at 0x%x, expected 16 at 0x%x' % (f, i, n, o, at))
            need(o + n <= len(d), 'face %d: element outside the file' % f)
            index = d[o] | d[o + 1] << 8 | d[o + 2] << 16
            zero(d, o + 8, o + 16, 'face %d: element %d' % (f, i))
            need((d[o + 3], index) in defs, 'face %d: element %d draws a missing definition' % (f, i))
            elements.append((d[o + 3], index, u16(d, o + 4), u16(d, o + 6)))
            at += n
        widgets = []
        for i in range(5 if metrics else 2):
            o, n = defs[(7, i)]
            need(n == 20 and o == at, 'face %d: widget %d is %d bytes at 0x%x, expected 20 at 0x%x' % (f, i, n, o, at))
            need(o + n <= len(d), 'face %d: widget outside the file' % f)
            widgets.append(d[o:o + n])
            at += n
        parts.append((tables_at, tables_size + len(elements) * 16 + len(widgets) * 20, 'face %d tables and properties' % f))
        if f == 0:
            parts.append((preview_at, None, 'preview'))
        parts.append(defs[(2, 0)] + ('face %d scene' % f,))
        parts.append(defs[(3, 0)] + ('face %d digits' % f,))
        out['faces'].append({'elements': elements, 'widgets': widgets, 'scene': defs[(2, 0)], 'digits': defs[(3, 0)]})
        if metrics:
            parts.append(defs[(3, 1)] + ('reading digits',))
            out['faces'][-1]['readings'] = defs[(3, 1)]

    # The preview block has no definition: its length is in its own header.
    need(preview_at + 12 <= len(d), 'preview outside the file')
    preview_length = 12 + u32(d, preview_at + 8)
    parts = [(a, preview_length if n is None else n, what) for a, n, what in parts]
    out['preview'] = (preview_at, preview_length)

    # The parts cover the file once, with no gap, in the order of section 2.1.
    at = 0
    for start, length, what in parts:
        need(start == at, '%s starts at 0x%x, expected 0x%x' % (what, start, at))
        at += length
    need(at == len(d), 'the parts end at 0x%x, the file at 0x%x' % (at, len(d)))
    out['parts'] = parts
    return out


def uniform_grid(pixels, w, h):
    for y in range(0, h, GRID):
        first = pixels[y * w:(y + 1) * w]
        for dy in range(1, GRID):
            if pixels[(y + dy) * w:(y + dy + 1) * w] != first:
                return False
        for x in range(0, w, GRID):
            if first[x:x + GRID] != first[x:x + 1] * GRID:
                return False
    return True


def paste(screen, cell, x, y, width=CELL_W):
    for row in range(len(cell) // width):
        at = (y + row) * W + x
        screen[at:at + width] = cell[row * width:(row + 1) * width]


def compose(scene, digits, readings, y, hour, minute):
    """Reconstruct the example screen from the native scene and digit lists."""
    screen = bytearray(scene)
    paste(screen, digits[hour // 10], HOUR_X, y)
    paste(screen, digits[hour % 10], HOUR_X + CELL_W, y)
    paste(screen, digits[minute // 10], MINUTE_X, y)
    paste(screen, digits[minute % 10], MINUTE_X + CELL_W, y)
    if readings:
        for _, _, center, value in READINGS:
            left = center - 12 * len(value)
            for pos, digit in enumerate(value):
                paste(screen, readings[int(digit)], left + 24 * pos, 420, 24)
    return bytes(screen)


def greys(pixels):
    return bytes(GREYS[p] for p in pixels)


def lit_box(cell):
    xs = [i % CELL_W for i, p in enumerate(cell) if p]
    ys = [i // CELL_W for i, p in enumerate(cell) if p]
    return (min(xs), min(ys), max(xs), max(ys)) if xs else None


def dither_cells(pixels):
    """How many 2 x 2 groups of art pixels are a checkerboard of two greys."""
    art_w, art_h = W // GRID, H // GRID
    art = [pixels[y * GRID * W + x * GRID] for y in range(art_h) for x in range(art_w)]
    count = 0
    for y in range(art_h - 1):
        for x in range(art_w - 1):
            a, b, c, e = art[y * art_w + x], art[y * art_w + x + 1], art[(y + 1) * art_w + x], art[(y + 1) * art_w + x + 1]
            if a == e and b == c and a != b:
                count += 1
    return count


def load(d):
    """Everything of a file, decoded: (tables, per face (scene, digits), preview)."""
    t = parse(d)
    layers = []
    for f, face in enumerate(t['faces']):
        w, h, scene = read_image(d, face['scene'][0], face['scene'][1], 'face %d scene' % f)
        need((w, h) == (W, H), 'face %d scene is %d x %d' % (f, w, h))
        w, h, digits = read_list(d, face['digits'][0], face['digits'][1], 'face %d digits' % f)
        need((w, h) == (CELL_W, 80 if t['id'] == FACES['plus'][0] else 104), 'face %d digits are %d x %d' % (f, w, h))
        need(len(digits) == 11, 'face %d has %d digit images' % (f, len(digits)))
        readings = []
        if 'readings' in face:
            w, h, readings = read_list(d, *face['readings'], 'reading digits')
            need((w, h, len(readings)) == (24, 40, 11), 'invalid reading cells')
            need(len(set(readings)) == 11 and all(any(cell) and uniform_grid(cell, w, h) for cell in readings),
                 'reading digits must be distinct, visible and on the grid')
            need(not any(scene[412 * W:]), 'detail or baked-in digits behind the readings')
            for _, places, center, _ in READINGS:
                half = places * w // 2
                need(12 <= center - half and center + half <= W - 12, 'reading overlaps a rounded corner')
                icon = [scene[row * W + x] for row in range(376, 412) for x in range(center - 24, center + 24)]
                need(max(icon) >= 4, 'missing or dim footer icon')
            for digit in readings[:10]:
                need(min(max(digit[row * w:(row + 1) * w]) for row in range(h)) == 5,
                     'a reading digit does not use the full height in white')
        layers.append((scene, digits, readings))
    w, h, preview = read_image(d, t['preview'][0], t['preview'][1], 'preview')
    need((w, h) == (W, H), 'preview is %d x %d' % (w, h))
    return t, layers, preview


def check_file(case, d, folder, report=None):
    """Raises Bad when the file, or a preview the Swift code wrote, is not what the note says."""
    face_id, name, y = FACES[case]
    cell_h = 80 if case == 'plus' else 104
    t, layers, preview = load(d)
    need(t['id'] == face_id, 'ID %s, expected %s' % (t['id'], face_id))
    need(t['name'] == name, 'name %r, expected %r' % (t['name'], name))
    for f, face in enumerate(t['faces']):
        expected = [(2, 0, 0, 0), (7, 0, HOUR_X, y), (7, 1, MINUTE_X, y)]
        if f == 0 and case == 'plus':
            for i, (source, places, x, _) in enumerate(READINGS, start=2):
                expected.append((7, i, x, 420))
                widget = bytes([8, source, places, 0x12, 0, 0, 0, 0, 1, 0, 0, 3]) + bytes(8)
                need(face['widgets'][i] == widget, 'wrong live source, format or digit list for %02x' % source)
        need(face['elements'] == expected, 'face %d elements %r' % (f, face['elements']))
        need(face['widgets'][0] == HOUR_WIDGET, 'face %d hour widget %s' % (f, face['widgets'][0].hex()))
        need(face['widgets'][1] == MINUTE_WIDGET, 'face %d minute widget %s' % (f, face['widgets'][1].hex()))

    for f, (scene, digits, _) in enumerate(layers):
        need(not any(scene[:TOP_STRIP * W]), 'face %d: the top %d rows are not black' % (f, TOP_STRIP))
        for x in (HOUR_X, MINUTE_X):
            for row in range(y, y + cell_h):
                need(not any(scene[row * W + x:row * W + x + 2 * CELL_W]), 'face %d: the scene is not black behind the digits at row %d' % (f, row))
        need(uniform_grid(scene, W, H), 'face %d: the scene is off the 4 x 4 grid' % f)
        for i, cell in enumerate(digits):
            need(uniform_grid(cell, CELL_W, cell_h), 'face %d: digit %d is off the grid' % (f, i))
        for i in range(11):
            for j in range(i + 1, 11):
                differ = sum(1 for a, b in zip(digits[i], digits[j]) if (a != 0) != (b != 0))
                need(differ >= CELL_W * cell_h // 25, 'face %d: digit images %d and %d are nearly the same' % (f, i, j))
        for i in range(10):
            box = lit_box(digits[i])
            need(box is not None and box[1] == 0 and box[3] == cell_h - 1, 'face %d: digit %d is not %d px tall' % (f, i, cell_h))
            need(box[2] - box[0] + 1 >= 32, 'face %d: digit %d is narrower than 32 px' % (f, i))
            need(box[0] >= GRID and box[2] < CELL_W - GRID, 'face %d: digit %d touches the side of its cell' % (f, i))

    scene, digits, readings = layers[0]
    need(set(scene) == set(range(len(GREYS))), 'the scene uses greys %r, expected all six' % sorted(set(scene)))
    need(dither_cells(scene) >= 40, 'the scene has %d dithered groups, expected 40 or more' % dither_cells(scene))
    for i in range(10):
        lit = sum(1 for p in digits[i] if p)
        need(lit * 4 >= CELL_W * cell_h, 'digit %d lights less than a quarter of its cell' % i)
        need(sum(1 for p in digits[i] if p >= 4) * 5 >= lit * 2, 'digit %d: less than 40 %% of its lit pixels are light grey or white' % i)
        need(min(p for p in digits[i] if p) >= 3, 'digit %d has pixels darker than grey 144' % i)
    dark_scene, dark_digits, _ = layers[1]
    need(sum(1 for p in dark_scene if p) * 100 <= W * H, 'the always-on scene lights more than 1 % of the screen')
    for i in range(10):
        need(sum(1 for p in dark_digits[i] if p) * 3 <= sum(1 for p in digits[i] if p) * 2, 'always-on digit %d lights more than two thirds of the normal digit' % i)
        need(max(dark_digits[i]) < 5, 'always-on digit %d has white pixels' % i)

    need(preview == compose(scene, digits, readings, y, *PREVIEW_TIME), 'the preview block is not the face at %02d:%02d' % PREVIEW_TIME)
    for hour, minute in TIMES:
        for f, tag in ((0, ''), (1, '-aod')):
            path = os.path.join(folder, '%s%s-%02d%02d.gray' % (case, tag, hour, minute))
            with open(path, 'rb') as fh:
                swift = fh.read()
            need(len(swift) == W * H, '%s is %d bytes' % (os.path.basename(path), len(swift)))
            mine = greys(compose(*layers[f], y, hour, minute))
            if swift != mine:
                at = next(i for i in range(W * H) if swift[i] != mine[i])
                raise Bad('%s differs from the file at x %d, y %d: %d, the file gives %d' % (os.path.basename(path), at % W, at // W, swift[at], mine[at]))

    md5 = hashlib.md5(d).hexdigest()
    if report is not None:
        need(report.get('md5') == md5, 'MD5 %s, the Swift harness printed %s' % (md5, report.get('md5')))
        need(report.get('id') == face_id and report.get('size') == str(len(d)), 'the Swift harness printed id %s, size %s' % (report.get('id'), report.get('size')))
        need(bytes.fromhex(report.get('title', '')).decode('utf-8') == name, 'the Swift harness printed another title')
    return t, layers, md5


def upload_crc(d):
    """CRC32 of the upload buffer of docs/CAPABILITIES.md section 13.1, type 16 (a watch face)."""
    buffer = bytes([0, 16]) + hashlib.md5(d).digest() + struct.pack('<I', len(d)) + d
    return binascii.crc32(buffer) & 0xFFFFFFFF


def read_report(folder):
    faces, lines = {}, []
    with open(os.path.join(folder, 'report.txt')) as fh:
        for line in fh:
            words = line.split()
            lines.append(words)
            if words and words[0] == 'face':
                faces[words[1]] = dict(zip(words[2::2], words[3::2]))
    return faces, lines


def check(folder):
    report, lines = read_report(folder)
    need(set(report) == set(FACES), 'the harness wrote faces %r' % sorted(report))
    for words in lines:
        if words[0] in ('wrap', 'stable'):
            need(all(w == 'true' for w in words[2:]), ' '.join(words))
        if words[0] == 'ids':
            need(words[1] == words[3] == str(len(FACES)), ' '.join(words))
    need(len(set(v[0] for v in FACES.values())) == len(FACES), 'two faces share an ID')
    for case in FACES:
        with open(os.path.join(folder, case + '.bin'), 'rb') as fh:
            d = fh.read()
        t, layers, md5 = check_file(case, d, folder, report[case])
        print('ok %-10s id %s  %6d bytes  %d parts  scene %d + digits %d + preview %d bytes  md5 %s  upload crc32 %08x  built in %s ms' % (
            case, t['id'], len(d), len(t['parts']), t['faces'][0]['scene'][1], t['faces'][0]['digits'][1], t['preview'][1], md5, upload_crc(d), report[case].get('ms')))
    print('faces: all checks passed (%d faces, %d previews compared)' % (len(FACES), len(FACES) * len(TIMES) * 2))


def mutations(d):
    """(what, changed file): each must make check_file fail."""
    t = parse(d)

    def poke(offset, value, what):
        changed = bytearray(d)
        need(changed[offset] != value, 'selftest: %s would change nothing' % what)
        changed[offset] = value
        return what, bytes(changed)

    f0, f1 = MAIN, MAIN + FACE
    tables0 = u32(d, f0 + 12)
    elements = len(t['faces'][0]['elements'])
    props0 = tables0 + (14 if elements == 6 else 7) * DEF
    clock = props0 + elements * 16
    tables1 = u32(d, f1 + 12)
    props1 = tables1 + 7 * DEF
    scene_at, scene_length = t['faces'][0]['scene']
    digits_at = t['faces'][0]['digits'][0]
    out = [
        poke(0x01, 0xA4, 'magic'),
        poke(0x11, 0x00, 'the word at 0x10'),
        poke(0x1C, 1, 'number of faces'),
        poke(0x1E, 1, 'the field at 0x1E'),
        poke(0x20, (d[0x20] + 1) & 0xFF, 'preview offset'),
        poke(0x30, d[0x30] ^ 1, 'last digit of the ID'),
        poke(0x68, d[0x68] ^ 0x20, 'first letter of the name'),
        poke(0x08, 1, 'a byte that must be zero'),
        poke(f0 + 4, (d[f0 + 4] + 4) & 0xFF, 'face 0 preview offset'),
        poke(f1 + 4, 1, 'face 1 preview offset'),
        poke(f0 + 8, 2, 'number of elements'),
        poke(f0 + 0x40, 1, 'number of widgets'),
        poke(f0 + 0x44, (d[f0 + 0x44] + 16) & 0xFF, 'offset of the widget table'),
        poke(f0 + 0x34, (d[f0 + 0x34] + 16) & 0xFF, 'offset of an empty table'),
        poke(tables0 + 3, 2, 'type of an element definition'),
        poke(tables0 + DEF, 0, 'index of an element definition'),
        poke(tables0 + 12, 20, 'length of an element definition'),
        poke(tables0 + elements * DEF + 12, (d[tables0 + elements * DEF + 12] + 1) & 0xFF, 'length of the scene'),
        poke(tables0 + (elements + 1) * DEF + 8, (d[tables0 + (elements + 1) * DEF + 8] + 1) & 0xFF, 'offset of the digit list'),
        poke(props0 + 3, 7, 'type the first element draws'),
        poke(props0 + 16 + 4, HOUR_X + 4, 'x of the hour'),
        poke(props0 + 32 + 6, (d[props0 + 32 + 6] + 4) & 0xFF, 'y of the minute'),
        poke(props0 + 32, 0, 'the minute drawn with the hour widget'),
        poke(clock, 0x10, 'source of the hour widget'),
        poke(clock + 2, 1, 'digit count of the hour'),
        poke(clock + 3, 0x11, 'leading zero of the hour'),
        poke(clock + 3, 0x14, 'alignment of the hour'),
        poke(clock + 21, 0x12, 'source of the minute widget'),
        poke(clock + 31, 2, 'type of the minute digit list'),
        poke(clock + 33, 4, 'space between the minute digits'),
        poke(props1 + 16 + 6, (d[props1 + 16 + 6] + 4) & 0xFF, 'y of the always-on hour'),
        poke(props1 + 48, 0x10, 'source of the always-on hour widget'),
        poke(scene_at, 0x00, 'format of the scene'),
        poke(scene_at + 1, 0, 'compression flag of the scene'),
        poke(scene_at + 4, (d[scene_at + 4] + 4) & 0xFF, 'width of the scene'),
        poke(scene_at + 12, 0xE1, 'compression mark of the scene'),
        poke(scene_at + 16, d[scene_at + 16] ^ 0x10, 'length word of the scene'),
        poke(digits_at + 1, 10, 'number of digit images'),
        poke(digits_at + 2, 0, 'compression flag of the digit list'),
        poke(digits_at + 6, (d[digits_at + 6] + 4) & 0xFF, 'height of the digits'),
        poke(digits_at + 12, (d[digits_at + 12] + 1) & 0xFF, 'length of the first digit image'),
        ('one byte missing at the end', d[:-1]),
        ('one byte too many at the end', d + b'\0'),
    ]
    if elements == 6:
        out += [poke(clock + 41, 0x22, 'pulse instead of steps'), poke(clock + 42, 4, 'truncated step count'),
                poke(clock + 43, 0x11, 'step count not centered'), poke(clock + 68, 0, 'pulse uses oversized digits'),
                poke(clock + 81, 0x21, 'steps instead of battery')]

    # Inside the run-length data of the scene: a palette entry, pixels, and a run length.
    packets = []
    read_image(d, scene_at, scene_length, 'scene', packets)
    data_at, packets = packets[0], packets[1:]
    raw_before = 0
    repeats = []
    for at, kind, n in packets:
        if kind == 'repeat':
            repeats.append((data_at + at, raw_before, n))
        raw_before += n
    need(len(repeats) > 100, 'selftest: the scene has too few runs')

    def run_over(raw_index):
        return next(p for p in repeats if p[1] <= raw_index < p[1] + p[2])

    y = [v[2] for v in FACES.values() if v[0] == t['id']][0]
    out.append(poke(run_over(4)[0] + 1, GREYS[1] + 1, 'a grey of the palette'))
    out.append(poke(run_over(1024 + 10 * W + 100)[0] + 1, 3, 'pixels in the top strip'))
    out.append(poke(run_over(1024 + (y + 8) * W + HOUR_X + 12)[0] + 1, 2, 'pixels behind the hour'))
    low = repeats[-1]
    out.append(poke(low[0] + 1, (d[low[0] + 1] + 1) % 6, 'pixels at the bottom of the scene'))
    out.append(poke(low[0], d[low[0]] - 1, 'a run length in the scene'))
    return out


def selftest(folder):
    total = 0
    for case in FACES:
        with open(os.path.join(folder, case + '.bin'), 'rb') as fh:
            d = fh.read()
        check_file(case, d, folder)
        for what, changed in mutations(d):
            try:
                check_file(case, changed, folder)
            except Bad:
                total += 1
                continue
            raise SystemExit('selftest FAILED: %s: a changed %s was accepted' % (case, what))
    print('faces selftest: %d changed files, all refused' % total)


def write_png(path, width, height, grey):
    def chunk(kind, body):
        return struct.pack('>I', len(body)) + kind + body + struct.pack('>I', binascii.crc32(kind + body) & 0xFFFFFFFF)
    rows = b''.join(b'\0' + bytes(grey[y * width:(y + 1) * width]) for y in range(height))
    with open(path, 'wb') as fh:
        fh.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 0, 0, 0, 0))
                 + chunk(b'IDAT', zlib.compress(rows, 9)) + chunk(b'IEND', b''))


def sheet(folder, path):
    """Row 1: the faces at 10:09. Row 2: always-on. Corners have radius 47."""
    margin, radius, ground = 24, 47, 40
    width = margin + len(FACES) * (W + margin)
    height = margin + 2 * (H + margin)
    out = bytearray([ground]) * (width * height)
    for column, case in enumerate(FACES):
        for row, tag in enumerate(('', '-aod')):
            with open(os.path.join(folder, '%s%s-%02d%02d.gray' % ((case, tag) + PREVIEW_TIME)), 'rb') as fh:
                grey = fh.read()
            left, top = margin + column * (W + margin), margin + row * (H + margin)
            for y in range(H):
                line = bytearray(grey[y * W:(y + 1) * W])
                cy = radius - 0.5 if y < radius else (H - radius - 0.5 if y >= H - radius else None)
                if cy is not None:
                    for x in list(range(radius)) + list(range(W - radius, W)):
                        cx = radius - 0.5 if x < radius else W - radius - 0.5
                        if (x - cx) ** 2 + (y - cy) ** 2 > radius ** 2:
                            line[x] = ground
                out[(top + y) * width + left:(top + y) * width + left + W] = line
    write_png(path, width, height, out)
    print('wrote %s (%d x %d)' % (path, width, height))


def describe(path):
    with open(path, 'rb') as fh:
        d = fh.read()
    t, layers, preview = load(d)
    print('%s: %d bytes, ID %s, name %r' % (path, len(d), t['id'], t['name']))
    for start, length, what in t['parts']:
        print('  0x%06x  %7d  %s' % (start, length, what))
    for f, face in enumerate(t['faces']):
        print('  face %d: elements %r' % (f, face['elements']))
        for widget in face['widgets']:
            print('    widget %s' % widget.hex())
    print('  md5 %s, upload crc32 %08x' % (hashlib.md5(d).hexdigest(), upload_crc(d)))


def main(argv):
    try:
        if len(argv) == 3 and argv[1] == 'check':
            check(argv[2])
        elif len(argv) == 3 and argv[1] == 'selftest':
            selftest(argv[2])
        elif len(argv) == 4 and argv[1] == 'sheet':
            sheet(argv[2], argv[3])
        elif len(argv) == 3 and argv[1] == 'parse':
            describe(argv[2])
        else:
            sys.stderr.write(__doc__)
            return 2
    except Bad as error:
        sys.stderr.write('faces FAILED: %s\n' % error)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
