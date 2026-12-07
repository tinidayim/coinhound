-- A fake WoW client with a fake auction house, for running Coinhound in plain Lua.
-- boot() starts a fresh game: new globals, new saved data, the addon loaded again.
local T = { failures = 0, checks = 0 }

function T.expect(ok, msg)
  T.checks = T.checks + 1
  if not ok then T.failures = T.failures + 1; io.stdout:write("FAIL: ", msg, "\n") end
end

local created

-- A frame that accepts any Method() call. Lowercase fields stay nil, like real frames.
local function frame(name)
  local o = { _shown = false, _scripts = {}, _events = {}, _text = "", _enabled = true }
  local methods = {
    Show = function(s) if not s._shown then s._shown = true; if s._scripts.OnShow then s._scripts.OnShow(s) end end end,
    Hide = function(s) s._shown = false end,
    IsShown = function(s) return s._shown end,
    SetShown = function(s, v) if v then s:Show() else s:Hide() end end,
    SetScript = function(s, ev, fn) s._scripts[ev] = fn end,
    GetScript = function(s, ev) return s._scripts[ev] end,
    RegisterEvent = function(s, ev) s._events[ev] = true end,
    SetText = function(s, t) s._text = t end,
    GetText = function(s) return s._text end,
    SetEnabled = function(s, v) s._enabled = v and true or false end,
    Enable = function(s) s._enabled = true end,
    Disable = function(s) s._enabled = false end,
    IsEnabled = function(s) return s._enabled end,
    SetValue = function(s, v) s._value = v end,
    GetStringHeight = function() return 40 end,
    HasFocus = function() return false end,
    CreateFontString = function() local o = frame(); if created then created[#created + 1] = o end return o end,
    CreateTexture = function() return frame() end,
    Click = function(s, button) s._scripts.OnClick(s, button or "LeftButton") end,
  }
  setmetatable(o, { __index = function(_, k)
    if methods[k] then return methods[k] end
    if type(k) == "string" and k:match("^%u") then return function() return frame() end end
  end })
  if name then _G[name] = o end
  return o
end

-- Items of the fake game: id -> name, item class, commodity or single auctions.
T.ITEMS = {
  [1] = { name = "Silk Cloth", class = 7, commodity = true },
  [2] = { name = "Recipe: Fish Feast", class = 9, commodity = false },
  [3] = { name = "Shiny Sword", class = 2, commodity = false },
  [4] = { name = "Peacebloom", class = 7, commodity = true },
  [5] = { name = "Light Leather", class = 7, commodity = true },
}

function T.boot(opts)
  opts = opts or {}
  local E = { printed = {}, timers = {}, bags = {}, inbox = {}, ah = { listings = {}, calls = {}, search = {} } }
  created = {}
  E.created = created
  E.now = opts.now or 1796600000
  E.gold = opts.gold or 5000 * 10000
  E.ms = 0

  time = function() return E.now end
  date = os.date
  debugprofilestop = opts.realClock and function() return os.clock() * 1000 end or function() E.ms = E.ms + 1; return E.ms end
  CreateFrame = function(_, name, parent, template)
    local o = frame(name)
    if template == "ButtonFrameTemplate" then o.Inset = frame() end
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
  BreakUpLargeNumbers = function(n) return tostring(n) end
  PanelTemplates_SetNumTabs = function() end
  PanelTemplates_SetTab = function() end
  ITEM_QUALITY_COLORS = { [1] = { hex = "|cffffffff" } }
  SlashCmdList = {}
  Enum = { AuctionHouseSortOrder = { Price = 0 }, TooltipDataType = { Item = 0 } }
  TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) E.tooltipHook = fn end }
  GetRealmName = function() return "Forever" end
  GetMoney = function() return E.gold end
  print = function(s) E.printed[#E.printed + 1] = s end
  issecretvalue = function(v) return v == "SECRET" end
  CoinhoundDB = opts.db

  C_Timer = { After = function(d, fn) E.timers[#E.timers + 1] = { d = d, fn = fn } end }

  C_Item = {
    GetItemInfoInstant = function(id) local i = T.ITEMS[id]; if i then return id, "", "", "", 0, i.class, 0 end end,
    GetItemInfo = function(id) return T.ITEMS[id] and T.ITEMS[id].name, nil, 1 end,
    GetItemIconByID = function() return 134400 end,
    RequestLoadItemDataByID = function() end,
    GetItemCount = function(id) return E.bags[id] or 0 end,
  }
  C_Container = {
    GetContainerNumSlots = function(bag) return bag == 0 and 16 or 0 end,
    GetContainerItemID = function(bag, slot)
      local ids = {}
      for id, n in pairs(E.bags) do if n > 0 then ids[#ids + 1] = id end end
      table.sort(ids)
      return ids[slot]
    end,
    GetContainerNumFreeSlots = function(bag) return bag == 0 and (E.freeSlots or 10) or 0 end,
  }
  NUM_BAG_SLOTS = 4
  ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }

  local ah = E.ah
  local function call(name, ...) ah.calls[#ah.calls + 1] = { name, ... } end
  C_AuctionHouse = {
    ReplicateItems = function() call("ReplicateItems") end,
    GetNumReplicateItems = function() return #ah.listings end,
    GetReplicateItemInfo = function(i)
      local l = ah.listings[i + 1]
      return nil, nil, l.count, 1, true, 0, nil, 0, 0, l.buyout, 0, nil, nil, l.owner, nil, 0, l.id, true
    end,
    MakeItemKey = function(id) return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end,
    GetItemKeyInfo = function(key)
      local i = T.ITEMS[key.itemID]
      if i and not (E.unloaded and E.unloaded[key.itemID]) then return { itemID = key.itemID, itemName = i.name, isCommodity = i.commodity } end
    end,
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

  MailFrame = frame("MailFrame")
  AuctionHouseFrame = frame("AuctionHouseFrame")
  GetInboxNumItems = function() return #E.inbox end
  GetInboxItem = function(i, a) local m = E.inbox[i]; if m and m[a] then return "x", m[a] end end
  TakeInboxItem = function(i, a)
    local id = table.remove(E.inbox[i], a)
    E.bags[id] = (E.bags[id] or 0) + 10
    if #E.inbox[i] == 0 then table.remove(E.inbox, i) end  -- empty AH mail goes away
    E.took = (E.took or 0) + 1
  end
  ATTACHMENTS_MAX_RECEIVE = 16

  local ns = {}
  for _, file in ipairs({ "Price.lua", "Auction.lua", "UI.lua" }) do
    assert(loadfile(file))("Coinhound", ns)
  end
  ns.TZ = opts.tz or 0
  E.ns = ns

  for _, o in ipairs(created) do if o._events.PLAYER_LOGIN then E.eventFrame = o end end
  function E.fire(ev, ...) E.eventFrame._scripts.OnEvent(E.eventFrame, ev, ...) end

  -- Runs queued timers whose delay is at most `maxDelay`, including ones they queue.
  function E.run(maxDelay)
    local again = true
    while again do
      again = false
      for i, t in ipairs(E.timers) do
        if t.d <= maxDelay then table.remove(E.timers, i); t.fn(); again = true; break end
      end
    end
  end

  function E.said() return E.printed[#E.printed] or "" end
  function E.call(name) for i = #ah.calls, 1, -1 do if ah.calls[i][1] == name then return ah.calls[i] end end end
  function E.count(name) local n = 0 for _, c in ipairs(ah.calls) do if c[1] == name then n = n + 1 end end return n end
  function E.list(id, count, unit, owner) ah.listings[#ah.listings + 1] = { id = id, count = count, buyout = count * unit, owner = owner } end
  function E.market(listings) ah.listings = {}; for _, l in ipairs(listings) do E.list(l[1], l[2], l[3], l[4]) end end
  -- One second passes: the 1 second timers queued so far run (the ones they queue wait).
  function E.second()
    local due = {}
    for i = #E.timers, 1, -1 do if E.timers[i].d == 1 then table.insert(due, 1, table.remove(E.timers, i)) end end
    for _, t in ipairs(due) do t.fn() end
  end
  function E.seconds(n) for _ = 1, n do E.second() end end
  -- The server answers: the event, then the row count holds still long enough to read.
  function E.answer()
    E.fire("REPLICATE_ITEM_LIST_UPDATE")
    E.seconds(6)
  end
  function E.scan()
    E.ns.Scan()
    E.answer()
    E.run(0)
  end
  -- Frames the UI made, found by a field they carry.
  function E.rows(field)
    local out = {}
    for _, o in ipairs(created) do if rawget(o, field) ~= nil and o._shown then out[#out + 1] = o end end
    return out
  end

  E.fire("PLAYER_LOGIN")
  E.DB = CoinhoundDB
  E.store = function() return CoinhoundDB.realms.Forever end
  return E
end

-- Two days of normal prices so the next scan can find deals. Cloth usually 3g,
-- 70 sell a day; recipe usually 50g, a few sell a day.
function T.history(E)
  E.fire("AUCTION_HOUSE_SHOW")
  E.market({ { 1, 20, 30000 }, { 1, 200, 31000 }, { 2, 1, 500000 }, { 2, 1, 510000 }, { 2, 1, 520000 }, { 2, 1, 530000 } })
  E.scan()
  E.now = E.now + 86400
  E.market({ { 1, 150, 31000 }, { 2, 1, 520000 }, { 2, 1, 530000 } })   -- 70 cloth and 2 recipes sold
  E.scan()
  E.now = E.now + 3600
end

return T
