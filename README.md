<img src="docs/img/icon.png" width="96" height="96" alt="Monoband icon: a pixel fitness band with a heartbeat on its screen">

# Monoband

Monoband is the pixel-art build of [Freeband](https://github.com/cobanov/freeband). The code, the data folders and the links keep the old name.

Read your Xiaomi Smart Band 10 / 10 Pro, Redmi Watch 5 Active or Xiaomi Watch S1 Active on iPhone. Monoband talks to the band directly over Bluetooth LE. Some bands require Xiaomi sign-in for initial setup. Normal readings do not need a Xiaomi account connection.

<p>
  <img src="docs/img/today.png" width="200" alt="Today: sleep, recovery and strain scores">
  <img src="docs/img/score-recovery.png" width="200" alt="Recovery detail with contributors">
  <img src="docs/img/sleep.png" width="200" alt="Sleep: stages and hypnogram">
  <img src="docs/img/band.png" width="200" alt="Band: battery, sync and quick actions">
</p>

<sub>Screenshots use demo data.</sub>

**Status:** early. Monoband is not on TestFlight or the App Store: build it from source (below). The original Freeband has a [TestFlight beta](https://testflight.apple.com/join/Qq9A6c1E) and a website, [freeband.cobanov.dev](https://freeband.cobanov.dev) ([Türkçe](https://freeband.cobanov.dev/tr)), including [How we did it](https://freeband.cobanov.dev/story), the story of how the protocol was worked out, and [Try it yourself](https://freeband.cobanov.dev/guide).

## What works

| Feature | State |
|---|---|
| Authentication and the encrypted channel (BLE V2) | verified on a Band 10 Pro |
| Battery, live steps, heart rate and calories | verified |
| Notifications from Monoband, find band (vibrate), clock sync | verified |
| Listing and fetching the band's activity files | verified |
| Redmi Watch 5 Active: authentication, battery, live stats, and fetching and parsing its daily summary, per-minute and sleep files | verified on firmware 2.2.105 |
| Xiaomi Watch S1 Active, on the older BLE V1 channel: authentication, battery, live stats, notifications, its activity files, and sleep sessions from the watch's fell-asleep and woke-up events. The watch ignores Find, so Monoband hides it | verified on firmware 1.4.174 |
| Find Phone: with Stay connected on (Band tab), Monoband keeps a session open in the background, and the watch's Find Phone rings the iPhone, also locked and on silent. Mi Fitness can't connect while it's on ([docs/STAY-CONNECTED.md](docs/STAY-CONNECTED.md)) | verified on a Xiaomi Watch S1 Active, firmware 1.4.174; a whole night idle not tested yet |
| Mi Band 8, on BLE V1 | expected to work: Gadgetbridge puts it on the same channel as the Watch S1 Active. Not tested on a band yet ([#4](https://github.com/cobanov/freeband/issues/4)) |
| Parsing them: per-minute data, daily summary, sleep and sleep stages, manual readings | implemented and tested against fixtures; not yet checked with real files from a Band 10 |
| Sleep, Recovery and Strain scores with contributors and confidence | implemented (algorithm v1) |
| Worth noticing: what stands out today against your own normal (resting heart rate, HRV, sleep debt, sleep timing, hard days on low recovery) | implemented and tested (v1 thresholds, not validated on real weeks yet) |
| English and Turkish, light and dark themes | done |
| Webhooks (sent from the phone to your own address, signed) and CSV/JSON export | done |
| The account server (REST API, web panel, invites) | removed on 2026-11-14: nobody used it. The website stays |
| Health monitoring settings on the band: heart rate interval, heart rate during sleep, blood oxygen, all-day stress (Band tab) | reading verified on a Band 10 Pro (firmware 3.201.026), and writing the heart rate interval; the other writes not tried yet |
| Grayscale pixel-art watch faces | Band 10 Pro only, experimental; not yet verified on hardware |
| Alarms, Do Not Disturb, weather | not built yet |
| Background sync: a sync finishes after you leave the app, iOS's background refresh runs one, and with Stay connected on the band coming back in range or changing state starts one ([docs/STAY-CONNECTED.md](docs/STAY-CONNECTED.md) section 4.1) | implemented; not tried on a band yet |
| Clear the band after sync (off by default): finished minute files and past files that Monoband has stored and fully parsed are acknowledged at the next sync, and the band deletes them | implemented; not tried on a band yet |
| A morning summary notification, the first time a background sync brings the day's scores | implemented; not tried on a band yet |
| iPhone and Mac pairing without Mi Fitness: offline or with Xiaomi authorization ([docs/BIND.md](docs/BIND.md)) | Experimental. `SERVER_PSK` observed after reset on Band 10 Pro. Second-device access not verified. |
| Monoband for Mac: search, standard battery and heart rate, sessions with a key, history and export (see below) | implemented; Mac login and sync not verified on hardware |

<img src="docs/img/redmi-watch-5-active.png" width="200" alt="Band: a Redmi Watch 5 Active with battery, sync and quick actions">

<sub>The Band screen with a real Redmi Watch 5 Active connected.</sub>

## How it works

1. iOS keeps the band connected, so the app picks it up again without pairing: service `FE95` with characteristics `005E` (notify) and `005F` (write). Older bands such as the Watch S1 Active offer the BLE V1 channel instead (`0051`, `0052`, `0053`), which has its own framing and encrypts each message with AES-CCM ([`docs/BLE-V1.md`](docs/BLE-V1.md)) in place of step 4; the key, the handshake and the activity files are the same.
2. Monoband stores the 16-byte band key in Keychain. It can negotiate it with bands offering local pairing, retrieve it from Xiaomi with your approval or read it from a Mi Fitness folder you choose.
3. Handshake:
   - The phone and band swap nonces.
   - HKDF-SHA256 (`"miwear-auth"`) turns the key and nonces into session keys.
   - The band's HMAC proves the key.
   - The phone introduces itself as `device_type = iOS`, encrypted with AES-CCM.
4. After that, commands are protobuf messages in `a5 a5` frames with CRC16, encrypted with AES-128-CTR.
5. History comes as activity files, each with a 7-byte file ID. Files arrive in chunks ending with a CRC32. Monoband never acknowledges them, so nothing is deleted from the band.

The full write-up, with source references:
- [`docs/STORY.md`](docs/STORY.md): the story, step by step.
- [`findings.md`](findings.md): protocol findings.
- [`docs/CAPABILITIES.md`](docs/CAPABILITIES.md): command map.
- [`docs/ACTIVITY.md`](docs/ACTIVITY.md): activity file formats.
- [`docs/PLAN.md`](docs/PLAN.md): product plan and score formulas.
- [`docs/BLE-V1.md`](docs/BLE-V1.md): the older BLE V1 channel, and what the Watch S1 Active showed.
- [`docs/STAY-CONNECTED.md`](docs/STAY-CONNECTED.md): Stay connected (the held session) and Find Phone.

The docs are in Turkish, except `docs/BLE-V1.md` and `docs/STAY-CONNECTED.md`.

## Repository

| Path | What |
|---|---|
| `ios/` | the SwiftUI app (iOS 17+). Generate the project with [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`cd ios && xcodegen generate`). |
| `ios/tests/` | standalone test harnesses: protocol vectors, key reader, activity parsers, analytics, ingest |
| `macos/` | the Mac app (macOS 14+), built with `sh macos/build.sh`; its checks run with `sh macos/test.sh` |
| `hub/` | the website, freeband.cobanov.dev (a Cloudflare Worker with Hono; vitest) |
| `design/`, `scripts/` | design tokens shared by the app and the website, plus their generator |
| `docs/` | findings, plan, design spec, story |

Running the tests:

```sh
# activity parsers (Swift) and the Python reference
cd ios/tests/activity/swift && swiftc ../../../Freeband/Band/ActivityFiles.swift main.swift -o /tmp/act && /tmp/act
cd ios/tests/activity && python3 activity_ref.py --selftest

# analytics
cd ios/tests/analytics && swiftc ../../Freeband/Analytics/*.swift main.swift -o /tmp/an && /tmp/an

# website
cd hub && npm install && npx tsc --noEmit && npx vitest run
```

## Try it yourself

Monoband isn't on the App Store, so you build it from source. You need an iPhone with iOS 17 or later, a Band 10, 10 Pro, Redmi Watch 5 Active or Xiaomi Watch S1 Active (a Mi Band 8 should work too, untested), and a Mac with Xcode 27 and a free Apple ID. The same guide with more detail is at [freeband.cobanov.dev/guide](https://freeband.cobanov.dev/guide).

1. **Already paired?** To keep the current pairing, use **Use existing pairing**. Do not reset the band. **Connect new phone** is for switching devices, not for adding a second simultaneous connection.
2. **New band?** Keep its setup screen open. You can use the QR code or Bluetooth.
3. **Get the code:**
   ```sh
   git clone https://github.com/Royserg/freeband
   cd freeband/ios
   brew install xcodegen
   ```
4. **Sign it as yourself.** In `ios/project.yml`, set `DEVELOPMENT_TEAM` to your team ID and `PRODUCT_BUNDLE_IDENTIFIER` to an identifier of your own. With a free Apple ID the app runs for 7 days, then you build it again.
5. **Generate the project and install it:**
   ```sh
   xcodegen generate
   open Freeband.xcodeproj
   ```
   - Turn on Developer Mode on the iPhone.
   - Pick the iPhone as the run destination and press Run.
   - Trust your developer certificate under Settings → General → VPN & Device Management.

   With SideStore or AltStore on the iPhone, you can skip steps 4 and 5: `sh tools/build-ipa.sh` (from `ios/`) writes an unsigned `build/Monoband.ipa`, which they sign with your Apple ID when you install it. AirDropped to the iPhone, the file lands in Files › Downloads.
6. **Get started** opens the setup choices. These also appear under **Add band**.
   - **Use existing pairing**: sign in to Xiaomi with the same account and region. Select the complete Bluetooth address shown in the band's About screen. This reads the key without registering the band again. It does not guarantee the band accepts a second device.
   - **Scan band QR code** or **Find with Bluetooth**: select the nearby band. A QR without a supported address falls back to manual Bluetooth selection. For a new or reset band use **Pair with Xiaomi** for `SERVER_PSK`, or **Pair offline** if it supports `APP_LOCAL`. Confirm matching numbers only. If registration already started, retrieve the key rather than pairing twice.
   - **Switch to this iPhone** (experimental): on the Band 10 Pro choose **Connect new phone** while connected to the original device. Release the old connection, scan the QR or search by Bluetooth and select the band. Choose **Switch to this iPhone**, approve sign-in with the original account and region, then confirm the matching address with the QR screen still open. This can replace the Mac pairing. If the device is not listed, check the account and region; do not reset the band.
   - **Import from Mi Fitness** is optional: Choose folder → Browse → On My iPhone → Mi Fitness → Open.
7. **Connect.** Stop other devices' band sessions, keep the band close and tap Connect.

## Using it with your band

- **Do not unpair or reset a working band.** The old key can stop working.
- Pairing without Mi Fitness is experimental. A new pairing can replace the previous pairing and erase data.
- Mi Fitness and Monoband can't hold the band's channel at the same time. Close Mi Fitness while Monoband syncs.
- Mi Fitness acknowledges activity files, and the band then deletes them. To keep your history for Monoband, turn off Mi Fitness's background refresh or offload the app. Offloading keeps its folder, and the key with it.

## Monoband for Mac (experimental)

<img src="docs/img/mac-overview.png" width="640" alt="Monoband for Mac: a band's standard sensors and its session with a key">

<sub>The window with a made-up band. Nothing is connected.</sub>

A native app for macOS 14 or later, in `macos/`. Only **Pair with Xiaomi** uses the network. It is optional and requires a Xiaomi account. Monoband does not upload your health history.

Build and run, with the tools that come with Xcode:

```sh
sh macos/build.sh run     # writes macos/build/Monoband.app (signed ad hoc), then opens it
```

What it does, each only when you ask:

- **Search** lists Xiaomi bands and heart rate sensors, also a band that sends no name. The band you select is saved on this Mac.
- **Standard sensors**: battery and heart rate without a key. On the band, turn on Settings › Workout settings › HR broadcast.
- **Key**: type the band's key (32 hexadecimal characters), or choose a copy of the iPhone's Mi Fitness folder and the band in it. A new key is stored in the Mac's login Keychain when the band accepts a login with it.
- **Pairing without Mi Fitness** ([`docs/BIND.md`](docs/BIND.md)): Ask the band sends the first step only and shows the answer. **Pair offline** needs `APP_LOCAL`.
- **First setup for `SERVER_PSK`**: on the band’s initial setup screen, select it in Monoband, open **Key & pairing → Pair with Xiaomi**, review the warning and select the Xiaomi account region. Choose **Sign in and pair**. Scan the Mac’s QR code with the phone camera or open Xiaomi’s sign-in page in the browser. Confirm Bluetooth and band prompts only for your device. Compare any numbers before approving. Monoband sends device identifiers and pairing messages to Xiaomi, reads the account device list to locate this band’s key, and discards the sign-in session. Your browser may stay signed in. Never share the QR code or link. If key retrieval fails, use the key-only action in the same sheet instead of pairing again. After pairing, try Overview → Check and Sync offline.
- **With a key**: check, live statistics, sync, history with JSON export, clock, find, a notification and the health monitoring settings. A sync never acknowledges a file, so the band deletes nothing.
- **Controls → Watch faces**: preview and apply the built-in faces.
- **Controls → Native apps** (iPhone: **Band → Native apps**): check the Quick App list. This is separate from the native module loader.
  iPhone only, Band 10 Pro Global 3.201.026: [Minutape setup](docs/BYTEBLOCK.md) uses one clock slot. Reboot the band before updating. Tap Install once on the band and open the 25 icon from Apps. **Finish setup and keep installer** returns to your clock. After a reboot, use **Refresh list → Restore Minutape** to reopen the saved installer without a transfer, or select it on the band. Experimental: loading twice can crash the band.

### Pixel watch faces

On iPhone open **Band → Watch faces**. On Mac select your band and open **Controls → Watch faces**. Pick a design and confirm **Apply**. Use the device that already has a working band login. Close other companion apps, keep the band nearby and leave Monoband in the foreground. The artwork and live clock are in the face itself; there is no store login or download.

**Moonrise Plus** adds steps, heart rate and battery to the boat scene. The preview uses example readings. The installed face asks the band for its own readings. **Moonrise** keeps just the clock. Both include an outline clock for always-on mode.

On iPhone, choose **My photos → Choose photo**. Drag and zoom to frame the picture. **Original** with all four switches off shows just the photo. You can also choose grayscale or dithered pixel art. Switch on the clock, steps, heart rate or battery, then drag each widget by its handle. The photo shows through the digits. Handles appear only in the editor. **Save** keeps the design on the phone. **Apply** sends a compressed 336 × 480 copy to the band. The preview shows the band’s 256-colour palette, so subtle shades can change. Removing the local design does not remove the band’s copy or the original in Photos. Photo faces are experimental.

Monoband checks the connected model, installs a missing face or switches to an installed one, and checks which face the band reports as active. It never deletes another face to make space. To switch back, touch and hold the clock on the band and select your previous face. If interrupted, check the band before applying again.

### Mac pairing and signing

Risks:

- A band keeps one pairing. If a band that is paired with a phone accepts a pairing from the Mac, expect the phone's app to lose the band and the data on the band to be erased. This is not verified, and Monoband cannot undo it. Monoband never unpairs or resets a band.
- A band that is paired with an iPhone may not connect to a Mac at all (a Band 10 Pro did not, in two attempts), or may answer a login with `NO_BOUND`.
- The app is signed ad hoc. After a new build, macOS can ask again for Bluetooth, and for your login password before Monoband reads its Keychain entry. The keys stay.

A first test on a band, in this order. Stop at the first step that fails and keep the text of Diagnostics › Copy: it has no identifier, name or key.

1. Close Mi Fitness on the phone. Press Search for bands, allow Bluetooth and select the band. If the band is not listed, turn off Bluetooth on the phone and search again.
2. Overview › Read sensors. Within 20 seconds there are values, or a sentence that says what happened.
3. Key & pairing › Ask the band. Write down the answer.
4. AirDrop the Mi Fitness folder from the iPhone's Files app to the Mac. Key & pairing › Choose folder or manifest, choose the band, then Verify with the band.
5. If the key is verified: Overview › Check, Live, then Sync. Look at History, then try Controls.
6. Pair only when you accept the risks above.

## Credits

Monoband was built from the protocol knowledge in these projects:
- [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge)
- [AstroBox](https://github.com/AstralSightStudios)
- [xiaomi-band-ios-export](https://github.com/artyomxx/xiaomi-band-ios-export)
- [blueband-map](https://github.com/LordierClaw/blueband-map)
- [band9-rust-ios](https://github.com/ireescc277-dotcom/band9-rust-ios)

The Swift code was written from our own documentation of the protocol, not translated from these projects.

## License

- **Code:** MIT, see [LICENSE](LICENSE).
- **Fixtures:** the `ios/tests/activity/fixtures/gb_*.json` test vectors come from Gadgetbridge's tests and stay under AGPL-3.0-or-later ([details](ios/tests/activity/fixtures/README.md)).
- **Font:** Geist Pixel is under the SIL Open Font License. The website uses Open Sauce Sans, under the same license.
- **Icons:** pixel-art [Lucide](https://lucide.dev) from [pxicons](https://pxicons.org), ISC License.

Monoband is an independent project and is not affiliated with Xiaomi. Xiaomi, Mi Band and Mi Fitness are trademarks of Xiaomi Inc.
