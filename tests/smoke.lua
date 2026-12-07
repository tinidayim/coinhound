-- Runs Coinhound outside the game against a fake auction house.
-- Usage: lua tests/smoke.lua
-- It checks the price math, a full scan, buying (commodity and single
-- auctions), listing, the mailbox, and that the window draws. It cannot
-- check how things look.

local say = print
local failures = 0
local function expect(ok, msg)
  if not ok then failures = failures + 1; say("FAIL: " .. msg) end
end

-- Fake WoW API -------------------------------------------------------------------

local function frame(name)
  local o = { _shown = false, _scripts = {}, _events = {}, _text = "", _enabled = true }
  local methods = {
    Show = function(s) s._shown = true; if s._scripts.OnShow then s._scripts.OnShow(s) end end,
    Hide = function(s) s._shown = false end,
    IsShown = function(s) return s._shown end,
    SetShown = function(s, v) if v then s:Show() else s:Hide() end end,
    SetScript = function(s, ev, fn) s._scripts[ev] = fn end,
    RegisterEvent = function(s, ev) s._events[ev] = true end,
    SetText = function(s, t) s._text = t end,
    GetText = function(s) return s._text end,
    SetEnabled = function(s, v) s._enabled = v and true or false end,
    Enable = function(s) s._enabled = true end,
    Disable = function(s) s._enabled = false end,
    IsEnabled = function(s) return s._enabled end,
    GetStringHeight = function() return 40 end,
    HasFocus = function() return false end,
    CreateFontString = function() return frame() end,
    CreateTexture = function() return frame() end,
    Click = function(s) s._scripts.OnClick(s) end,
  }
  -- Any unknown Method() works and returns a frame; lowercase fields stay nil like on real frames.
  setmetatable(o, { __index = function(_, k)
    if methods[k] then return methods[k] end
    if k:match("^%u") then return function() return frame() end end
  end })
  if name then _G[name] = o end
  return o
end

local clock = 1796600000          -- a Saturday
time = function() return clock end
date = os.date
local created = {}
CreateFrame = function(_, name, parent)
  local o = frame(name)
  o.GetParent = function() return parent end
  created[#created + 1] = o
  return o
end
UIParent = frame()
UISpecialFrames = {}
tinsert = table.insert
SOUNDKIT = setmetatable({}, { __index = function() return 1 end })
PlaySound = function() end
GameTooltip = frame()
GameTooltip_Hide = function() end
GetCoinTextureString = function(c) return ("%dg%02ds%02dc"):format(c // 10000, c // 100 % 100, c % 100) end
PanelTemplates_SetNumTabs = function() end
PanelTemplates_SetTab = function() end
ITEM_QUALITY_COLORS = { [1] = { hex = "|cffffffff" } }
SlashCmdList = {}
Enum = { AuctionHouseSortOrder = { Price = 0 }, TooltipDataType = { Item = 0 } }
local tooltipHook
TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) tooltipHook = fn end }
GetRealmName = function() return "Forever" end
local gold = 5000 * 10000
GetMoney = function() return gold end
local printed = {}
print = function(s) printed[#printed + 1] = s end
local function lastSaid() return printed[#printed] or "" end

local timers = {}
C_Timer = { After = function(d, fn) timers[#timers + 1] = { d = d, fn = fn } end }
local function runTimers(maxDelay)
  local again = true
  while again do
    again = false
    for i, t in ipairs(timers) do
      if t.d <= maxDelay then table.remove(timers, i); t.fn(); again = true; break end
    end
  end
end

-- Items: 1 Silk Cloth (commodity), 2 a recipe (single auctions), 3 a sword (left out).
local ITEMS = {
  [1] = { name = "Silk Cloth", class = 7, commodity = true },
  [2] = { name = "Recipe: Fish Feast", class = 9, commodity = false },
  [3] = { name = "Shiny Sword", class = 2, commodity = false },
}
local bags = {}               -- itemID -> count
C_Item = {
  GetItemInfoInstant = function(id) local i = ITEMS[id]; if i then return id, "", "", "", 0, i.class, 0 end end,
  GetItemInfo = function(id) return ITEMS[id] and ITEMS[id].name, nil, 1 end,
  GetItemIconByID = function() return 134400 end,
  RequestLoadItemDataByID = function() end,
  GetItemCount = function(id) return bags[id] or 0 end,
}
C_Container = {
  GetContainerNumSlots = function(bag) return bag == 0 and 4 or 0 end,
  GetContainerItemID = function(bag, slot)
    local i = 0
    for id, n in pairs(bags) do if n > 0 then i = i + 1; if i == slot then return id end end end
  end,
  GetContainerNumFreeSlots = function() return 10 end,
}
NUM_BAG_SLOTS = 4
ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }

-- The auction house.
local ah = { listings = {}, calls = {} }
local function call(name, ...) ah.calls[#ah.calls + 1] = { name, ... } end
local function lastCall(name) for i = #ah.calls, 1, -1 do if ah.calls[i][1] == name then return ah.calls[i] end end end
C_AuctionHouse = {
  ReplicateItems = function() call("ReplicateItems") end,
  GetNumReplicateItems = function() return #ah.listings end,
  GetReplicateItemInfo = function(i)
    local l = ah.listings[i + 1]
    return nil, nil, l.count, 1, true, 0, nil, 0, 0, l.buyout, 0, nil, nil, l.owner, nil, 0, l.id, true
  end,
  MakeItemKey = function(id) return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end,
  GetItemKeyInfo = function(key) local i = ITEMS[key.itemID]; return i and { itemID = key.itemID, itemName = i.name, isCommodity = i.commodity } end,
  StartCommoditiesPurchase = function(...) call("Start", ...) end,
  ConfirmCommoditiesPurchase = function(...) call("Confirm", ...) end,
  CancelCommoditiesPurchase = function() call("CancelPurchase") end,
  SendSearchQuery = function(key) call("Search", key.itemID) end,
  GetNumItemSearchResults = function() return #ah.search end,
  GetItemSearchResultInfo = function(_, i) return ah.search[i] end,
  GetNumCommoditySearchResults = function() return #ah.search end,
  GetCommoditySearchResultInfo = function(_, i) return ah.search[i] end,
  PlaceBid = function(...) call("PlaceBid", ...) end,
  PostCommodity = function(...) call("PostCommodity", ...) return ah.warn end,
  PostItem = function(...) call("PostItem", ...) return ah.warn end,
  ConfirmPostCommodity = function(...) call("ConfirmPostCommodity", ...) end,
  ConfirmPostItem = function(...) call("ConfirmPostItem", ...) end,
}

local inbox = {}
MailFrame = frame("MailFrame")
GetInboxNumItems = function() return #inbox end
GetInboxItem = function(i, a) local m = inbox[i]; if m and m[a] then return "x", m[a] end end
TakeInboxItem = function(i, a) local id = table.remove(inbox[i], a); bags[id] = (bags[id] or 0) + 10 end
ATTACHMENTS_MAX_RECEIVE = 16

-- Load the addon ------------------------------------------------------------------

local ns = {}
for _, file in ipairs({ "Price.lua", "Auction.lua", "UI.lua" }) do
  assert(loadfile(file))("Coinhound", ns)
end

local eventFrame
for _, o in ipairs(created) do if o._events.PLAYER_LOGIN then eventFrame = o end end

-- Pure price math ---------------------------------------------------------------------

expect(ns.Undercut(12345) == 12300 and ns.Undercut(12300) == 12200, "undercut stays below and ends in 00 copper")
expect(ns.Silver(12399) == 12300 and ns.SilverUp(12301) == 12400, "silver rounding")

do
  local items, D = {}, 86400
  local t0 = 20000 * D + 3600
  ns.Ingest(items, { [1] = { [10000] = 20, [12000] = 30, [20000] = 50 } }, t0)
  local it = items[1]
  expect(it.q == 100 and it.m == 10000, "snapshot: cheapest 15 units all at 1g, got " .. tostring(it.m))
  expect(ns.Market(it, t0) == nil, "one day is not enough to trust a price")
  -- next day: the 1g ones sold, 5 of the 1g20s sold, 40 of the 2g ones vanished (cancelled, too pricey to count)
  ns.Ingest(items, { [1] = { [12000] = 25, [20000] = 10, [9000] = 5 } }, t0 + D)
  expect(it.d[20001].s == 25, "sales estimate counts only cheap listings that vanished, got " .. it.d[20001].s)
  expect(it.h[math.floor((t0 + D) / 3600)] == 25, "sales land in the hour of the scan")
  expect(ns.Market(it, t0 + D) ~= nil, "two days give a usual price")
  -- our own purchases are not counted as other people's sales
  it.b = 5
  ns.Ingest(items, { [1] = { [12000] = 25, [20000] = 10 } }, t0 + D + 1800)
  expect(it.d[20001].s == 25, "own purchases are not sales")
  -- an item that disappears entirely
  ns.Ingest(items, {}, t0 + D + 3600)
  expect(it.q == 0 and it.pts == nil and it.d[20001].s == 50, "sold out counts the cheap ones, got " .. it.d[20001].s)
  -- old days fall off
  ns.Ingest(items, { [1] = { [100] = 1 } }, t0 + 20 * D)
  expect(it.d[20001] == nil, "history older than 14 days is dropped")
end

do
  local D = 86400
  local now = 30000 * D + 7200
  local function item(pts, q, market, sold)
    local it = { pts = pts, q = q, d = {}, h = {}, f = now - 3 * D }
    it.d[30000] = { m = market, n = 2, s = sold }
    it.d[29999] = { m = market, n = 3, s = sold }
    return it
  end
  local cfg = { minProfit = 10000, margin = 0.2, days = 2 }
  -- usual price 3g; 10 units at 1g, then the next seller at 2g90s
  local it = item({ { 10000, 10 }, { 29000, 40 } }, 50, 30000, 30)
  local d = ns.Flip(it, now, cfg, 1e9)
  expect(d and d.units == 10 and d.sell == 28900 and d.cost == 100000, "flip buys the cheap ones and lists under the next seller")
  expect(d and d.profit == math.floor(10 * 28900 * 0.95 - 100000), "profit counts the 5% cut")
  expect(ns.Flip(it, now, cfg, 50000) == nil, "never more than your gold")
  -- slow seller: rate 1/day * 2 days = 2 units
  local slow = item({ { 10000, 10 }, { 29000, 40 } }, 50, 30000, 1.5)
  local s = ns.Flip(slow, now, cfg, 1e9)
  expect(s == nil or s.units <= 2, "never buys more than sells in two days")
  -- no margin: cheap one is only a little under the next seller
  local thin = item({ { 27000, 10 }, { 28000, 40 } }, 50, 30000, 30)
  expect(ns.Flip(thin, now, cfg, 1e9) == nil, "a thin margin is not a deal")
  -- the next seller is cheap: buying both is the only way
  local two = item({ { 10000, 5 }, { 10500, 5 }, { 30000, 40 } }, 50, 30000, 30)
  local t = ns.Flip(two, now, cfg, 1e9)
  expect(t and t.units == 10 and t.sell == 29900, "buys through cheap rivals to reach the real price")
  -- there are more listings we did not keep: unknown rival, no deal from the last kept point
  local cut = item({ { 10000, 5 } }, 50, 30000, 30)
  expect(ns.Flip(cut, now, cfg, 1e9) == nil, "unknown next seller is not guessed")
  -- after buying, the deal is gone
  ns.Consume(it, 10)
  expect(ns.Flip(it, now, cfg, 1e9) == nil and it.b == 10 and it.q == 40, "consumed listings drop the deal")
  -- list price
  expect(ns.ListPrice(30000, nil, 10000) == 30000, "no rival: planned price")
  expect(ns.ListPrice(30000, 25050, 10000) == 25000, "cheaper rival: just under it")
  expect(ns.ListPrice(30000, 40000, 10000) == 30000, "pricier rival: still the planned price")
  local held, floor = ns.ListPrice(30000, 10000, 10000)
  expect(held == nil and floor == 10600, "below what we paid plus the cut: hold")
end

-- The whole addon against the fake auction house ------------------------------------------

local function fireEv(ev, ...) eventFrame._scripts.OnEvent(eventFrame, ev, ...) end
expect(eventFrame, "found the event frame")

fireEv("PLAYER_LOGIN")
local DB = CoinhoundDB
expect(DB and DB.realms.Forever and DB.cfg.minProfit == 10000, "saved data is set up")

SlashCmdList.COINHOUND("")
expect(CoinhoundFrame:IsShown(), "/coinhound opens the window")
CoinhoundFrame:Hide()

fireEv("AUCTION_HOUSE_SHOW")
expect(CoinhoundFrame:IsShown(), "opens next to the auction house")

local function listing(id, count, unit, owner) ah.listings[#ah.listings + 1] = { id = id, count = count, buyout = count * unit, owner = owner } end
local function scanNow()
  ns.Scan()
  fireEv("REPLICATE_ITEM_LIST_UPDATE")
  runTimers(0)
end

-- Day 1: normal prices. Silk ~3g, recipe 50g, a sword (ignored), and one of my own.
clock = clock + 0
listing(1, 20, 30000); listing(1, 200, 31000); listing(2, 1, 500000); listing(2, 1, 520000)
listing(3, 1, 10000); listing(1, 50, 100, "Me")
for i = 1, 3000 do listing(2, 1, 600000) end   -- enough auctions to need more than one batch
scanNow()
local store = DB.realms.Forever
expect(store.items[1] and store.items[2] and not store.items[3], "the sword is left out, cloth and recipe kept")
expect(store.items[1].pts[1][1] == 30000, "my own auction is not counted")
expect(lastSaid():find("Prices are being learned"), "first day says it is learning: " .. lastSaid())
expect(not ns.CanScan(), "15 minute wait between scans")

-- Day 2 morning: the 3g cloth and 50 of the 3g10s sold.
clock = clock + 86400
ah.listings = {}
listing(1, 150, 31000)
listing(2, 1, 500000); listing(2, 1, 520000)
scanNow()
-- An hour later, someone dumps 10 cloth at 1g and a recipe at 20g.
clock = clock + 3600
ah.listings = {}
listing(1, 10, 10000); listing(1, 150, 31000); listing(1, 10, 30000)
listing(2, 1, 200000); listing(2, 1, 520000)
scanNow()
local cloth, recipe
for _, d in ipairs(ns.deals) do
  if d.id == 1 then cloth = d end
  if d.id == 2 then recipe = d end
end
expect(cloth and cloth.units == 10 and cloth.maxUnit == 10000 and cloth.sell < 30000 and cloth.sell % 100 == 0,
  "cloth deal found: buy the 10 at 1g, list under the 3g seller")
expect(recipe and recipe.units == 1, "recipe deal found")

-- Draw everything.
CoinhoundFrameTab2:Click()
CoinhoundFrameTab1:Click()

-- Buy & List the cloth (a commodity): price check, then confirm.
ns.Buy(cloth, true)
local c = lastCall("Start")
expect(c and c[2] == 1 and c[3] == 10, "starts the commodity purchase for 10")
expect(CoinhoundConfirm:IsShown(), "confirm window shows")
fireEv("COMMODITY_PRICE_UPDATED", 10000, 100000)
expect(CoinhoundConfirm.accept:IsShown() and ns.job.step == "confirm", "price is fine: Confirm is offered")
ns.Cancel()                                    -- not busy yet, so this cancels
expect(lastCall("CancelPurchase") and not ns.job, "cancel stops the purchase")

ns.Buy(cloth, true)
fireEv("COMMODITY_PRICE_UPDATED", 40000, 400000)
expect(ns.job.step == "price" and not CoinhoundConfirm.accept:IsShown(), "price went up: no Confirm")
fireEv("COMMODITY_PRICE_UPDATED", 10000, 100000)
CoinhoundConfirm.accept:Click()
expect(lastCall("Confirm") and ns.job.step == "done", "Confirm buys")
ns.Cancel()
expect(ns.job, "a purchase on its way cannot be cancelled")
fireEv("COMMODITY_PURCHASE_SUCCEEDED")
expect(not ns.job and #DB.queue == 1 and DB.queue[1].n == 10 and DB.queue[1].cost == 100000, "bought cloth is queued for listing")
expect(store.items[1].b == 10, "bought units are remembered so they are not counted as sales")
for _, d in ipairs(ns.deals) do expect(d.id ~= 1, "cloth deal is gone after buying") end

-- Buy the recipe (single auctions): search, then one click per auction.
ns.Buy(recipe, false)
expect(lastCall("Search")[2] == 2, "searches the recipe")
ah.search = {
  { auctionID = 77, buyoutAmount = 520000, quantity = 1 },                           -- too pricey
  { auctionID = 78, buyoutAmount = 200000, quantity = 1, containsOwnerItem = true }, -- mine
  { auctionID = 79, buyoutAmount = 200000, quantity = 1 },
}
fireEv("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2 })
expect(#ns.job.auctions == 1 and ns.job.auctions[1].auctionID == 79, "picks only the cheap auction that is not mine")
CoinhoundConfirm.accept:Click()
local b = lastCall("PlaceBid")
expect(b and b[2] == 79 and b[3] == 200000, "buys auction 79 at its buyout")
fireEv("AUCTION_HOUSE_PURCHASE_COMPLETED", 79)
fireEv("ITEM_PURCHASED", 2)                     -- the second event must not count twice
expect(not ns.job and #DB.queue == 1, "plain Buy does not queue a listing")
expect(lastSaid():find("Bought 1 x Recipe"), "says what was bought: " .. lastSaid())

-- Listing before the cloth is out of the mailbox is refused.
ns.Post(DB.queue[1])
expect(not ns.job and lastSaid():find("mailbox"), "cannot list from the mailbox")

-- Mailbox: take only the flips.
inbox = { { 1 }, { 5 } }
MailFrame:Show()
fireEv("MAIL_SHOW")
ns.CollectMail()
runTimers(1)
expect(bags[1] == 10 and #inbox[2] == 1, "takes the cloth, leaves other mail")

-- List the cloth: someone is at 2g50s5c now, so we go to 2g50s.
ah.search = { { unitPrice = 1000, quantity = 5, containsOwnerItem = true }, { unitPrice = 25005, quantity = 5 } }
ns.Post(DB.queue[1])
fireEv("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
expect(ns.job.price == 25000, "lists just under the cheapest other seller, got " .. tostring(ns.job.price))
CoinhoundConfirm.accept:Click()
local p = lastCall("PostCommodity")
expect(p and p[3] == 2 and p[4] == 10 and p[5] == 25000 and p[5] % 100 == 0, "posts 10 for 24h at 2g50s")
fireEv("AUCTION_HOUSE_AUCTION_CREATED", 1)
expect(#DB.queue == 0, "listed flips leave the queue")

-- Holding: when the market falls below what we paid, nothing is listed.
DB.queue[1] = { id = 1, n = 10, cost = 100000, sell = 29900, t = clock }
bags[1] = 10
ah.search = { { unitPrice = 9000, quantity = 50 } }
ns.Post(DB.queue[1])
fireEv("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
expect(ns.job.step == "hold" and not CoinhoundConfirm.accept:IsShown(), "holds instead of selling at a loss")
ns.Cancel()

-- The game asks to confirm an unusual price.
ah.search = {}
ah.warn = true
ns.Post(DB.queue[1])
fireEv("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
CoinhoundConfirm.accept:Click()
expect(ns.job.step == "warn", "the game's price warning is shown")
ah.warn = nil
CoinhoundConfirm.accept:Click()
expect(lastCall("ConfirmPostCommodity") and ns.job.step == "posting", "List anyway confirms")
-- no answer from the server: the watchdog gives up
runTimers(30)
expect(not ns.job and lastSaid():find("No answer"), "a lost answer does not hang the window")

-- Closing the auction house mid-purchase cleans up.
ns.Buy({ id = 1, units = 1, sell = 29900, maxUnit = 30000 }, false)
fireEv("AUCTION_HOUSE_CLOSED")
expect(not ns.job and not CoinhoundFrame:IsShown(), "closing the auction house cancels and hides")

-- Chart, tooltip and slash commands.
SlashCmdList.COINHOUND("chart |cffffffff|Hitem:1::::|h[Silk Cloth]|h|r")
expect(CoinhoundFrame:IsShown(), "chart command opens the window")
local week = ns.Chart(store.items[1], clock, true)
local day = ns.Chart(store.items[1], clock, false)
local soldWeek = 0
for _, x in ipairs(week) do soldWeek = soldWeek + x.n end
expect(#week == 7 and #day == 24 and soldWeek > 0, "chart has 7 days and 24 hours, with sales")
local lines = {}
tooltipHook({ AddDoubleLine = function(_, a, b) lines[#lines + 1] = b end }, { id = 1 })
expect(lines[1] and lines[1]:find("sold a day"), "item tooltip shows price and sales")
SlashCmdList.COINHOUND("minprofit 5")
expect(DB.cfg.minProfit == 50000, "minprofit sets gold")
SlashCmdList.COINHOUND("nonsense")
expect(lastSaid():find("/coinhound"), "unknown command prints help")

if failures > 0 then say(failures .. " check(s) failed") os.exit(1) end
say(("smoke ok: %d items tracked, %d deals, queue %d"):format((function() local n = 0 for _ in pairs(store.items) do n = n + 1 end return n end)(), #ns.deals, #DB.queue))
