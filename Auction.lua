-- Talks to the auction house: full scans, buying, listing, and the mailbox.
-- Blizzard allows one purchase or one listing per mouse click, so every
-- step that spends or lists runs from a click in the confirm window.
local _, ns = ...

local VERSION = 2           -- saved data layout; older price data is dropped
local SCAN_EVERY = 15 * 60  -- the game allows one full scan per 15 minutes per account
local FRAME_BUDGET = 12     -- milliseconds of scan work per frame, so the game stays smooth
local DURATION = 2          -- list for 24 hours
local FRESH = 60 * 60       -- deals come only from a scan younger than this
local WAIT = 20             -- seconds to wait for the auction house to answer a click
local KEEP_LOG = 30 * 86400 -- the flip log keeps 30 days
local SORT = { { sortOrder = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0, reverseSort = false } }

local DEFAULTS = { minProfit = 10000, margin = 0.2, days = 2, reserve = 0, sort = "profit" }

local DB, store
ns.deals = {}
ns.ahOpen = false

function ns.Money(c)
  c = math.floor(c or 0)
  local sign = c < 0 and "-" or ""
  c = math.abs(c)
  if GetCoinTextureString then return sign .. GetCoinTextureString(c) end
  return ("%s%dg %ds %dc"):format(sign, math.floor(c / 10000), math.floor(c / 100) % 100, c % 100)
end

local function say(msg) print("|cffffd100Coinhound:|r " .. msg) end
ns.Say = say

local function refresh() if ns.Refresh then ns.Refresh() end end
local function popup(job, text, accept) if ns.Popup then ns.Popup(job, text, accept) end end
local function sound(kit) if PlaySound and SOUNDKIT and SOUNDKIT[kit] then PlaySound(SOUNDKIT[kit]) end end

function ns.Store() return store end
function ns.Queue() return DB and DB.queue or {} end
function ns.Cfg() return DB and DB.cfg or DEFAULTS end

-- Item name, icon and quality for showing; asks the game to load it if needed.
function ns.ItemInfo(id)
  local name, _, quality = C_Item.GetItemInfo(id)
  if not name then C_Item.RequestLoadItemDataByID(id) end
  return name or ("Item " .. id), C_Item.GetItemIconByID(id), quality or 1
end

local keepCache = {}
local function keep(id)
  local k = keepCache[id]
  if k == nil then
    local classID = select(6, C_Item.GetItemInfoInstant(id))
    k = classID ~= nil and not ns.SKIP_CLASS[classID]
    keepCache[id] = k
  end
  return k
end

-- Flip log: what you bought and listed, for the totals on the Flips tab.
local function log(kind, id, n, gold, cost)
  DB.log[#DB.log + 1] = { t = time(), k = kind, id = id, n = n, g = gold, c = cost }
end

-- Totals of the last 7 days: spent buying, value listed, profit if it all sells.
function ns.Week()
  local since, spent, listed, profit = time() - 7 * 86400, 0, 0, 0
  for _, e in ipairs(DB and DB.log or {}) do
    if e.t >= since then
      if e.k == "buy" then spent = spent + e.g
      elseif e.k == "list" then
        listed = listed + e.g
        profit = profit + e.g * (1 - ns.CUT) - (e.c or 0)
      end
    end
  end
  return spent, listed, math.floor(profit)
end

-- Deals ------------------------------------------------------------------------

function ns.Fresh() return store and store.scanT and time() - store.scanT < FRESH end
-- Deals need sales, and sales show only between two scans: after the first scan there are none yet.
function ns.Learning() return not store or not store.first or store.first == store.scanT end
function ns.Spendable() return math.max(0, GetMoney() - (DB and DB.cfg.reserve or 0)) end

function ns.UpdateDeals()
  if store and ns.Fresh() then
    ns.deals = ns.Deals(store.items, DB.cfg, ns.Spendable(), 100, DB.ignore)
  else
    ns.deals = {}
  end
  if ns.ahOpen then  -- warm the "is it a commodity" answer before anyone clicks Buy
    for i = 1, math.min(#ns.deals, 30) do C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(ns.deals[i].id)) end
  end
  refresh()
end

function ns.Ignore(id)
  DB.ignore[id] = true
  say(("Ignoring %s. Clear the list in Settings to see it again."):format(ns.ItemInfo(id)))
  ns.UpdateDeals()
end

function ns.ClearIgnore()
  DB.ignore = {}
  ns.UpdateDeals()
end

function ns.SetCfg(key, value)
  DB.cfg[key] = value
  ns.UpdateDeals()
end

-- Full scan -----------------------------------------------------------------------

local scan
-- Progress from 0 to 1: reading the auctions is the first 80%, working out prices the rest.
function ns.Scanning()
  if not scan then return nil end
  if scan.job then
    local j = scan.job
    return 0.8 + 0.2 * (j.phase == 1 and 0.5 * j.i / math.max(1, #j.ids) or 0.5 + 0.5 * j.i / math.max(1, #j.ids))
  end
  return scan.n and 0.8 * scan.i / math.max(1, scan.n) or 0
end
function ns.ScanWait() return math.max(0, (DB and DB.nextScan or 0) - time()) end
function ns.CanScan() return ns.ahOpen and not scan and not ns.job and ns.ScanWait() == 0 end

local clock = debugprofilestop or function() return os.clock() * 1000 end

-- What the server does (AHPro's log on WoW Forever): it answers a scan after 15 to 85 seconds,
-- and rows keep arriving after the first REPLICATE_ITEM_LIST_UPDATE (135,168 at the event,
-- 332,106 half a minute later). So the rows are read once their count holds still.
local WAIT_SCAN = 120  -- seconds to wait for the server's answer
local STABLE = 5       -- seconds the row count must hold still before reading

local step
-- Reads the scan the client holds: the answer to ours, or one another addon (Auctionator) made.
local function read(mine)
  mine.n = C_AuctionHouse.GetNumReplicateItems() or 0
  step(mine)
end
local function unread(n) return n > 0 and n ~= store.scanN end  -- scanN: rows of the scan read last

local function giveUp(msg)
  scan = nil
  say(msg)
  refresh()
end

-- Once a second until the server's rows are all there.
local function poll(mine, last, same, secs)
  if scan ~= mine or mine.n then return end
  local n = C_AuctionHouse.GetNumReplicateItems() or 0
  same = (n > 0 and n == last) and same + 1 or 0
  if mine.answered and same >= STABLE then read(mine) return end
  if secs >= WAIT_SCAN then
    -- The 15 minute limit is per account: after another addon's scan the server stays
    -- silent, but that scan is still in the client.
    if unread(n) then read(mine)
    else giveUp("The auction house did not send the scan. Another addon may have scanned in the last 15 minutes. Try again later.") end
    return
  end
  C_Timer.After(1, function() poll(mine, n, same, secs + 1) end)
end

function ns.Scan()
  if not ns.CanScan() then return end
  local mine = { seen = {}, i = 0, started = time() }
  scan = mine
  C_AuctionHouse.ReplicateItems()
  poll(mine, -1, 0, 0)
  refresh()
end
function ns.ScanWaiting() return scan ~= nil and not scan.n end

local function done(mine)
  scan = nil
  local t, n = mine.started, mine.n
  store.scanT, store.scanN = t, n
  store.first = store.first or t
  DB.nextScan = t + SCAN_EVERY
  ns.UpdateDeals()
  sound("AUCTION_WINDOW_OPEN")
  if ns.Learning() then
    say(("Scanned %d auctions. Prices are being learned: deals show up from your next scan, once Coinhound has seen what sold."):format(n))
  else
    say(("Scanned %d auctions. %d deals found."):format(n, #ns.deals))
  end
end

-- Reads the scan a slice at a time: as much as fits in FRAME_BUDGET per frame.
-- First the auctions, then the prices of every item.
step = function(mine)
  if scan ~= mine then return end           -- closed, or a newer scan took over
  local stop = clock() + FRAME_BUDGET
  if not mine.job then
    local seen, i, n = mine.seen, mine.i, mine.n
    local get = C_AuctionHouse.GetReplicateItemInfo
    while i < n do
      local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID = get(i)
      -- owner is only filled in for your own auctions: never count or buy those
      if itemID and count and count > 0 and buyout and buyout > 0 and not owner and keep(itemID) then
        local unit = math.floor(buyout / count)
        local prices = seen[itemID]
        if not prices then prices = {}; seen[itemID] = prices end
        prices[unit] = (prices[unit] or 0) + count
      end
      i = i + 1
      if i % 250 == 0 and clock() > stop then break end
    end
    mine.i = i
    if i >= n then
      -- Rows without auctions in them: the server's answer while its limit still runs.
      -- Saving it would look like everything sold.
      if next(seen) == nil then
        giveUp("The server sent the scan without any auctions in it. Its 15 minute limit may still be running. Try again later.")
        return
      end
      mine.job = ns.IngestJob(store.items, seen, mine.started)
    end
  end
  if mine.job then
    local finished = false
    repeat finished = ns.IngestStep(mine.job, 100) until finished or clock() > stop
    if finished then done(mine) return end
  end
  C_Timer.After(0, function() step(mine) end)
  refresh()
end

-- Buying --------------------------------------------------------------------------
-- ns.job is the one purchase or listing in progress; the confirm window shows it.

local function finish(job)
  ns.job = nil
  popup(nil)
  if job.got > 0 then
    if store.items[job.id] then ns.Consume(store.items[job.id], job.got) end
    log("buy", job.id, job.got, job.paid)
    local name = ns.ItemInfo(job.id)
    if job.list then
      table.insert(DB.queue, { id = job.id, n = job.got, cost = job.paid, sell = job.deal.sell, t = time() })
      say(("Bought %d x %s for %s. It is in your mailbox; list it from the Flips tab."):format(job.got, name, ns.Money(job.paid)))
    else
      say(("Bought %d x %s for %s. It is in your mailbox."):format(job.got, name, ns.Money(job.paid)))
    end
    sound("LOOT_WINDOW_COIN_SOUND")
  end
  ns.UpdateDeals()
end

-- A purchase or listing that was sent and has no answer yet. Closing it then
-- would lose track of what was bought, so it cannot be cancelled.
function ns.Busy(job)
  return job and (job.step == "done" or job.step == "bidding" or job.step == "posting")
end

local function fail(job, msg)
  if ns.job ~= job then return end
  if job.kind == "buy" and job.commodity and job.step ~= "done" then C_AuctionHouse.CancelCommoditiesPurchase() end
  say(msg)
  if job.kind == "buy" and job.got > 0 then finish(job) return end
  ns.job = nil
  popup(nil)
  refresh()
end

-- If the auction house never answers a click, do not hang forever.
local function watch(job, msg)
  local stamp, stepName = {}, job.step
  job.stamp = stamp
  C_Timer.After(WAIT, function()
    if ns.job == job and job.step == stepName and job.stamp == stamp then
      job.step = "timeout"
      fail(job, msg)
    end
  end)
end

local function askNextAuction(job)
  local a = job.auctions[job.next]
  if not a then
    if job.got > 0 then finish(job) else fail(job, "Those auctions are gone. Somebody was faster.") end
    return
  end
  local name = ns.ItemInfo(job.id)
  popup(job, ("Buy auction %d of %d:\n%d x %s for %s"):format(job.next, #job.auctions, a.q, name, ns.Money(a.buyout)), "Buy")
end

function ns.Buy(deal, list)
  if ns.job or scan or not ns.ahOpen or not deal then return end
  local key = C_AuctionHouse.MakeItemKey(deal.id)
  local info = C_AuctionHouse.GetItemKeyInfo(key)
  if not info then say("This item is still loading. Click again in a moment.") return end
  if deal.cost > ns.Spendable() then say("Not enough gold for this deal any more.") ns.UpdateDeals() return end
  local job = { kind = "buy", id = deal.id, key = key, deal = deal, list = list, commodity = info.isCommodity, got = 0, paid = 0 }
  ns.job = job
  -- Commodities too: the server only quotes a purchase for an item searched just before
  -- (as Auctionator and the game's own window do).
  job.step = "search"
  popup(job, job.commodity and "Asking the auction house for the price..." or "Looking up the auctions...")
  C_AuctionHouse.SendSearchQuery(key, SORT, not job.commodity)
  watch(job, "The auction house did not answer. Nothing was bought.")
end

-- The commodity search answered: buy what is still there at the deal's price.
local function quoteCommodity(job)
  local units, want = 0, job.deal.units
  for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(job.id) or 0 do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(job.id, i)
    if not r or r.unitPrice > job.deal.maxUnit then break end
    if not r.containsOwnerItem then units = units + r.quantity end
    if units >= want then break end
  end
  units = math.min(units, want)
  if units < 1 then fail(job, "Those auctions are gone. Somebody was faster.") return end
  job.units, job.step = units, "price"
  C_AuctionHouse.StartCommoditiesPurchase(job.id, units)
  watch(job, "The auction house did not answer. Nothing was bought.")
end

-- Listing ------------------------------------------------------------------------------

local function bagRange() return NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 end

local function findInBags(id)
  for bag = 0, bagRange() do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      if C_Container.GetContainerItemID(bag, slot) == id then
        return ItemLocation:CreateFromBagAndSlot(bag, slot)
      end
    end
  end
end

function ns.InBags(id) return C_Item.GetItemCount(id) or 0 end

function ns.Post(entry)
  if ns.job or scan or not ns.ahOpen or not entry then return end
  local have = ns.InBags(entry.id)
  if have < 1 then say("Take it out of your mailbox first.") return end
  local key = C_AuctionHouse.MakeItemKey(entry.id)
  local info = C_AuctionHouse.GetItemKeyInfo(key)
  if not info then say("This item is still loading. Click again in a moment.") return end
  local job = { kind = "post", id = entry.id, key = key, entry = entry, commodity = info.isCommodity, n = math.min(have, entry.n), step = "search" }
  ns.job = job
  popup(job, "Checking the lowest price...")
  C_AuctionHouse.SendSearchQuery(key, SORT, true)
  watch(job, "The auction house did not answer. Nothing was listed.")
end

local function priced(job, rival)
  local e = job.entry
  local price, least = ns.ListPrice(e.sell, rival, e.cost / e.n)
  local name = ns.ItemInfo(job.id)
  if not price then
    job.step = "hold"
    popup(job, ("%s sells for %s now. You need at least %s each to not lose money.\nKeep it and try again later."):format(
      name, ns.Money(rival or 0), ns.Money(least)))
    return
  end
  job.price, job.step = price, "ready"
  local profit = math.floor(job.n * price * (1 - ns.CUT) - e.cost / e.n * job.n)
  popup(job, ("List %d x %s at %s each for 24 hours.\nIf it sells: |cff1eff00+%s|r profit."):format(
    job.n, name, ns.Money(price), ns.Money(profit)), "List")
end

-- The confirm window's button. Runs from a mouse click, as Blizzard requires.
function ns.Accept()
  local job = ns.job
  if not job then return end
  if job.kind == "buy" and job.commodity and job.step == "confirm" then
    if job.paid > ns.Spendable() then fail(job, "Not enough gold for this any more.") return end
    job.step = "done"
    popup(job, "Buying...")
    watch(job, "No answer from the auction house. Check your mailbox before buying again.")
    C_AuctionHouse.ConfirmCommoditiesPurchase(job.id, job.units)
  elseif job.kind == "buy" and not job.commodity and job.step == "pick" then
    local a = job.auctions[job.next]
    job.step = "bidding"
    popup(job, "Buying...")
    watch(job, "No answer from the auction house. Check your mailbox before buying again.")
    C_AuctionHouse.PlaceBid(a.auctionID, a.buyout)
  elseif job.kind == "post" and (job.step == "ready" or job.step == "warn") then
    local loc = findInBags(job.id)
    if not loc then fail(job, "The item is not in your bags any more.") return end
    local needs
    if job.step == "warn" then
      if job.commodity then C_AuctionHouse.ConfirmPostCommodity(loc, DURATION, job.n, job.price)
      else C_AuctionHouse.ConfirmPostItem(loc, DURATION, job.n, nil, job.price) end
    elseif job.commodity then
      needs = C_AuctionHouse.PostCommodity(loc, DURATION, job.n, job.price)
    else
      needs = C_AuctionHouse.PostItem(loc, DURATION, job.n, nil, job.price)
    end
    if needs then
      job.step = "warn"
      popup(job, "The game asks you to confirm this price, because it is far from the usual one.", "List anyway")
    else
      job.step = "posting"
      popup(job, "Listing...")
      watch(job, "No answer from the auction house. Check your auctions before listing again.")
    end
  end
end

function ns.Cancel()
  local job = ns.job
  if not job or ns.Busy(job) then return end
  if job.kind == "buy" and job.got > 0 then finish(job) return end
  if job.kind == "buy" and job.commodity then C_AuctionHouse.CancelCommoditiesPurchase() end
  ns.job = nil
  popup(nil)
  refresh()
end

-- Drops a flip from the list (you sold it by hand, or do not want to list it).
function ns.Forget(entry)
  for i, e in ipairs(DB.queue) do
    if e == entry then table.remove(DB.queue, i) break end
  end
  refresh()
end

-- Mailbox ---------------------------------------------------------------------------------

local collecting
local function freeSlots()
  local n = 0
  for bag = 0, bagRange() do n = n + (C_Container.GetContainerNumFreeSlots(bag) or 0) end
  return n
end

-- Takes the attachments of queued flips out of the mailbox, one every half second.
function ns.CollectMail()
  if collecting or not DB then return end
  local want = {}
  for _, e in ipairs(DB.queue) do want[e.id] = true end
  local run = {}
  collecting = run
  local took = 0
  local function tick()
    if collecting ~= run then return end
    if not (MailFrame and MailFrame:IsShown()) then collecting = nil return end
    if took >= 100 then collecting = nil refresh() return end
    for i = GetInboxNumItems(), 1, -1 do
      for a = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
        local _, itemID = GetInboxItem(i, a)
        if itemID and want[itemID] then
          if freeSlots() == 0 then collecting = nil; say("Your bags are full.") refresh() return end
          TakeInboxItem(i, a)
          took = took + 1
          C_Timer.After(0.5, tick)
          return
        end
      end
    end
    collecting = nil
    if took > 0 then say("Took your flips out of the mailbox.") end
    refresh()
  end
  tick()
  refresh()
end
function ns.Collecting() return collecting ~= nil end

-- Events ------------------------------------------------------------------------------------

local ev = {}

function ev.PLAYER_LOGIN()
  CoinhoundDB = CoinhoundDB or {}
  DB = CoinhoundDB
  if DB.v ~= VERSION then DB.realms, DB.nextScan, DB.v = nil, nil, VERSION end
  DB.realms, DB.queue, DB.cfg, DB.ignore, DB.log = DB.realms or {}, DB.queue or {}, DB.cfg or {}, DB.ignore or {}, DB.log or {}
  for k, v in pairs(DEFAULTS) do if DB.cfg[k] == nil then DB.cfg[k] = v end end
  while DB.log[1] and DB.log[1].t < time() - KEEP_LOG do table.remove(DB.log, 1) end
  local realm = GetRealmName()
  DB.realms[realm] = DB.realms[realm] or { items = {} }
  store = DB.realms[realm]
  ns.DB = DB
end

function ev.AUCTION_HOUSE_SHOW()
  ns.ahOpen = true
  ns.UpdateDeals()
  if ns.OnAuctionHouse then ns.OnAuctionHouse(true) end
end

function ev.AUCTION_HOUSE_CLOSED()
  ns.ahOpen = false
  local job = ns.job
  if job then
    if ns.Busy(job) then say("The auction house was closed before it answered. Check your mailbox and auctions.") end
    job.step = "closed"
    if job.kind == "buy" and job.got > 0 then finish(job)
    else
      if job.kind == "buy" and job.commodity then C_AuctionHouse.CancelCommoditiesPurchase() end
      ns.job = nil
      popup(nil)
    end
  end
  -- Still reading the auction house: stop. Already working out prices: that
  -- needs no auction house, so let it finish.
  if scan and not scan.job then scan = nil; say("Scan stopped: the auction house was closed.") end
  if ns.OnAuctionHouse then ns.OnAuctionHouse(false) end
end

-- A full scan another addon (Auctionator) asked for: read it once its rows hold still.
-- The game also sends the event for every row whose item data loads, for minutes after
-- a scan is read; those find the same row count as the scan read last and stop.
local watching
local function watchOther(last, same, secs)
  local n = C_AuctionHouse.GetNumReplicateItems() or 0
  if n == 0 or not ns.ahOpen or scan or secs > WAIT_SCAN then watching = nil return end
  same = n == last and same + 1 or 0
  if same < STABLE then C_Timer.After(1, function() watchOther(n, same, secs + 1) end) return end
  watching = nil
  if ns.job or not unread(n) then return end
  local mine = { seen = {}, i = 0, started = time() }
  scan = mine
  DB.nextScan = mine.started + SCAN_EVERY  -- that scan used up the account's 15 minutes
  say("Found a full scan from another addon. Reading it...")
  read(mine)
end

function ev.REPLICATE_ITEM_LIST_UPDATE()
  local mine = scan
  if mine then
    if not mine.n then mine.answered = true end  -- the server answered; poll reads once the rows are in
    return
  end
  if not watching and ns.ahOpen then
    watching = true
    watchOther(-1, 0, 0)
  end
end

function ev.COMMODITY_PRICE_UPDATED(unit, total)
  local job = ns.job
  if not job or job.kind ~= "buy" or not job.commodity or (job.step ~= "price" and job.step ~= "confirm" and job.step ~= "high") then return end
  local d, units = job.deal, job.units
  local profit = math.floor(units * d.sell * (1 - ns.CUT) - total)
  local name = ns.ItemInfo(job.id)
  job.paid = total
  if profit > 0 and total <= ns.Spendable() then
    job.step = "confirm"
    popup(job, ("Buy %d x %s for %s (%s each).\nListed at %s each: |cff1eff00+%s|r profit."):format(
      units, name, ns.Money(total), ns.Money(unit), ns.Money(d.sell), ns.Money(profit)), "Confirm")
  else
    job.step = "high"   -- waiting on the player, not on the auction house
    local why = profit > 0 and "You do not have that much gold to spend." or "This would not make a profit any more."
    popup(job, ("The price is now %s for %d (%s each).\n%s"):format(ns.Money(total), units, ns.Money(unit), why))
  end
end

function ev.COMMODITY_PRICE_UNAVAILABLE()
  local job = ns.job
  if job and job.kind == "buy" and job.commodity and job.step ~= "done" then
    fail(job, "Not enough left at that price. Somebody was faster.")
  end
end

function ev.COMMODITY_PURCHASE_SUCCEEDED()
  local job = ns.job
  if job and job.kind == "buy" and job.commodity and job.step == "done" then
    job.got = job.units
    finish(job)
  end
end

function ev.COMMODITY_PURCHASE_FAILED()
  local job = ns.job
  if job and job.kind == "buy" and job.commodity then
    job.step = "failed"
    fail(job, "The purchase failed. Nothing was bought.")
  end
end

local function bought()
  local job = ns.job
  if not job or job.kind ~= "buy" or job.step ~= "bidding" then return end
  local a = job.auctions[job.next]
  job.got, job.paid, job.next, job.step = job.got + a.q, job.paid + a.buyout, job.next + 1, "pick"
  askNextAuction(job)
end
function ev.AUCTION_HOUSE_PURCHASE_COMPLETED(auctionID)
  local job = ns.job
  if job and job.auctions and job.auctions[job.next] and job.auctions[job.next].auctionID == auctionID then bought() end
end
function ev.ITEM_PURCHASED(itemID) if ns.job and itemID == ns.job.id then bought() end end

function ev.AUCTION_HOUSE_SHOW_ERROR()
  local job = ns.job
  if job and job.kind == "buy" and job.step == "bidding" then
    say("That auction could not be bought. Skipping it.")
    job.next, job.step = job.next + 1, "pick"
    askNextAuction(job)
  end
end

function ev.ITEM_SEARCH_RESULTS_UPDATED(itemKey)
  local job = ns.job
  if not job or job.commodity or job.step ~= "search" or not itemKey or itemKey.itemID ~= job.id then return end
  local key, n = job.key, C_AuctionHouse.GetNumItemSearchResults(job.key) or 0
  if job.kind == "buy" then
    local list, units = {}, 0
    for i = 1, n do
      local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
      if r and r.buyoutAmount and r.buyoutAmount > 0 and (r.quantity or 0) > 0 and not r.containsOwnerItem
        and r.buyoutAmount / r.quantity <= job.deal.maxUnit and units + r.quantity <= job.deal.units then
        list[#list + 1] = { auctionID = r.auctionID, buyout = r.buyoutAmount, q = r.quantity }
        units = units + r.quantity
      end
    end
    job.auctions, job.next, job.step = list, 1, "pick"
    askNextAuction(job)
  else
    local rival
    for i = 1, n do
      local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
      if r and r.buyoutAmount and (r.quantity or 0) > 0 and not r.containsOwnerItem then
        local u = math.floor(r.buyoutAmount / r.quantity)
        if not rival or u < rival then rival = u end
      end
    end
    priced(job, rival)
  end
end

function ev.COMMODITY_SEARCH_RESULTS_UPDATED(itemID)
  local job = ns.job
  if not job or not job.commodity or job.step ~= "search" or itemID ~= job.id then return end
  if job.kind == "buy" then quoteCommodity(job) return end
  local rival
  for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0 do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r and not r.containsOwnerItem and (not rival or r.unitPrice < rival) then rival = r.unitPrice end
  end
  priced(job, rival)
end

function ev.AUCTION_HOUSE_AUCTION_CREATED()
  local job = ns.job
  if not job or job.kind ~= "post" or job.step ~= "posting" then return end
  local e = job.entry
  local name = ns.ItemInfo(job.id)
  local share = e.cost / e.n * job.n
  log("list", job.id, job.n, job.n * job.price, share)
  e.cost, e.n = e.cost - share, e.n - job.n
  if e.n <= 0 then ns.Forget(e) end
  ns.job = nil
  popup(nil)
  say(("Listed %d x %s at %s each."):format(job.n, name, ns.Money(job.price)))
  sound("AUCTION_WINDOW_CLOSE")
  refresh()
end

function ev.AUCTION_HOUSE_POST_ERROR()
  local job = ns.job
  if job and job.kind == "post" then
    job.step = "failed"
    fail(job, "The auction house refused the listing.")
  end
end

function ev.MAIL_SHOW() if ns.OnMail then ns.OnMail(true) end end
function ev.MAIL_CLOSED() collecting = nil; if ns.OnMail then ns.OnMail(false) end end
ev.PLAYER_MONEY = function() if ns.ahOpen then ns.UpdateDeals() end end
ev.BAG_UPDATE_DELAYED = function() if ns.SoonRefresh then ns.SoonRefresh() end end
ev.GET_ITEM_INFO_RECEIVED = ev.BAG_UPDATE_DELAYED
ev.ITEM_KEY_ITEM_INFO_RECEIVED = ev.BAG_UPDATE_DELAYED

local frame = CreateFrame("Frame")
for name in pairs(ev) do frame:RegisterEvent(name) end
frame:SetScript("OnEvent", function(_, name, ...)
  if name ~= "PLAYER_LOGIN" and not DB then return end
  ev[name](...)
end)

-- Tooltip line on every item Coinhound knows ------------------------------------------------------

if TooltipDataProcessor and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tip, data)
    if not store or not data or (issecretvalue and issecretvalue(data.id)) then return end
    local it = data.id and store.items[data.id]
    if not it then return end
    local price = it.mk or it.m
    if not price or price == 0 then return end
    tip:AddDoubleLine("|cffffd100Coinhound|r", ("%s  ·  ~%d sold a day"):format(ns.Money(price), math.floor((it.rt or 0) + 0.5)), 1, 1, 1, 1, 1, 1)
  end)
end

-- Slash commands ----------------------------------------------------------------------------------

SLASH_COINHOUND1 = "/coinhound"
SLASH_COINHOUND2 = "/chound"
SlashCmdList.COINHOUND = function(msg)
  if not DB then return end
  local cmd, arg = (msg or ""):match("^(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  local n = tonumber(arg)
  if cmd == "" then
    if ns.Toggle then ns.Toggle() end
  elseif cmd == "minprofit" and n and n >= 0 then
    ns.SetCfg("minProfit", math.floor(n * 10000))
    say("Minimum profit per deal: " .. ns.Money(DB.cfg.minProfit))
  elseif cmd == "margin" and n and n >= 0 then
    ns.SetCfg("margin", n / 100)
    say(("Every unit must make at least %s%% on what you pay."):format(arg))
  elseif cmd == "days" and n and n >= 0.5 then
    ns.SetCfg("days", n)
    say(("Buy at most what sells in %s day(s)."):format(arg))
  elseif cmd == "reserve" and n and n >= 0 then
    ns.SetCfg("reserve", math.floor(n * 10000))
    say("Coinhound never spends below " .. ns.Money(DB.cfg.reserve))
  elseif cmd == "chart" and arg:match("item:(%d+)") then
    if ns.ShowChart then ns.ShowChart(tonumber(arg:match("item:(%d+)"))) end
  else
    say("/coinhound  |  minprofit <gold>  |  margin <percent>  |  days <days>  |  reserve <gold>  |  chart <shift-click an item>")
  end
end

function Coinhound_Toggle() if ns.Toggle then ns.Toggle() end end
