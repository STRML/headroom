<div align="center">

<img src="docs/icon.png" width="128" alt="Headroom icon">

# Headroom

**A tiny macOS menu bar app that tracks 5-hour and 7-day usage across Claude Code, Codex, and Antigravity - and tells you which subscription to spend next.**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111?style=for-the-badge&logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-f05138?style=for-the-badge&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/deps-0-2ea44f?style=for-the-badge)

<img src="docs/screenshot.png" width="580" alt="Headroom compact matrix panel with ring gauges and colored menu bar rings">

</div>

## Why

Usage monitors usually do one of two annoying things: jam wide segmented progress bars into the menu bar until they clip behind the notch, or open a tall stack of horizontal bars for one account at a time.

```
 other monitors                              Headroom
 ──────────────                              ────────
 menu bar: 5h ■■■■■■■□□□ 69% · 2h (clips)    menu bar: 3 tiny colored rings (~44 pt)
 popup:    one account, giant progress bars  panel:    all seats aligned in one matrix
 math:     raw % only                        math:     projected waste-at-reset score
 auth:     Keychain nags / cookie scraping   auth:     local caches + zero-token CLI reads
```

Headroom scores each subscription by how much of its 7-day window will go unused at reset (`free% - dailyPace * daysLeft`), gated by its 5-hour window. The seat with the most to lose wins, so an expiring plan gets spent and a freshly reset plan is spared.

## What you get

| | |
|---|---|
| **Compact matrix** | Aligned `SUBSCRIPTION`, `5-HOUR`, `7-DAY`, and `HEADROOM` columns with thin ring gauges (`% used`) and reset countdowns. Inactive 5-hour windows collapse to `—`. |
| **Always-on menu bar modes** | Pick **Vendor Rings** (default, ~44 pt), **2x2 Micro Rings** (16 pt single-icon footprint), **Single Concentric** (Wi-Fi width), or **Ring + Best %**, in semantic colors (green/blue/amber/red) or macOS monochrome template. |
| **Multi-account discovery** | Auto-discovers `~/.claude` and `~/.claude-*` profiles, `~/.codex`, and `agy` / `~/.agy-*` profiles. |
| **Zero Keychain prompts** | Reads passive local caches first (`~/.cache/claude/statusline/*.json`, `~/.codex/sessions/**/*.jsonl`, `~/.cache/claude/agy*-quota.tsv`) and falls back to zero-token CLI reads (`claude -p /usage`, `codex app-server`, `agy -p /quota`) when stale or on `⌘R`. |
| **Click or press Return to copy** | Clicking any row (or pressing `⌘C` for the top pick) copies that seat's launch command to the clipboard. |
| **Keyboard** | `↑` / `↓` move between seats, `Return` copies the focused seat, `⌘C` copies the best seat, `⌘R` refreshes live, `Esc` closes. |

## Policy config (optional)

Headroom works with zero configuration. To add reserve floors, weights, drain-before rules, or vendor preferences, create `~/.config/headroom/config.json` (or click **Settings → Policy Config…**):

```json
{
  "dailyPacePct": 14,
  "floorPct": 5,
  "staleAfterSeconds": 600,
  "vendorBonus": {
    "antigravity": 15
  },
  "seats": {
    "claude": {
      "subtitle": "Personal",
      "deferWhileUsable": "claude-pro"
    },
    "claude-team": {
      "subtitle": "Team · 80% res",
      "weight": 0.5,
      "weeklyReservePct": 80
    }
  }
}
```

- `weeklyReservePct`: keeps at least that much of a seat's 7-day window open (useful for shared team accounts) and scores only the spendable slice above it.
- `deferWhileUsable`: holds a seat back while another seat still has headroom.
- `weight`: scales a seat's score (e.g. `0.5` for a shared plan).
- `vendorBonus`: adds a preference offset to unthrottled primary seats of a vendor.

## Build from source

Requires macOS 14+ and Xcode 16+ (Swift 6).

```bash
swift test                                        # unit tests for parsers, scorer, and panel model
scripts/install.sh                                # build, sign, and install to ~/Applications/Headroom.app
Headroom.app/Contents/MacOS/Headroom --demo --open-panel   # fake multi-account data for previews
scripts/release.sh 0.1.0                          # universal build, Developer ID signing, notarized zip
```

## License

MIT
