# First pairing ("bind") without the vendor app: local and Xiaomi account modes

How a phone and a Xiaomi band agree on the 16-byte auth key themselves, with no Xiaomi server.
Local pairing has not been completed on a band here. Code: `ios/Freeband/Band/MiBind.swift`; vectors:
`ios/tests/protocol` (`bind_*`). A Mac as the companion: section 11, `BandLink.startMac` and
`BandLink.pairMac` in `ios/Freeband/Band/BandLink.swift`, tests in `macos/tests/link`.

Marks: **[AB]** read in AstroBox (`CORE/` = AstroBox-NG-Module-Core `src/` at `6b9b82d`, `PB/` =
AstroBox-NG-Module-Pb `protos/xiaomi/` at `03a9201`; both AGPL, read for facts only). **[MF]** read
in Mi Fitness for Android, decompiled (`MF/` = `com/xiaomi/fit/device/bind/`; class and field names
are the obfuscated ones). **[UNVERIFIED]** inferred, or a choice Freeband makes that neither source
makes. **[WEB]** a third party's written report, not checked here:
`https://github.com/ptrinh/miband-hack/blob/main/docs/binding-research.md` (a Mi Band 10
`miwear.watch.o66gl`, native macOS experiments of 2026-10-25/26; read 2026-12-18). See section 12
for the first [MEASURED] mode on the Pro and the separate, online Mac flow.

## 1. Summary

1. The phone asks the band how it wants to be bound (1/17). The band answers with a verify mode
   and an out-of-band (OOB) mode, or with an error such as "already bound".
2. Only verify mode `APP_LOCAL` can be done without Xiaomi's server. The phone sends a fresh P-256
   public key (1/18); the band answers with its own public key, a random and a proof.
3. The phone checks the proof, sends its random and its own proof (1/19); the band (after the user
   accepts on the band, in button mode) answers "confirmed".
4. Both sides derive a 64-byte key block with HKDF. Bytes 40..56 of it are the auth key.
5. The phone sends an encrypted "who I am" record (1/25); the band answers error code 0. Bound.

## 2. Packets

Every packet is a plaintext protobuf command `{1: type = 1 (ACCOUNT), 2: id, 3: Account{…}}` on the
protobuf channel, written before any login, so nothing is encrypted by the transport [AB
`CORE/device/xiaomi/components/bind.rs:150-158`] [MF: every step goes through `unauthCall`,
`MF/LocalWearBinderV2.java:157,205,247`]. The only encrypted bytes are the field inside step 7.
Numbers below are protobuf field numbers; `Account` is a oneof [AB `PB/wear_account.proto:19-36`
ids, `:54-83` oneof].

| Step | Dir | id | Account field | Message |
|---|---|---|---|---|
| 1 | phone to band | 17 `BIND_START_V2` | 11 | `BindStartV2{1 check_dynamic_code: bool, 2 hash_user_id: bytes, 3 device_name: string, 4 pid: uint32 (never set)}` |
| 2 | band to phone | 17 | 12 | `BindInfoV2{1 verify_mode, 2 serial_number: string, 3 mac: string, 4 model: string, 5 oob_mode, 6 device_random: bytes, 7 did: string}` |
| 3 | phone to band | 18 `BIND_VERIFY` | 17 | `BindLocal.AppVerify{1 app_device_id: string, 2 app_public_key: bytes(64)}` |
| 4 | band to phone | 18 | 18 | `BindLocal.DeviceVerify{1 device_public_key: bytes(64), 2 device_random: bytes(16), 3 device_sign: bytes(32)}` |
| 5 | phone to band | 19 `BIND_CONFIRM` | 19 | `BindLocal.AppConfirm{1 app_random: bytes(16), 2 app_sign: bytes(32)}` |
| 6 | band to phone | 19 | 20 | `BindLocal.DeviceConfirm{1 confirm_result: bool}` |
| 7 | phone to band | 25 `BIND_RESULT_V2` | 29 | `BindResultV2{1 encrypt_result_info: bytes}` |
| 8 | band to phone | 25 | 3 | `error_code` = 0 |

(Messages: [AB `PB/wear_account.proto:135-150, 184-215`]; flow: [AB `bind.rs:131-209`] [MF
`MF/WearBinderV2.java:45-107`, `MF/LocalWearBinderV2.java:144-347`].)

At any step the band may answer with `Account{3: error_code}` instead (section 5).

Field details:

- **Step 1.** `hash_user_id` = MD5 of the user id string, 16 bytes [AB `bind.rs:141`] [MF
  `WearBinderV2.java:52`]. `check_dynamic_code` is always written, `false` [AB `bind.rs:140`]; MF
  passes a constructor flag that its only caller sets to `false`
  [MF `BluetoothDeviceBinder.java:219`]. `device_name`: AstroBox sends `"AstroBox"` [AB
  `bind.rs:142`]; Mi Fitness leaves it empty, so the field is not on the wire [MF
  `WearBinderV2.java:50-52`, serializer `defpackage/x60.java:69-79`]. Freeband omits the field when
  the name is empty.
- **Step 2.** `device_random` of this message is used by neither source in local mode [AB] [MF
  passes it only to the server variant, `WearBinderV2.java:104`]. `mac`, `serial_number` and `did`
  identify the band: never log or commit them.
- **Step 3.** `app_device_id`: any string of 1..64 bytes without NUL for AstroBox [AB
  `bind.rs:22-29`]; Mi Fitness sends MD5(upper-case MAC from step 2 followed by the user id) as text
  [MF `MF/LocalBindTool.java:25-32`]. `app_public_key`: see section 3.
- **Step 8.** AstroBox needs `error_code` 0 [AB `bind.rs:191`]. Mi Fitness also takes a reply with
  no account payload or no error code as success [MF `LocalWearBinderV2.java:213`]. Freeband
  follows Mi Fitness (any id 25 reply that is not a non-zero error code).

## 3. Crypto

- **Curve.** NIST P-256 (secp256r1), a fresh key pair per bind [AB `bind.rs:53-64`] [MF
  `defpackage/dse.java:98-102`].
- **Public keys on the wire.** 64 bytes, X then Y, big-endian: the uncompressed SEC1 point without
  its leading `04` [AB `bind.rs:66-68, 73-75`] [MF `dse.java:118-121`, and the `04` put back at
  `LocalWearBinderV2.java:298-300`].
- **Shared secret `S`.** The raw ECDH X coordinate, 32 bytes, no hash [AB `bind.rs:76`] [MF
  `dse.java:123-128`, the key agreement's raw secret].
- **Band's proof (step 4).** `device_sign` = HMAC-SHA256(key `S`, message `device_random` of step
  4) [AB `bind.rs:77-79`] [MF `LocalWearBinderV2.java:310-321`, HMAC at `defpackage/iz7.java:8-12`].
- **Phone's proof (step 5).** `app_sign` = HMAC-SHA256(key `S`, message `app_random`), where
  `app_random` is 16 fresh random bytes [AB `bind.rs:80-81, 88-91`] [MF
  `LocalWearBinderV2.java:233-244, 325`].
- **Dynamic code.** When Mi Fitness holds a non-empty code string, both messages get the code's
  bytes appended: `device_random ‖ code` and `app_random ‖ code` [MF
  `LocalWearBinderV2.java:233-241, 310-319`]. The only caller passes an empty code
  [MF `BluetoothDeviceBinder.java:219`]; AstroBox has no code at all. Freeband takes an optional
  code and appends it the same way.
- **Key block.** HKDF-SHA256, salt = `app_random ‖ device_random` (32 bytes), input key = `S`,
  info = ASCII `miwear-bind`, 64 bytes out [AB `bind.rs:82-86`] [MF
  `LocalWearBinderV2.java:327-330`, `dse.java:87-92`, salt as the HMAC key of the extract step at
  `defpackage/fi8.java:103-115`].

| Bytes | Use | Source |
|---|---|---|
| 0..16 | key for band-to-phone packets | [AB `bind.rs:197`]; kept but not read in [MF `:337`] |
| 16..32 | key for phone-to-band packets; also encrypts step 7 | [AB `bind.rs:198, 111`] [MF `:338, 202`] |
| 32..36 | nonce prefix, band to phone | [AB `bind.rs:199`]; kept but not read in [MF `:339`] |
| 36..40 | nonce prefix, phone to band | [AB `bind.rs:200`]; kept but not read in [MF `:340`] |
| **40..56** | **the 16-byte auth key** (Mi Fitness calls it `appToken`) | [AB `bind.rs:195`] [MF `:341, 127`] |
| 56..64 | unused | [AB] [MF] |

  Bytes 0..40 have the roles they have in the normal login's key block (`findings.md` §4).
- **Step 7 payload.** Plaintext `BindLocal.ResultInfo{1 user_id: string, 2 CompanionDevice}`,
  encrypted with AES-128-CCM: key = bytes 16..32, **fixed 12-byte nonce `10 11 12 13 14 15 16 17
  18 19 1A 1B`**, associated data = ASCII `bind-data`, 4-byte tag; the field carries ciphertext ‖
  tag [AB `bind.rs:94-113`, `CORE/crypto/aesccm.rs:9`] [MF `LocalWearBinderV2.java:202`, nonce
  `WearBinderV2.java:19`, 32-bit tag `dse.java:75-78`, ciphertext then tag `dse.java:63-72` and
  `defpackage/h71.java:23-30`].
- **`CompanionDevice` contents differ.** AstroBox: `{1 device_type = 0 (ANDROID), 3 device_name =
  "AstroBox", 4 app_capability = 0xFFFFFFFF}` [AB `bind.rs:96-105`]. Mi Fitness: `{1 device_type =
  0, 2 system_version = Android SDK level as float, 3 device_name = phone model}`, no capability
  [MF `LocalWearBinderV2.java:197-201`]. Freeband sends what its normal login already sends:
  `{1: 1 (IOS), 3: name, 4: 0xFFFFFFFF}` [UNVERIFIED for bind].

## 4. Preconditions and what the user does

- **Verify mode** (step 2 field 1): 1 `SERVER_PSK`, 2 `APP_LOCAL` [AB `PB/wear_account.proto:5-8`].
  Only 2 can be done here. With 1 the band wants a signature from Xiaomi's server (`BindPsk.*`):
  AstroBox stops with an error [AB `bind.rs:172`], Mi Fitness goes to its cloud path [MF
  `WearBinderV2.java:97-104`]. Any other value: "verify mode not support" [MF `:98`].
  **The band decides**, the phone cannot ask for local mode. Which models and firmwares answer
  `APP_LOCAL` is in neither source [UNVERIFIED].
- **OOB mode** (step 2 field 5): 0 `NO_OOB`, 1 `NUMERIC_COMPARISON`, 2 `DYNAMIC_CODE`, 3
  `BUTTON_CONFIRM` [AB `PB/wear_account.proto:10-15`]. AstroBox continues for 0 and 3 [AB
  `bind.rs:173`]; Mi Fitness continues for 2 and 3 and fails for the rest ("oob mode not support")
  [MF `WearBinderV2.java:87-94`]. Freeband continues for 0, 2 and 3 and refuses 1.
- **Button confirm (3).** Mi Fitness shows "confirm on the band" right after sending step 3 and
  takes it down after step 8 [MF `LocalWearBinderV2.java:183-185, 216`]; AstroBox logs the same
  request after step 2 [AB `bind.rs:175`]. Mi Fitness waits 20 s for step 4 and 15 s for steps 2,
  6 and 8 [MF `:182, 222, 270`, `WearBinderV2.java:106`]. Whether the band holds back step 4 or
  step 6 until the button is pressed is not in the sources [UNVERIFIED]; with those timeouts the
  user has at most about 20 s.
- **Declining.** The band answers step 5 with error code 6 `CANCEL` ("device cancelled") [MF
  `:261-262`] or with `confirm_result = false` ("Device declined local binding") [AB
  `bind.rs:187`].
- **Dynamic code (2).** What the band shows and where the code comes from is in neither source;
  Mi Fitness's caller binds with an empty code [MF `BluetoothDeviceBinder.java:219`] [UNVERIFIED
  that a band in mode 2 accepts that].

## 5. Error codes

`Account.error_code` (field 3) [AB `PB/wear_account.proto:38-52`]. What each means for the user is
[UNVERIFIED] unless a source is given.

| Code | Name | For the user | `MiBind.Failure` |
|---|---|---|---|
| 0 | NO_ERROR | at step 8: bound | |
| 1 | HAVE_BOUND | the band is bound to another phone or app ("device have bound", [MF `WearBinderV2.java:72-74`]); reset the band first (section 7) | `.alreadyBound` |
| 2 | INFO_MISSING | a required field was missing: a bug on our side | `.band(code: 2, …)` |
| 3 | INVALID_PARAM | a field was wrong (key length, id): a bug on our side | `.band(code: 3, …)` |
| 4 | NO_BOUND | by its name: the band is not bound [UNVERIFIED]. To a login it was also the answer of a band that **was** bound to a phone [WEB, section 6]: there it means "this companion is not recognized", not "no pairing exists" | `.band(code: 4, …)` |
| 5 | SERVER_ERROR | by its name: something failed on a server step [UNVERIFIED]. On its own it does not show that the band is in `SERVER_PSK` mode; only `verify_mode` 1 in step 2 says that | `.band(code: 5, …)` |
| 6 | CANCEL | declined on the band, or the band's prompt timed out [MF `LocalWearBinderV2.java:261-262`] | `.rejectedOnBand` |
| 7 | VERIFY_ERROR | a proof did not match ("verify device signature failed" at step 4, [MF `:176-177`]); try again | `.band(code: 7, …)` |
| 8 | STATE_NOT_MATCH | steps out of order, for example a bind left half done; reconnect and start over | `.band(code: 8, …)` |
| 9 | USER_CHANGED | the user id differs from the one the band knows | `.band(code: 9, …)` |
| 10 | CONNECTION_REACH_LIMIT | too many phones connected to the band | `.band(code: 10, …)` |
| 100 | UNKNOWN | the band gave no reason | `.band(code: 100, …)` |

Failures the phone finds itself: `.serverBindRequired` (verify mode 1), `.unsupportedVerifyMode`,
`.unsupportedOOB` (mode 1 or unknown), `.bandProofMismatch` (step 4 proof or key malformed or
wrong), `.unexpectedReply` (a bind reply that is neither the expected message nor an error code).

When Mi Fitness itself finds the band's proof wrong it tells the band: id 19 with `error_code` 7;
for a failed key generation, id 18 with code 100 [MF `LocalWearBinderV2.java:105-108, 120-124,
273-287`]. AstroBox sends nothing [AB `bind.rs:206, 219-221`]. Freeband returns such a packet next to
`.bandProofMismatch` for the caller to send.

## 6. After the bind

- AstroBox marks the connection logged in with bytes 0..40 as session keys and runs no login
  (26/27) in it [AB `bind.rs:191-203`]. Mi Fitness stores bytes 0..16 and 32..40 but this class
  never reads them; it hands the app device id and the auth key to its caller and records the bind
  on the server on a best-effort basis [MF `LocalWearBinderV2.java:126-141`]. Whether the band
  treats the connection as logged in after step 8 is [UNVERIFIED]. `MiBind.Bound` carries both the
  auth key and the session keys.
- Later logins: `Auth.AppVerify` has `2 app_device_id` and `3 check_dynamic_code` [AB
  `PB/wear_account.proto:219-223`]. AstroBox sends the id when it has one [AB
  `CORE/device/xiaomi/components/auth.rs:59-67`]; Mi Fitness sends it for a device that has one,
  with field 3 set to whether a code is known [MF `com/xiaomi/wearable/wear/api/WearAuthV2.java:
  103-110`]. So the app device id must be stored next to the auth key; `MiAuth.nonceCommand` takes
  it as an optional argument. Whether a locally bound band rejects a login without it is
  [UNVERIFIED].
- What the band answers to a login it does not accept [AB]: `Account{3: error_code}` under id 26
  or 27 ends the login ("Device rejected authentication: account error N") [AB
  `CORE/device/xiaomi/components/auth.rs:172-181`]. The good answer to step 3 of a login is
  `Account{33: Auth.DeviceConfirm{1 confirm_result: bool, 2 device_capability, 3
  device_capability_2}}` [AB `PB/wear_account.proto:78, 235-239`]; `confirm_result = false` is
  "Device rejected authentication confirmation", and a confirmation that comes before the band's
  proof was checked is an error too [AB `auth.rs:161-171, 205-217`]. Gadgetbridge takes any reply
  with subtype 27 as success (`findings.md` §4.3). The Mi Fitness side (`WearAuthV2`) was not read
  again for this.
- `NO_BOUND` (4) to a login [WEB]: a Mi Band 10 was bound to the vendor app on an iPhone and
  stayed so. A native BLE client on a Mac, with a key that checked against the iPhone's captured
  logins, got `error_code` 4 for id 26, with no random and no proof from the band: the key was
  never tested. The same came over SPP, and again after the band's pairing prompt was accepted
  and macOS showed the band as paired. The report leaves the cause open (bond or link encryption,
  or the identity of the companion). So `NO_BOUND` to a login says that the band does not
  recognize this companion. It does not say that the band has no pairing, and it is not a wrong
  key. Whether a band without any pairing gives the same code is [UNVERIFIED].
- The same report [WEB]: after a reset and a new bind with the vendor app, that Mac's connection
  ended before any login with a CoreBluetooth error (code 14, the peer removed its pairing
  information). `CBErrorDomain` 14 is distinct from an account refusal (see §14.1).

## 7. A band that is already bound to the vendor app

- The only thing the sources say: the band may answer step 1 with `HAVE_BOUND`, and Mi Fitness
  then shows "already bound" and stops [MF `WearBinderV2.java:70-74`,
  `com/xiaomi/fitness/device/manager/ui/bind/BindViewModel.java:309-312`]. AstroBox treats it like
  any other error [AB `bind.rs:206`].
- Whether a bound band answers `HAVE_BOUND`, or starts a new bind and replaces the old one, is
  **not known** [UNVERIFIED]. Error code `USER_CHANGED` and the System ids `NOTIFY_NEW_BIND` (12)
  and `APPLY_NEW_BIND` (63) [AB `PB/wear_system.proto:43-44`] hint that some firmwares can take a
  new owner while bound; nothing reads them.
- If the band accepts a new bind while bound, expect the old auth key (the vendor app's) to stop
  working and, on the pattern of the vendor app, the band's data to be wiped [UNVERIFIED]: when Mi
  Fitness unbinds a connected band it sends System (type 2) id 0 with a reset mode it logs as
  `ERASE_ALL`, a factory reset [MF `MF/BluetoothDeviceBinder.java:108-119`].
- [CODE] `HAVE_BOUND` is not a reason to reset the band. For a change of phone on
  the Band 10 Pro, see §14.
- A band bound to the vendor app through the server may well report `SERVER_PSK` after a reset
  too; then local bind is not possible on that firmware and the key has to come from the vendor
  app as today.
- Steps 1 and 2 change nothing we know of on the band [UNVERIFIED], so the first probe is: send
  step 1 only and log the verify mode, the OOB mode or the error code.

## 8. Where AstroBox and Mi Fitness differ

| Point | AstroBox | Mi Fitness | Freeband |
|---|---|---|---|
| `device_name` in step 1 | `"AstroBox"` | absent | absent when empty |
| OOB modes accepted | 0, 3 | 2, 3 | 0, 2, 3 |
| Dynamic code in the proofs | none | appended when non-empty | appended when non-empty |
| `app_device_id` | caller's string | MD5(MAC ‖ user id) as text | caller's string |
| `CompanionDevice` | type 0, name, capability | type 0, SDK level, model | type 1, name, capability |
| Step 6 `confirm_result = false` | fails | ignored (then times out) | fails, `.rejectedOnBand` |
| Step 8 success | `error_code` 0 | 0, or no error code | 0, or no error code |
| Tells the band about a bad proof | no | id 19, code 7 | returns the packet |
| After step 8 | session keys in use, no login | keeps the auth key | returns both |

## 9. To check on the band

1. Step 1 on a band that is bound to the vendor app: `HAVE_BOUND`, or a `BindInfoV2`? Does the
   vendor app still log in afterwards (was anything changed)?
2. Step 1 on a factory-reset band showing its pairing screen: verify mode and OOB mode.
3. Does the band answer step 1 without `device_name`, and with one?
4. In mode 3: at which step does the band show its prompt, how long does it wait, and what comes
   back when the user declines or does nothing?
5. Is the band's proof over `device_random` of step 4 only (not the one of step 2)?
6. Does step 7 pass with `device_type` 1 (IOS)?
7. After step 8: does the band accept encrypted commands at once with bytes 0..40, or does it want
   a login (26/27) first? Does a login with bytes 40..56 work in the same connection and after a
   reconnect, with and without `app_device_id`?
8. Does the band keep its activity data across a bind?
9. After a local bind, can the vendor app still bind the band (after a reset)?

## 10. Code and tests

`MiBind` (`ios/Freeband/Band/MiBind.swift`) has a builder per phone command, the two crypto
functions and `MiBind.Machine`. The caller makes a machine from a `Config` (user id, app device id,
phone name, optional code), writes `start()` to the band as a plaintext command, and passes every
plaintext command the band sends to `receive(_:)`, which answers one of:

- `.send(command, confirmOnBand:)`: write it; when `confirmOnBand` is true, ask the user to accept
  on the band.
- `.bound(Bound)`: store `authKey` and `appDeviceID` for the band; `keys` are the session keys of
  section 6.
- `.failed(Failure, tellBand:)`: over; write `tellBand` first when it is there.
- `.ignored`: not a bind reply, or one this stage does not wait for.

The machine has no timers: the caller gives up after its own timeout by dropping it. The private
key and the app random are arguments, so tests fix them. `MiCrypto.ccmEncrypt/ccmDecrypt` took an
`aad` argument for step 7, and `MiAuth.nonceCommand` an optional `appDeviceID` (section 6).

Vectors (`ios/tests/protocol`, keys `bind_*`, `ccm_aad*`, `nonce_cmd_app_id`): `check_vectors.py`
plays the band with Python's `cryptography` (its own P-256 keys, ECDH, HMAC, HKDF loop, AES-CCM)
and compares every command the machine sends and the final key block: a whole bind in button mode
and one with a code, then the refusals (server mode, unknown verify mode, numeric comparison,
already bound, wrong proof, wrong code, off-curve key, declined, cancelled, other error codes,
unexpected reply, invalid config).

`BandLink.MacBind` (section 11) wraps the machine for a session: the text for the user, the wait
for each reply and how the attempt ended. `BandLink.MacLogin` reads the band's login replies.
Neither does I/O. `macos/tests/link` plays the band against both (its own P-256 key, HMAC and
HKDF through CryptoKit, not through `MiBind`), without Bluetooth:

```sh
cd macos/tests/link && F=../../../ios/Freeband && swiftc -swift-version 5 -target arm64-apple-macos14 $F/Band/*.swift $F/Data/*.swift $F/Analytics/*.swift main.swift -o /tmp/maclink && /tmp/maclink
```

## 11. A Mac as the companion, offline

`BandLink` has two offline entry points for a Mac app: `startMac` (a probe, or a session with a key the
user already has) and `pairMac` (a local bind to the end). No Xiaomi server and no account take
part, nothing is forged, and the code never resets, unbinds or deletes anything on the band.
The earlier measurements below were on a Band 10 Pro `M2552B1`, firmware 3.201.026,
bound to the vendor app on an iPhone. Section 12 describes a factory-reset device.

### 11.1 What is known about that band, and what is assumed

| Point | Status |
|---|---|
| It offers the V2 channel (`FE95`, `005E`/`005F`) and no V1 channel | [MEASURED] from an iPhone, 2026-10-13 (`findings.md` §6) |
| A login with the vendor app's key and `device_type` 1 (IOS) works | [MEASURED] from an iPhone, 2026-10-13 (`findings.md` §6.1) |
| From a Mac, this band did not connect in two attempts (20 s and 60 s) though the advertisement said connectable | [MEASURED] 2026-10-13 (`findings.md` §6). Why is not known: a timeout does not show a refusal |
| A Mac can open `FE95` on this band | [MEASURED] after reset (section 12); not established while paired with a phone |
| What this band answers to a login from a Mac with the vendor app's key | [UNVERIFIED]. That Mi Band 10 answered `NO_BOUND` while it stayed paired with the iPhone [WEB, section 6] |
| The verify mode this band answers to step 1 | [MEASURED] `SERVER_PSK` after reset (section 12); [UNVERIFIED] while paired |
| The band takes a login from a Mac that says `device_type` 1 (IOS), as `MiAuth.confirmCommand` writes it | [UNVERIFIED]; AstroBox says IOS on every BLE link [AB `CORE/device/xiaomi/components/auth.rs:318-331`] |
| Steps 1 and 2 change nothing on the band | [UNVERIFIED] (section 7) |
| At which step the band stores a new pairing (after step 5, or only after step 7) | [UNVERIFIED]; both sources send step 7 and wait for step 8 before they keep the key (section 6) |
| One login per band: the app that logs in last owns the session keys, also across apps on one link | [AB] commit message, `docs/SOURCES-2026-11-13.md` §6; a Mac session while the phone's vendor app is connected was not measured |
| `CBCentralManager.retrievePeripherals(withIdentifiers:)` gives the peripheral that another manager of the same app found | [UNVERIFIED] on this Mac; it is what Apple documents for a peripheral the system knows |

### 11.2 Finding the band

- The Mac app's scanner shows peripherals and the user picks one. `BandLink` gets only that
  peripheral's CoreBluetooth identifier and asks its own `CBCentralManager` for it
  (`retrievePeripherals(withIdentifiers:)`). It does not scan, and it does not match a name, an
  address or a MiBeacon: the band's name ends with part of its address, and a name can be absent
  (`findings.md` §2).
- The same lookup runs again whenever a session reconnects: for the next candidate key, and for
  the rest of a sync's file queue (`BandLink.reconnectForNextFile`).
- The identifier is the session's band id in every callback. It is not written to the log or to
  `UserDefaults`.
- The system does not know the identifier (the scanner has not seen the band in this run, or
  Bluetooth was reset): the session fails with `not_found`.
- No connection within 25 s: `connect_timeout`. The session reports only that and gives no
  reason; 11.1 has the one measurement of a Mac.
- A session takes CoreBluetooth callbacks only from the peripheral object it connected, and only
  while that connection is up; a value or a notification state counts only for the characteristic
  object this connection subscribed to. So a callback that is still on its way from an earlier
  connection, from a stopped session or from another band cannot reach the new session. A
  disconnect that comes before the new connection is up belongs to an earlier one (a failed
  connect has its own callback) and is dropped.

### 11.3 A session with a key (`startMac`, purposes check, live, sync, send)

- Needs one or more 16-byte keys; with none, or with one of another length, the session ends at
  once with `no_key` and nothing is sent. A key comes from a pairing the user owns: the vendor
  app's (`findings.md` §7) or a local bind (section 6). The app device id of a local bind goes
  into login step 1 (section 6); nil for a vendor key. Freeband sends no `check_dynamic_code`
  there, as AstroBox [AB `auth.rs:59-67`].
- The band's answers to the login, as `BandLink.MacLogin` reads them (facts: section 6):

| Reply | Result |
|---|---|
| id 26 with the band's random and a proof that matches a key | go on to step 3 |
| id 26, proof matches none of the keys | `wrong_key` (after every key was tried, each on a fresh connection) |
| id 26 or 27 with `error_code` 4 | `not_bound`: the band does not recognize this Mac. Not a wrong key, and the band can still be paired with its phone (section 6) |
| id 26 or 27 with another `error_code` that is not 0 | `login_rejected`, with the code |
| id 26 with neither a proof nor an error code | `band_held_by_mi_fitness`, as on iOS |
| id 27 with `confirm_result` true | logged in, confirmed |
| id 27 with `confirm_result` false | `login_rejected` |
| id 27 with no result and no error code | logged in, as Gadgetbridge and Freeband on iOS take it; the log says the band gave no result [UNVERIFIED that a band sends this] |
| id 27 before the band's proof was checked | ignored |
| id 26 or 27 after the login | ignored |

- Until the login is confirmed **on this connection**, a Mac session reads nothing but login
  replies: battery, live statistics, device information, settings and activity chunks are dropped.
  A sync that reconnects logs in again before it reads the next file.
- A Mac session never acknowledges an activity file, so the band deletes none
  (`docs/ACTIVITY.md` 2.6), whatever `canAcknowledge` says.
- As on iOS, every session that logs in sets the band's clock and asks for device information and
  state; a sync sends no command that changes other things.
- The log of a Mac session has no packet bytes (only their count), no file ids (they carry a
  time), no name and no identifier.

### 11.4 The probe (`startMac` with purpose bindProbe)

Needs no key. It writes step 1 and nothing else: the band's answer goes through `MiBind.Machine`,
and the step 3 the machine would send next is dropped. `macPairingStatus` then says one of: the
band offers local pairing and how it confirms (none, a code, its button); it wants the vendor's
server; it is already paired; another refusal with its code; or, with no answer in 15 s,
inconclusive. A probe that got an answer ends as `complete`, also when the answer is a refusal; an
answer that is not understood counts as inconclusive.

### 11.5 Pairing (`pairMac`)

Only when the user asks for it. The app passes a `MiBind.Config` (user id, app device id, the
Mac's name, and the code if the user typed one). The bind runs as in sections 1 to 5:

- **Only `APP_LOCAL`.** `SERVER_PSK`, an unknown verify mode, numeric comparison and
  `HAVE_BOUND` stop the offline bind after step 2. No automatic switch to online pairing.
- **Button on the band (OOB 3).** The status asks the user to confirm on the band when step 3
  goes out and again when step 5 goes out, since the step the band holds back is not known
  (section 4).
- **Code (OOB 2).** The config's code goes into both proofs. With no code Freeband tries without
  one, as the vendor app does (section 4) [UNVERIFIED that a band takes that]; a proof that does
  not match then says to enter the code and pair again, and the band is told (id 19, code 7,
  section 5).
- **Waits.** 15 s for step 2 and step 8; for step 4, 20 s, and for step 6, 15 s, as the vendor
  app (section 4); 30 s for steps 4 and 6 when the band wants its button or a code. The longer
  wait is Freeband's choice [UNVERIFIED]: a band that gives up first answers `CANCEL` itself.
- **How it can end.**

| End | `Outcome` | Key |
|---|---|---|
| Step 8 arrived with error code 0 or none | `complete` | `onMacBound` gets `MiBind.Bound`, once |
| The band refused (an error code, a declined prompt, an unsupported mode) or its proof was wrong | `failed(pairing_failed)` | none |
| No answer, a lost connection or a stop **before** step 5 was written | `failed(pairing_failed)`, the link's error, or `failed(not_read)` for a stop | none; the band has no proof from this Mac |
| No answer, a lost connection or a stop **after** step 5 or step 7 was written | `failed(pairing_inconclusive)` | none: the band may have stored a pairing (11.1), so the status tells the user to look at the band |

- A stop writes nothing to the band: the sources document an error packet only for a wrong proof
  and a failed key generation (section 5), not for a user who gives up. The connection is let go.
- After step 8 the session ends. Freeband does not use the bind's session keys in that
  connection (whether the band counts it as logged in is [UNVERIFIED], section 6): the user
  connects again and `startMac` logs in with the stored key and app device id.
- A bind to a band that is already bound is not attempted beyond step 1; what such a band does is
  in section 7.

### 11.6 Entry points

```swift
func startMac(_ peripheralID: UUID, keys: [Data], appDeviceID: String?, purpose: BandLink.Purpose)
func pairMac(_ peripheralID: UUID, config: MiBind.Config)
@Published private(set) var macPairingStatus: String
var onMacBound: ((UUID, MiBind.Bound) -> Void)?
```

- `startMac` takes check, live, sync, send and bindProbe; hold and pair are ignored, as is any
  call while a session runs. `keys` may be empty only for bindProbe.
- `onIdentified`, `onSample`, `onDeviceInfo`, `onActivityFile`, `onMonitoring` and `onFinish`,
  and `phase`, `lastOutcome`, `fileProgress`, `stats`, `battery` work as on iOS, with the
  peripheral identifier as the band id. `onIdentified` comes only after a confirmed login.
- `stop()` ends a session; during a probe or a pairing it is the user's cancel.
- `BandLink.init` makes its `CBCentralManager`, which is when macOS asks for Bluetooth access:
  make the link when the user first asks for the band. The scanner lets go of the peripheral
  before a session starts.
- Sources a Mac target needs next to `BandLink.swift`: `MiProtocol.swift`, `MiProtocolV1.swift`,
  `MiBind.swift`, `ActivityFiles.swift`, and `Data/Models.swift` for `SampleDraft` (SwiftData,
  macOS 14).
- The caller is the Mac app, `macos/Sources/MacAppModel.swift`. It makes the link at the first
  session, starts one only after `MacScanner.monitoring` is false, and takes the words for a
  probe or a pairing from `macPairingStatus`, never from `phase` (an answered probe ends as
  `complete`, also when the answer is a refusal). A key the user gave is stored after
  `onIdentified`; a key from `onMacBound` is stored at once, in front of the keys stored before,
  and stays in memory when the Keychain does not take it.

### 11.7 To check on the band, by the user

1. Does the Mac connect to the band while it is bound to the phone (11.1)?
2. The probe's answer on the bound band: `HAVE_BOUND`, or a verify mode? (Section 9, item 1.)
3. A login from the Mac with the vendor app's key: accepted, or `NO_BOUND` as on the Mi Band 10
   of section 6? Does the phone's app still log in afterwards?
4. Section 9, items 2 to 9, when a band without a pairing is at hand.

## 12. Mac: first pairing with explicit Xiaomi authorization

[MEASURED] Owner report: after a factory reset, starting from the setup screen on M2552B1,
OS 3.201.026, Freeband on the Mac received `SERVER_PSK`. This measures step 2 only.
The band, not the app, chooses the mode. [UNVERIFIED] All later steps on this model.

Sources below are [CODE] in [OronBox v1.3.0](https://github.com/OronCanopy/OronBox/tree/v1.3.0):
P = `protos/xiaomi/wear_account.proto`, B = `lib/src/device/xiaomi/systems/bind_system.dart`,
D = `lib/src/features/devices/services/xiaomi_device_binding.dart`,
A = `lib/src/features/accounts/services/mi_account_service.dart`, M = `lib/src/features/accounts/models/mi_account_models.dart`.
Q = [MiBand Hack](https://github.com/ptrinh/miband-hack), `worker/xiaomi-cloud.ts`.
These are wire facts, not code dependencies.

### 12.1 Sign-in and requests

- [CODE] Q:85–150,157–190; `docs/GUIDE.md:27`. GET `https://account.xiaomi.com/longPolling/loginUrl`
  for sid `miothealth`, callback `https://sts-hlth.io.mi.com/healthapp/sts`, qs the encoded
  `?sid=miothealth&_json=true`, QR size, locale and millisecond cache buster. Responses can
  start with `&&&START&&&`. `loginUrl` opens the sign-in, `qr` is its QR image URL; GET `lp`
  (Xiaomi account long poll) for userId, cUserId, ssecurity and location on approval. GET the
  health STS location to receive the serviceToken cookie. No second service or passToken needed
  for the health list (Q:282–312). [UNVERIFIED] QR authorization for bind, not just list.
- [CODE] M:3–51; A:213–222,430–458,623–656,668–710,740–745,854–915. Region prefixes
  `sg.`, `de.`, `us.`, `ru.`, `in.` or empty (cn) on `hlth.io.mi.com`. POST forms with
  `region_tag`, `HandleParams: true`, service cookie, user and client ids. Nonce: eight
  random bytes then Unix minutes as big-endian uint32. K = SHA256(decoded ssecurity || nonce).
  Signature = base64(SHA1(UTF8 of `POST`, signature path, sorted `name=value` pairs, base64(K)
  joined by `&`)). First sign `data` (JSON text); that signature is `rc4_hash__`. Encrypt
  data then hash on one RC4 stream with K, dropping 1024 bytes, base64 each separately.
  Sign the two encoded fields, add `signature` and `_nonce` (base64). Response is base64
  (possibly quoted), fresh stream, same drop. Code 0/200 and result required. TLS is mandatory.
  `/healthapp/bind/{hello,ecdh,bind}` signs `/bind/{step}` without query; final bind takes locale.

### 12.2 Band and server, in order

- [CODE] P:5–35,54–75,116–177; B:77–112,114–142,230–248; D:48–65,99–193.
  [WEB] `ptrinh/miband-hack/docs/binding-research.md:42–55` gives lengths and an iPhone BLE
  exchange on a **non-Pro**: 1/16 field 9 with MD5(user id) in 1, reply 10.1 status 1
  unsupported, 2 success, 3 failure. [UNVERIFIED] Whether the Pro needs this before 1/17.
  Use section 2 start with real account id. In 12 retain device random (6) as well as identifiers.
  Only mode 1 continues. `hello`: mode, model, mac, randomMac, phone_id, node_id (empty),
  sn, did, random_d, is_support_find (false). [UNVERIFIED] Use the band's reported MAC for
  both addresses: CoreBluetooth gives an opaque UUID, not a second Bluetooth address.
- [CODE] D:124–161. Keep bind_did and bind_index for both following requests. Send decoded
  pub_s (64), sign_s (32), random_s (16) in 1/18 field 13 subfields 1–3; reply 14.1–2
  supplies pub_d (64), sign_d (32) for `ecdh`. Binary request fields use padded URL-safe
  base64. The 16-byte device_key is **not** the later login key. Format oob_code as six
  decimal digits. 1/19 field 15: fresh 16 random bytes, HMAC-SHA256(device_key, random ||
  ASCII digits), bind_key as UTF-8, fields 1–3. For numeric comparison require the user's
  agreement **and** the reply; for button confirmation prompt on the band. Reply 16.1–3:
  random, corresponding HMAC to verify, bind_sign (32). Reject unknown confirmation modes.
- [CODE] D:161–212, P:169–177. `bind` takes bind_sign; ret must be 1. Then 1/25 as in section
  2 but use device_key for AES-CCM and the account user id. Require final account success.
  Fetch `/app/v1/source/get_source_list` (sign full path; page_size 50, status 1). Match the
  exact MAC and one distinct 16-byte key only. Nested deviceInfo/device/detail can be JSON
  text or objects; MAC and key spellings in M:155–195. No implicit repeat of any bind.
- [UNVERIFIED] On a test device check QR approval, region, bond, band confirmation, final
  acknowledgment, then **Check** and **Sync** with Internet off. On failure record only the
  stage and status code. Never share login links, QR images, device identifiers or keys.

## 13. iPhone discovery and setup

[CODE] The iPhone uses the same explicit account flow as §12. To reuse an existing
pairing, use only §12.1 and the device list in §12.2, never a bind request. Select by
the complete Bluetooth address, not a name, RSSI or four-digit suffix. For local
pairing use §§2–6, including the app device id on subsequent logins.

[CODE] `ios/Freeband/Band/BandLink.swift:731–736` (before the iPhone setup change):
in FE95 service data, bit 4 of the first byte indicates a six-byte address at
offset 5, least significant byte first. CoreBluetooth's peripheral UUID is local to
this iPhone, not an address to copy from the Mac.

[UNVERIFIED] The Band 10 Pro QR payload varies by setup screen. Accept a complete
address or an explicit address parameter in a Xiaomi link as a discovery hint only.
Never open the scanned link, import a QR secret or use it as proof of ownership.
When the QR has no usable address, ask the user to choose a nearby band. When an
address is known, check it against the band's first bind reply before verification.
Test camera permission, a download-only QR, a matching and mismatched address, and
login with the Mac disconnected. A successful account lookup does not prove that
the band will accept a second Bluetooth peer.

## 14. Band 10 Pro: Connect new phone

- [MEASURED] The owner paired M2552B1 (OS 3.201.026) on the Mac and reached a QR
  on the band from Connect new phone. Scanning and signing in on iPhone did not
  produce a visible pairing prompt. No protocol trace was supplied.
- [WEB] [Xiaomi Smart Band 10 Pro FAQ, Q8 on switching phones](https://www.mi.com/global/support/faq/details/KA-703579/):
  on the original connection choose **Connect new phone** on the band, then
  rebind with the **same** Xiaomi account. [Xiaomi's phone switch guide](https://www.mi.com/global/support/faq/details/KA-515630/)
  describes adding the device on the new phone, not two concurrent companions.
- [CODE] `XiaomiHealth.swift:194–220` (before this change): opening the approval
  page does not complete authorization. The separate long poll must return an
  approved ticket. `XiaomiSetup.swift:86–129`: key retrieval alone sends no
  Bluetooth pairing request. `XiaomiBind.swift:48–62` and §12: the account hash
  is sent in 1/16 and 1/17 before any server challenge. OronBox v1.3.0
  `protos/xiaomi/wear_account.proto:36–49,116–137`: errors 1 HAVE_BOUND,
  8 STATE_NOT_MATCH, 9 USER_CHANGED, 10 CONNECTION_REACH_LIMIT; bond status 3
  is a refusal.
- [UNVERIFIED] For transfer, check the account list first, require the user to
  confirm a full address belonging to that account and match it to 1/17. Try
  §12's authorized registration only after this choice. No special QR command
  or transfer-specific packet is established. Never unbind, reset, silently
  change accounts or fall through from key recovery to registration.
- [UNVERIFIED] On hardware check the selected region, approval, account match,
  Bluetooth bond, band prompt, registration, key read and subsequent login.
  Report only the failed stage and numeric error, not the QR or credentials.
  A successful transfer may invalidate the old Mac login.

### 14.1 Bluetooth handoff after approval

- [MEASURED] On M2552B1 the owner reached Start transfer after approving the
  same account and region. Build 4 reported “Couldn't connect to the band”.
  [CODE] `BandLink.swift:1818–1821` (build 4) discarded the system error in
  `didFailToConnect`. This was before 1/16, not a rejection of the Xiaomi key.
  [UNVERIFIED] An old iPhone bond after a factory reset is one possible cause.
- [CODE] iPhoneOS 27.3 SDK `CoreBluetooth/CBCentralManager.h:144–165,196–215,295–334`:
  a known identifier is not evidence of a live peripheral. Check connected
  FE95 peripherals or scan again on the connecting central after approval.
  Accept the selected identifier only, never a matching name or suffix. Reject
  a conflicting advertised address and verify the full address again at §12.2.
- [CODE] SDK `CoreBluetooth/CBError.h:20–45`: in `CBErrorDomain`, 11 is a
  connection limit, 12 an unknown device, 14 peer removed pairing information,
  15 encryption timeout and 16 too many paired devices. Do not interpret the
  same numbers in the ATT domain as bonding failures. Keep only the numeric
  Bluetooth error, not the system's text or peripheral metadata.
- [WEB] [Apple Developer Forums](https://developer.apple.com/forums/thread/839787):
  the system manages Bluetooth bonds. For code 14, forget the obsolete entry
  on the affected phone only, not the band in Freeband or on the Mac.
  [UNVERIFIED] Check the fresh scan, Bluetooth code and first band prompt on
  hardware. No automatic retry or repeat of any pairing command.
