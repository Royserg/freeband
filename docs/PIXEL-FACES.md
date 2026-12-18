# Pixel faces: native watch faces for the Band 10 Pro

Freeband builds two layouts of the same grayscale boat scene for the Xiaomi Smart Band 10 Pro (`M2552B1`, 336 × 480). The Swift writer (`ios/Freeband/Band/PixelFace*.swift`) uses this file format, not the sources' code.

**[MEASURED]** The owner reported the iPhone watch-face change worked on M2552B1 (reported OS 3.201.026, 2026-12-19). This does not verify individual readings or photo faces.

## 0. Sources and marks

- `[CODE]`: read in a source. `[MEASURED]`: seen on a device, or in a file a device accepted. `[UNVERIFIED]`: inferred.
- `TK` = `github.com/utsabfdahal/band10-toolkit` at commit `015545f7` (MIT). A packer and a parser for the Band 10 (212 × 520) file format, written from community reverse engineering. Its own notes say the packer's output was not tried on hardware (`TK/docs/research.md:242`).
- `MD` = `github.com/sohamashodiya/miband-dev` at commit `4dfb09e5` (MIT), folder `plugins/miband-dev/`. Its face calibration kit packs 336 × 480 faces with `TK`'s packer, and its Band 10 Pro profile holds what a real band drew, measured from photos.
- `BFP` = `github.com/hassan-xsf/band-face-pack` at commit `07be26bd` (MIT). Lua faces for the Band 10 Pro, compiled with EasyFace's closed `Compiler.exe`. Its release `band10pro.zip` (downloaded 2026-12-18) holds eight `.face` files. They are used here only as files to read: `[MEASURED on file]` below means "seen in all eight".

Paths below are relative to those roots. No code, sprite or image of the three sources is in this repository.

## 1. What a band accepted

| Fact | Mark | Source |
|---|---|---|
| A Band 10 Pro (firmware 3.101.043) accepted eight faces that `TK`'s packer made at 336 × 480, and drew them. | [MEASURED] 2026-09-29 | `MD/data/profiles/band10pro/CALIBRATION.md:17-19`, `MD/tools/face-calib/README.md:35-36`, `MD/data/profiles/band10pro/device.json:27` |
| Those faces hold a full-screen image, number widgets and image lists; two of them also hold an always-on face. | [CODE] | `MD/tools/face-calib/README.md:83-94`, `MD/tools/face-calib/pack.mts:52-101` |
| The file has no resolution field and no device field. The same packer serves 212 × 520 and 336 × 480. | [CODE] | `MD/tools/face-calib/README.md:28-31`, `MD/tools/face-calib/pack.mts:10-12` |
| A Band 10 Pro (Global firmware 3.201.026) runs faces that EasyFace compiled for device type 567. | [MEASURED] by that project | `BFP/README.md:105`, `BFP/port/port.py:14` |
| A band ignores a face whose ID is already installed. A changed face needs a new ID, or the old one deleted first. | [MEASURED] on a Band 11 and a Band 10 Pro | `MD/tools/face-calib/README.md:59-63` |
| A Band 11 refused a 7th custom face. A Band 10 Pro held at least 8. | [MEASURED] | `MD/tools/face-calib/README.md:119-121`, `MD/data/profiles/band10pro/CALIBRATION.md:18-19` |

## 2. The file

All integers are little-endian. The file is not a zip, is not encrypted and has no signature (`TK/docs/research.md:71-77`).

### 2.1 Order of the parts

`TK` writes the parts in this order [CODE] `TK/builder/nativeCore.ts:433-459`:

1. main header (`0xA8` bytes)
2. one face header (`0x58` bytes) for each face: the normal face, then the always-on face if there is one
3. the normal face's definition tables, then its property blocks
4. the preview image block
5. the normal face's single images, then its image lists
6. the always-on face's definition tables, its property blocks, its single images, its image lists

Every part is found by an absolute offset stored in a header or in a definition, so the order is a choice of the writer. In the eight `BFP` files the preview block is the last part of the file [MEASURED on file].

### 2.2 Main header, `0xA8` bytes

| Offset | Size | Field | Source |
|---|---|---|---|
| `0x00` | 4 | magic `5A A5 34 12` | [CODE] `TK/builder/nativeCore.ts:400`; [MEASURED on file] |
| `0x10` | 4 | `0x00000800` | [CODE] `TK/builder/nativeCore.ts:401`; [MEASURED on file] |
| `0x1C` | 2 | number of faces: 1, or 2 with an always-on face | [CODE] `TK/builder/nativeCore.ts:402`, `:432`; [MEASURED on file] (1) |
| `0x1E` | 2 | `TK`: 1 for one face, number of faces + 2 for more (so 4). Meaning not known. | [CODE] `TK/builder/nativeCore.ts:403`, `TK/docs/format.md:27` |
| `0x20` | 4 | offset of the preview image block | [CODE] `TK/builder/nativeCore.ts:404`; [MEASURED on file] |
| `0x28` | 9 | ID: nine ASCII digits | [CODE] `TK/builder/nativeCore.ts:405`, `:427`; [MEASURED on file] |
| `0x68` | 60 | name, UTF-8, padded with zero bytes | [CODE] `TK/builder/nativeCore.ts:406`; [MEASURED on file] |

- Every other byte of the header is zero [CODE] `TK/builder/nativeCore.ts:398-408`; [MEASURED on file]. **The file carries no checksum and no length of its own.** The checksums of an install belong to the upload (`docs/CAPABILITIES.md` section 13.1: MD5 of the whole file, CRC32 of the upload buffer).
- `0x1E` is 0 in the eight `BFP` files (one face each) [MEASURED on file]. So a band is known to accept 0 (EasyFace) and 1 (`TK`) for one face.
- The field at `0x28` is 64 bytes wide in other tools: `BFP/build_face.ps1:33-38` clears 64 bytes and writes the ID. Gadgetbridge and AstroBox read the ID from `0x28` and the name from `0x68` (`docs/CAPABILITIES.md` section 13.2).
- **The four bytes at `0x04` are a version** for AstroBox: u32, `major << 16 | minor << 8 | patch` (`docs/WATCH-FACES.md` section 6). They are zero in what `TK` writes and in the eight `BFP` files [CODE] `TK/builder/nativeCore.ts:398-408`; [MEASURED on file]. A readable zero is sent as zero. Only a missing version triggers the fallback [CODE] AstroBox Core `src/device/xiaomi/resutils.rs:181-200`, `src/device/xiaomi/components/install.rs:175-181,553-555`.

### 2.3 Face header, `0x58` bytes

| Offset | Size | Field | Source |
|---|---|---|---|
| `0x00` | 4 | zero | [CODE] `TK/builder/nativeCore.ts:249-251`; [MEASURED on file] |
| `0x04` | 4 | offset of the preview image block; zero in the always-on face's header | [CODE] `TK/builder/nativeCore.ts:251`, `:456-457`; [MEASURED on file] |
| `0x08` … `0x50` | 10 × 8 | ten pairs `(count u32, offset u32)`, one pair for each definition table | [CODE] `TK/builder/nativeCore.ts:244-268`, `TK/parser/binary.ts:68-77` |

The pairs, and the type of the definitions in each table [CODE] `TK/docs/format.md:36-45`, `TK/builder/nativeCore.ts:253-267`:

| Pair at | Type | Table |
|---|---|---|
| `0x08` | 0 | elements: what is drawn, in drawing order |
| `0x18` | 2 | single images |
| `0x20` | 3 | image lists |
| `0x28` | 4 | animations |
| `0x30` | 5 | scripts |
| `0x40` | 7 | widgets |
| `0x48` | 8 | editable properties |
| `0x50` | 9 | tap actions |

- The pairs at `0x10` and `0x38` have no known table; their count is zero.
- The tables lie one after the other in pair order. **A table with count zero still gets an offset: the place where it would start**, which is the start of the next table that has entries, or the end of the tables [CODE] `TK/builder/nativeCore.ts:252-267`; [MEASURED on file] (the `BFP` files have one element and many scripts, and every empty pair holds such an offset).

### 2.4 Definition, 16 bytes

| Offset | Size | Field |
|---|---|---|
| `0x00` | 2 | index of the entry in its table, from 0 |
| `0x03` | 1 | type (the table's type) |
| `0x08` | 4 | absolute offset of the data: a property block (types 0, 4, 7) or an image block (types 2, 3) |
| `0x0C` | 4 | length of that data in bytes |

[CODE] `TK/builder/nativeCore.ts:271-276`, `:352-373`, `TK/docs/format.md:49-56`; [MEASURED on file] (types 0 and 5). The other bytes are zero.

Something that refers to a definition names it by `(type, index)`, not by its position in the file [CODE] `TK/docs/format.md:58`, `TK/parser/binary.ts:177-185`.

### 2.5 Element property, 16 bytes

| Offset | Size | Field |
|---|---|---|
| `0x00` | 3 | index of the definition the element draws |
| `0x03` | 1 | type of that definition: 2 a single image, 7 a widget (4 an animation, 5 a script) |
| `0x04` | 2 | x of the left edge, screen pixels |
| `0x06` | 2 | y of the top edge |
| `0x08` | 8 | zero |

[CODE] `TK/builder/nativeCore.ts:187`, `:218`, `:376-382`, `TK/docs/format.md:60-68`; [MEASURED on file] (a script element at 0, 0). The origin is the top-left corner of the screen; elements are drawn in table order, later ones over earlier ones [CODE] `TK/docs/research.md:140-144`.

### 2.6 Number widget property, 20 bytes

A number widget draws a live value with digit images.

| Offset | Size | Field |
|---|---|---|
| `0x00` | 2 | data source: `08 11` hour, `10 11` minute, `08 21` current steps, `08 22` heart rate, `08 41` battery percent |
| `0x02` | 1 | digit count: 2 for the clock, 5 for steps, 3 for pulse and battery |
| `0x03` | 1 | `0x10` (number widget) + `0x04` if leading zeros are drawn + alignment in the low two bits: 0 right, 1 left, 2 centre |
| `0x08` | 3 | index of the image-list definition with the digit images |
| `0x0B` | 1 | 3 (the type of that definition) |
| `0x0D` | 1 | space between digit cells in pixels, signed |
| `0x10` | 4 | a unit image `(index u24, type 2)`; zero when there is none |

[CODE] `TK/builder/nativeCore.ts:151-155`, `:278-303`, `:89`, `TK/parser/binary.ts:146-156`, `TK/core/dataSources.ts:13`, `:16`. The other bytes are zero.

`TK/core/dataSources.ts:32-41` [CODE] names the battery, heart rate and step sources. The writer puts the two bytes in that order, not reversed (`TK/builder/nativeCore.ts:278-303`). [UNVERIFIED] Check all three on M2552B1, including no heart-rate sample, zero steps, five-digit steps and 100% battery. These widgets read the band; they neither start a measurement nor require a phone service.

- The digit image list has **11 images of one size: the digits 0 to 9, then a minus sign** [CODE] `TK/builder/nativeCore.ts:93`, `MD/tools/face-calib/pack.mts:59-62`.
- What a Band 10 Pro (firmware 3.101.043) drew [MEASURED] 2026-09-29:
  - **Hour, 2 digits, left-aligned, leading zero: `06` in two cells, the left edge at the element's x** (asked 172, measured 172.2; cells 16 px wide, total 31.7 px). The minute widget beside it: `45`. `MD/data/profiles/band10pro/evidence-face/IMG20260929184559.json`, samples `lists.9` and `lists.10`; the same in `IMG20260929184615.json` and `IMG20260929184641.json`.
  - Hour without the leading-zero flag: one cell, `6`. `MD/data/profiles/band10pro/profile.json:3456-3474`.
  - Left alignment puts the left edge of the drawn digits at x, right alignment the right edge, centre the middle. `MD/data/profiles/band10pro/profile.json:3378-3437`.
  - The space byte is signed: 6 gave 5.96 px, −3 gave −3.0 px. `MD/data/profiles/band10pro/profile.json:3438-3447`.
  - A widget or an image is drawn at most 0.6 px from where it was asked. `MD/data/profiles/band10pro/profile.json:3367-3376`.
- **The hour showed 6 when the photo's clock said 18** `MD/data/profiles/band10pro/profile.json:3551-3562`. So the hour source gave a 12-hour value on that band. If it follows the band's 12/24-hour setting is not measured (`:3523`, unknown there).
- `TK` also lists sources for one digit of the hour and of the minute (`0A11`, `0911`, `1211`, `1111`) [CODE] `TK/core/dataSources.ts:14-18`. No face of the calibration kit uses them as a widget, so Freeband does not.

### 2.7 Image block

A 12-byte header, then the payload.

| Offset | Size | Single image (type 2, and the preview) | Image list (type 3) |
|---|---|---|---|
| `0x00` | 1 | format: `0x10` = 256-colour palette | the same |
| `0x01` | 1 | 4 when the payload is compressed, else 0 | number of images (1 to 255) |
| `0x02` | 1 | 0 | 4 when the payloads are compressed, else 0 |
| `0x04` | 2 | width | width of every image |
| `0x06` | 2 | height | height of every image |
| `0x08` | 4 | length of the payload | length of everything after the header |

[CODE] `TK/parser/imageEncode.ts:79-95`, `:98-139`, `TK/docs/format.md:92-102`.

- **Palette payload (format `0x10`)**: 1024 bytes of palette (256 entries of blue, green, red, alpha), then one byte for each pixel, row by row from the top-left [CODE] `TK/parser/imageEncode.ts:44-68`, `:23-30`, `TK/parser/imageCodec.ts:40-50`. Unused palette entries are zero.
- **Compressed payload**: `E0 21 A5 5A`, then a u32 = `(length of the uncompressed payload << 4) | bytes per pixel` (1 for a palette image), then the run-length data [CODE] `TK/parser/imageEncode.ts:4`, `:70-77`, `TK/docs/format.md:112`. The palette and the pixels are compressed together as one stream.
- **Run-length data of a palette image**: a control byte `c`, then data. `c` < `0x80`: the next byte, repeated `c` times. `c` ≥ `0x80`: the next `c − 0x80` bytes as they are. A count is 1 to 127; a count of zero is an error [CODE] `TK/parser/rle.ts:1`, `:101-124`.
- **Compressed image list**: after the header, one u32 for each image (the length of its compressed payload), then the payloads. Each has its own palette [CODE] `TK/parser/imageEncode.ts:112-128`, `TK/parser/imageCodec.ts:116-136`.
- Format 0 is 4 bytes for each pixel (blue, green, red, alpha) without a palette [CODE] `TK/parser/imageEncode.ts:32-42`, `:82`. The preview of the eight `BFP` files is such a block, not compressed, 336 × 480, the last 645 132 bytes of the file [MEASURED on file].
- On a Band 10 Pro a palette image and a 4-byte image both drew correctly, and alpha blends over what is below [MEASURED] `MD/data/profiles/band10pro/profile.json:3563-3657`.
- The calibration faces' previews are 336 × 480 images, packed like any single image [CODE] `MD/tools/face-calib/pack.mts:102`, `TK/builder/nativeCore.ts:436`.

## 3. The Band 10 Pro's screen, as faces see it

All [MEASURED] on a Band 10 Pro, firmware 3.101.043, 2026-09-29, in `MD/data/profiles/band10pro/profile.json` (the `face` section, from line 2662) and summarised in `MD/data/profiles/band10pro/CALIBRATION.md:17-28`.

| Fact | Value | Line |
|---|---|---|
| Canvas | 336 × 480, nothing hidden at the top or bottom, about 1 px hidden at the left and at the right | `:2834-2905` |
| Corners | rounded, radius 46.6 to 47.3 px | `:2906` |
| Notification dot | red, about 19 px, centre near (168, 23), drawn by the system over the face. **Keep the top 33 px clear.** | `:2827`, `CALIBRATION.md:21-22` |
| Lowest grey that is not black | `#18` (24). Lower values show as black. | `:2665`, `CALIBRATION.md:20` |
| Always-on | The band showed the always-on face of a calibration face (an image and a Lua square). Number widgets in always-on were not photographed on the Band 10 Pro. On a Band 11 (firmware 4.100.139) the always-on face replaced the normal one about 4 s after the last touch, at about half brightness, and its hour and minute widgets drew. | `:3214-3237`, `:3658` onward; `MD/data/profiles/band11/profile.json:3472-3532` |

## 4. What Freeband writes

Everything in this section is Freeband's choice inside the facts above. Where a band is known to accept two forms, Freeband writes the form of the calibration faces (section 1, first row), because those hold the same parts as the pixel faces: a full-screen image and hour and minute number widgets.

- **Faces:** two for each file: the normal face and an always-on face. `0x1C` = 2, `0x1E` = 4.
- **Order of the parts:** as in section 2.1. No gap and no padding: each part starts where the one before ends, and the file ends with the last image list.
- The first three elements are a full-screen scene at (0,0), hour at (24,y) and minute at (184,y). Time uses list 0, 2 digits, flags `0x15`, no spacing. Each list has 11 images (0–9, minus). Time cells are 64 px wide. The colon is in the background at x 152–183.
- Moonrise Plus reserves the bottom 112 px for a black footer. Three icons sit above the readings. The number widgets have centre anchors at (76,420) for steps, (184,420) for heart rate and (276,420) for battery. Flags `0x12` mean centred, without leading zeros (§2.6). The widgets share list 1, with 24 × 40 px cells. Five step digits fit in x 16–135; three pulse or battery digits fit in x 148–219 or 240–311. The entire number row is black behind the digits. Only the preview shows example readings (12864, 72, 86).
- Always-on mode uses a black image with a colon, and only the two time widgets with their own outline list.
- **Images:** all are palette images (format `0x10`), compressed. Palette entries 0 to 5 are the six greys below, alpha 255; the other 250 entries are zero.
- **Greys:** 0, 56, 96, 144, 200, 255. The darkest grey that is not black (56) is well above the band's floor of 24.
- **Preview block:** the normal face at 10:09, as a palette image of 336 × 480.
- **Pixel grid:** every image is drawn on a grid of 4 × 4 screen pixels (84 × 120 art pixels). All positions are multiples of 4.
- **Top strip:** rows 0 to 35 of every image are black (the band needs 33).
- **IDs and names** (the ID is `PixelFace.id`, the name is `PixelFace.title`):

  | Case | ID | Name | y / height of clock cells |
  |---|---|---|---|
  | `plus` | `733648005` | `Moonrise Plus` | 40 / 80 |
  | `moonrise` | `733648001` | `Moonrise` | 48 / 104 |

  The IDs are made up for Freeband (7, then 336480, then the number of the face). An ID must change when its face's pixels change (section 1).
- **For the install (`MiWatchFace`, `docs/WATCH-FACES.md` section 7):** the ID is the only run of letters and digits in bytes 34 to 57, as that code requires. The version at `0x04` is zero, as in the files a band accepted, so that code sends version 0 in its `4/4` request. A band answers "newer installed" by comparing versions of one ID; the pixel faces get a new ID when they change, not a new version.

## 5. The art

- Both layouts use one scene drawn from hand-written sprite rows, hand-placed shapes and height lists. No image or font file is required.
- Half tones and gradients use ordered dithering with a 4 × 4 Bayer matrix between two greys, on the art grid.
- The digits are one hand-written 7 × 13 pattern for each character (`PixelFaceGlyphs`). Each pattern pixel becomes 2 × 2 art pixels, with the corners and slopes stepped by one art pixel. A digit is 56 × 104 screen pixels with strokes of 16.
- **Moonrise:** a full moon rising behind two mountain ridges with lit and shaded sides, pines on the shore, a lake with the moon's path, and a rowing boat with a lantern. Digits: white, dithered to light grey toward the bottom.
- **Moonrise Plus:** square steps and counters on the same grid, with a fixed advance and white digits. ByteBlock uses Geist Pixel Square and fixed-width numerals [CODE] `ByteBlock/Shared/Style/PixelFont.swift:3-8`, `ByteBlockWidgetExtension/TimerLiveActivity.swift:122-139`. The band uses original bitmap numerals with square corners, not an embedded font. The lake and boat sit above the footer, clear of the three readings.
- **Always-on faces:** the digits and the colon as outlines in grey 200 on black, at the same place.
- `design/PixelFaces.png` shows both layouts at 10:09 and their always-on faces, with the corners cut at the band's radius.

## 6. Tests

```sh
sh macos/tests/faces/run.sh          # check, then the self-test of the checker
sh macos/tests/faces/run.sh sheet    # the same, then write design/PixelFaces.png
```

It builds `macos/tests/faces/main.swift` with the pixel and photo writers and writes each face's file and previews to a temporary folder. `faces_ref.py` checks the built-in designs. `photo_ref.py` checks the photo packages (§6.2) against a synthetic colour gradient and draws the widgets again from each file. Both use Python 3 with no other dependencies.

What `faces_ref.py check` does for each face:

- reads the file with its own parser and checks header fields, tables, offsets, lengths and each widget against section 4;
- decodes every image with its own run-length decoder and checks sizes, the palette (six greys, opaque), the 4 × 4 grid, the black top strip, the black ground behind the digits, that the scene uses all six greys and has dithered areas, and that the eleven digit images are large, light and different from each other;
- **builds the screen for six times from the decoded images** (scene, then hour cells, then minute cells) and compares it byte for byte with `PixelFace.preview(hour:minute:)`; the same for the always-on face and `PixelFace.alwaysOnPreview(hour:minute:)`; and compares the preview block with the screen at 10:09;
- computes the MD5 of the file and the CRC32 of the upload buffer of `docs/CAPABILITIES.md` section 13.1 (type 16), and compares the MD5 with the one the Swift harness printed. The file itself has no checksum (section 2.2).

`faces_ref.py selftest` changes one value at a time (headers, tables, element and widget bytes, images, palette, pixels, run length, file length) and requires `check` to refuse each. `faces_ref.py parse FILE.bin` prints the tables.

### 6.1 Checked once against the sources' own code (2026-12-18)

This comparison used the original clock-only layouts, including Moonrise, not Moonrise Plus. It used scratch copies of `TK` outside this repository, run with Node's type stripping; nothing was installed. Not part of `run.sh`.

- `TK`'s parser (`parser/binary.ts`, `inspectWatchFace`) read the three files with **no warning**: 2 faces, 3 elements each, the hour as source `0811` and the minute as `1011`, both with 2 digits, alignment 1, leading zero, image list 0.
- `TK`'s run-length decoder (`parser/rle.ts`) decoded every image of the three files to the stated length.
- `TK`'s packer (`builder/nativeCore.ts`, `packGmfDefinition`), given the images decoded from Freeband's files and the layout of section 4, wrote files with **the same main header (all 168 bytes), the same first face header, the same definition heads, the same 88 property bytes for each face, the same image headers and the same pixels**. Only the compressed length of some image blocks differs (Freeband's palette always holds the six greys; `TK`'s holds the colours an image uses), which moves the parts after them.
- The fields of sections 2.2 to 2.5 and the preview block of section 2.7 were read from the eight `BFP` files with a scratch script; that is where every `[MEASURED on file]` above comes from.

## 6.2 Photo faces

[CODE] The single-image block can be uncompressed: format 0, compression 0, width and height at offsets 4 and 6, byte length at 8, then BGRA, four bytes per pixel (`TK/parser/imageEncode.ts:32-42,80-95`; §2.7). [MEASURED on file] `BFP` uses a 336 × 480 uncompressed preview. A full-colour image was drawn on the Pro (§2.7).

Freeband crops to 336 × 480 before encoding. The old format 0 scene and preview used 2 × 645,132 bytes regardless of the source size. Instead, both use compressed format `0x10` (§2.7): one index per pixel with an adaptive colour palette, or a grayscale palette for grayscale and pixel art. Colour 255 is white for the widgets. The editor uses the same indexed image. The band receives neither the original asset nor its metadata.

Freeband writes one normal face. With no overlays the scene and preview are identical, with no digit lists or number widgets. With overlays, the preview includes example values but the scene contains only the photo, icons and colon. Each enabled source has its own number widget (§2.6). Lists are numbered from zero, clock first if present, then readings if present. The readings use list 0 when there is no clock.

[CODE] The palette entries are BGRA (§2.7, `TK/parser/imageEncode.ts:44-68`, `TK/parser/imageCodec.ts:40-50`). [MEASURED] The Pro blends alpha over the underlying image (`MD/data/profiles/band10pro/profile.json:3563-3657`). Freeband uses zero alpha for empty photo digit pixels, skips empty icon and colon pixels, and keeps the photo opaque. Built-in faces still have opaque digits. [UNVERIFIED] Check the transparent number cells on the band when the minute changes.

Each dragged centre is in native screen pixels. The clock moves as a pair, x = centre − 108 and centre + 12, y = centre − 30. Each reading uses the centre x and starts at the centre y, below its icon. Bounds include space for the maximum digit count, rounded corners and the notification area. The editor handles are not part of the file. Compressed photo designs use a different installation ID from the old uncompressed version because the band can activate a known ID without accepting new bytes (§1).

[UNVERIFIED] Check on the band: image-only face with zero widgets, one live reading without a clock, colour order and orientation, larger file transfer, and the band's behaviour when always-on is enabled. A saved revision needs a distinct nine-digit ID (§1).

## 7. Not checked, and limits

To check on a Band 10 Pro before these faces are offered to users:

1. **Installation:** see the owner report above. The photo layouts still require hardware tests.
2. **Model and firmware.** The measured band ran firmware 3.101.043, and the EasyFace faces ran on Global 3.201.026. If `M2552B1` with the user's firmware behaves the same is not known.
3. **12-hour setting.** With the band on 12-hour time the hour widget is expected to draw 01 to 12, with no AM/PM mark. `preview(hour:minute:)` draws the hour it is given.
4. **Always-on.** Number widgets on the always-on face are measured on a Band 11 only. What a Band 10 Pro draws in always-on from these files is [UNVERIFIED], and so is its dimming.
5. **`0x1E` = 4** for two faces was accepted with the calibration faces; its meaning is not known.
6. **Burn-in.** The always-on face is thin outlines on black. The normal face has large lit areas, as any scene has.
7. **Size limits.** The largest image and file a band accepts are not known. The eight `BFP` files, which a band ran, are 718 to 882 KB [MEASURED on file].
8. **Corner mask and notification dot** are drawn by the band, not encoded in the scene.
9. **Data widgets.** Compare steps, heart rate and battery with the band's own screens. Check that the count changes after walking with Bluetooth off.
10. **The picture in the band's face list** (the preview block) shows 10:09. Where the band shows it was not looked at.
11. **Greys on the panel.** The six greys are chosen from the measured floor, not seen on a band. The darkest (56) may look close to black in daylight.
