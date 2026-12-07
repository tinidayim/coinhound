# Coinhound – notes for Claude

Coinhound is an auction house flipping addon for **World of Warcraft: Forever**. It scans the auction house, learns usual prices and sales speed, shows deals, buys them with one click per purchase and lists them again at a profit. Private repo: `tinidayim/coinhound`. The sister addon is Ravenwatch (`tinidayim/ravenwatch`).

**Talk to the user in Turkish.** Everything in the repo is English: code, comments, UI text, README, commits.

## On a new computer

When the user gives this repo's GitHub link on a new computer, do these steps in order. Ask before any step that needs their password or browser login.

1. **Tools**
   ```bash
   brew install git gh lua
   ```
   On Windows: `winget install Git.Git GitHub.cli DEVCOM.Lua`. The tests need Lua 5.4 (`lua -v`).

2. **GitHub login and clone.** The user runs `gh auth login` themselves. Then:
   ```bash
   gh repo clone tinidayim/coinhound ~/coinhound
   ```
   Also clone `tinidayim/ravenwatch` to `~/ravenwatch` if the user wants it.

3. **Claude Code plugins.** These were installed on the old computer:
   ```bash
   claude plugin marketplace add anthropics/claude-plugins-official
   claude plugin marketplace add DietrichGebert/ponytail
   claude plugin marketplace add google/elephant-goldfish-model
   claude plugin install claude-code-setup@claude-plugins-official
   claude plugin install ponytail@ponytail
   claude plugin install egm@egm
   ```

   | Plugin | What it gives |
   | --- | --- |
   | `claude-code-setup` | Recommends hooks, skills and MCP servers for a repo |
   | `ponytail` | `/ponytail` (smallest change), `/ponytail-review`, `/ponytail-audit`, `/ponytail-debt` |
   | `egm` | Document review agents (structure, style, design, readiness) |
   | `unslop` | Removes "AI-sounding" text. It comes from the claude.ai plugin directory: in the Claude desktop app, open the plugin browser, search **unslop** and add it |

   Not plugins, but used on the old computer:
   - **agent-reach** skill: a folder in `~/.claude/skills/agent-reach`. Copy that folder from the old computer.
   - **PixelLab** MCP server (pixel art): `claude mcp add --transport http pixellab https://api.pixellab.ai/mcp --header "Authorization: Bearer <key>"`. The user types the key in. Never write it into a file in this repo.
   - **Godot** MCP server: set it up the same way it was on the old computer, if the user needs it.

   Restart Claude Code after installing so the plugins load.

4. **Check that it works:**
   ```bash
   cd ~/coinhound && lua tests/run.lua
   ```
   Every check must pass before any change.

5. **Install in the game** (only on a computer that has WoW): copy the repo's addon files (`Coinhound.toc`, `*.lua`) into `World of Warcraft/_forever_/Interface/AddOns/Coinhound/`, or use the zip from the latest GitHub release.

## Files

| File | What it holds |
| --- | --- |
| `Coinhound.toc` | `## Interface: 16001`, SavedVariables `CoinhoundDB`, load order `Price.lua`, `Auction.lua`, `UI.lua` |
| `Price.lua` | Pure math, no game calls: snapshot price, estimated sales, usual price, sales rate, chunked ingest, `Flip`, `Deals`, `Consume`, `ListPrice` |
| `Auction.lua` | Game side: saved data, time-sliced scan, buy/list job state machine, mailbox collecting, events, tooltip, slash commands |
| `UI.lua` | Window (ButtonFrameTemplate, 660×600): Deals, Flips and Settings tabs, sales chart, confirm window |
| `tests/harness.lua` | A fake WoW client and fake auction house in plain Lua |
| `tests/*_test.lua` | Price math, every buy/list/mail path, the window, speed at 300,000 auctions |
| `.github/workflows/test.yml` | CI: `luac5.4 -p` on every file, then `lua5.4 tests/run.lua` |
| `.github/workflows/release.yml` | On a `v*` tag: BigWigs packager builds `Coinhound-vX-forever.zip` into a GitHub release |

## How it works (keep these rules)

- **WoW Forever** is the modern client (Midnight 12.x API, `C_AuctionHouse`). The AddOns folder is `_forever_`.
- **Scan:** `C_AuctionHouse.ReplicateItems()`, allowed once per 15 minutes per account. It is read in slices of at most 12 ms per frame (`FRAME_BUDGET`). Then ingest runs in chunks (`IngestStep`). No frame may freeze the game. The server answers after 15–85 s and rows keep arriving after the first `REPLICATE_ITEM_LIST_UPDATE`, so rows are read only once their count holds still for 5 s (`STABLE`), within 2 minutes (`WAIT_SCAN`). Rows with no auctions in them (the server's answer while its limit runs) are never saved. A full scan by another addon (Auctionator's Full Scan) is read the same way, and a silent server means the last scan in the client is read, never the same row count twice (`store.scanN`). Auctionator's quick scan leaves no rows to read.
- **Usual price:** each scan stores the average of the cheapest 15% of units. The usual price is the median of the daily values over 7 days, from the first day on (the user removed the old two-day rule). Deals start at the second scan, since sales are only seen between two scans (`ns.Learning`). Days follow the player's local time (`ns.TZ`).
- **Sales** are estimated: cheap listings (≤1.3× the last snapshot) that vanished between two scans at most 2 days apart. The player's own purchases are removed with `Consume`, never twice.
- **Deal:** buy the cheapest units. Sell at min(usual price, undercut of the next seller), rounded to silver. Defaults: margin 20%, minimum profit 1g, at most 2 days of sales, never more than gold minus the reserve. Weapons, armor and battle pets (classes 2, 4, 17) are left out.
- **Blizzard limits:** one hardware click per purchase and per listing. Coinhound never buys or lists by itself. Bought items go to the mailbox, so "Buy & List" means: buy, take from the mailbox, then List on the Flips tab. List prices end in 00 copper.
- **Commodity buy:** search the item first (`SendSearchQuery`, then `COMMODITY_SEARCH_RESULTS_UPDATED`), then `StartCommoditiesPurchase` for the units still listed at ≤ `deal.maxUnit` (`job.units`). Without that search the server sends no quote. Auctionator and the game's own window work the same way.
- **Never sell at a loss:** `ListPrice` returns nil (hold) below cost / 0.95.
- **Jobs** use a watchdog (20 s). While a click is on its way (`ns.Busy`), it cannot be cancelled.
- **Saved data:** `VERSION` in `Auction.lua`. Change it only when the layout changes. Older data is then dropped at login.

## Working rules

- Run `lua tests/run.lua` after every change. Add a test for every bug fix and every new path.
- Keep `Price.lua` free of game calls so it stays testable.
- The perf test sets limits: slowest scan frame < 40 ms, finding deals < 60 ms, tooltip < 20 µs. Do not make them looser to pass.
- Commit and push only when the user asks. End commit messages with the attribution line the session gives.
- **Release:** update `CHANGELOG.md`, commit, then `git tag vX.Y.Z && git push origin vX.Y.Z`. Tags with `alpha` or `beta` become pre-releases. CurseForge upload needs `CF_API_KEY` and `## X-Curse-Project-ID`, and neither is set up yet.
- Do not change the repo's visibility (private) without the user's clear yes.

## Status

- Latest release: **v0.1.0-beta.2**. 187 test checks pass locally and in CI.
- **Not yet run in the game.** Still to check in game:
  - whether the full scan includes commodities (cloth, herbs)
  - whether `AUCTION_HOUSE_PURCHASE_COMPLETED` arrives after buying a single auction
  - whether `## Interface: 16001` matches the client (`/dump select(4, GetBuildInfo())`)
- Open questions for the user: CurseForge project ID and API key.
