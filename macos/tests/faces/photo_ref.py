"""Independent reader of the photo layouts of docs/PIXEL-FACES.md §6.2."""
from pathlib import Path
import struct
import sys

from faces_ref import GREYS, read_list, u16, u32, unrle

root = Path(sys.argv[1])
w, h = 336, 480
size = w * h * 4
hour, minute, steps, heart, battery = 0x1108, 0x1110, 0x2108, 0x2208, 0x4108
scenes = {
    'original': {}, 'grey': {}, 'pixel': {}, 'battery': {battery: (168, 388)},
    'clock': {hour: (60, 78), minute: (180, 78)},
    'stack': {hour: (60, 183), minute: (180, 183), steps: (93, 283), heart: (186, 283), battery: (261, 283)},
    'split': {hour: (27, 116), minute: (147, 116), steps: (227, 239), heart: (59, 319), battery: (282, 389)},
    'edge': {hour: (6, 36), minute: (126, 36), battery: (290, 438), heart: (303, 368)},
}


def image(data, offset):
    assert data[offset:offset+8] == struct.pack('<IHH', 0x410, w, h)
    end = offset + 12 + u32(data, offset + 8)
    assert u32(data, offset+12) == 0x5aa521e0
    assert u32(data, offset+16) == ((1024+w*h) << 4 | 1)
    raw = unrle(data[offset+20:end], 1024+w*h)
    palette = [raw[i:i+4] for i in range(0, 1024, 4)]
    indices = raw[1024:]
    assert all(palette[i][3] == 255 for i in set(indices))
    return palette, indices, b''.join(map(palette.__getitem__, indices))


def check(name, expected, data):
    assert u16(data, 28) == 1 and data[40:49] == b'200000001'
    palette, preview, _ = image(data, u32(data, 32))

    def table(kind):
        count, start = struct.unpack_from('<II', data, 0xb0 + 8*kind)
        return [struct.unpack_from('<II', data, start+16*i+8) for i in range(count)]

    [(offset, length)] = table(2)
    assert length == u32(data, offset+8) + 12
    colours, indices, scene = image(data, offset)
    assert colours == palette and palette[255] == bytes([255])*4
    lists = [read_list(data, start, length, name, transparent=True) for start, length in table(3)]
    assert len(lists) == int(hour in expected) + int(bool({steps, heart, battery} & set(expected)))
    widgets = table(7)
    assert len(widgets) == len(expected) == len(table(0)) - 1
    if not expected:
        assert indices == preview
        if name == 'original':
            assert max(abs(a-b) for a,b in zip(scene, original)) < 32
        elif name == 'grey':
            assert scene == grey
        else:
            assert set(scene[0::4]) == set(GREYS) and scene[0::4] == scene[1::4] == scene[2::4]
            for y in range(0, h, 4):
                for x in range(0, w, 4):
                    start = (y*w+x)*4
                    cell = scene[start:start+4]
                    for row in range(start, start+16*w, 4*w):
                        assert scene[row:row+16] == cell * 4
                    assert abs(grey[start] - cell[0]) <= 56
    if expected:
        assert scene[:36*w*4] == background[:36*w*4]
        changed = [i for i in range(w*h) if indices[i] != background_indices[i]]
        assert changed and all(indices[i] == 255 for i in changed)
        for source, (x, y) in expected.items():
            if source == minute:
                continue
            cx, cy = (x+108, y+30) if source == hour else (x, y-15)
            assert any(abs(i%w-cx) < 18 and abs(i//w-cy) <= 18 for i in changed)
    for clock, target in [(('10','09'), preview), (('23','58'), (root / (name+'.indices')).read_bytes())]:
        values = {hour: clock[0], minute: clock[1], steps: '12864', heart: '72', battery: '86'}
        screen = bytearray(indices)
        used = set()
        seen = set()
        for element, _ in table(0)[1:]:
            ref, x, y = struct.unpack_from('<IHH', data, element)
            assert ref >> 24 == 7
            prop, length = widgets[ref & 0xffffff]
            source, places, style = struct.unpack_from('<HBB', data, prop)
            assert length == 20 and source in expected and source not in seen
            seen.add(source)
            assert (x, y) == expected[source], (name, source, x, y)
            time = source in (hour, minute)
            assert style == (0x15 if time else 0x12)
            assert places == (2 if time else 5 if source == steps else 3)
            index = u32(data, prop+8)
            assert index == 0x03000000 + int(not time and hour in expected)
            cw, ch, digits = lists[index & 0xffffff]
            text = values[source]
            left = x if time else x - cw*places//2
            assert 0 <= left and left + places*cw <= w and y + ch <= h
            for row in range(y, y+ch):
                for col in range(left, left+places*cw):
                    pos = row*w+col
                    assert pos not in used and indices[pos] == background_indices[pos]
                    used.add(pos)
            if not time:
                x -= cw*len(text)//2
            for digit in text:
                for i, colour in enumerate(digits[int(digit)]):
                    if colour:
                        assert GREYS[colour] == 255
                        screen[(y+i//cw)*w+x+i%cw] = 255
                x += cw
        assert screen == target, name


original = b''.join(bytes((x % 256, y % 256, 0 if x < 128 else 255, 255)) for y in range(h) for x in range(w))
grey = b''.join(bytes([(29*b + 150*g + 77*r + 128)//256]*3 + [255]) for b,g,r,_ in struct.iter_unpack('BBBB', original))
plain = (root / 'original.photo').read_bytes()
_, background_indices, background = image(plain, u32(plain, 32))
for name in [*scenes, 'noise']:
    length = (root / (name+'.photo')).stat().st_size
    assert length < 380_000, (name, length)
    print('%s: %d bytes' % (name, length))
for name, wanted in scenes.items():
    check(name, wanted, (root / (name+'.photo')).read_bytes())
bad = bytearray((root / 'original.photo').read_bytes())
bad[u32(bad, 32)+12] ^= 1
try:
    check('original', {}, bad)
except AssertionError:
    pass
else:
    raise AssertionError('accepted a preview with a changed pixel')
print('photos: 8 layouts, 16 previews, alpha, size and corrupt preview checks passed')
