# Coinhound

An auction house flipping addon for World of Warcraft: Forever. Coinhound scans the auction house, learns what every item usually sells for and how fast it sells, and shows you what is listed too cheap right now. One button buys it, and a second click lists it again at a profit.

## What you get

| Part | What it does |
| --- | --- |
| **Scan** | Reads the whole auction house in one go. The game allows this once every 15 minutes. |
| **Deals** | Items listed under their usual price that sell fast enough. For each one: how many to buy, up to which price, what to list them at, and the profit after the auction house's 5% cut. |
| **Buy / Buy & List** | **Buy** buys the deal. **Buy & List** buys it and puts it on your Flips list with its planned price. |
| **Flips** | Your bought items waiting to be listed. At the mailbox, one button takes them out. At the auction house, **List** checks the current lowest price and lists just under it. |
| **Sales chart** | How many of an item sold in each hour of the last 24 hours, or each day of the last 7 days. |
| **Tooltip** | The usual price and sales per day on every item Coinhound knows. |

## How a deal is chosen

- **Usual price:** each scan takes the average price of the cheapest 15% of an item's units. The usual price is the median of those daily prices over the last 7 days. It needs two different days, so one odd scan cannot fool it.
- **Sales:** listings that were cheap at the last scan and are gone now were most likely bought. Pricier listings that vanish were probably cancelled, so they do not count, and neither do your own purchases. The sales numbers are estimates from your own scans. More scans give better numbers.
- **Buy:** Coinhound buys the cheapest listings and plans to list just under the next seller who is left, never above the usual price. Every unit must make at least 20% on what you pay, the deal must make at least 1 gold, and it never buys more than sold in 2 days or more than your gold.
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
| `/coinhound chart [item]` | Shift-click an item into the command to see its sales chart. |

## Install

Download the latest `Coinhound-vX.Y.Z-forever.zip` from the **Releases** page and copy the `Coinhound` folder into:

- Windows: `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`
- macOS: `/Applications/World of Warcraft/_forever_/Interface/AddOns/`

## Development

```bash
lua tests/smoke.lua   # the addon, against a fake auction house
```

To release, update `CHANGELOG.md`, then push a tag: `git tag v0.1.0 && git push origin v0.1.0`. GitHub Actions builds the zip. If `CF_API_KEY` is set and `## X-Curse-Project-ID` is in the TOC, it also uploads to CurseForge.

## Not yet checked in game

This version has not been run in the game yet. It uses the modern auction house API (`C_AuctionHouse`) that the Forever client has. On the first evening, check:

- **Commodities in the full scan:** whether the full scan includes stackable goods such as cloth and herbs. If they never show up in Deals, open an issue.
- **Purchase events:** buying a single auction waits for `AUCTION_HOUSE_PURCHASE_COMPLETED`. If the confirm window says "No answer" after a purchase that worked, open an issue.
- **Interface number:** `## Interface: 16001`, the same as Ravenwatch. If the addon list shows it as out of date, tick "Load out of date AddOns".

## License

MIT
