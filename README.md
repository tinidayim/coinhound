# Coinhound

An auction house flipping addon for World of Warcraft: Forever. Coinhound scans the auction house, learns what every item usually sells for and how fast it sells, and shows you what is listed too cheap right now. One button buys it, and a second click lists it again at a profit.

## What you get

| Part | What it does |
| --- | --- |
| **Scan** | Reads the whole auction house in one go. The game allows this once every 15 minutes. |
| **Deals** | Items listed under their usual price that sell fast enough. For each one: how many to buy, up to which price, what to list them at, and the profit after the auction house's 5% cut. Sort by profit, margin or speed. Right-click a deal to ignore that item. |
| **Buy / Buy & List** | **Buy** buys the deal. **Buy & List** buys it and puts it on your Flips list with its planned price. |
| **Flips** | Your bought items waiting to be listed. At the mailbox, one button takes them out. At the auction house, **List** checks the current lowest price and lists just under it. The X removes a flip you sold by hand. At the bottom: what you bought and listed in the last 7 days, and the profit when it all sells. |
| **Settings** | Minimum profit, minimum margin, how many days of sales to buy at most, and gold Coinhound must never spend. |
| **Sales chart** | How many of an item sold in each hour of the last 24 hours, or each day of the last 7 days. |
| **Tooltip** | The usual price and sales per day on every item Coinhound knows. |

## How a deal is chosen

- **Usual price:** each scan takes the average price of the cheapest 15% of an item's units. The usual price is the median of those daily prices over the last 7 days. It needs two different days, so one odd scan cannot fool it.
- **Sales:** listings that were cheap at the last scan and are gone now were most likely bought. Pricier listings that vanish were probably cancelled, so they do not count, and neither do your own purchases. The sales numbers are estimates from your own scans. More scans give better numbers.
- **Buy:** Coinhound buys the cheapest listings and plans to list just under the next seller who is left, never above the usual price. Every unit must make at least 20% on what you pay, the deal must make at least 1 gold, and it never buys more than sold in 2 days or more than the gold you allow it to spend.
- **Before you pay:** commodities show the real total from the auction house before you confirm. If the price went up and no longer makes a profit, there is no Confirm button. Single auctions are looked up again, and only the ones still cheap enough are offered.
- **List:** before listing, Coinhound looks at the price again. If someone is cheaper, it goes just under them. If that would sell below what you paid plus the cut, it holds instead of selling at a loss.
- **Left out:** weapons, armor and battle pets. Every copy of those can differ, so one item ID does not mean one price.

## What Blizzard allows

- **One click per purchase and per listing.** The game only lets an addon buy or list from a mouse click. Coinhound never buys or lists on its own.
- **Bought items go to your mailbox.** That is why "Buy & List" is two steps: buy at the auction house, take the items from the mailbox, then list them from the Flips tab.
- **Prices end in 00 copper.** The game only takes gold and silver for listings, so Coinhound undercuts by at least 1 silver.

## Commands

| Command | What it does |
| --- | --- |
| `/coinhound` or `/chound` | Opens or closes the window. It also opens by itself next to the auction house. |
| `/coinhound minprofit 5` | Only show deals that make at least 5 gold. You can also set this at the top of the window. |
| `/coinhound margin 30` | Every unit must make at least 30% on what you pay (default 20). |
| `/coinhound days 1` | Buy at most what sells in 1 day (default 2). |
| `/coinhound reserve 500` | Never spend below 500 gold. |
| `/coinhound chart [item]` | Shift-click an item into the command to see its sales chart. |

## Install

Download the latest `Coinhound-vX.Y.Z-forever.zip` from the **Releases** page and copy the `Coinhound` folder into:

- Windows: `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`
- macOS: `/Applications/World of Warcraft/_forever_/Interface/AddOns/`

## Speed

A full scan is read a slice at a time: at most about 12 ms of work per frame, so the game never stutters. Measured in the tests on a busy auction house (300,000 auctions, 25,000 items): the whole scan takes about a quarter of a second spread over about 20 frames, finding deals takes 4 ms, and the tooltip line takes about one microsecond. WoW's Lua is slower than the test machine's, so in game a scan takes more frames, but each frame stays short.

## Development

```bash
lua tests/run.lua   # every test: price math, every buy/list/mail path, the window, and speed
```

The tests run the addon against a fake WoW client and a fake auction house (`tests/harness.lua`). They cover the price math, scanning (big, empty, cut off, no answer), every way a purchase or listing can go (fair price, price went up, nothing left, failed, no answer, auction house closed, double clicks), the mailbox, the window, and the speed of a 300,000 auction scan.

To release, update `CHANGELOG.md`, then push a tag: `git tag v0.1.0 && git push origin v0.1.0`. GitHub Actions builds the zip. If `CF_API_KEY` is set and `## X-Curse-Project-ID` is in the TOC, it also uploads to CurseForge.

## Not yet checked in game

This version has not been run in the game yet. It uses the modern auction house API (`C_AuctionHouse`) that the Forever client has. On the first evening, check:

- **Commodities in the full scan:** whether the full scan includes stackable goods such as cloth and herbs. If they never show up in Deals, open an issue.
- **Purchase events:** buying a single auction waits for `AUCTION_HOUSE_PURCHASE_COMPLETED`. If the confirm window says "No answer" after a purchase that worked, open an issue.
- **Interface number:** `## Interface: 16001`, the same as Ravenwatch. If the addon list shows it as out of date, tick "Load out of date AddOns".

## License

MIT
