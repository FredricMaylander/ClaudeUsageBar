# ClaudeUsageBar

A minimalist macOS menu bar app that shows your **Claude Max plan session usage** in real time — the same data you see in the Claude desktop app under *Settings → Usage → Plan usage limits*.

- Native Swift / SwiftUI `MenuBarExtra` app. No Electron, no Python runtime.
- Reads your session cookie directly from the Claude desktop app's local storage — no logins, no extra setup, no credentials to paste anywhere.
- Polls once every **120 seconds**. Suspends automatically on sleep, resumes on wake.
- Idle CPU and memory footprint are negligible. Designed to be battery-friendly.

## What it shows

- **Menu bar:** `⚡ 42%` — current 5-hour session usage.
- **Click to open popover:**
  - Current session (%, progress bar, resets-in)
  - Weekly (%, progress bar, resets-in)
  - Weekly Opus sub-limit (if present)
  - Per-model breakdown (if present in the API response)
  - Last-updated timestamp
  - Refresh button, debug log menu, Quit

Percentages are color-coded: green < 60%, yellow 60–85%, red ≥ 85%.

## Requirements

- macOS 13 Ventura or newer
- Claude desktop app installed and signed in (the app reads session cookies from `~/Library/Application Support/Claude/Cookies`)
- Xcode Command Line Tools (for building from source) — `xcode-select --install`

## Build & install

```bash
git clone https://github.com/FredricMaylander/ClaudeUsageBar.git
cd ClaudeUsageBar
./build.sh
open build/ClaudeUsageBar.app
```

Or drag `build/ClaudeUsageBar.app` to `/Applications`.

To have it launch automatically at login: System Settings → General → Login Items → `+` → pick `ClaudeUsageBar.app`.

## First-run Keychain prompt

The first time the app starts, macOS will show a Keychain prompt asking permission to read `Claude Safe Storage`. **Click "Always Allow"** — this is the encryption key the Claude desktop app uses to protect its own cookies. The app needs it to decrypt the `sessionKey` cookie.

The key never leaves your machine. It's only used in-memory to decrypt the session cookie, which is then sent to `claude.ai/api/organizations/{orgId}/usage` in a single GET request every 2 minutes.

## How it works

1. On each tick (every 120s) the app:
   - Copies `~/Library/Application Support/Claude/Cookies` (SQLite, including `-wal`/`-shm`) to a temp file so it never contends with the running Claude app.
   - Reads two rows: `sessionKey` and `lastActiveOrg` from the `cookies` table.
   - Decrypts encrypted cookie values using the Chromium Safe Storage scheme: AES-128-CBC with a PBKDF2-SHA1 key derived from the Keychain password `Claude Safe Storage`, salt `saltysalt`, 1003 iterations, 16-space IV.
   - Extracts the organization UUID from `lastActiveOrg`.
   - GETs `https://claude.ai/api/organizations/{orgId}/usage` with the session cookie.
   - Parses the JSON defensively (the schema is undocumented and has drifted historically — see "Troubleshooting" below).
2. Sleeps. Between ticks the app does nothing: no background threads, no extra observers beyond sleep/wake notifications.

## Battery impact

- Poll interval: **120s** with **15s tolerance**, so macOS can coalesce the timer fire with other work.
- Work per tick: one ~10KB SQLite copy, one AES-128-CBC decrypt, one HTTPS GET (<5KB response), one tiny JSON parse, one UI update.
- Between ticks: the app is parked on the main run loop; CPU usage sits at 0.0%.
- On sleep: timer is invalidated. On wake: one immediate refresh then timer resumes.

## Troubleshooting

### "Not signed in. Open Claude desktop and sign in."
You aren't logged into the Claude desktop app, or it has never been opened on this Mac. Open Claude, sign in once, then refresh.

### "Session expired. Reopen Claude desktop."
The `sessionKey` cookie has expired. Opening the Claude desktop app will refresh it.

### "Keychain access denied."
Click "Always Allow" on the next launch, or go to *Keychain Access.app → login → Claude Safe Storage → Access Control* and add `ClaudeUsageBar.app` to the allowed list.

### "Unsupported cookie encryption version: v20."
Chromium has started using app-bound encryption in some configurations. If Claude's desktop app adopts it, this app will break. Please open an issue — decrypting v20 requires different handling.

### The session percentage is stuck at `—`, or fields are missing.
The `/usage` endpoint is undocumented and Anthropic can rename fields at any time. The parser is written defensively, but if the schema changes significantly it may no longer match. Every successful fetch is dumped to:

```
~/Library/Logs/ClaudeUsageBar/last-response.json
```

(Click *⋯ → Show debug log in Finder* in the popover to open it.) Compare it to the parser in `UsageAPI.swift`, or send the file in a bug report.

## Project layout

```
ClaudeUsageBar/
├── Package.swift                        # Swift Package manifest
├── build.sh                             # Builds + assembles .app bundle
├── Sources/ClaudeUsageBar/
│   ├── ClaudeUsageBarApp.swift          # @main, MenuBarExtra scene
│   ├── PopoverView.swift                # Click-to-open detail view
│   ├── UsageViewModel.swift             # Timer, sleep/wake, state
│   ├── UsageAPI.swift                   # HTTP + defensive JSON parse
│   ├── CookieStore.swift                # SQLite cookie reader
│   └── CookieDecryptor.swift            # AES-CBC/PBKDF2 + Keychain
└── README.md
```

## Known limitations & caveats

- **Undocumented endpoint.** `/api/organizations/{id}/usage` is not a public API. Anthropic can change or remove it without notice. If it breaks, check `last-response.json`.
- **Icon is a placeholder.** The menu bar icon uses an SF Symbol (`bolt.circle.fill`) rather than the real Claude/Anthropic logo, since shipping the brand assets in an unofficial app would be a trademark issue. Replace it by editing `MenuBarLabelView` in `ClaudeUsageBarApp.swift` — swap `Image(systemName: "bolt.circle.fill")` for an `Image("your-asset")` and drop the asset into `Sources/ClaudeUsageBar/Resources/`.
- **v10 cookie encryption only.** Cookies encrypted with `v20` (app-bound) are not supported.
- **No cross-device sync.** Reads only this Mac's Claude desktop state.

## License

MIT.
