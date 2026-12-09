# Agent Bar for Windows

The Windows version of Agent Bar: the same floating bar of keys, voice, agents board and trader tools, for Windows 10 and 11 (x64). Electron + TypeScript; Win32 through [koffi](https://koffi.dev) (no compiler needed), terminals through ConPTY ([@lydell/node-pty](https://www.npmjs.com/package/@lydell/node-pty)), hold-to-talk through [uiohook-napi](https://www.npmjs.com/package/uiohook-napi). The agents board is the same React page as the Mac (`../board/src`).

## Install

1. Download **AgentBar-Setup.exe** from [getagentbar.com](https://getagentbar.com) or the newest `windows-v…` [release](https://github.com/kemet333/agent-deck/releases).
2. Open it. The installer isn't code-signed yet, so Windows SmartScreen says *"Windows protected your PC"*. Click **More info → Run anyway**. (If your browser warns about the download, choose **Keep**.)
3. It installs for your user only (no admin needed) and opens. The bar sits at the bottom of the screen; the Agent Bar icon is in the system tray (click **^** next to the clock if it's hidden).
4. Kemet Automate founders: on kemet-capital.com/welcome press **Activate in Agent Bar**, or paste your `KEMET-…` code in **Settings → Pro**. It's the same code as on the Mac and is checked offline.

## What works

- **The bar**: always on top, on every desktop, never steals focus from your chat. Drag it by the dots; fold it into the orb with **–** or `Ctrl+Alt+D`. Your keys type into the window in front (paste + optional Enter, clipboard restored). Keys 1–9 with `Ctrl+Shift+1…9` (not `Ctrl+Alt`: that's AltGr on Spanish and many other keyboards). Variables, chained steps, waits, `{press …}` and hold-to-type work as on the Mac; a `keys.json` from the Mac can be copied to `%APPDATA%\Agent Bar\`.
- **Dictation**: hold **Right Ctrl**, speak, release (or `Ctrl+Alt+M` hands-free; `Esc` cancels). Transcribed and cleaned with your own OpenAI key (stored encrypted with Windows DPAPI); long dictations in AI chats become a clear prompt; say «envíalo / don't send» at the end. If the window you dictated into is gone, the text is left on the clipboard instead of typed elsewhere.
- **Agents board** (`Ctrl+Alt+A`): Claude Code, Codex, Gemini or any command in real terminals inside PowerShell, with names, teams, orders by `@name`, loops and handoffs.
- **Trader mode**: the TradingView and Tradovate key packs (only shown with that app in front; `⇧⌥B` on the Mac is `Shift+Alt+B` here), the contracts-by-risk calculator and the Brake against overtrading (max entries, pause between entries, "I'm done for today", day rolls at 18:00 New York).
- **Kemet copilot**: connect with your `kab_…` key (or the Agent Bar button in the Kemet app, via `agentdeck://copilot`). The gamma rail sits over TradingView while it's in front, with level and news alerts in the bar and as Windows notifications. The symbol and price are read from TradingView's window title.
- **Updates**: once a day (and with **Settings → About → Check now**) it looks at the GitHub releases. If one has a newer `AgentBar-Setup.exe`, **Update** downloads it, checks its size and SHA-256 against the release, installs it over this copy silently and reopens Agent Bar. Keys, API keys and settings in `%APPDATA%\Agent Bar` stay. If anything fails it opens the download instead.
- **Licenses**: founder `KEMET-` codes (Ed25519, same public key as the Mac) and Agent Bar Pro keys (Lemon Squeezy). `agentdeck://` links work.

## Not on Windows yet

- Order by risk filled into TradingView's ticket (`{order buy}`), voice orders and armed orders, and TradingView alert cards: on the Mac they read TradingView through macOS Accessibility.
- Claude Code alerts, permissions and Autopilot from the bar (hooks), message flows for Codex, team keys and pack sharing links, key suggestions, savings stats.
- On-device dictation (no OpenAI key) and live transcription while you talk; Windows' own dictation is `Win+H`.
- Pausing a console on the agents board (Windows has no SIGSTOP).
- Code signing (hence the SmartScreen step).

## Develop

```bash
cd windows && npm install
```

```bash
npm test
```

```bash
npm start
```

`npm run smoke` opens every window, saves screenshots in `smoke-out/` and fails if anything doesn't load. The installer is built by GitHub Actions on `windows-latest` (`.github/workflows/windows.yml`) and uploaded as the `AgentBar-Setup-windows-x64` artifact; nothing is published automatically.

## Release

Windows releases are separate from the Mac ones: tag `windows-vX.Y.Z`, **not** marked as latest (the Mac app and the Mac download on the web read the latest release, and must keep finding `AgentBar.dmg` there).

1. Bump `version` in `windows/package.json` to `X.Y.Z` (the app compares it with the tag) and merge to `main`.
2. Take `AgentBar-Setup.exe` from the CI artifact of that commit on `main`.
3. Publish it with exactly that name:

```bash
gh release create windows-vX.Y.Z AgentBar-Setup.exe --latest=false --title "Agent Bar X.Y.Z for Windows" --notes "…"
```

4. Point the web's Windows buttons to it: `releases/download/windows-vX.Y.Z/AgentBar-Setup.exe` in `docs/index.html` and `docs/trading/index.html`.

Installed copies from 0.26.2 on offer the update within a day (or right away with **Settings → About → Check now**).
