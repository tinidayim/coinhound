# Changelog

## v0.1.0-beta.2

- Faster: the end of a scan (working out prices for every item) is now spread over frames too. On a 300,000 auction house no frame takes more than about 12 ms; before, the last frame took about a quarter of a second.
- Deals and tooltips use prices worked out once per scan, so they are instant.
- Fixed: your own purchases were taken off twice, so the next scan counted too few sales.
- Fixed: days on the chart followed UTC instead of your own clock.
- Fixed: a "price went up" message could turn into a false "no answer" after 20 seconds.
- Fixed: closing the auction house after a scan was read threw the scan away.
- New: Settings tab (minimum profit, minimum margin, days of sales, gold to keep).
- New: sort deals by profit, margin or speed; right-click a deal to ignore that item.
- New: remove a flip from the list; weekly totals on the Flips tab; a progress bar while scanning.
- New: a gold reserve Coinhound never spends (`/coinhound reserve 500`).
- Tests: 187 checks, split into price math, every buy/list/mail path, the window, and speed.

## v0.1.0-beta.1

- First release for WoW: Forever.
- Full auction house scan (once every 15 minutes, the game's limit).
- Deals: what to buy, up to which price, and what to list it at, with the profit after the 5% cut.
- Buy and Buy & List buttons. Every purchase shows the real price before you confirm.
- Flips tab: takes your flips out of the mailbox and lists them just under the cheapest other seller, never at a loss.
- Sales chart per item: last 24 hours by hour, last 7 days by day.
- Usual price and sales per day on every item tooltip.
