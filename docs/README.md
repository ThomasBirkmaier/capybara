# docs/

Supporting documents and assets for Capybara.

| Path | Contents |
|---|---|
| `assets/app-preview-{light,dark}.png` | the README's look at the app: three screens with demo data |
| `assets/app-store-badge-{black,white}.svg` | Apple's "Download on the App Store" badge for the README, unchanged from Apple's marketing tools; Apple's artwork, not under the MIT license |
| `assets/context-diagram-{light,dark}.svg` | the README's context diagram: what comes in, what the app does, what leaves it on request |
| `assets/hero-banner.png` | wide neon banner (capybara mark + wordmark) |
| `assets/logo-*.{png,jpg}` | app logo (neon, circular, simple); like the banner, the social preview and the app icon not under the MIT license, see the README |
| `assets/screens/` | four app screens with demo data, light and dark, shot by the screenshot tour in the Simulator |
| `assets/social-preview.png` | the repository's social preview (1280 × 640) |
| `design/` | the binding design language (`design-language.md`) and its amendment for the live ride (`ride-view.md`) |
| `interchange/` | the file formats of the Claude exchange and the backup, see below |
| `releases/` | the notes of each release, `<version>.md`, which the repository's GitHub release shows |

## `interchange/`

| File | Contents |
|---|---|
| `export-v2.md` | the compact context and history files the app exports for Claude (supersedes `export-v1.md`) |
| `plan-v1.md` | the plan file Claude writes and the app imports: blocks, week plans, revisions, history, training sheets, focus |
| `notes-v1.md` | the coach notebook Claude keeps in the exchange folder |
| `backup-v1.md` | the complete backup the app writes into a folder the athlete picks |
| `calculation-rules.md` | how every derived figure is calculated; `tools/recalc` recalculates an export from it |
| `mcp-server.md` | the optional MCP server for Claude Desktop on the Mac |
| `claude-desktop-anleitung.md` | the coaching guide Claude plans by. It stays in German on purpose, as the one exception: it is the guide Claude coaches the athletes by, in their language |

Numbers like #507 refer to the private issue tracker the app is developed in. The project overview is in
[`../README.md`](../README.md); the rules the app is built by are in [`../CLAUDE.md`](../CLAUDE.md).
