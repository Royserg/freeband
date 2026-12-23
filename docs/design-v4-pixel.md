# Pixel design (v4)

Black and white pixel art, after qNotes and qub. Dark by default. This replaces the visual rules of
[design-v3-spec.md](design-v3-spec.md) (colour, type, shape, icons); its screen structure and
wording rules still apply.

The app is called **Monoband** (before: Freeband): one colour, one band. Only the text a user reads
and the names of the built app and of exported files changed. The bundle ids, Keychain services, data
folders, module and type names, webhook headers and export schemas keep "freeband", so installed
copies keep their data and band keys. The icon is a pixel band with a heartbeat on its screen
(`ios/tools/render_icon.swift`).

## Rules

- **Colour:** black, white and greys only (`design/tokens.json`). Meaning never comes from a grey
  level alone: a word, an icon, a position, a pattern or a label carries it too.
- **Type:** GeistPixel Square, one weight. Grid only from 56pt (the big figures): smaller, its gaps look grey.
- **Shape:** pixel corners (`PixelRectangle`), 2pt cells. No `RoundedRectangle`, `Capsule` or `Circle`.
  A circle is `PixelRectangle.full`.
- **Frames:** cards and controls have a 1-cell frame (`.pixelFrame`). Selected and primary states are
  inverted (ink fill, paper text). A raised part has a hard offset shadow (`.pixelShadow`). Destructive
  actions have a dashed frame and a confirmation.
- **Icons:** `PixelIcon(.name)` from pxicons. No SF Symbols on screen. (Siri shortcuts and system
  dialogs that only take SF Symbol names are the exception.) Add an icon in
  `scripts/gen_pixel_icons.py`, then run it.
- **System chrome:** no system navigation bar, tab bar, toggle, segmented picker, menu picker, spinner,
  progress bar, alert or confirmation dialog. Use the pixel parts below. System sheets stay, with
  corner radius 0. Permission prompts, the photo picker, the file importer and the share sheet are the
  system's and stay as they are.
- **Charts:** square marks and caps, stepped lines, no smooth curves. Series differ by grey level,
  dither (`PixelDither`) or line pattern, with a legend or label.
- **Motion:** short colour and offset changes. Respect Reduce Motion.
- **Accessibility stays:** labels, traits, values, Dynamic Type, 44pt targets, Increase Contrast.

## The kit (`ios/Freeband/UI/Design/Pixel/`, shared with the Mac, no UIKit except PixelNavigation)

| Part | Use |
|---|---|
| `PixelColor.ink/.body/.dim/.ghost/.paper/.surface/.raised/.line/.faint/.action/.onInk` | colour roles (iOS views may use the `Color.textPrimary`… names; the values are the same) |
| `Font.pixel(size)`, `Font.pixel(FBTokenTable.TypeScale.body)` | fonts; iOS views use `.textStyle(_:)` |
| `PixelRectangle.card/.control/.tiny/.full`, `.border()` | shapes |
| `.pixelFrame(shape, fill:, line:, cells:)`, `.pixelShadow(shape)`, `PixelDashedFrame()` | frames |
| `PixelDivider(dashed:)` | dividers |
| `PixelDither.quarter/.half/.threeQuarter.paint()` | patterned fills |
| `.buttonStyle(.pixel)`, `.pixel(.primary/.secondary/.ghost/.destructive)` | buttons (iOS: `.fbPrimary` etc.) |
| `.toggleStyle(.pixel)` | switches |
| `PixelSegmented(title:selection:options:label:)` | segments (iOS: `SegmentedPicker`) |
| `PixelSelect(title:selection:options:label:)` | a picker row that opens a pixel list |
| `.pixelDialog(title, isPresented:, message:, actions: [PixelDialogAction])` | alerts and confirmations |
| `PixelSpinner(size:)`, `PixelProgressBar(value:)` | progress |
| `.pixelField()` | text fields |
| `PixelIcon(_:size:)`, `PixelSymbol.image(size:)` | icons; sizes 12, 16, 24, 32, 48 |
| `PixelArrowButton(direction:label:action:)` | every back button and back/forward pager: the stepped arrow alone, no frame and no text |
| `.pixelNavigationBar(title, large:, trailing:)` (iOS) | the header of every screen |
