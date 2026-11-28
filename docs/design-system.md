# Pirikura design system

Source of truth: `design/boards/pirikura-boards.html` (approved boards). This page lists every token the boards use,
the value the boards draw it at, the value the app uses, and where it appears on the boards. The SwiftUI
implementation is `ios/PirikuraApp/Purikura/DesignSystem.swift`; the rendered sheet of every component in two
themes is `design/design-system-preview.html`.

**Scale.** A board phone screen is 252 px wide; an iPhone is 390–430 pt. The app draws each board measurement at
about ×1.4 and snaps it to the nearest Dynamic Type size, so type still grows with the user's text size.

Owner rules the system enforces: no light or dark mode (ThemePack sets every colour), words, not icons (every control
shows a text label; the icon is optional and always sits before the word), and full-viewport screens.

## Fonts

| Token | Board | App | Where on the boards |
| --- | --- | --- | --- |
| `display` face | `--display`: Mochiy Pop One, weight 400 | `MochiyPopOne-Regular` (Fonts/, SIL OFL, registered with UIAppFonts in ExtensionInfo/Pirikura-Info.plist), fallback SF Rounded Black | `.h-disp`: screen titles, option titles, logo ピリクラ, countdown, timer, join-code boxes |
| `body` face | `--body`: M PLUS Rounded 1c 400/500/700/800 | `RoundedMplus1c-Regular/-Medium/-Bold/-ExtraBold` (Fonts/, SIL OFL, UIAppFonts), fallback SF Rounded | everything else inside the phone |

Korean has no glyphs in either face; iOS falls back to the system font for Hangul automatically. Both fonts are listed in
Settings › Licences with their OFL copyright lines.

## Type scale

| Token | Board (face, weight, px) | App (pt, relative to) | Where on the boards |
| --- | --- | --- | --- |
| `display` (pop lettering) | display 32 px, white fill, 3 px `--pop` stroke | display 44 pt (any size via `popLettering(_:)`), white with pop outline | logo on Choose a mode / First launch; Cute!; countdown (120 px → 160 pt) |
| `title` | display 20–22 px | display 28 pt, `.title` | screen titles: Theme, Start a booth, Choose your sheet, Album |
| `headline` | display 16–18 px | display 22 pt, `.title2` | mode buttons (Solo / Start a booth / Join), Start style option titles, sheet title band |
| `numeric` | display 15 px (`.timer`) | display 20 pt, `.title3`, monospaced digits | rakugaki timer 1:28, join-code digits |
| `sectionTitle` | body 800, 12 px (`<b>`) | body ExtraBold 17 pt, `.headline` | panel titles: Solo settings, Shoot settings |
| `body` | body 400, 12 px | body Regular 16 pt, `.callout` | sheet notes, modal copy, step lists |
| `bodyStrong` | body 700–800, 11–12 px | body ExtraBold 16 pt, `.callout` | setRow / listRow labels, banners |
| `button` | body 800, 13 px (`.btn`) | body ExtraBold 18 pt, `.body` | every `.btn` |
| `label` | body 700, 10 px (`.pill`, `.seg-in b`) | body Bold 14 pt, `.footnote` | pills, chips, segmented pills, tags |
| `caption` | body 400, 10 px (`.mini`), colour `--ink2` | body Regular 14 pt, `.footnote`, `ink2` | hints under buttons, row values, sub-lines on mode buttons |
| `micro` | body 800, 9 px (`.nametag`, `.cursor`) | body ExtraBold 12 pt, `.caption` | name tags, live cursors, badges |
| `code` | display in one-letter boxes | SF Mono heavy at a text style (`PKType.code(.title)`) | join, invite and recovery codes as a run of letters: fixed-width so 5/S and 2/Z stay distinct |

## Colour (per theme)

All from `ThemePack`. Board CSS variable → Swift property.

| Token | Board var | kawaii | neon | Where |
| --- | --- | --- | --- | --- |
| `ink` | `--ink`, `--chip-ink` | `#3B2140` | `#F7F2FF` | all text, panel ink |
| `ink2` | `--ink2` | `#6E4D73` | `#C9B8FF` | `.mini` captions, Reduce Transparency borders |
| `pop` | `--pop` | `#FF4F9A` | `#FF3FB0` | primary buttons, selected chips/segments, outlines, toggles, slider fill |
| `pop2` | `--pop2` | `#6FC3FF` | `#2EF2FF` | second accent: puffy chip, guest tags |
| `chip` | `--chip-bg` | `#FFFFFF` | `#241A4A` | name tags, solid pills on photos |
| `chipSoft` | `--chip-soft` | `rgba(255,255,255,.55)` | `rgba(46,242,255,.16)` | unselected chips, row dividers, field borders |
| `field` | `--field-bg` | `rgba(255,255,255,.6)` | `rgba(255,255,255,.1)` | text fields |
| `solid` | `--solid` | `#FFF2F8` | `#1C1633` | panels under Reduce Transparency / Increase Contrast |
| `danger` | `#d92d4c` (inline on the End booth / Delete board) | `#D92D4C` | `#D92D4C` | destructive buttons |
| `scrim` | `.scrim rgba(20,10,25,.35)` | same | same | behind modals |
| background | `.th-*` background gradients | `backgroundStops` | | every screen, edge to edge |

The other four packs (sakura, winter, christmas, new year) take their values from the boards' `.th-*` blocks in the
same way; see `ThemePack.swift`.

## Shape: radii

| Token | Board | App | Where |
| --- | --- | --- | --- |
| `radius.xs` | 6–8 px | 8 pt | sheet shots, small thumbs, QR |
| `radius.s` | 10–12 px | 14 pt | tool tiles (`.tool`), fields (`.field`), small cards |
| `radius.m` | 14–16 px | 20 pt | canvas box, theme cards, thumbnails, sheet previews |
| `radius.l` | 20–22 px | 28 pt | `.gl` panels, mode buttons, option cards, modals |
| `radius.pill` | 999 px | capsule | `.btn` (its height is under its radius, so it reads as a capsule), `.pill`, `.seg-in`, chips |

## Spacing

| Token | Board | App | Where |
| --- | --- | --- | --- |
| `space.xxs` | 3 px | 4 pt | segmented track padding, icon–label gap in pills |
| `space.xs` | 5–6 px | 8 pt | gaps between chips, rows in a panel, icon–label gap in buttons |
| `space.s` | 7–9 px | 12 pt | gaps between buttons and panel blocks |
| `space.m` | 10–12 px | 16 pt | panel padding (`.pad`), screen side gutter |
| `space.l` | 14–18 px | 24 pt | bottom inset of panels, gaps between sections |
| `space.xl` | 22–26 px | 32 pt | above the hero, big empty states |

## Controls

| Component | Board | App | Where |
| --- | --- | --- | --- |
| Primary button | `.gl.prom.btn`: pop fill, white, 800 13 px, padding 11×14, capsule, glass edge | `PKButtonStyle(.primary)`: pop fill on glass, white, `button` type, min height 52 pt, capsule | Done, Start the shoot, Choose your sheet, Use this theme |
| Secondary button | `.gl.btn`: glass, ink | `.secondary`: glass panel, ink | Invite friends, Save video, Spatial |
| Quiet button | pop-coloured text, no fill ("Reset") | `.quiet`: pop text, no fill, `label` type | Reset, See all, text links |
| Destructive button | `.gl.btn` with `#d92d4c` fill | `.destructive`: danger fill, white | End booth, Delete |
| Compact button | `.gl.pill` used as a control (Album, My stickers, Music) | any style with `.controlSize(.small)`: `label` type, min height 36 pt | top-of-screen pills |
| Button pairs | `row2`: `1fr 1.3fr`, gap 7 | `PKButtonPair` (secondary : primary = 1 : 1.3) | modal and sheet footers |
| Chip | `.pill`, unselected `--chip-soft`/`--chip-ink`, selected `--pop`/white | `PKChip` / `.pkChip(selected:)`: capsule, `label` type, padding 6×12 | sticker tabs, filters, pens, finishes |
| Segmented pills | `.seg-in`: track `rgba(255,255,255,.3)`, padding 3, `b.on` pop/white | `PKSegmented` and the system segmented control themed with the same colours | Beauty level, Countdown, Shots, Rakugaki time, sticker tabs |
| Panel | `.gl`: radius 22, glass blur, 1 px white edge, shadow `0 8 22 rgba(30,0,40,.16)`; neon `rgba(30,20,70,.35)` with `rgba(200,180,255,.45)` edge; Reduce Transparency `--solid` + 1.5 px `--ink2`; Increase Contrast `--solid` + 2.5 px `--ink` | `.pkPanel()` (wraps `StudioPanel`, which now uses the theme for its fallbacks) | every floating sheet, card and modal |
| Field | `.field`: radius 12, padding 8×10, `--field-bg`, 1 px `--chip-soft` | `.pkField()` | name, code, search |
| Tool tile | `.tool`: 30 px square, radius 10, `.on` pop | `PKToolTileStyle` (50 × 44 pt, radius 14, icon over a word) | rakugaki tool tray |
| Slider row | grid `72px 1fr 26px`, 6 px pop track, 14 px white thumb | `PKSliderRow` (label · slider · value) | Beauty fine-tune, filter strength, pen width |
| Toggle | 30×18 pop track | system Toggle with `.tint(theme.pop)` | Smart auto-enhance, Sounds |
| List row (`setRow`) | icon 20 wide, label 12/700, value `.mini` right, 7 px vertical, 1 px `--chip-soft` divider | `PKRow` | Settings, roster, who's in |
| Section label | `.mini` above a control | `PKSectionLabel` | Beauty, Your name, Countdown |
| Step list | 17 px pop circle with a number | `PKStep` | Animated sheet notes, how-tos |
| Sheet header | `<b>` 12 px title + right `.mini` note | `PKSheetHeader` (title, optional note, optional close word) | Solo settings, Shoot settings, sticker panel |
| Screen header | Pino + `.h-disp` title, centred at top | `PKScreenHeader` (Pino optional, pop or plain title) | Choose a mode, First launch, Theme, Start a booth |
| Toast / banner | `.gl.pad` at the top: flex, gap 8, 12 px/800, 18 px icon | `PKBanner` | Everyone's in!, Hana's connection is slow, Sora left |
| Modal | scrim + centred `.gl.pad`, gap 9, centred text, `row2` buttons | `PKModal` content layout | Leave the booth?, Let friends hear you? |

## Icons

The boards draw icons as text glyphs and emoji in the label's own font and colour, always before the word (one
exception: "Next ›" puts its arrow after the word). The app does the same with `Label("key", glyph: "…")` and
`PKGlyph`, which VoiceOver skips so only the word is read.

| Board glyph | Used for |
| --- | --- |
| 🙋 ✨ 🔗 ✉︎ | Solo, Shoot Together / Start a booth, Join, Postcard |
| 🖼 🧸 ♪ 🔇 ⚙︎ 🎨 | Album, My stickers, Music on / off, settings, theme |
| ✏︎ ♡ Aa 🪄 ✋ ••• | Rakugaki tools: pens, stickers, text, AI, move, more |
| ＋ ⇪ ⤓ ⎙ ▶︎ ⬚ ⬡ ⌗ | Invite, share / more, save, print, play / save video / slideshow, spatial, 3D, scan |
| ↺ ↶ ↷ ✓ ✕ ‹ › 🗑 ★ ☆ | Redo shot / rescan, undo, redo edit, done, close, back, next, delete, favourite |
| 🔒 🔔 📞 ✋ 🎙 📶 ◔ 🌡 🔋 ☺︎ ☀︎ 🧊 | Privacy, nudge / ring, call paused, drag to swap, microphone, nearby booth, slow or waiting, warm phone, low battery, snap to face, match light, puffy |
| @ 🙂 🔑 ✨ 🎨 ♪ 📳 🎙 🔒 📄 🗑 | Settings rows (board `setRow`) |

SF Symbols remain only where the boards draw no icon for that control: camera flip, dual camera, slow motion, spatial
turn, filters, SharePlay, Story / LINE / Messages (their own marks), audio route, offline hero, privacy explainer
rows, and Take turns status. Each still shows its word.

## Shadows

| Token | Board | App |
| --- | --- | --- |
| `shadow.panel` | `0 8px 22px rgba(30,0,40,.16)` | radius 11, y 4, black 16 % (fallback panels only; Liquid Glass draws its own) |
| `shadow.sheet` | `0 10px 24px rgba(0,0,0,.2)` | radius 12, y 5, black 20 % (printed sheet, postcard) |
| `shadow.lift` | `0 4px 10px rgba(0,0,0,.25)` | radius 5, y 2, black 25 % (a sticker being dragged) |

## Backgrounds

There is one backdrop: `ThemeBackdrop`, the theme's gradient with its decorations, edge to edge. Every surface gets it in one
of four ways, and nothing shows the system's white, grouped grey, black or blue:

| Where | How |
| --- | --- |
| The app root and every flow under it | `themed(theme)`: background, ink, tint, environment |
| Every sheet and full-screen cover | `.pkSheet(theme)`: `themed(theme)` plus `presentationBackground { ThemeBackdrop() }` |
| Popovers | `.pkPopover(theme)`: the theme environment plus the backdrop as the presentation background |
| Inside every `NavigationStack` (which otherwise paints the system background over everything behind it) | `.pkBackdrop()`: hides Form and List backgrounds, puts the backdrop behind the content, hides the bar background |
| Form and List rows | `.panelRows()`: rows on the theme's chip colour in the body face |
| UIKit chrome (navigation bars, segmented controls, alerts, confirmation dialogs, share sheets) | `PKAppearance.apply(theme)`: transparent bars with ink titles in the board faces, pop segments, and the window tint set to `pop` instead of iOS blue |

Colours that stay fixed on purpose, because the boards fix them: per-person colours in Shoot Together (board `COLORS`),
the hagaki red on the postcard back and postal-code boxes, the white QR backing (needed for scanning), the white
shutter disc, the warm studio scene in Make 3D (board make3d1), the 3D rotate-ring axis colours, and the frame and
confetti palettes printed into sheets.

## Screen checklist

✓ = done. Background: the theme backdrop, never a system colour. Colour: theme tokens only (apart from the fixed
board colours above). Font: design-system type roles in the board faces only. Icons: board glyphs wherever the board
draws one (see Icons). Board layout: ✓ = measured against its board (element order,
sizes, spacing, panel placement, button rows, header and Pino) and aligned, with any deliberate exception in brackets;
◐ = not yet measured.

| Screen | File | Background | Colour | Font | Icons | Board layout |
| --- | --- | --- | --- | --- | --- | --- |
| First launch | WelcomeViews `PurikuraWelcome` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Claim username, recovery | ProfileSetupView, `RecoverNameView` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Choose a mode (home) | HomeView | ✓ | ✓ | ✓ | ✓ | ✓ |
| Settings, privacy, licences | SettingsViews `PurikuraSettingsView`, `PrivacyExplainer`, `LicencesView`, `LicenceListView` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Theme picker | SettingsViews `ThemePickerView` | ✓ | ✓ (each card in its own pack) | ✓ | ✓ | ✓ (no peeking next card: paged view) |
| My stickers, pack browser | MyStickersView | ✓ | ✓ | ✓ | ✓ | ✓ |
| Solo settings | SoloSettings `SoloSettingsSheet` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Shoot (solo) | ShootView, CameraBar | ✓ (camera behind, glass on top) | ✓ | ✓ | ✓ (⇆ ⚡︎ ◎ ◐ ⬚ from the board; Filters, timer, dual, burst, slow-mo, HDR keep symbols: no board glyph) | ✓ (Flip/Effects always visible: tests and owner) |
| Beauty and effects | BeautyAndEffects `EffectsSheet` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Filters | FiltersView `FilterPicker`, `ShotFilterSheet` | ✓ | ✓ | ✓ | ✓ | ✓ (no board; design-system pass) |
| Rakugaki, text, more tools | RakugakiView, `TextComposer`, `MoreTools` | ✓ | ✓ | ✓ | ✓ | ✓ (pens panel stays open with the tray; extra tools kept) |
| AI styles, handwriting | RakugakiExtras `AIToolSheet`, `HandwriteSheet` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Sticker panel, scan | StickerSheet `PurikuraStickerSheet`, `ScanCamera` | ✓ | ✓ | ✓ | ✓ | ✓ (emoji tab stays the system keyboard) |
| 3D controls | ThreeDControls | ✓ | ✓ | ✓ | ✓ | ✓ (rings on the sticker, options in the bottom panel) |
| Make 3D (scan, studio) | ObjectCaptureFlow, SpatialStudioView | ✓ | ✓ | ✓ | ✓ | ✓ (scan, build, scan problem; the studio has no board) |
| Choose your sheet, customiser | SheetViews `SheetChooser`, `SheetCustomiser` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Reveal, share sizes, print | SheetViews `RevealView`, `ShareSizeCards`, `PrintOptionsSheet` | ✓ | ✓ | ✓ | ✓ | ✓ (quick share on glass, not brand colours) |
| Animated sheet | AnimatedSheet `AnimatedSheetSheet` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Spatial | SpatialSheet | ✓ | ✓ | ✓ | ✓ | ✓ (follows animatedLive; no board of its own) |
| Postcard start, designer, greeting, add, share | PostcardViews | ✓ | ✓ | ✓ | ✓ | ✓ (no iPad side-by-side designer) |
| Album, detail, share, slideshow | AlbumViews | ✓ (slideshow: theme, was black) | ✓ | ✓ | ✓ | ✓ |
| Start a booth | Social/StartBoothSheet | ✓ | ✓ | ✓ | ✓ | ✓ |
| Host lobby, guest lobby, join | Live/LiveViews `HostLobbyView`, `GuestLobbyView`, `JoinBoothView` | ✓ | ✓ | ✓ | ◐ (SharePlay, LINE, Messages keep their marks) | ✓ (Leave stays a confirmation dialog) |
| QR scanner, join problems, nearby | Live/LiveViews `QRScanScreen`, `JoinProblemModal`, `NearbyAsk` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Mic ask, voice states, live modals | Live/LiveViews `MicAsk`, `VoiceBanners`, `LiveModal` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Shoot together | Live/LiveViews `LiveShootView`, `NameTags`, `RosterList` | ✓ | ✓ | ✓ | ✓ | ✓ |
| Booth settings, person cards | Live/LiveViews `LiveSettingsSheet`, `BoothPersonCard` | ✓ | ✓ | ✓ | ✓ | ✓ (mute/remove stays a menu) |
| Circles, circle detail, new circle, person card | Social/CirclesViews | ✓ | ✓ | ✓ | ✓ | ✓ (circle detail stays a list) |
| Ring a circle | Social/RingCircleSheet | ✓ | ✓ | ✓ | ✓ | ✓ |
| Take turns | Social/TakeTurnsViews | ✓ | ✓ | ✓ | ✓ | ✓ (no per-person colour dots: no data) |
| System share sheet, Messages composer | QuickShare `ActivitySheet`, `MessageComposer` | system UI | ✓ (window tint is pop) | system | system | n/a |
| ScanStudioView (legacy) | ScanStudioView | — | — | — | — | not reachable from the purikura app (only the debug legacy shell) |
