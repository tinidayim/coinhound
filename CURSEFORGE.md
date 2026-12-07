# Coinhound

**Sniff out cheap auctions and flip them for profit.** Coinhound scans the auction house, learns what every item usually sells for and how fast it sells, and shows you what is listed too cheap right now.

## What you see

- **Deals:** what to buy, up to which price, what to list it at, and your profit after the 5% auction house cut.
- **Buy and Buy & List:** one click buys the deal. Every purchase shows the real price before you confirm, so a price that moved never surprises you.
- **Flips:** your bought items wait here. At the mailbox, one button takes them out. At the auction house, one click lists each item just under the cheapest other seller, and never below what you paid.
- **Sales chart:** how many of an item sold in each hour of the last day, or each day of the last week.
- **Tooltip:** the usual price and sales per day on every item.
- **Settings:** minimum profit, minimum margin, days of sales to buy at most, and gold to always keep. Sort deals by profit, margin or speed, and right-click to ignore an item.
- **Smooth:** the scan is read a slice at a time, so the game never stutters, even on a 300,000 auction house.

## Safe by design

- Only buys items that sold well in the last days, never more than about two days of sales, and never more than your gold.
- Every unit must make at least 20% (you can change this), and every deal at least 1 gold.
- Leaves out weapons, armor and battle pets, where one item ID can mean very different prices.
- Holds an item instead of listing it at a loss.

## Good to know

- Prices and sales are learned from your own scans. Deals appear once Coinhound has seen the auction house on two different days.
- Blizzard allows one purchase or listing per mouse click, and bought items arrive in your mailbox. Coinhound never buys or lists on its own.
- Commands: `/coinhound`, `/coinhound minprofit 5`, `/coinhound margin 30`, `/coinhound days 1`.
