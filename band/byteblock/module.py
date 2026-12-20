"""Set the Thumb entry on a single freestanding ELF object; reject non-local imports."""
from pathlib import Path
from struct import pack_into, unpack_from
import sys

image = bytearray(Path(sys.argv[1]).read_bytes())
if image[:6] != b'\x7fELF\x01\x01' or unpack_from('<HH', image, 16) != (1, 40):
    sys.exit('Expected a little-endian ARM32 relocatable object')
table, = unpack_from('<I', image, 32)
size, count, names = unpack_from('<HHH', image, 46)
sections = [unpack_from('<10I', image, table + size * i) for i in range(count)]


def string(section, start):
    offset = sections[section][4] + start
    return image[offset:image.index(0, offset)].decode('ascii')


entry = None
constructors = 0
for name, kind, flags, addr, offset, length, link, info, align, stride in sections:
    if kind == 2:  # SHT_SYMTAB
        for pos in range(offset + stride, offset + length, stride):
            symbol, value, _, binding, _, index = unpack_from('<IIIBBH', image, pos)
            label = string(link, symbol)
            if index == 0:
                sys.exit(f'Undefined import: {label}')
            if label == 'module_initialize' and string(names, sections[index][0]) == '.text':
                entry = value
    elif kind == 9:  # SHT_REL
        for pos in range(offset, offset + length, stride):
            relocation = image[pos + 4]
            # Arm ELF TARGET1 in an embedded constructor table is an absolute function pointer.
            if relocation == 38 and sections[info][1] == 14:
                image[pos + 4] = relocation = 2
            if relocation not in (2, 10, 30, 42):  # ABS32, THM_CALL, THM_JUMP24, PREL31
                sys.exit(f'Unexpected ARM relocation {relocation} in {string(names, name)}')
    elif kind == 14:  # SHT_INIT_ARRAY
        constructors += length // 4
if entry is None or not entry & 1 or constructors != 1:
    sys.exit('Expected a Thumb entry and a single constructor')
pack_into('<I', image, 24, entry)
Path(sys.argv[2]).write_bytes(image)
print(f'ARM module: {len(image)} bytes, Thumb entry {entry:#x}, no imports')
