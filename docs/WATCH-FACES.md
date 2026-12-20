# Watch faces: install and activate over BLE V2

How the phone puts a watch face file on a Xiaomi Smart Band 10 Pro (`M2552B1`) and makes it the
active face, on the authenticated V2 channel (`findings.md` section 4). Written from the sources
below before the code (`ios/Freeband/Band/MiWatchFace.swift`); the code is written from these
notes, not from the sources.

Date: 2026-12-18. **Nothing here is measured on a band yet**; section 9 lists what to check.

## 0. Sources and marks

| Short | Path | Commit |
|---|---|---|
| `X/` | `vendor/Gadgetbridge/app/src/main/java/nodomain/freeyourgadget/gadgetbridge/service/devices/xiaomi/` | `e8784fb` |
| `XD/` | `vendor/Gadgetbridge/app/src/main/java/nodomain/freeyourgadget/gadgetbridge/devices/xiaomi/` | `e8784fb` |
| `P/` | `vendor/Gadgetbridge/GBProtobufGenerator/src/main/proto/` | `e8784fb` |
| `ABC/` | `vendor/astrobox-Core/src/` (AstroBox-NG-Module-Core) | `a7cf2f5` |
| `ABP/` | `vendor/astrobox-Pb/protos/xiaomi/` (AstroBox-NG-Module-Pb) | `03a9201` |
| `FB/` | `ios/Freeband/` | this branch |

- **[CODE]** read in Gadgetbridge. **[AB]** read in AstroBox. **[FB]** read in Freeband.
- **[MEASURED]** seen on a band. No line has this mark yet.
- **[UNVERIFIED]** not written in a source; an inference or a decision of this document.
- Field paths are written as in `docs/CAPABILITIES.md`: `watchface(6).id(2)` is field 2 of the
  message in field 6. All integers in protobuf are varints unless a type is given.
- Older notes on the same subject: `docs/CAPABILITIES.md` sections 13.1 and 13.2 (Gadgetbridge
  `d4bd8367`). Where this file and those sections differ, this file is newer.

## 1. Scope

In: install and activate one file of upload type 16; read the installed list and remove a confirmed Freeband timer package on iPhone.

Out: bulk deletion, resume of an interrupted transfer, compression, the other upload types
(firmware 32, face image 48, icon 50, font 53, quick app 64), face editing (`4/10`–`4/13`), `.mwz`
zip packages, the login, framing and acknowledgement of frames (`FB/Band/BandLink.swift`).

## 2. Envelope and channels

- Every command is `Command{type 1, subtype 2, <payload>, status 100}` [CODE] `P/xiaomi.proto:22-45`.
  AstroBox names it `WearPacket{type 1, id 2, oneof payload}`; both `type` and `id` are `required`
  [AB] `ABP/wear.proto:28-82`. A request without a payload is `Command{type, subtype}` with the
  subtype written even when it is 0 [CODE] `X/XiaomiSupport.java:487-495`.
- Watch face commands: `type 4`, payload `watchface 6` [CODE] `P/xiaomi.proto:28`,
  `X/services/XiaomiWatchfaceService.java:44-49`; [AB] `ABP/wear.proto:34`, `:58`.
- Upload commands: `type 22`, payload `dataUpload 24` (AstroBox: `mass`) [CODE] `P/xiaomi.proto:42`,
  `X/services/XiaomiDataUploadService.java:43-45`; [AB] `ABP/wear.proto:51`, `:75`.
- `status 100` is `error_code` in AstroBox and stands in the same `oneof` as the payload, so an
  answer with an error carries no payload: `0 NO_ERROR, 1 NOT_SUPPORT, 2 DEPENDENCY_NOT_READY,
  3 SET_FAILED, 4 PARAM_ERROR, 5 BUSY_IN_OTA, 6 BUSY_IN_UPLOAD_LOG, 7 BUSY_IN_A2DP, 255 UNKNOWN`
  [AB] `ABP/wear.proto:77`, `ABP/wear_common.proto:5-15`. Gadgetbridge: "0 on success on some"
  [CODE] `P/xiaomi.proto:44`.
- A data frame's payload is `channel (low 4 bits of byte 0) | opcode (byte 1) | body`
  [CODE] `X/XiaomiSppPacketV2.java:376-403`; [AB] `ABC/device/xiaomi/packet/v2/layer2.rs:109-116`.
  - Commands: channel 1, opcode 2 (encrypted) [CODE] `X/XiaomiSppPacketV2.java:284`, `:362-374`,
    `X/XiaomiBleProtocolV2.java:225-231`.
  - File data: channel 2, opcode 1 (plain) [CODE] `X/XiaomiSppPacketV2.java:285`, `:289`,
    `:362-366`, `X/XiaomiBleProtocolV2.java:236-246`; [AB] `ABC/device/xiaomi/packet/v2/layer2.rs:12`,
    `:48`, `ABC/device/xiaomi/components/mass.rs:687-690`.

## 3. The sequence

```
phone                                   band
4/0  list                          →
                                   ←    4/0  watchfaceList
        (face in the list: go to 4/1; face in the list and active: done)
4/4  prepare {id, size, version}   →
                                   ←    4/4  prepare status, or prepare reply
22/0 upload request {16, md5, size}→
                                   ←    22/0 upload answer {md5, status, slice length}
channel 2: part 1 … part n         →    (each frame acknowledged by the transport)
                                   ←    4/5  install result {id, code}
4/1  set {id}                      →
                                   ←    4/1  success
4/0  list                          →
                                   ←    4/0  watchfaceList: the face, active
```

- Gadgetbridge sends `4/4`, uploads when `installStatus` is 0, and after the last part is written
  sends `4/1` and `4/0` without waiting for a result [CODE]
  `X/services/XiaomiWatchfaceService.java:85-96`, `:201-219`, `:241-263`. It never reads `4/5`
  (`:72-100`).
- AstroBox sends `4/4`, waits up to 30 s for the answer, uploads, waits up to 120 s for `4/5`, then
  asks for the list [AB] `ABC/device/xiaomi/components/install.rs:237-296`, `:446-451`,
  `ABC/device/xiaomi/config.rs:66-73`. The Mass answer is also awaited for 30 s
  [AB] `ABC/device/xiaomi/components/mass.rs:457-464`, `ABC/device/xiaomi/config.rs:46`.
- The band sends no "data complete" message on channel 2: the transfer ends with the
  acknowledgement of the last part, and the outcome is the `4/5` message
  [AB] `ABC/device/xiaomi/components/mass.rs:750-763`, `ABC/device/xiaomi/components/install.rs:271-294`.
- Reading the list first, and reading it again after `4/1`, is a decision of this document
  [UNVERIFIED]: neither source needs the first read, and neither checks that the face became active.

## 4. Messages

### 4.1 List: `4/0`

- Request: `Command{4, 0}`, no payload [CODE] `X/services/XiaomiWatchfaceService.java:102-104`;
  [AB] `ABC/device/xiaomi/components/resource.rs:206-212`. Bytes: `08 04 10 00`.
- Answer: `watchface(6).watchfaceList(1).watchface(1)[]`, each item `{id 1 (string), name 2,
  active 3 (bool), canDelete 4 (bool), …}` [CODE] `P/xiaomi/wear_watch_face.proto:6-31`,
  `X/services/XiaomiWatchfaceService.java:106-122`. AstroBox: `watch_face_list(1).list(1)[]`,
  `{id 1, name 2, is_current 3, can_remove 4, version_code 5, can_edit 6, …}`
  [AB] `ABP/wear_watch_face.proto:24`, `:78-103`. AstroBox reads the list only from an answer with
  subtype 0 [AB] `ABC/device/xiaomi/components/resource.rs:97-100`.
- An empty repeated field has no bytes, so a band without faces can answer with an empty
  `watchfaceList`, or with none [UNVERIFIED].

### 4.1.1 Installed packages and launcher entries

- [CODE] `ABP/wear_watch_face.proto:9-38,78-103`, `X/services/XiaomiWatchfaceService.java:72-85,168-199`: remove one face with `4/2`, payload `watchface(6).id(2)` (string). The reply may carry `watchface(6).success(4)`. Request `4/0` again after the answer. A Bluetooth acknowledgement is not confirmation of deletion.
- [CODE] `ABP/wear_system.proto:72-73,399-411`, `X/services/XiaomiSystemService.java:92-93,139,207-208,544-672`, `CAPABILITIES.md` §10.5: `2/29` without a payload reads the ordered launcher list. `system(4).app_list(10).list(1)[]` has string ID 1, name 2, optional hidden 3, persistent 4 and in-more 6. This is **not** a module inventory. `2/30` replaces the whole launcher and is not an uninstall command. Freeband does not send it. Quick apps (`20/0`, §13.3) are a different format.
- [FB] `BYTEBLOCK.md` §Native installer: with prefix `733648`, ByteBlock faces end in 006, 007 and 009 and installers in 008 and 010. Minutape used 011 (face), 012–015 and 017 (installers). The ByteBlock comparison uses 016; Probe uses 018. Minutape builds 22–25 used 019/020, 021/022, 023/024 and 025/026 respectively. Minutape 1.0 used 027/028 and 1.1 uses 029/030 (GNU/Xcode-only). Match exact ID and name for cleanup. The gallery has no timer face.
- [UNVERIFIED] To recover from an active installer, offer named installed clocks, not timer packages. On selection re-read `4/0`, require the installer still active and the chosen clock still present, send `4/1` with its ID, and verify it is the unique active face in another `4/0` (§7 steps 7–9). No upload or deletion during recovery. The launcher list is separate: show whether it reports Minutape, including a hidden entry; absence does not prove load failure.
- [UNVERIFIED] After the V2 model check, read `4/0`, then `2/29`. Keep a valid package result if the launcher list is unavailable. Never infer a running app from a face. The separate Quick App check in `BYTEBLOCK.md` does not use the face service.
- [MEASURED] 2026-12-20, Global 3.201.026: the owner opened Probe from Apps even though Manage apps said “No available apps”. Neither that screen nor the phone’s list can rule out a working launcher icon.
- [FB] First setup on Global 3.201.026 requires a complete `4/0` list and an identifiable active clock before preparation or activation. The installer ID alone is not its identity. Refuse a collision with a different or missing name. Require the correct active installer and the original clock on readback; never treat a mismatched package as an invitation to run it.
- [FB] Keep setup for the next reboot. Record the prior clock from `4/0` and the active installer from the verified list. Finish checks the model, build, installer and clock again, sends `4/1` for that clock, and verifies it is active, IDs unchanged and the same installer now inactive. No `4/2` unless the wearer separately requests removal.
- [FB] Restore after reboot uses only an existing Minutape installer matching the bundled ID and name. After user confirmation, check `2/2` and a fresh `4/0` for that exact inactive package (including reported version and flags) and a regular active clock. Send `4/1` for the installer, then verify with `4/0` that the same package is active and the prior clock is still available. Never fall back to upload, deletion or a second load attempt. Activation does not prove a native app is running.
- [UNVERIFIED] For a single confirmed removal on Global 3.201.026, re-read `4/0` in the same session. Require unique IDs, one active face and a matching inactive timer package with explicit removal permission. Refuse changed identity, version or flags. Send `4/2` once. Reject refusal or false success. Only report removal after another complete `4/0` shows exactly the other IDs and the same active face. Check the flag values, delete reply and final list on hardware. If interrupted, refresh before deciding whether to remove again.

### 4.2 Prepare: `4/4`

- Request: `watchface(6).watchfaceInstallStart(6).{id 1 (string), size 2 (file length)}`
  [CODE] `P/xiaomi/wear_watch_face.proto:15`, `:33-36`,
  `X/services/XiaomiWatchfaceService.java:207-218`. AstroBox: `prepare_info(6).{id 1, size 2,
  version_code 3 (uint64), support_compress_mode 4, verification 5}` and sends the first three
  [AB] `ABP/wear_watch_face.proto:114-127`, `ABC/device/xiaomi/components/install.rs:559-581`.
- `version_code` is the version in the file's header (section 6). The band compares it with the
  version of an installed face of the same id and answers `DOWNGRADE` when the installed one is not
  older. AstroBox sends `0x010000` when the header has none [AB]
  `ABC/device/xiaomi/components/install.rs:173-179`, `:552-558`, `ABC/device/xiaomi/resutils.rs:175-203`.
- The answer has the same subtype and one of **two layouts**; the vendor's app reads both [AB]
  `ABC/device/xiaomi/components/install.rs:58-72`, `:325-331`, `:669-707`:
  1. `watchface(6).prepare_status(5)` alone (Gadgetbridge: `installStatus 5`, "0 not installed, 2
     already installed") [CODE] `P/xiaomi/wear_watch_face.proto:14`,
     `X/services/XiaomiWatchfaceService.java:85-90`; [AB] `ABP/wear_watch_face.proto:28`.
  2. `watchface(6).prepare_reply(9).{id 1 (string), prepare_status 2, select_compress_mode 3,
     expected_slice_length 4}` [AB] `ABP/wear_watch_face.proto:32`, `:129-134`. The slice length
     here is a hint for the upload (section 4.3).
- `PrepareStatus`: `0 READY, 1 BUSY, 2 DUPLICATED, 3 LOW_STORAGE, 4 LOW_BATTERY, 5 DOWNGRADE,
  6 OP_NOT_SUPPORT, 7 EXCEED_QUANTITY_LIMIT, 8 NETWORK_ERROR, 255 FAILED`
  [AB] `ABP/wear_common.proto:17-28`. Both sources upload only on 0 [CODE]
  `X/services/XiaomiWatchfaceService.java:86-90`; [AB] `ABC/device/xiaomi/components/install.rs:254-259`.

### 4.3 Upload request: `22/0`

- Request: `dataUpload(24).dataUploadRequest(1).{type 1 = 16, md5sum 2 (16 bytes: MD5 of the whole
  file), size 3 (file length)}` [CODE] `P/xiaomi/wear_mass.proto:6-17`,
  `X/services/XiaomiDataUploadService.java:47`, `:117-129`; [AB] `ABP/wear_mass.proto:22-27`,
  `ABC/device/xiaomi/components/mass.rs:338-359`, `ABC/device/xiaomi/packet/mass.rs:13`. AstroBox
  leaves `support_compress_mode 4` out.
- Answer: `dataUpload(24).dataUploadAck(2).{md5sum 1, errno 2, resumePosition 4, chunkSize 5}`
  [CODE] `P/xiaomi/wear_mass.proto:19-24`. AstroBox: `prepare_response(2).{data_id 1 (required),
  prepare_status 2 (the `PrepareStatus` of 4.2), select_compress_mode 3, remained_data_length 4,
  expected_slice_length 5}` [AB] `ABP/wear_mass.proto:29-35`.
  - Both continue only on status 0 [CODE] `X/services/XiaomiDataUploadService.java:77-81`;
    [AB] `ABC/device/xiaomi/components/mass.rs:465-475`.
  - Field 4 is the number of bytes the band kept from an earlier transfer of the same file; both
    sources then send only the rest, but write different lengths into the header (section 5.3)
    [CODE] `X/services/XiaomiDataUploadService.java:90`, `:136-147`;
    [AB] `ABC/device/xiaomi/components/mass.rs:516-523`.
- **Slice length.** AstroBox takes field 5 of this answer when it is above 0; else the hint of the
  prepare reply (4.2, layout 2) when it is above 0; else 4096, "the vendor app's default" [AB]
  `ABC/device/xiaomi/components/mass.rs:361-375`, `:497-514`,
  `ABC/device/xiaomi/components/install.rs:261-266`. Gadgetbridge takes field 5, else 2048; it notes
  4096 on a Redmi Watch 3 Active and no field on a Mi Band 8 [CODE]
  `X/services/XiaomiDataUploadService.java:83-87`, `P/xiaomi/wear_mass.proto:23`.

### 4.4 Install result: `4/5`

- Sent by the band on its own after the last part: `watchface(6).install_result(7).{id 1 (string),
  code 2, support_edit 3, support_image_format 4}`; code `0 VERIFY_FAILED, 1 INSTALL_FAILED,
  2 INSTALL_SUCCESS, 3 INSTALL_USED` [AB] `ABP/wear_watch_face.proto:15`, `:30`, `:136-149`.
  Gadgetbridge has the same message as `watchfaceInstallFinish 7 {id 1, unknown2 2 // 2, …}` and no
  subtype for it [CODE] `P/xiaomi/wear_watch_face.proto:16`, `:38-43`.
- AstroBox takes 2 and 3 as success and 0 and 1 as failure [AB]
  `ABC/device/xiaomi/components/install.rs:477-486`. It does not compare the id.
- The phone sends no answer to it [AB] `ABC/device/xiaomi/components/install.rs:317-324`.

### 4.5 Set the active face: `4/1`

- Request: `watchface(6).watchfaceId(2)` (string) [CODE] `P/xiaomi/wear_watch_face.proto:10`,
  `X/services/XiaomiWatchfaceService.java:154-161`; [AB] `ABP/wear_watch_face.proto:25`,
  `ABC/device/xiaomi/components/watchface.rs:221-231`.
- Answer, same subtype: `watchface(6).success(4)` (bool) [AB] `ABP/wear_watch_face.proto:27`,
  `ABC/device/xiaomi/components/watchface.rs:130-138`, `:156-160`. Gadgetbridge names it `ack 4`
  (uint32, "1") and only logs it [CODE] `P/xiaomi/wear_watch_face.proto:11`,
  `X/services/XiaomiWatchfaceService.java:77-80`. Both types are one varint on the wire.

## 5. The file on channel 2

### 5.1 The buffer

| Offset | Size | Field |
|---|---|---|
| 0 | 1 | `0x00` (not compressed) |
| 1 | 1 | upload type: `0x10` for a watch face |
| 2 | 16 | MD5 of the whole file |
| 18 | 4 | file length, u32 LE |
| 22 | n | the file |
| 22 + n | 4 | CRC-32 of every byte before it, u32 LE |

[CODE] `X/services/XiaomiDataUploadService.java:135-151`; [AB]
`ABC/device/xiaomi/packet/mass.rs:82-110`. The CRC is CRC-32/ISO-HDLC, the one of zlib [AB]
`ABC/tools.rs:42-46`.

### 5.2 The parts

- The buffer is cut into parts. Each part is one data frame whose payload is
  `02 01 | total parts u16 LE | part number u16 LE, from 1 | slice`
  [CODE] `X/services/XiaomiDataUploadService.java:154-167`; [AB]
  `ABC/device/xiaomi/components/mass.rs:668-691`.
- **How long a slice is differs.** Gadgetbridge: `chunkSize − 4`, so the frame payload is
  `chunkSize + 2` bytes [CODE] `X/services/XiaomiDataUploadService.java:154`. AstroBox:
  `expected_slice_length − 6`, so the whole frame payload is `expected_slice_length` bytes [AB]
  `ABC/device/xiaomi/components/mass.rs:585-593`. Freeband uses the shorter one (`− 6`): the frame
  payload never exceeds what the band named in either reading [UNVERIFIED that a band accepts both;
  two apps that differ by 6 bytes both install faces].
- Both part counters are 16 bits, so a transfer has at most 65535 parts [CODE]
  `X/services/XiaomiDataUploadService.java:163-164`.
- With no slice length from the band Freeband uses 2048, the smaller of the two defaults (4.3)
  [UNVERIFIED].

### 5.3 Resume: not used

When the band reports kept bytes, AstroBox writes the length of the rest into the header, computes
the CRC over the rest and numbers the parts from 1 again [AB]
`ABC/device/xiaomi/packet/mass.rs:89-110`; Gadgetbridge writes the whole length
[CODE] `X/services/XiaomiDataUploadService.java:146-147`. The two contradict each other, so
Freeband does not resume: it stops when field 4 of the upload answer is above 0. What makes a band
forget kept bytes is unknown [UNVERIFIED].

### 5.4 Acknowledgements (the caller's part)

- Every data frame is acknowledged by sequence number; an ACK for a number also covers every frame
  before it, and a NACK carries the number the band expects next [CODE]
  `X/XiaomiSppPacketV2.java:35-39`; [AB] `ABC/device/xiaomi/sar/mod.rs:876-908`, `:921-922`, `:968-970`.
- AstroBox's own receiver acknowledges a command frame at once but delays the ACK of other
  channels up to 500 ms, to cover several frames with one ACK [AB]
  `ABC/device/xiaomi/sar/mod.rs:792-802`, `:560-584`. If the band does the same, a sender that
  waits for the ACK of each part gets about two parts per second [UNVERIFIED].
- Gadgetbridge's BLE path does not wait for ACKs at all [CODE] `X/XiaomiBleProtocolV2.java:236-246`,
  `:331-336`.

## 6. The file itself

- A face file starts with `5A A5` [CODE] `XD/XiaomiFWHelper.java:388-392`; AstroBox checks
  `5A A5 34 12` [AB] `ABC/device/xiaomi/resutils.rs:175-176`.
- Version: u32 LE at offset 4, `major << 16 | minor << 8 | patch` [AB]
  `ABC/device/xiaomi/resutils.rs:177-203`.
- Id: Gadgetbridge reads a NUL-terminated string at `0x28` and wants digits only [CODE]
  `XD/XiaomiFWHelper.java:394-404`. AstroBox looks in the 24 bytes from offset 34 for the first run
  of 9 or 12 ASCII letters and digits [AB] `ABC/device/xiaomi/resutils.rs:9`, `:75-105`,
  `ABC/device/xiaomi/config.rs:81-88`.
- The band reads the id and the version from the file, not from the `4/4` request [AB]
  `ABC/device/xiaomi/resutils.rs:182-185` (a comment about a firmware function; not seen by us).
- Whether a face made for another model is refused, and with which code, is unknown [UNVERIFIED].

## 7. What Freeband does (`MiWatchFace`)

The rules of the code, each from the facts above. "Stops" means: no further command, the caller
gets a message for the user.

1. **Before anything is sent:** the id is 1 to 24 ASCII letters and digits; the file is 58 bytes to
   16 MiB (a limit of this code, not of the protocol), starts with `5A A5 34 12`, and has the id as
   a complete run of letters and digits in bytes 34 to 57. A file whose id differs would be
   installed under another id than the one prepared and activated.
2. **`4/0` first.** Face listed and active: done, nothing written. Listed: go to `4/1`; no upload.
   Not listed: `4/4`. The comparison is by id only; a changed file under an old id is not sent.
3. **`4/4`** with id, size and the header's version. Either answer layout. Status 0: `22/0`.
   Status 2 (`DUPLICATED`): the band has the face; go to `4/1`, the read-back decides. Any other
   status stops. A reply for another id, or with a compression mode other than 0, stops.
4. **`22/0`** with type 16, MD5 and size. The answer must carry the same MD5, status 0, no
   compression mode and no kept bytes. Slice length: field 5, else the hint of the prepare reply,
   else 2048; it must be 7 to 64512 (the largest frame the session offers, `FB/Band/MiProtocol.swift:21-29`)
   and give at most 65535 parts.
5. **Parts** one at a time: the next part is given out when the caller reports the ACK of the one
   before.
6. **`4/5`** is required. Code 2 or 3 with the same id: `4/1`. Code 0 or 1, another id, or a
   success before the last part was given out: stops. A success may arrive before the caller
   reports the last ACK; the result then counts and the late ACK is ignored.
7. **`4/1`**, then the answer: `success` 0 stops; any other value, or an answer without the field
   and without an error, continues.
8. **`4/0` again**, sent only after the `4/1` answer, so the list is newer than the switch. The face
   must be listed and active; only this ends the transfer with success.
9. An answer with `status 100` other than 0 stops, at every step.
10. A message that is not the awaited answer is ignored. After an end, everything is ignored.

### 7.1 The caller's part

`MiWatchFace` does no I/O. The caller (the session code) does this:

- `Action.command(data)`: encrypt and send as a command frame (channel 1, opcode 2), like every
  other command. `Action.upload(payload)`: put the payload into one data frame as it is
  (`MiFrame.encode(kind: MiFrame.kindData, seq:, payload:)`); it already starts with `02 01`.
- One frame at a time. `acknowledged()` is called once for the ACK that covers the frame of an
  `.upload` (an ACK covers every earlier sequence number too, section 5.4). The ACK of a command
  frame is not reported; a report while no part is on its way is ignored.
- The caller ends the transfer on a NACK, on a lost link, and when the awaited event does not
  come. The times of AstroBox (section 3) are a starting point [UNVERIFIED for this band]: 30 s for
  the `4/4` and `22/0` answers, 120 s for `4/5`. The ACK of a part can take 500 ms by design (5.4).
- After a stop the band's state is not known when a part was sent: the face may be installed and
  not active. A new run finds it in the list and only switches.

## 8. Example bytes

Computed by `macos/tests/face-transfer/reference.py` (Python's `hashlib` and `zlib`, the layouts of
this document), not by the Swift code. The file: 64 bytes, `5A A5 34 12`, version `00 00 01 00`
(1.0.0), the id `123456789` at offset 40, every other byte 0. Its MD5 is
`aa2ca9c093661f2b45efe528a44e6171`.

- `4/0`: `08 04 10 00`
- `4/4`: `08 04 10 04 32 13 32 11 0a 09 31 32 33 34 35 36 37 38 39 10 40 18 80 80 04`
- `22/0`: `08 16 10 00 c2 01 18 0a 16 08 10 12 10 aa 2c a9 c0 93 66 1f 2b 45 ef e5 28 a4 4e 61 71 18 40`
- The only part (slice length 2048), 96 bytes: `02 01 | 01 00 | 01 00 | 00 10 | <MD5> | 40 00 00 00 |
  <the 64 bytes> | ef 13 27 1d`
- `4/1`: `08 04 10 01 32 0b 12 09 31 32 33 34 35 36 37 38 39`

The test (`macos/tests/face-transfer/main.swift`) compares every command and every part of a
5000-byte file, for slice lengths 64, 300, 2048 and 4096, with what the reference prints.

## 9. To check on the device

Nothing here is measured on our band. For a first attempt check the stage and numeric error,
then the active clock and its next minute change. Do not share identifiers or raw packets.
These are the remaining questions for hardware tests:

1. The `4/0` answer: the fields of an item, and the ids of the built-in faces.
2. Which layout answers `4/4`, and whether it carries a slice length.
3. The `22/0` answer: is the MD5 there, is field 5 there, its value.
4. How fast ACKs for channel 2 frames come back (5.4), and whether each part gets its own.
5. The order of the last ACK and `4/5`, and how long `4/5` takes.
6. Whether `4/5` comes with code 2 and the same id.
7. The `4/1` answer: `success 4`, or only a status.
8. Does the band switch on its own after an install, before `4/1`?
9. After an interrupted transfer: what does `22/0` answer (field 4), and does a restart of the band
   clear it?
10. The prepare status for a face that is already installed (if the first `4/0` is skipped by hand).
