<p align="center"><img src="docs/images/icon.png" width="112" alt="Kwotabar's icon: a white K whose lower leg is a green meter, on black"></p>

<h1 align="center">Kwotabar</h1>

<p align="center">The friendly, private usage meter for everyday Claude and Codex users.</p>

<p align="center"><a href="https://github.com/kwotabar/kwotabar/releases/latest"><b>Download for Mac</b></a> · macOS 14 or later · Apple chip and Intel · Free and open source</p>

<p align="center"><img src="docs/images/hero.png" width="820" alt="The Mac menu bar with Kwotabar's small K icon, and Kwotabar's black dropdown open below: a Claude Pro plan ring at 38% of the week used and a Codex ring at 24%, each saying On track"></p>

Kwotabar is a small Mac menu bar app that shows how much of your **Claude** plan and your **Codex** limits you've used, in plain words, so you don't have to keep opening the usage pages on claude.ai and chatgpt.com.

> Kwotabar is an independent project. It isn't made by, endorsed by or affiliated with Anthropic or OpenAI.

## What it shows

- **In the menu bar:** one small K icon that turns amber, then red, as any limit gets close. Rest the pointer on it to see your numbers, or click it for the dropdown. Prefer the numbers in the menu bar? Choose **Icons and numbers** in Settings → Appearance to see your Claude plan's weekly % and your Codex weekly %, each with its own Claude or ChatGPT icon in front.
- **Click it** for one meter per service, as a ring or a bar. Under each, a line in plain words says whether it will last: "On track. Should last until it resets." or "Ahead of pace. At this rate you'll run out tomorrow around 10 PM." The small mark on each meter shows where an even pace would be, and the **?** explains each limit in everyday words.
- **Every limit:** the 5-hour session, the weekly limit, any model-specific weekly limit, and Claude promotional credit when your account has some.
- **The notch:** on a MacBook with a notch, move the pointer to the notch to see your meters side by side.
- **Help using what you pay for:** a reminder before your weekly limit resets if lots is left, a warning if you're on pace to run out early, and a weekly recap.
- **Outages:** a banner (and a notification, if you like) when Claude or OpenAI report problems. Click the banner to see what's wrong, how far along the fix is and the latest update, right in the dropdown.
- **History:** charts of the last 90 days, kept only on your Mac.

It works with Claude Free, Pro, Max, Team and Enterprise plans, and with Codex on a ChatGPT plan.

<table>
  <tr>
    <td align="center" valign="top"><img src="docs/images/pace.png" width="388" alt="The dropdown as bars, in a busy week: Claude at 68% says Ahead of pace, at this rate you'll run out tomorrow around 10 PM, and Codex's 5-hour limit is at 82%"><br>Bars, in a busy week</td>
    <td align="center" valign="top"><img src="docs/images/notch.png" width="420" alt="The notch view: Claude Pro at 38% and Codex at 24% side by side, both on track"><br>The notch view</td>
  </tr>
</table>

## Download and install

1. Go to the [latest release](https://github.com/kwotabar/kwotabar/releases/latest) and download **Kwotabar-1.0.dmg** (under "Assets").
2. Open the downloaded file. In the window that opens, drag **Kwotabar** onto the **Applications** folder, following the green arrow. (If you open Kwotabar straight from that window instead, it offers to move itself to Applications for you.)
3. Open **Kwotabar** from your Applications folder. macOS asks whether you're sure you want to open an app downloaded from the internet: click **Open**. (Kwotabar is signed and checked by Apple, so you won't see an "unidentified developer" warning.) Kwotabar then ejects the disk image, so the install window closes by itself.
4. A short welcome screen asks which services you use, helps you sign in, and lets you pick a look. It also turns on **Open Kwotabar when you log in**, so Kwotabar is back in your menu bar after a restart; switch it off there if you'd rather not.
5. When you click **Done**, Kwotabar's dropdown opens under its icon in the menu bar, to show you where it lives.

Kwotabar lives in the menu bar, so it has no Dock icon. To find it later, open it from Applications or Spotlight: if it's already running, its dropdown opens under its menu bar icon. You can drag the downloaded disk image to the Trash afterwards.

**Signing in**

- **Claude:** Kwotabar opens Claude's own sign-in page in a small window, and you sign in there as you would on claude.ai. Kwotabar never sees your password.
- **Codex:** Kwotabar uses the Codex login already on your Mac, from the ChatGPT app, the Codex app or the Codex command-line tool, so there's nothing to sign in to. ChatGPT doesn't share usage numbers for regular chats, which is why Kwotabar shows your Codex limits.

## Privacy

- **Your password stays with Claude.** You sign in on Claude's own page in Kwotabar's sign-in window. The app never sees, stores or logs your password, and never copies cookies or tokens into files, logs or the Keychain.
- **It only reads.** Kwotabar sends two kinds of read-only requests to claude.ai, for your organizations and their usage. It never changes a setting, buys anything or redeems anything.
- **Codex:** Kwotabar starts the Codex program in read-only mode, asks one question ("what are my rate limits?") and closes it. Codex uses its own saved login; Kwotabar never reads Codex's files, tokens or login, and can only send that one read-only question (a test checks this). While Codex is on, macOS tells Kwotabar when the folders where Codex gets installed change, so it notices straight away when Codex is installed or removed; it learns only that a folder changed.
- **It doesn't read your other logins.** No browser cookies, no Claude Code or Codex credential files.
- **Status pages:** while outage alerts are on, every 10 minutes, a plain request with no cookies for the public summary on Anthropic's and OpenAI's status pages (the overall status, open problems and their latest updates). Nothing about you is sent.
- **Updates:** while update checks are on, once a day, a look at this project's public Releases page. Kwotabar never downloads or installs anything by itself.
- **History stays on your Mac,** as numbers only (no account details), for 90 days. Reminders, the pace warning and the weekly recap are worked out on your Mac too.
- **No analytics, no tracking, no account.** The code is all here for anyone to check.

## Settings

Click the gear in the dropdown. Everything is in one place: the menu bar size and which numbers it shows, rings or bars, "left" or "used", the notch view, each notification, each service, history and updates.

<table>
  <tr>
    <td align="center" valign="top"><img src="docs/images/settings-appearance.png" width="400" alt="Settings, Appearance page: a preview of the dropdown, the meter style, the menu bar size, and the notch switch"></td>
    <td align="center" valign="top"><img src="docs/images/settings-notifications.png" width="400" alt="Settings, Notifications page: the plan reminder, weekly recap, pace warning, outage alerts and limit alerts"></td>
  </tr>
</table>

## Questions

**Does it cost anything?** No. Kwotabar is free and open source under the MIT license.

**Does checking my usage use up my limits?** No. Kwotabar reads the same usage numbers that claude.ai's and ChatGPT's usage pages show. It never sends a message to Claude or Codex.

**Why sign in to Claude again, when I'm signed in elsewhere?** Kwotabar keeps its own sign-in, in its own window, rather than reading your browser's cookies or another app's login. That's what keeps it private.

**Does it work with the Claude API or the Claude Console?** No. Kwotabar shows the limits of a Claude plan (the ones on claude.ai's usage page), not API spending.

**Will it keep working?** Kwotabar reads the numbers claude.ai shows on its usage page. Anthropic can change how those work at any time. If that happens, Kwotabar tells you rather than showing wrong numbers, and an update fixes it.

**How do I quit it?** Right-click Kwotabar in the menu bar and choose **Quit Kwotabar**. To start it again, open it from Applications, or turn on **Open Kwotabar when you log in** in Settings → General.

## Report a problem or suggest an idea

[Open an issue](https://github.com/kwotabar/kwotabar/issues/new/choose). For a problem, open Settings → About in Kwotabar and click **Copy Details**, then paste that into the form. It has the app and macOS versions and which services are on, and no account details. Please don't paste passwords, cookies or tokens, and cover your email address in any screenshot.

Security problems: please report them privately, as described in [SECURITY.md](SECURITY.md).

## Uninstall

1. Quit Kwotabar. If you turned on opening at login, turn it off in Settings → General first.
2. Drag **Kwotabar** from Applications to the Trash.
3. To also remove its history, its own sign-in and its settings, run these in Terminal:

```bash
rm -rf ~/Library/Application\ Support/Kwotabar ~/Library/WebKit/com.kwotabar.Kwotabar ~/Library/Caches/com.kwotabar.Kwotabar
```

```bash
find ~/Library/HTTPStorages -maxdepth 1 -name 'com.kwotabar.Kwotabar*' -exec rm -rf {} +
```

```bash
defaults delete com.kwotabar.Kwotabar
```

## Build it yourself

You need a Mac with macOS 14 or later and Xcode 15.3 or later installed (you won't need to open it). Kwotabar uses only Apple's own frameworks, with no other packages and no Xcode project.

```bash
git clone https://github.com/kwotabar/kwotabar.git
cd kwotabar
./build.sh
```

`build.sh` runs the tests, builds Kwotabar for Apple-chip and Intel Macs, signs it, puts it in /Applications and starts it. With a Developer ID certificate in your keychain it signs with that; otherwise the app runs only on the Mac that built it. `./build.sh --no-install` leaves the app in `build/`, and `./build.sh --release` also notarizes it with Apple and makes the disk image (`Tools/make-dmg.sh`, with the picture from `Tools/make-dmg-background.swift`).

<details>
<summary>How it works, for developers</summary>

- A Swift package with two parts: `KwotabarCore` (parsing, math, history, plan detection, pace, alert and reminder rules; no UI) and `Kwotabar` (the menu bar app).
- `swift test` runs the unit tests. Samples of Claude's and Codex's responses are in `Tests/KwotabarCoreTests/Fixtures` (personal IDs removed).
- Draw every screen from the samples, without signing in: `swift build && .build/debug/Kwotabar --render-previews /tmp/previews Tests/KwotabarCoreTests/Fixtures/usage-*.json Tests/KwotabarCoreTests/Fixtures/codex-*.json`. The pictures on this page come from `--render-screenshots docs/images Tools/screenshot-data` (made-up numbers).
- Claude: a hidden `WKWebView` on claude.ai runs same-origin `fetch` GET requests with `callAsyncJavaScript`, so the session never leaves WebKit. The data comes from claude.ai's undocumented `/api/organizations/{id}/usage`; the parser treats every field as optional.
- Plan: `ClaudePlan.detect` reads `capabilities`, `rate_limit_tier` and `raven_type` from the organization list.
- Pace: `Pace.evaluate` compares the share used with the share of the window gone by. "Runs out" only when at least 10 points ahead of an even pace, since use is rarely even.
- Reminders and recap: `Coach` in the core.
- Codex: `CodexFetcher` runs `codex -s read-only -a never app-server` (found by `CodexLocator`: the usual install folders, then the ChatGPT or Codex app wherever Launch Services knows it is, by app ID; a copy made only for the other kind of chip is skipped) and speaks JSON-RPC over stdin/stdout. `CodexRPC.allowedMethods` (`initialize`, `initialized`, `account/rateLimits/read`) is the complete list of what can be sent.
- Noticing Codex come and go: while Codex is on, `FolderWatcher` uses macOS file system events (FSEvents) on the install folders, plus the "an app was opened" notice, and looks again once things settle. Opening the dropdown looks again too. It learns only that a folder changed, never what's in the files.
- Meters: `Meters` (core) decides what each meter shows; `MeterArea` draws them. The dropdown, the notch, the welcome screen and the Settings preview all use these, so they always match.
- Logos: `Logos` loads the Claude and ChatGPT app icons from the installed apps at launch; none are included in this repository.
- Activity log (status codes only): `/usr/bin/log show --last 1h --predicate 'subsystem == "com.kwotabar.Kwotabar"' --info`

</details>

## License

MIT © 2026 Michael Filson. See [LICENSE](LICENSE).

Claude is a trademark of Anthropic. ChatGPT and Codex are trademarks of OpenAI. Kwotabar shows their app icons, loaded from the apps on your Mac, only to label whose usage is whose.
