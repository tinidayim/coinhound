-- The price math: snapshots, sales estimates, usual price, deals, list price.
local T = ...
local expect = T.expect
local E = T.boot()
local ns = E.ns
local D = 86400

-- rounding
expect(ns.Undercut(12345) == 12300 and ns.Undercut(12300) == 12200 and ns.Undercut(100) == 0, "undercut stays below and ends in 00 copper")
expect(ns.Silver(12399) == 12300 and ns.SilverUp(12301) == 12400 and ns.SilverUp(12300) == 12300, "silver rounding")

-- snapshot: cheapest 15% of units
expect(ns.Snapshot({ { 100, 1 }, { 10000, 99 } }, 100) == math.floor((100 + 14 * 10000) / 15), "one cheap troll listing barely moves the price")
expect(ns.Snapshot({ { 500, 1 } }, 1) == 500, "a single listing is its own price")

-- sales estimate across scans
do
  local items, t0 = {}, 20000 * D + 3600
  ns.Ingest(items, { [1] = { [10000] = 20, [12000] = 30, [20000] = 50 } }, t0)
  local it = items[1]
  expect(it.q == 100 and it.m == 10000 and it.f == t0, "first scan stores price, count and first seen")
  expect(it.mk == 10000 and it.rt == 0, "the first scan already gives a usual price, but no sales yet")
  ns.Ingest(items, { [1] = { [12000] = 25, [20000] = 10, [9000] = 5 } }, t0 + D)
  expect(it.d[20001].s == 25, "only cheap listings that vanished count as sold, got " .. it.d[20001].s)
  expect(it.h[math.floor((t0 + D) / 3600)] == 25, "sales land in the hour of the scan")
  expect(it.mk ~= nil and it.rt > 0, "two days give a usual price and a sales rate")
  -- we buy 5 of the 90s ones: not other people's sales
  ns.Consume(it, 5)
  ns.Ingest(items, { [1] = { [12000] = 25, [20000] = 10 } }, t0 + D + 1800)
  expect(it.d[20001].s == 25, "own purchases are not counted as sales, got " .. it.d[20001].s)
  -- the price stays the same: nothing sold
  ns.Ingest(items, { [1] = { [12000] = 25, [20000] = 10 } }, t0 + D + 2400)
  expect(it.d[20001].s == 25, "same listings, no sales")
  -- more listings appear: not negative sales
  ns.Ingest(items, { [1] = { [12000] = 80, [20000] = 10 } }, t0 + D + 3000)
  expect(it.d[20001].s == 25, "new listings never count as negative sales")
  -- sold out entirely
  ns.Ingest(items, {}, t0 + D + 3600)
  expect(it.q == 0 and it.pts == nil and it.d[20001].s == 105, "sold out counts the cheap ones, got " .. it.d[20001].s)
  -- scans three days apart say nothing about sales
  ns.Ingest(items, { [1] = { [12000] = 10 } }, t0 + 2 * D)
  ns.Ingest(items, {}, t0 + 5 * D)
  expect((it.d[20005] and it.d[20005].s or 0) == 0, "a long gap between scans adds no sales")
  -- history older than 14 days is dropped, and an item with no history left goes away
  ns.Ingest(items, { [4] = { [100] = 1 } }, t0 + 20 * D)
  expect(items[1] == nil, "an item gone for 14 days is forgotten")
end

-- time zones: days follow the player's clock
do
  local saved = ns.TZ
  ns.TZ = -5 * 3600                                    -- New York
  local midnightUTC = 20000 * D
  expect(ns.Day(midnightUTC) == 19999, "00:00 UTC is still the day before in New York")
  expect(ns.Day(midnightUTC + 5 * 3600) == 20000, "05:00 UTC is midnight in New York")
  expect(ns.DayStart(20000) == midnightUTC + 5 * 3600, "a day starts at local midnight")
  ns.TZ = 3 * 3600                                     -- Istanbul
  expect(ns.Day(midnightUTC - 3 * 3600) == 20000 and ns.Day(midnightUTC - 3 * 3600 - 1) == 19999, "Istanbul midnight is 21:00 UTC")
  ns.TZ = saved
end

-- usual price: median of daily prices, from the first day on
do
  local it = { d = { [100] = { m = 1000, n = 1, s = 0 } } }
  expect(ns.Market(it, 100 * D) == 1000, "one day is its own usual price")
  it.d[101] = { m = 3000, n = 1, s = 0 }
  it.d[102] = { m = 99999, n = 1, s = 0 }
  expect(ns.Market(it, 102 * D) == 3000, "median ignores one crazy day")
  it.d[103] = { m = 2000, n = 1, s = 0 }
  expect(ns.Market(it, 103 * D) == 2500, "even number of days: middle two averaged")
  expect(ns.Market(it, 120 * D) == nil, "days older than a week do not count")
  it.d[104] = { m = 5000, n = 0, s = 3 }               -- a day with sales but no scan of its own
  expect(ns.Market(it, 104 * D) == 2500, "days without a price do not count")
end

-- sales rate
do
  local now = 200 * D + 12 * 3600
  local it = { f = now - 3 * D, d = { [200] = { m = 1, n = 1, s = 30 }, [199] = { m = 1, n = 1, s = 30 }, [198] = { m = 1, n = 1, s = 30 } } }
  expect(math.abs(ns.Rate(it, now) - 30) < 0.01, "90 sold in 3 days is 30 a day, got " .. ns.Rate(it, now))
  it.f = now - 3600
  expect(ns.Rate(it, now) == 90, "less than a day of data divides by one day, never less")
  it.d[150] = { m = 1, n = 1, s = 9999 }
  expect(ns.Rate(it, now) == 90, "sales older than a week do not count")
end

-- deals
local cfg = { minProfit = 10000, margin = 0.2, days = 2, sort = "profit" }
local function item(pts, q, market, rate)
  return { pts = pts, q = q, mk = market, rt = rate, d = {}, h = {} }
end
do
  local it = item({ { 10000, 10 }, { 29000, 40 } }, 50, 30000, 30)
  local d = ns.Flip(it, cfg, 1e9)
  expect(d and d.units == 10 and d.sell == 28900 and d.cost == 100000 and d.maxUnit == 10000, "buy the cheap ones, list under the next seller")
  expect(d and d.profit == math.floor(10 * 28900 * 0.95 - 100000), "profit counts the 5% cut")
  expect(d and math.abs(d.roi - d.profit / d.cost) < 1e-9, "margin is profit over cost")
  expect(ns.Flip(it, cfg, 99999) == nil, "never more than you can spend")
  expect(ns.Flip(item({ { 10000, 10 }, { 29000, 40 } }, 50, 30000, 0.4), cfg, 1e9) == nil, "slow sellers are skipped")
  -- only 3 (or 5) may be bought, so the rest of the 1g listing stays and would undercut us
  expect(ns.Flip(item({ { 10000, 10 }, { 29000, 40 } }, 50, 30000, 1.5), cfg, 1e9) == nil, "a part-bought cheap listing stays as a rival")
  expect(ns.Flip(item({ { 10000, 10 }, { 29000, 40 } }, 50, 30000, 2.6), { minProfit = 0, margin = 0.2, days = 2 }, 1e9) == nil,
    "a part-bought cheap listing stays as a rival, even with no minimum profit")
  expect(ns.Flip(item({ { 27000, 10 }, { 28000, 40 } }, 50, 30000, 30), cfg, 1e9) == nil, "a thin margin is not a deal")
  local two = ns.Flip(item({ { 10000, 5 }, { 10500, 5 }, { 30000, 40 } }, 50, 30000, 30), cfg, 1e9)
  expect(two and two.units == 10 and two.sell == 29900, "buys through cheap rivals to reach the real price")
  expect(ns.Flip(item({ { 10000, 5 } }, 50, 30000, 30), cfg, 1e9) == nil, "an unknown next seller is never guessed")
  expect(ns.Flip(item({ { 10000, 5 } }, 5, 30000, 30), cfg, 1e9) ~= nil, "nobody left after us: list at the usual price")
  expect(ns.Flip(item({ { 10000, 5 }, { 29000, 1 } }, 6, nil, 30), cfg, 1e9) == nil, "no usual price, no deal")
  local exp = ns.Flip(item({ { 10000, 5 }, { 99999, 1 } }, 6, 30000, 30), cfg, 1e9)
  expect(exp and exp.sell == 30000, "never list above the usual price, even if the next seller is far above")
  local higherCost = ns.Flip(item({ { 10000, 1 }, { 15000, 9 }, { 40000, 9 } }, 19, 30000, 30), { minProfit = 0, margin = 0.2, days = 2 }, 1e9)
  expect(higherCost and higherCost.units == 10 and higherCost.sell == 30000, "picks the size with the most profit")

  -- after buying, the deal is gone
  ns.Consume(it, 10)
  expect(ns.Flip(it, cfg, 1e9) == nil and it.q == 40 and it.pts[1][1] == 29000, "bought listings drop the deal")
  ns.Consume(it, 1000)
  expect(#it.pts == 0 and it.q == 0, "consuming more than listed empties it safely")
end

-- deal list: ignore and sorting
do
  local items = {
    [1] = item({ { 10000, 10 }, { 29000, 40 } }, 50, 30000, 30),    -- big profit
    [4] = item({ { 100, 50 }, { 900, 40 } }, 90, 1000, 200),        -- huge margin, fast
    [5] = item({ { 50000, 2 }, { 99000, 1 } }, 3, 100000, 2),       -- slow
  }
  local function ids(list) local o = {} for _, d in ipairs(list) do o[#o + 1] = d.id end return table.concat(o, ",") end
  local c = { minProfit = 100, margin = 0.2, days = 2, sort = "profit" }
  expect(ids(ns.Deals(items, c, 1e9)) == "1,5,4", "sorted by profit: " .. ids(ns.Deals(items, c, 1e9)))
  c.sort = "roi"
  expect(ids(ns.Deals(items, c, 1e9)):sub(1, 1) == "4", "sorted by margin: " .. ids(ns.Deals(items, c, 1e9)))
  c.sort = "speed"
  expect(ids(ns.Deals(items, c, 1e9)) == "4,1,5", "sorted by speed: " .. ids(ns.Deals(items, c, 1e9)))
  expect(ids(ns.Deals(items, c, 1e9, 100, { [4] = true })) == "1,5", "ignored items are skipped")
  expect(#ns.Deals(items, c, 1e9, 1) == 1, "the list is cut at the limit")
end

-- list price
expect(ns.ListPrice(30000, nil, 10000) == 30000, "no rival: planned price")
expect(ns.ListPrice(30000, 25050, 10000) == 25000, "cheaper rival: just under it")
expect(ns.ListPrice(30000, 30000, 10000) == 29900, "same price rival: one silver under")
expect(ns.ListPrice(30000, 40000, 10000) == 30000, "pricier rival: still the planned price")
expect(ns.ListPrice(30050, nil, 10000) == 30000, "plan rounded down to silver")
local held, least = ns.ListPrice(30000, 10000, 10000)
expect(held == nil and least == 10600, "below what we paid plus the cut: hold")
expect(ns.ListPrice(50, nil, 10) == nil, "never list below 1 silver")
