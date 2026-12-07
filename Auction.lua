-- Talks to the auction house: full scans, buying, listing, and the mailbox.
-- Blizzard allows one purchase or one listing per mouse click, so every
-- step that spends or lists runs from a click in the confirm window.
local ADDON, ns = ...

local SCAN_EVERY = 15 * 60  -- the game allows one full scan per 15 minutes per account
local BATCH = 2000          -- auctions read per frame, so the game does not freeze
local DURATION = 2          -- list for 24 hours
local FRESH = 60 * 60       -- deals come only from a scan younger than this
local SORT = { { sortOrder = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0, reverseSort = false } }

local DEFAULTS = { minProfit = 10000, margin = 0.2, days = 2 }

local DB, store
ns.deals = {}
ns.ahOpen = false

function ns.Money(c)
  c = math.floor(c or 0)
  if GetCoinTextureString then return GetCoinTextureString(c) end
  return ("%dg %ds %dc"):format(math.floor(c / 10000), math.floor(c / 100) % 100, c % 100)
end

local function say(msg) print("|cffffd100Coinhound:|r " .. msg) end
ns.Say = say

local function refresh() if ns.Refresh then ns.Refresh() end end
local function popup(job, text, accept) if ns.Popup then ns.Popup(job, text, accept) end end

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

-- Deals ---------------------------------------------------------------------

function ns.Fresh() return store and store.scanT and time() - store.scanT < FRESH end
function ns.Learning() return not store or not store.first or math.floor(store.first / ns.DAY) == math.floor(time() / ns.DAY) end

function ns.UpdateDeals()
  ns.deals = (store and ns.Fresh()) and ns.Deals(store.items, time(), DB.cfg, GetMoney(), 100) or {}
  if ns.ahOpen then  -- warm the "is it a commodity" answer before anyone clicks Buy
    for i = 1, math.min(#ns.deals, 30) do C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(ns.deals[i].id)) end
  end
  refresh()
end

-- Full scan -----------------------------------------------------------------

local scan
function ns.Scanning() return scan and (scan.n and scan.i / math.max(1, scan.n) or 0) end
function ns.ScanWait() return math.max(0, (DB and DB.nextScan or 0) - time()) end
function ns.CanScan() return ns.ahOpen and not scan and not ns.job and ns.ScanWait() == 0 end

function ns.Scan()
  if not ns.CanScan() then return end
  scan = { seen = {}, i = 0, started = time() }
  local mine = scan
  C_AuctionHouse.ReplicateItems()
  C_Timer.After(60, function()
    if scan == mine and not mine.n then
      scan = nil
      say("The auction house did not send the scan. Try again in a few minutes.")
      refresh()
    end
  end)
  refresh()
end

local function step()
  if not scan or not scan.n then return end
  local seen, last = scan.seen, math.min(scan.i + BATCH, scan.n) - 1
  for i = scan.i, last do
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
    -- owner is only filled in for your own auctions: never count or buy those
    if itemID and count and count > 0 and buyout and buyout > 0 and not owner and keep(itemID) then
      local unit = math.floor(buyout / count)
      local prices = seen[itemID] or {}
      seen[itemID] = prices
      prices[unit] = (prices[unit] or 0) + count
    end
  end
  scan.i = last + 1
  if scan.i < scan.n then
    C_Timer.After(0, step)
    return
  end
  local t, n = scan.started, scan.n
  scan = nil
  if n == 0 then say("The scan came back empty. Try again in a few minutes.") refresh() return end
  ns.Ingest(store.items, seen, t)
  store.scanT, store.scanN = t, n
  store.first = store.first or t
  DB.nextScan = t + SCAN_EVERY
  ns.UpdateDeals()
  if ns.Learning() then
    say(("Scanned %d auctions. Prices are being learned: deals show up after a scan on another day."):format(n))
  else
    say(("Scanned %d auctions. %d deals found."):format(n, #ns.deals))
  end
end

-- Buying ---------------------------------------------------------------------
-- ns.job is the one purchase or listing in progress; the confirm window shows it.

local function finish(job)
  ns.job = nil
  popup(nil)
  if job.got > 0 then
    if store.items[job.id] then ns.Consume(store.items[job.id], job.got) end
    local name = ns.ItemInfo(job.id)
    if job.list then
      table.insert(DB.queue, { id = job.id, n = job.got, cost = job.paid, sell = job.deal.sell, t = time() })
      say(("Bought %d x %s for %s. It is in your mailbox; list it from the Flips tab."):format(job.got, name, ns.Money(job.paid)))
    else
      say(("Bought %d x %s for %s. It is in your mailbox."):format(job.got, name, ns.Money(job.paid)))
    end
  end
  ns.UpdateDeals()
end

local function fail(job, msg)
  if job.kind == "buy" and job.commodity and job.step ~= "done" then C_AuctionHouse.CancelCommoditiesPurchase() end
  say(msg)
  if job.kind == "buy" and job.got > 0 then finish(job) return end
  ns.job = nil
  popup(nil)
  refresh()
end

-- If the auction house never answers a click, do not hang forever.
local function watch(job, stepName, msg)
  local stamp = {}
  job.stamp = stamp
  C_Timer.After(20, function()
    if ns.job == job and job.step == stepName and job.stamp == stamp then fail(job, msg) end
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
  if ns.job or scan or not ns.ahOpen then return end
  local key = C_AuctionHouse.MakeItemKey(deal.id)
  local info = C_AuctionHouse.GetItemKeyInfo(key)
  if not info then say("This item is still loading. Click again in a moment.") return end
  local job = { kind = "buy", id = deal.id, key = key, deal = deal, list = list, commodity = info.isCommodity, got = 0, paid = 0 }
  ns.job = job
  if job.commodity then
    job.step = "price"
    popup(job, "Asking the auction house for the price...")
    C_AuctionHouse.StartCommoditiesPurchase(deal.id, deal.units)
  else
    job.step = "search"
    popup(job, "Looking up the auctions...")
    C_AuctionHouse.SendSearchQuery(key, SORT, true)
  end
end

-- Listing ---------------------------------------------------------------------

local function findInBags(id)
  for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      if C_Container.GetContainerItemID(bag, slot) == id then
        return ItemLocation:CreateFromBagAndSlot(bag, slot)
      end
    end
  end
end

function ns.InBags(id) return C_Item.GetItemCount(id) end

function ns.Post(entry)
  if ns.job or scan or not ns.ahOpen then return end
  local have = ns.InBags(entry.id)
  if have < 1 then say("Take it out of your mailbox first.") return end
  local key = C_AuctionHouse.MakeItemKey(entry.id)
  local info = C_AuctionHouse.GetItemKeyInfo(key)
  if not info then say("This item is still loading. Click again in a moment.") return end
  local job = { kind = "post", id = entry.id, key = key, entry = entry, commodity = info.isCommodity, n = math.min(have, entry.n), step = "search" }
  ns.job = job
  popup(job, "Checking the lowest price...")
  C_AuctionHouse.SendSearchQuery(key, SORT, true)
end

local function priced(job, rival)
  local e = job.entry
  local price, floor = ns.ListPrice(e.sell, rival, e.cost / e.n)
  local name = ns.ItemInfo(job.id)
  if not price then
    job.step = "hold"
    popup(job, ("%s sells for %s now. You need at least %s each to not lose money.\nKeep it and try again later."):format(
      name, ns.Money(rival), ns.Money(floor)))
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
    job.step = "done"
    popup(job, "Buying...")
    watch(job, "done", "No answer from the auction house. Check your mailbox before buying again.")
    C_AuctionHouse.ConfirmCommoditiesPurchase(job.id, job.deal.units)
  elseif job.kind == "buy" and not job.commodity and job.step == "pick" then
    local a = job.auctions[job.next]
    job.step = "bidding"
    popup(job, "Buying...")
    watch(job, "bidding", "No answer from the auction house. Check your mailbox before buying again.")
    C_AuctionHouse.PlaceBid(a.auctionID, a.buyout)
  elseif job.kind == "post" and (job.step == "ready" or job.step == "warn") then
    local loc = findInBags(job.id)
    if not loc then fail(job, "The item is not in your bags anymore.") return end
    local post = job.commodity and C_AuctionHouse.PostCommodity or C_AuctionHouse.PostItem
    local confirm = job.commodity and C_AuctionHouse.ConfirmPostCommodity or C_AuctionHouse.ConfirmPostItem
    local needs
    if job.step == "warn" then
      if job.commodity then confirm(loc, DURATION, job.n, job.price) else confirm(loc, DURATION, job.n, nil, job.price) end
    elseif job.commodity then
      needs = post(loc, DURATION, job.n, job.price)
    else
      needs = post(loc, DURATION, job.n, nil, job.price)
    end
    if needs then
      job.step = "warn"
      popup(job, "The game asks you to confirm this price, because it is far from the usual one.", "List anyway")
    else
      job.step = "posting"
      popup(job, "Listing...")
      watch(job, "posting", "No answer from the auction house. Check your auctions before listing again.")
    end
  end
end

-- A purchase or listing that was sent and has no answer yet. Closing it then
-- would lose track of what was bought, so it cannot be cancelled.
function ns.Busy(job)
  return job and (job.step == "done" or job.step == "bidding" or job.step == "posting")
end

function ns.Cancel()
  local job = ns.job
  if not job or ns.Busy(job) then return end
  if job.kind == "buy" and job.got > 0 then finish(job) return end
  if job.kind == "buy" and job.commodity and job.step ~= "done" then C_AuctionHouse.CancelCommoditiesPurchase() end
  ns.job = nil
  popup(nil)
  refresh()
end

-- Mailbox --------------------------------------------------------------------

local collecting
local function freeSlots()
  local n = 0
  for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS do n = n + (C_Container.GetContainerNumFreeSlots(bag) or 0) end
  return n
end

-- Takes the attachments of queued flips out of the mailbox, one every half second.
function ns.CollectMail()
  if collecting then return end
  local want = {}
  for _, e in ipairs(DB.queue) do want[e.id] = true end
  collecting = 0
  local function tick()
    if not collecting or not (MailFrame and MailFrame:IsShown()) then collecting = nil return end
    collecting = collecting + 1
    if freeSlots() == 0 then collecting = nil; say("Your bags are full.") return end
    if collecting <= 100 then
      for i = GetInboxNumItems(), 1, -1 do
        for a = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
          local _, itemID = GetInboxItem(i, a)
          if itemID and want[itemID] then
            TakeInboxItem(i, a)
            C_Timer.After(0.5, tick)
            return
          end
        end
      end
    end
    collecting = nil
    refresh()
  end
  tick()
end
function ns.Collecting() return collecting ~= nil end

-- Events ---------------------------------------------------------------------

local ev = {}

function ev.PLAYER_LOGIN()
  CoinhoundDB = CoinhoundDB or {}
  DB = CoinhoundDB
  DB.realms, DB.queue, DB.cfg = DB.realms or {}, DB.queue or {}, DB.cfg or {}
  for k, v in pairs(DEFAULTS) do if DB.cfg[k] == nil then DB.cfg[k] = v end end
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
  if ns.job then
    if ns.Busy(ns.job) then say("The auction house was closed before it answered. Check your mailbox and auctions.") end
    ns.job.step = nil
    ns.Cancel()
  end
  if scan then scan = nil; say("Scan stopped: the auction house was closed.") end
  if ns.OnAuctionHouse then ns.OnAuctionHouse(false) end
end

function ev.REPLICATE_ITEM_LIST_UPDATE()
  if scan and not scan.n then
    scan.n = C_AuctionHouse.GetNumReplicateItems()
    step()
  end
end

function ev.COMMODITY_PRICE_UPDATED(unit, total)
  local job = ns.job
  if not job or job.kind ~= "buy" or not job.commodity or (job.step ~= "price" and job.step ~= "confirm") then return end
  local d = job.deal
  local profit = math.floor(d.units * d.sell * (1 - ns.CUT) - total)
  local name = ns.ItemInfo(job.id)
  job.got, job.paid = 0, total
  if profit > 0 and total <= GetMoney() then
    job.step = "confirm"
    popup(job, ("Buy %d x %s for %s (%s each).\nListed at %s each: |cff1eff00+%s|r profit."):format(
      d.units, name, ns.Money(total), ns.Money(unit), ns.Money(d.sell), ns.Money(profit)), "Confirm")
  else
    job.step = "price"
    popup(job, ("The price went up: %s for %d (%s each).\nThis would not make a profit any more."):format(
      ns.Money(total), d.units, ns.Money(unit)))
  end
end

function ev.COMMODITY_PRICE_UNAVAILABLE()
  local job = ns.job
  if job and job.kind == "buy" and job.commodity then fail(job, "Not enough left at that price. Somebody was faster.") end
end

function ev.COMMODITY_PURCHASE_SUCCEEDED()
  local job = ns.job
  if job and job.kind == "buy" and job.commodity and job.step == "done" then
    job.got = job.deal.units
    finish(job)
  end
end

function ev.COMMODITY_PURCHASE_FAILED()
  local job = ns.job
  if job and job.kind == "buy" and job.commodity then fail(job, "The purchase failed. Nothing was bought.") end
end

local function bought()
  local job = ns.job
  if not job or job.kind ~= "buy" or job.step ~= "bidding" then return end
  local a = job.auctions[job.next]
  job.got, job.paid, job.next, job.step = job.got + a.q, job.paid + a.buyout, job.next + 1, "pick"
  askNextAuction(job)
end
ev.AUCTION_HOUSE_PURCHASE_COMPLETED = bought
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
  local key, n = job.key, C_AuctionHouse.GetNumItemSearchResults(job.key)
  if job.kind == "buy" then
    local list, units = {}, 0
    for i = 1, n do
      local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
      if r and r.buyoutAmount and r.buyoutAmount > 0 and r.quantity > 0 and not r.containsOwnerItem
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
      if r and r.buyoutAmount and r.quantity > 0 and not r.containsOwnerItem then
        local u = math.floor(r.buyoutAmount / r.quantity)
        if not rival or u < rival then rival = u end
      end
    end
    priced(job, rival)
  end
end

function ev.COMMODITY_SEARCH_RESULTS_UPDATED(itemID)
  local job = ns.job
  if not job or job.kind ~= "post" or not job.commodity or job.step ~= "search" or itemID ~= job.id then return end
  local rival
  for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r and not r.containsOwnerItem then rival = r.unitPrice break end
  end
  priced(job, rival)
end

function ev.AUCTION_HOUSE_AUCTION_CREATED()
  local job = ns.job
  if not job or job.kind ~= "post" or job.step ~= "posting" then return end
  local e = job.entry
  local name = ns.ItemInfo(job.id)
  e.cost = e.cost - e.cost / e.n * job.n
  e.n = e.n - job.n
  if e.n <= 0 then
    for i, q in ipairs(DB.queue) do if q == e then table.remove(DB.queue, i) break end end
  end
  ns.job = nil
  popup(nil)
  say(("Listed %d x %s at %s each."):format(job.n, name, ns.Money(job.price)))
  refresh()
end

function ev.AUCTION_HOUSE_POST_ERROR()
  local job = ns.job
  if job and job.kind == "post" then fail(job, "The auction house refused the listing.") end
end

function ev.MAIL_SHOW() if ns.OnMail then ns.OnMail(true) end end
function ev.MAIL_CLOSED() collecting = nil; if ns.OnMail then ns.OnMail(false) end end
ev.BAG_UPDATE_DELAYED = refresh
ev.GET_ITEM_INFO_RECEIVED = function() if ns.SoonRefresh then ns.SoonRefresh() end end
ev.ITEM_KEY_ITEM_INFO_RECEIVED = ev.GET_ITEM_INFO_RECEIVED

local frame = CreateFrame("Frame")
for name in pairs(ev) do frame:RegisterEvent(name) end
frame:SetScript("OnEvent", function(_, name, ...)
  if name ~= "PLAYER_LOGIN" and not DB then return end
  ev[name](...)
end)

-- Tooltip line on every item Coinhound knows -----------------------------------

if TooltipDataProcessor and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tip, data)
    if not store or not data or (issecretvalue and issecretvalue(data.id)) then return end
    local it = data.id and store.items[data.id]
    if not it then return end
    local now = time()
    local price = ns.Market(it, now) or it.m
    if not price or price == 0 then return end
    tip:AddDoubleLine("|cffffd100Coinhound|r", ("%s  ·  ~%d sold a day"):format(ns.Money(price), math.floor(ns.Rate(it, now) + 0.5)), 1, 1, 1, 1, 1, 1)
  end)
end

-- Slash commands ---------------------------------------------------------------

SLASH_COINHOUND1 = "/coinhound"
SLASH_COINHOUND2 = "/chound"
SlashCmdList.COINHOUND = function(msg)
  local cmd, arg = (msg or ""):match("^(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  local n = tonumber(arg)
  if cmd == "" then
    if ns.Toggle then ns.Toggle() end
  elseif cmd == "minprofit" and n and n >= 0 then
    DB.cfg.minProfit = math.floor(n * 10000)
    say("Minimum profit per deal: " .. ns.Money(DB.cfg.minProfit))
    ns.UpdateDeals()
  elseif cmd == "margin" and n and n >= 0 then
    DB.cfg.margin = n / 100
    say(("Every unit must make at least %d%% on what you pay."):format(n))
    ns.UpdateDeals()
  elseif cmd == "days" and n and n >= 0.5 then
    DB.cfg.days = n
    say(("Buy at most what sells in %s day(s)."):format(arg))
    ns.UpdateDeals()
  elseif cmd == "chart" and arg:match("item:(%d+)") then
    if ns.ShowChart then ns.ShowChart(tonumber(arg:match("item:(%d+)"))) end
  else
    say("/coinhound  |  /coinhound minprofit <gold>  |  /coinhound margin <percent>  |  /coinhound days <days>  |  /coinhound chart <shift-click an item>")
  end
end

function Coinhound_Toggle() if ns.Toggle then ns.Toggle() end end
