# What Stash sends

Your clipboard history never leaves your Mac. It lives in `~/Library/Application Support/Stash`.

Stash talks to one server, `https://stash.paperknife.app`, a Cloudflare Worker run by Stash's developer. Nothing goes to any third-party analytics or ad service. Every request is in two files: `Sources/Updater.swift` (`check`, `install`) and `Sources/Telemetry.swift` (`post`). The last report, exactly as sent, is kept on the Mac: `defaults read dev.kalki.stash lastReport`.

## Requests

| When | Request | Sent | Switch |
|---|---|---|---|
| Once a day | `GET /latest.json?v&os&arch&via&since&kind` | Stash version, macOS version, `arm64`/`x86_64`, `brew`/`dmg`, install day, `new`/`check`/`manual` | Check for updates |
| Once a day, after that | `POST /api/usage` | install ID, the same version fields, the day's counts, a snapshot (below) | Check for updates |
| The first time a step happens | `POST /api/steps` | install ID, version fields, step names with a timestamp | Check for updates |
| You click Subscribe | `POST /api/subscribe` | the email you typed, version fields, install ID if Check for updates is on | Only when you click |
| You send feedback | `POST /api/feedback` | the text you typed, your email if subscribed, version fields, install ID if Check for updates is on | Only when you click |
| You click Update | `GET` the release DMG from `github.com/kalki-kgp/stash/releases` | nothing beyond a normal download | Only when you click |

## Fields

- **Install ID:** a random UUID made on first launch. It isn't derived from the Mac, the user or any hardware, and it's only used to count installs over days.
- **Counts per day:** panel opens, copies and pastes from the panel, pastes blocked by a missing permission, searches, pins, deletes, clears, captured copies, quits.
- **Snapshot:** number of items, images, files and pinned items; whether paste permission, clipboard access, open at login, a custom shortcut, pause, the update check and an installed Maccy are on or present.
- **Setup steps:** `installed`, `setup_shown`, `paste_allow_clicked`, `paste_granted`, `paste_stuck`, `clipboard_granted`, `login_on`, `shortcut_changed`, `shortcut_worked`, `maccy_found`, `maccy_imported`, `maccy_blocked`, `setup_closed` (which of those were on and the seconds spent), `first_capture`, `first_open`, `first_copy`, `first_paste`, `paste_blocked`.
- **Country:** added by Cloudflare from the connection. The server doesn't store IP addresses.

## Never sent

Anything you copy (text, images, files, rich text, previews), what you search for, which apps you copy from or paste into, file names or paths, your name, Apple ID, Mac serial number, hardware IDs or IP address.

## Turning it off

Turn off **Settings → Updates → Check for updates**. Stash then keeps no counts, sends no install ID, usage or steps, and makes no network requests at all unless you click Subscribe, Send or Update.

The same is declared in `Stash.app/Contents/Resources/PrivacyInfo.xcprivacy` (Apple's privacy manifest format): no tracking, product interaction and diagnostics not linked to the user.
