# Mix Gallery (iOS)

Native iOS client for a personal prompt/mix gallery server. Smooth thumbnail grid, swipe-in tag sidebar,
full-screen viewer with gestures, prompt sheet with copy buttons.

- Server address defaults to `http://192.168.1.4:8899`; change it in Settings (gear in the sidebar).
- URL scheme: `mixgallery://pose?name=...`, `mixgallery://label?name=...`, `mixgallery://search?q=...`
- Build: GitHub Actions (macos-15) makes an unsigned `MixGallery.ipa`, install with Sideloadly.

## Gestures
- Swipe from the left edge handle: open the tags sidebar. Swipe left or tap outside: close.
- Pinch the grid: change the column count.
- Viewer: swipe down to close, swipe up for the prompt sheet, double tap copies the filename, pinch to zoom.
- Long press a thumbnail: copy filename / path / mix id / prompt id.
