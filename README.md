# Pirikura (ピリクラ)

A purikura (Japanese photo-sticker booth) app for iPhone and iPad, with Pino the yellow budgie.

- **Solo** or **Shoot Together** (live, with friends on their own phones) or **Postcard**
- Guided poses, beauty and face effects, live filters, Live Photo, portrait depth, burst and slow motion
- Rakugaki: pens, sticker packs (2D, 3D and animated), Genmoji, cut-outs, AI styles and backgrounds
- Sheets, postcards, quick share, printing, an album, circles and Take turns

## Layout

- `ios/PirikuraApp` – the app (SwiftUI, iOS 17+); the purikura journey is in `Purikura/`
- `ios/PirikuraCore` – the platform-neutral Swift package (booth session, rakugaki document, protocols) with Swift Testing tests
- `ios/PirikuraWidgets`, `ios/PirikuraCapture`, `ios/PirikuraStickers` – widgets and Live Activities, Lock Screen capture, Messages stickers
- `design/` – the approved design boards, the design-system preview and the sticker art sources
- `docs/design-system.md` – the design tokens and per-screen checklist

Fonts: Mochiy Pop One and M PLUS Rounded 1c, under the SIL Open Font License (see `ios/PirikuraApp/Fonts`).
