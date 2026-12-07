-- Every path through scanning, buying, listing and the mailbox, against the fake auction house.
local T = ...
local expect = T.expect

-- A game two days in, with a fresh scan that has a cheap cloth and a cheap recipe.
-- The scans fall on three days (23:33, 23:33, 00:33). Cloth usually ~3g04s, recipe ~50g.
-- Cloth deal: buy 10 at 1g, list at 2g99s. Recipe deal: buy 1 at 20g, list at 50g.
local function ready(opts)
  local E = T.boot(opts)
  T.history(E)
  E.market({ { 1, 10, 10000 }, { 1, 10, 30000 }, { 1, 150, 31000 }, { 2, 1, 200000 }, { 2, 1, 520000 }, { 2, 1, 530000 } })
  E.scan()
  local by = {}
  for _, d in ipairs(E.ns.deals) do by[d.id] = d end
  return E, by
end

-- Scanning -------------------------------------------------------------------------------

do
  local E = T.boot()
  E.ns.Scan()
  expect(E.count("ReplicateItems") == 0, "no scan while the auction house is closed")
  E.fire("AUCTION_HOUSE_SHOW")
  E.ns.Scan()
  E.ns.Scan()
  expect(E.count("ReplicateItems") == 1, "a second click while scanning does nothing")
  E.seconds(119)
  expect(E.ns.ScanWaiting(), "still waiting after 119 s: the server can take 85 s to answer")
  E.second()
  expect(E.said():find("did not send") and not E.ns.Scanning() and E.ns.CanScan(), "no answer in 2 minutes: gives up and allows a new scan")
end

do
  local E = T.boot()
  E.fire("AUCTION_HOUSE_SHOW")
  E.ns.Scan()
  E.fire("REPLICATE_ITEM_LIST_UPDATE")          -- the event comes, but no rows yet
  E.seconds(10)
  expect(E.ns.ScanWaiting() and E.store().scanT == nil, "an empty answer is no answer yet: still waiting")
  E.seconds(110)
  expect(E.said():find("did not send") and E.store().scanT == nil, "an empty scan is never saved (it would look like everything sold)")
end

do
  local E = T.boot()
  E.fire("AUCTION_HOUSE_SHOW")
  E.ns.Scan()
  E.list(1, 10, 30000)
  E.fire("REPLICATE_ITEM_LIST_UPDATE")          -- the first rows...
  E.seconds(2)
  E.list(2, 1, 500000)                          -- ...more keep arriving
  E.seconds(4)
  expect(E.ns.ScanWaiting(), "waits while the row count still grows")
  E.seconds(2)
  E.run(0)
  expect(E.store().scanT and E.store().items[1] and E.store().items[2] and E.store().scanN == 2, "reads once the rows hold still, all of them")
end

do
  local E = T.boot()
  E.fire("AUCTION_HOUSE_SHOW")
  E.list(nil, 1, 100)
  E.list(nil, 1, 100)                           -- rows without auctions in them
  E.scan()
  expect(E.said():find("without any auctions") and E.store().scanT == nil and E.ns.CanScan(), "rows with no auctions are not saved: " .. E.said())
end

do
  local E = T.boot()
  E.fire("AUCTION_HOUSE_SHOW")
  E.market({ { 1, 10, 30000 }, { 2, 1, 500000 } })   -- another addon's scan, still in the client
  E.ns.Scan()                                         -- the server stays silent: account limit
  E.seconds(120)
  E.run(0)
  expect(E.store().scanT and E.store().items[1] and E.said():find("Scanned 2 auctions"), "no answer, but a scan is in the client: it is read")
  E.now = E.now + 900
  E.ns.Scan()
  E.seconds(120)
  expect(E.said():find("did not send"), "the same scan is not read twice: " .. E.said())
end

-- A full scan made by another addon (Auctionator) -----------------------------------------------

do
  local E = T.boot()
  E.fire("AUCTION_HOUSE_SHOW")
  E.list(1, 10, 30000)
  E.fire("REPLICATE_ITEM_LIST_UPDATE")
  E.seconds(2)
  E.list(2, 1, 500000)
  E.fire("REPLICATE_ITEM_LIST_UPDATE")          -- rows still arriving
  E.seconds(4)
  expect(E.store().scanT == nil, "waits until the other addon's rows hold still")
  E.seconds(2)
  E.run(0)
  expect(E.store().scanT and E.store().items[1] and E.store().items[2], "then reads the other addon's scan")
  expect(E.ns.ScanWait() == 900 and not E.ns.CanScan(), "and knows the account's 15 minute limit is used up")
  local printed = #E.printed
  for _ = 1, 50 do E.fire("REPLICATE_ITEM_LIST_UPDATE") end   -- item data loading after reading
  E.seconds(10)
  expect(#E.printed == printed and #E.timers == 0, "the same scan is not read again, and nothing keeps polling")
end

do
  local E = T.boot()
  E.market({ { 1, 10, 30000 } })
  E.fire("REPLICATE_ITEM_LIST_UPDATE")          -- auction house closed
  E.seconds(10)
  expect(E.store().scanT == nil, "nothing is read while the auction house is closed")
end

do
  local E = T.boot()
  E.fire("AUCTION_HOUSE_SHOW")
  for i = 1, 5000 do E.list(1, 1, 30000 + i) end
  E.list(1, 5, 100, "Me")                       -- my own auction
  E.list(1, 5, 0)                               -- bid only, no buyout
  E.list(3, 1, 50000)                           -- a sword
  E.list(999, 1, 50000)                         -- an item the game does not know
  E.ns.Scan()
  E.answer()
  local p = E.ns.Scanning()
  expect(p and p > 0 and p < 1, "a big scan is split over several frames, got " .. tostring(p))
  E.run(0)
  local it = E.store().items[1]
  expect(it and it.q == 5000 and it.pts[1][1] == 30001, "every cloth counted, mine and bid-only left out")
  expect(E.store().items[3] == nil and E.store().items[999] == nil, "swords and unknown items left out")
  expect(E.said():find("Prices are being learned"), "first day says it is learning: " .. E.said())
  expect(not E.ns.CanScan() and E.ns.ScanWait() == 900, "15 minutes until the next scan")
  E.now = E.now + 900
  expect(E.ns.CanScan(), "after 15 minutes a new scan is allowed")
end

do
  local E = T.boot()
  E.fire("AUCTION_HOUSE_SHOW")
  for i = 1, 5000 do E.list(1, 1, 30000) end
  E.ns.Scan()
  E.answer()
  E.fire("AUCTION_HOUSE_CLOSED")
  E.run(0)
  expect(E.said():find("Scan stopped") and E.store().scanT == nil, "closing the auction house mid-scan saves nothing")
  E.fire("AUCTION_HOUSE_SHOW")
  expect(E.ns.CanScan(), "a stopped scan does not start the 15 minute wait")
  E.list(1, 1, 30000)                           -- a new scan has a different row count
  E.scan()
  expect(E.store().items[1].q == 5001, "the next scan works")
end

do
  for id = 1000, 3999 do T.ITEMS[id] = T.ITEMS[id] or { name = "Thing " .. id, class = 7, commodity = true } end
  local E = T.boot()
  E.fire("AUCTION_HOUSE_SHOW")
  for id = 1000, 3999 do E.list(id, 1, 5000) end
  E.ns.Scan()
  E.answer()
  expect(E.ns.Scanning() >= 0.8, "all auctions read, prices still being worked out: " .. E.ns.Scanning())
  E.fire("AUCTION_HOUSE_CLOSED")
  E.run(0)
  local n = 0
  for _ in pairs(E.store().items) do n = n + 1 end
  expect(E.store().scanT and n == 3000, "closing the auction house after reading still saves the scan, got " .. n)
end

-- Deals -------------------------------------------------------------------------------------

do
  local E = T.boot()
  E.fire("AUCTION_HOUSE_SHOW")
  E.market({ { 1, 20, 30000 }, { 1, 200, 31000 } })
  E.scan()
  expect(#E.ns.deals == 0 and E.ns.Learning() and E.said():find("from your next scan"), "first scan: prices, but no sales seen yet")
  E.now = E.now + 900
  E.market({ { 1, 10, 10000 }, { 1, 150, 31000 } })  -- 70 cloth sold, a cheap 10 listed
  E.scan()
  local d = E.ns.deals[1]
  expect(not E.ns.Learning() and d and d.id == 1 and d.units == 10 and E.said():find("1 deals found"),
    "second scan on the same day already finds deals: " .. E.said())
end

do
  local E, by = ready()
  local cloth, recipe = by[1], by[2]
  expect(cloth and cloth.units == 10 and cloth.maxUnit == 10000 and cloth.sell == 29900, "cloth deal: buy 10 at 1g, list under the 3g seller")
  expect(recipe and recipe.units == 1 and recipe.maxUnit == 200000 and recipe.sell == 500000, "recipe deal: buy 1 at 20g, list at the usual 50g")
  E.now = E.now + 3601
  E.ns.UpdateDeals()
  expect(#E.ns.deals == 0, "a scan older than an hour shows no deals")
end

do
  local E, by = ready({ gold = 150000 })
  expect(by[1] and not by[2], "only deals you can pay for")
  E.ns.SetCfg("reserve", 60000)
  expect(#E.ns.deals == 0, "the gold reserve is never spent")
  E.ns.SetCfg("reserve", 0)
  E.gold = 5000 * 10000
  E.fire("PLAYER_MONEY")
  expect(#E.ns.deals == 2, "more gold, more deals")
  E.ns.Ignore(1)
  expect(#E.ns.deals == 1 and E.ns.deals[1].id == 2, "an ignored item leaves the list")
  E.ns.ClearIgnore()
  expect(#E.ns.deals == 2, "clearing the ignore list brings it back")
  E.ns.SetCfg("minProfit", 200000)
  expect(#E.ns.deals == 1 and E.ns.deals[1].id == 2, "minimum profit filters small deals")
end

-- Buying a commodity ------------------------------------------------------------------------------

-- The commodity search answers with what is listed now (cheapest first).
local function quote(E, rows)
  E.ah.search = rows or { { unitPrice = 10000, quantity = 10 }, { unitPrice = 30000, quantity = 10 }, { unitPrice = 31000, quantity = 150 } }
  E.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
end

do
  local E, by = ready()
  local ns, DB = E.ns, E.DB
  ns.Buy(by[1], true)
  expect(E.call("Search") and E.call("Search")[2] == 1 and E.count("Start") == 0, "searches the commodity before asking to buy it")
  quote(E)
  local c = E.call("Start")
  expect(c and c[2] == 1 and c[3] == 10, "then starts the commodity purchase for 10 cloth")
  ns.Buy(by[2], false)
  expect(E.count("Start") == 1 and E.count("Search") == 1, "one purchase at a time")
  E.fire("COMMODITY_PRICE_UPDATED", 10000, 100000)
  expect(CoinhoundConfirm.accept:IsShown() and ns.job.step == "confirm", "fair price: Confirm is offered")
  CoinhoundConfirm.accept:Click()
  CoinhoundConfirm.accept:Click()
  expect(E.count("Confirm") == 1, "a double click buys once")
  ns.Cancel()
  expect(ns.job, "a purchase on its way cannot be cancelled")
  E.fire("COMMODITY_PURCHASE_SUCCEEDED")
  expect(not ns.job and #DB.queue == 1 and DB.queue[1].n == 10 and DB.queue[1].cost == 100000 and DB.queue[1].sell == 29900, "bought cloth waits on the Flips list")
  expect(DB.log[#DB.log].k == "buy" and DB.log[#DB.log].g == 100000, "the purchase is in the flip log")
  expect(E.said():find("Bought 10 x Silk Cloth") and E.said():find("mailbox"), "says what was bought and where it is")
  for _, d in ipairs(ns.deals) do expect(d.id ~= 1, "the cloth deal is gone after buying") end
  -- the next scan must not count our 10 as other people's sales
  local day = ns.Day(E.now)
  local before = E.store().items[1].d[day].s
  E.now = E.now + 900
  E.market({ { 1, 10, 30000 }, { 1, 150, 31000 } })
  E.scan()
  expect(E.store().items[1].d[day].s == before, "own purchases are not counted as sales")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  quote(E)
  E.fire("COMMODITY_PRICE_UPDATED", 10000, 100000)
  E.ns.Cancel()
  expect(E.call("CancelPurchase") and not E.ns.job and #E.DB.queue == 0, "cancel at the price check buys nothing")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  quote(E)
  E.fire("COMMODITY_PRICE_UPDATED", 40000, 400000)
  expect(E.ns.job.step == "high" and not CoinhoundConfirm.accept:IsShown(), "the price went up: no Confirm")
  expect(CoinhoundConfirm.text:GetText():find("not make a profit"), "says why")
  E.run(30)
  expect(E.ns.job, "waiting on the player is not a timeout")
  E.fire("COMMODITY_PRICE_UPDATED", 10000, 100000)
  expect(E.ns.job.step == "confirm", "the price came back down: Confirm again")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  quote(E)
  E.fire("COMMODITY_PRICE_UNAVAILABLE")
  expect(not E.ns.job and E.said():find("Not enough left"), "nothing left at that price")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  quote(E)
  E.fire("COMMODITY_PRICE_UPDATED", 10000, 100000)
  CoinhoundConfirm.accept:Click()
  E.fire("COMMODITY_PURCHASE_FAILED")
  expect(not E.ns.job and #E.DB.queue == 0 and E.said():find("failed"), "a failed purchase queues nothing")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  quote(E)
  E.fire("COMMODITY_PRICE_UPDATED", 10000, 100000)
  CoinhoundConfirm.accept:Click()
  E.run(30)
  expect(not E.ns.job and E.said():find("No answer") and E.said():find("mailbox"), "no answer after Confirm: stops and says to check the mailbox")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  E.run(30)
  expect(not E.ns.job and E.said():find("Nothing was bought") and E.call("CancelPurchase"), "no search answer: cancels cleanly")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  quote(E)
  E.run(30)
  expect(not E.ns.job and E.said():find("Nothing was bought") and E.call("CancelPurchase"), "no price answer: cancels cleanly")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  quote(E, { { unitPrice = 9000, quantity = 1, containsOwnerItem = true }, { unitPrice = 10000, quantity = 4 }, { unitPrice = 30000, quantity = 10 } })
  local c = E.call("Start")
  expect(c and c[3] == 4, "only 4 left at the deal's price, none of them mine: buys 4")
  E.fire("COMMODITY_PRICE_UPDATED", 10000, 40000)
  CoinhoundConfirm.accept:Click()
  expect(E.call("Confirm")[3] == 4, "confirms the same 4")
  E.fire("COMMODITY_PURCHASE_SUCCEEDED")
  expect(E.DB.queue[1].n == 4 and E.DB.queue[1].cost == 40000, "4 wait on the Flips list")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  quote(E, { { unitPrice = 30000, quantity = 10 } })
  expect(not E.ns.job and E.count("Start") == 0 and E.said():find("Somebody was faster"), "the cheap ones are gone: buys nothing")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  quote(E)
  E.fire("COMMODITY_PRICE_UPDATED", 10000, 100000)
  CoinhoundConfirm.accept:Click()
  E.fire("AUCTION_HOUSE_CLOSED")
  expect(not E.ns.job and E.said():find("closed before it answered"), "closing the auction house mid-purchase warns and cleans up")
end

do
  local E, by = ready()
  E.ns.Buy(by[1], true)
  quote(E)
  E.fire("COMMODITY_PRICE_UPDATED", 10000, 100000)
  E.gold = 50000
  CoinhoundConfirm.accept:Click()
  expect(E.count("Confirm") == 0 and not E.ns.job and E.said():find("Not enough gold"), "gold spent elsewhere meanwhile: does not buy")
end

do
  local E, by = ready()
  E.unloaded = { [1] = true }
  E.ns.Buy(by[1], true)
  expect(not E.ns.job and E.said():find("still loading"), "item data not loaded yet: asks to click again")
  E.unloaded = nil
  E.gold = 50000
  E.ns.Buy(by[1], true)
  expect(not E.ns.job and E.count("Start") == 0 and E.said():find("Not enough gold"), "a deal you can no longer pay is refused")
end

-- Buying single auctions ------------------------------------------------------------------------

do
  local E, by = ready()
  local ns = E.ns
  ns.Buy(by[2], false)
  expect(E.call("Search")[2] == 2, "looks up the recipe's auctions")
  E.ah.search = {
    { auctionID = 77, buyoutAmount = 520000, quantity = 1 },                           -- too pricey
    { auctionID = 78, buyoutAmount = 200000, quantity = 1, containsOwnerItem = true }, -- mine
    { auctionID = 80, buyoutAmount = 1000000, quantity = 5 },                          -- more than we want
    { auctionID = 79, buyoutAmount = 200000, quantity = 1 },
  }
  E.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 1 })
  expect(ns.job.step == "search", "results for another item are ignored")
  E.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2 })
  expect(#ns.job.auctions == 1 and ns.job.auctions[1].auctionID == 79, "picks only the cheap auction that is not mine")
  CoinhoundConfirm.accept:Click()
  local b = E.call("PlaceBid")
  expect(b and b[2] == 79 and b[3] == 200000, "buys auction 79 at its buyout")
  E.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 55)
  expect(ns.job and ns.job.step == "bidding", "another auction's answer is ignored")
  E.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 79)
  E.fire("ITEM_PURCHASED", 2)
  local buys = 0
  for _, e in ipairs(E.DB.log) do if e.k == "buy" then buys = buys + 1 end end
  expect(not ns.job and buys == 1 and #E.DB.queue == 0, "bought once, plain Buy queues no listing")
end

do
  local E, by = ready()
  E.ns.Buy(by[2], true)
  E.ah.search = { { auctionID = 77, buyoutAmount = 520000, quantity = 1 } }
  E.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2 })
  expect(not E.ns.job and E.said():find("gone"), "nothing cheap left: says so")
end

do
  local E = ready()
  local deal = { id = 2, units = 2, maxUnit = 300000, sell = 430000, cost = 400000 }
  E.ns.Buy(deal, true)
  E.ah.search = { { auctionID = 81, buyoutAmount = 200000, quantity = 1 }, { auctionID = 82, buyoutAmount = 210000, quantity = 1 } }
  E.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2 })
  CoinhoundConfirm.accept:Click()
  E.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 81)
  expect(CoinhoundConfirm.text:GetText():find("2 of 2"), "asks for the second auction")
  CoinhoundConfirm.accept:Click()
  E.fire("AUCTION_HOUSE_SHOW_ERROR")
  local q = E.DB.queue[1]
  expect(not E.ns.job and q and q.n == 1 and q.cost == 200000, "one bought, one failed: the one is queued")
end

do
  local E = ready()
  local deal = { id = 2, units = 2, maxUnit = 300000, sell = 430000, cost = 400000 }
  E.ns.Buy(deal, true)
  E.ah.search = { { auctionID = 81, buyoutAmount = 200000, quantity = 1 }, { auctionID = 82, buyoutAmount = 210000, quantity = 1 } }
  E.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2 })
  CoinhoundConfirm.accept:Click()
  E.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 81)
  E.ns.Cancel()
  expect(not E.ns.job and E.DB.queue[1] and E.DB.queue[1].n == 1, "stopping after one keeps the one")
end

do
  local E, by = ready()
  E.ns.Buy(by[2], true)
  E.run(30)
  expect(not E.ns.job and E.said():find("Nothing was bought"), "a search that never answers times out")
end

-- Listing ------------------------------------------------------------------------------------

local function bought(E)
  E.DB.queue[1] = { id = 1, n = 10, cost = 100000, sell = 28500, t = E.now }
  return E.DB.queue[1]
end

do
  local E = ready()
  local e = bought(E)
  E.ns.Post(e)
  expect(not E.ns.job and E.said():find("mailbox"), "cannot list what is still in the mailbox")
  E.bags[1] = 10
  E.ah.search = { { unitPrice = 1000, quantity = 5, containsOwnerItem = true }, { unitPrice = 25005, quantity = 5 }, { unitPrice = 26000, quantity = 9 } }
  E.ns.Post(e)
  E.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 4)
  expect(E.ns.job.step == "search", "results for another item are ignored")
  E.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  expect(E.ns.job.price == 25000, "lists just under the cheapest other seller, got " .. tostring(E.ns.job.price))
  CoinhoundConfirm.accept:Click()
  CoinhoundConfirm.accept:Click()
  local p = E.call("PostCommodity")
  expect(E.count("PostCommodity") == 1 and p[3] == 2 and p[4] == 10 and p[5] == 25000, "posts 10 for 24 hours at 2g50s, once")
  E.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
  expect(#E.DB.queue == 0 and not E.ns.job, "a listed flip leaves the list")
  local spent, listed, profit = E.ns.Week()
  expect(spent == 0 and listed == 250000 and profit == 137500, ("week totals %d %d %d"):format(spent, listed, profit))
end

do
  local E = ready()
  local e = bought(E)
  E.bags[1] = 10
  E.ah.search = { { unitPrice = 1000, quantity = 5, containsOwnerItem = true } }
  E.ns.Post(e)
  E.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  expect(E.ns.job.price == 28500, "only my own listings below: keep the plan")
end

do
  local E = ready()
  local e = bought(E)
  E.bags[1] = 10
  E.ah.search = { { unitPrice = 9000, quantity = 50 } }
  E.ns.Post(e)
  E.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  expect(E.ns.job.step == "hold" and not CoinhoundConfirm.accept:IsShown(), "holds instead of selling at a loss")
  E.ns.Cancel()
  expect(not E.ns.job and #E.DB.queue == 1, "a held flip stays on the list")
end

do
  local E = ready()
  local e = bought(E)
  E.bags[1] = 4
  E.ah.search = {}
  E.ns.Post(e)
  E.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  CoinhoundConfirm.accept:Click()
  E.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
  expect(E.call("PostCommodity")[4] == 4 and e.n == 6 and e.cost == 60000 and #E.DB.queue == 1, "only 4 in bags: lists 4, keeps 6 with their share of the cost")
end

do
  local E = ready()
  E.DB.queue[1] = { id = 2, n = 1, cost = 200000, sell = 430000, t = E.now }
  E.bags[2] = 1
  E.ah.search = { { auctionID = 5, buyoutAmount = 450000, quantity = 1 } }
  E.ns.Post(E.DB.queue[1])
  E.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2 })
  CoinhoundConfirm.accept:Click()
  local p = E.call("PostItem")
  expect(p and p[3] == 2 and p[4] == 1 and p[5] == nil and p[6] == 430000, "single items: no bid, buyout per item")
end

do
  local E = ready()
  local e = bought(E)
  E.bags[1] = 10
  E.ah.search = {}
  E.ah.warn = true
  E.ns.Post(e)
  E.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  CoinhoundConfirm.accept:Click()
  expect(E.ns.job.step == "warn" and CoinhoundConfirm.accept:GetText() == "List anyway", "the game's price warning is shown")
  E.ah.warn = nil
  CoinhoundConfirm.accept:Click()
  expect(E.call("ConfirmPostCommodity") and E.ns.job.step == "posting", "List anyway confirms")
  E.fire("AUCTION_HOUSE_POST_ERROR")
  expect(not E.ns.job and #E.DB.queue == 1 and E.said():find("refused"), "a refused listing keeps the flip")
end

do
  local E = ready()
  local e = bought(E)
  E.bags[1] = 10
  E.ah.search = {}
  E.ns.Post(e)
  E.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  CoinhoundConfirm.accept:Click()
  E.run(30)
  expect(not E.ns.job and E.said():find("Check your auctions"), "no answer to a listing: stops and says what to check")
end

do
  local E = ready()
  local e = bought(E)
  E.bags[1] = 10
  E.ah.search = {}
  E.ns.Post(e)
  E.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
  E.bags[1] = 0
  CoinhoundConfirm.accept:Click()
  expect(not E.ns.job and E.said():find("not in your bags"), "items moved away before the click: nothing listed")
  E.fire("AUCTION_HOUSE_CLOSED")
  E.bags[1] = 10
  E.ns.Post(e)
  expect(not E.ns.job, "no listing with the auction house closed")
end

do
  local E = ready()
  local e = bought(E)
  E.ns.Forget(e)
  expect(#E.DB.queue == 0, "a flip can be removed from the list")
end

-- Mailbox ---------------------------------------------------------------------------------------

do
  local E = ready()
  bought(E)
  E.inbox = { { 1 }, { 5 }, { 1, 1 } }
  MailFrame:Show()
  E.ns.CollectMail()
  E.ns.CollectMail()
  E.run(1)
  expect(E.took == 3 and #E.inbox == 1 and E.inbox[1][1] == 5, "takes every cloth, leaves other mail, once")
  expect(E.said():find("Took your flips"), "says it is done")
end

do
  local E = ready()
  bought(E)
  E.inbox = { { 1 }, { 1 } }
  MailFrame:Show()
  E.ns.CollectMail()
  MailFrame:Hide()
  E.run(1)
  expect(E.took == 1 and not E.ns.Collecting(), "closing the mailbox stops taking")
end

do
  local E = ready()
  bought(E)
  E.inbox = { { 1 } }
  E.freeSlots = 0
  MailFrame:Show()
  E.ns.CollectMail()
  expect((E.took or 0) == 0 and E.said():find("bags are full"), "full bags: stops and says so")
end

-- Saved data from an older version ---------------------------------------------------------------

do
  local now = 1796600000
  local E = T.boot({ now = now, db = {
    realms = { Forever = { items = { [1] = { d = {}, h = {} } } } },
    queue = { { id = 1, n = 1, cost = 1, sell = 1, t = 0 } },
    log = { { t = 0, k = "buy", g = 1 }, { t = now, k = "buy", g = 2 } },
    cfg = { minProfit = 50000 },
  } })
  expect(next(E.store().items) == nil, "old price data is dropped")
  expect(#E.DB.queue == 1 and E.DB.cfg.minProfit == 50000 and E.DB.cfg.margin == 0.2, "flips and settings are kept, new settings get defaults")
  expect(#E.DB.log == 1 and E.DB.log[1].g == 2, "flip log older than 30 days is dropped")
end

-- Slash commands and tooltip ------------------------------------------------------------------------

do
  local E = ready()
  local ns = E.ns
  SlashCmdList.COINHOUND("minprofit 5")
  SlashCmdList.COINHOUND("margin 30")
  SlashCmdList.COINHOUND("days 1.5")
  SlashCmdList.COINHOUND("reserve 100")
  local c = E.DB.cfg
  expect(c.minProfit == 50000 and math.abs(c.margin - 0.3) < 1e-9 and c.days == 1.5 and c.reserve == 1000000, "slash commands set the values")
  SlashCmdList.COINHOUND("days 0")
  expect(c.days == 1.5 and E.said():find("/coinhound"), "a bad value prints help and changes nothing")
  SlashCmdList.COINHOUND("chart |cffffffff|Hitem:1::::|h[Silk Cloth]|h|r")
  expect(CoinhoundFrame:IsShown() and CoinhoundFrame.tab == 1, "chart command opens the Deals tab")
  local lines = {}
  local tip = { AddDoubleLine = function(_, _, b) lines[#lines + 1] = b end }
  E.tooltipHook(tip, { id = 1 })
  E.tooltipHook(tip, { id = 3 })
  E.tooltipHook(tip, { id = "SECRET" })
  E.tooltipHook(tip, nil)
  expect(#lines == 1 and lines[1]:find("sold a day"), "tooltip line only for known items")
  local wk = ns.Chart(E.store().items[1], E.now, true)
  local hr = ns.Chart(E.store().items[1], E.now, false)
  local sold = 0
  for _, x in ipairs(wk) do sold = sold + x.n end
  expect(#wk == 7 and #hr == 24 and sold == 70, "chart: 7 days, 24 hours, 70 sold this week")
end
