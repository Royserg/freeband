<img src="docs/img/icon.png" width="96" height="96" alt="Monoband icon: a pixel fitness band with a heartbeat on its screen">

# Monoband

A monochrome pixel art companion for Xiaomi bands and watches on iPhone and Mac. Monoband syncs over Bluetooth and keeps your history on your device.

<p>
  <img src="docs/img/today.png" width="24%" alt="Today with recovery, sleep and strain scores">
  <img src="docs/img/sleep.png" width="24%" alt="Sleep stages through the night">
  <img src="docs/img/hrv.png" width="24%" alt="Seven nights of heart rate variability against a personal range">
  <img src="docs/img/band.png" width="24%" alt="Band controls, battery and watch faces">
</p>

<sub>Monoband on iPhone with demo data. Choose <b>Try with demo data</b> at startup to explore without a band.</sub>

## iPhone

- See [what changed your recovery score](docs/img/score-recovery.png), inspect sleep stages and compare 7, 30 or 90 days of readings.
- Check live heart rate, find your band and manage [background sync and notifications](docs/STAY-CONNECTED.md).
- Export CSV or JSON, or send updates to your own [webhook](docs/API.md).
- On the Smart Band 10 Pro, apply [pixel watch faces](docs/PIXEL-FACES.md) or make one from a photo. The experimental [Minutape timer](docs/BYTEBLOCK.md) requires Global firmware 3.201.026.

## Mac

<img src="docs/img/mac-overview.png" width="680" alt="Monoband for Mac showing standard sensors and session controls for a demo band">

The experimental Mac app reads standard Bluetooth sensors without a key. With a paired band, you can sync history, export JSON and manage watch faces.

## Build from source

Install Xcode, then clone the repository:

```sh
git clone https://github.com/Royserg/Monoband.git
cd Monoband
```

**Mac · macOS 14+** — Run `sh macos/build.sh run` to build and open `macos/build/Monoband.app`.

**iPhone · iOS 17+** — Install [XcodeGen](https://github.com/yonaskolb/XcodeGen), then run:

```sh
cd ios
xcodegen generate
open Freeband.xcodeproj
```

In Xcode, select the **Freeband** target, choose your signing team and set a unique bundle ID. Enable Developer Mode on your iPhone, select it and press **Run**. For SideStore or AltStore, run `sh tools/build-ipa.sh` from `ios/` to create `build/Monoband.ipa` instead.

## Connect a band

Monoband targets the Xiaomi Smart Band 10 and 10 Pro, Redmi Watch 5 Active and Xiaomi Watch S1 Active. Features vary by model and firmware.

**Already paired?** Choose **Use existing pairing** on iPhone or import your Mi Fitness folder. Don't reset a working band. A new pairing can replace the old one and erase data from the band.

For a new band, scan its QR code or search over Bluetooth. Some models require Xiaomi sign-in for [initial setup](docs/BIND.md). Close Mi Fitness before syncing. Leave **Clear the band after sync** off if you want other apps to read the same records.

## License

[MIT](LICENSE). [Gadgetbridge test fixtures](ios/tests/activity/fixtures/README.md) remain AGPL-3.0-or-later. Geist Pixel and Open Sauce Sans use the SIL Open Font License. [Lucide](https://lucide.dev) pixel icons via [pxicons](https://pxicons.org) use the ISC license. See also the [miwatch license](band/byteblock/LICENSE.miwatch).

## Credits

Monoband is a fork of **[Freeband by Mert Cobanov](https://github.com/cobanov/freeband)**. This fork started as a way to give the app a monochrome pixel art style.

The [protocol research](findings.md) also draws on [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge), [AstroBox](https://github.com/AstralSightStudios), [xiaomi-band-ios-export](https://github.com/artyomxx/xiaomi-band-ios-export), [blueband-map](https://github.com/LordierClaw/blueband-map) and [band9-rust-ios](https://github.com/ireescc277-dotcom/band9-rust-ios). Monoband is independent of Xiaomi.
