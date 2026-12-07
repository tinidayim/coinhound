-- The window: classic WoW frame with Deals, Flips and Settings tabs, a sales
-- chart, and the confirm window that every purchase and listing goes through.
local _, ns = ...

local ICON = "Interface\\Icons\\INV_Misc_Coin_02"
local W, H = 660, 600
local ROW = 46
local GREEN, GREY, GOLD, RED = "|cff1eff00", "|cff9d9d9d", "|cffffd100", "|cffff4040"

local money = ns.Money

local function colored(name, quality)
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality or 1]
  return c and c.hex and (c.hex .. name .. "|r") or name
end

local function ago(t)
  local d = time() - (t or 0)
  if d < 60 then return "just now" end
  if d < 3600 then return math.floor(d / 60) .. " min ago" end
  if d < 86400 then return math.floor(d / 3600) .. " h ago" end
  return math.floor(d / 86400) .. " days ago"
end

local function button(parent, text, w, h)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, h or 22)
  b:SetText(text)
  return b
end

-- Main window ----------------------------------------------------------------------

local f = CreateFrame("Frame", "CoinhoundFrame", UIParent, "ButtonFrameTemplate")
f:SetSize(W, H)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetMovable(true)
f:EnableMouse(true)
f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:SetClampedToScreen(true)
f:Hide()
tinsert(UISpecialFrames, "CoinhoundFrame")
if ButtonFrameTemplate_HideButtonBar then ButtonFrameTemplate_HideButtonBar(f) end
if f.SetTitle then f:SetTitle("Coinhound") elseif f.TitleText then f.TitleText:SetText("Coinhound") end
if f.SetPortraitToAsset then f:SetPortraitToAsset(ICON) end
local inset = f.Inset or f

local scanBtn = button(f, "Scan Auction House", 170)
scanBtn:SetPoint("TOPLEFT", 66, -32)
scanBtn:SetScript("OnClick", function() ns.Scan() end)

local status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
status:SetPoint("LEFT", scanBtn, "RIGHT", 10, 0)
status:SetWidth(180)
status:SetJustifyH("LEFT")

local progress = CreateFrame("StatusBar", nil, f)
progress:SetSize(170, 12)
progress:SetPoint("LEFT", scanBtn, "RIGHT", 10, -1)
progress:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
progress:SetStatusBarColor(1, 0.82, 0)
progress:SetMinMaxValues(0, 1)
progress.bg = progress:CreateTexture(nil, "BACKGROUND")
progress.bg:SetAllPoints()
progress.bg:SetColorTexture(0, 0, 0, 0.5)
progress:Hide()

-- Sort buttons: profit, margin or how fast it sells.
local sorts = {}
local sortLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
sortLabel:SetText("Sort:")
for i, s in ipairs({ { "profit", "Profit" }, { "roi", "Margin" }, { "speed", "Speed" } }) do
  local b = button(f, s[2], 62, 20)
  b.key = s[1]
  if i == 1 then b:SetPoint("TOPRIGHT", -12 - 2 * 64, -33) else b:SetPoint("LEFT", sorts[i - 1], "RIGHT", 2, 0) end
  b:SetScript("OnClick", function(self) ns.SetCfg("sort", self.key) end)
  sorts[i] = b
end
sortLabel:SetPoint("RIGHT", sorts[1], "LEFT", -6, 0)

-- A scrolling list with a pool of rows --------------------------------------------------

local function newList(height)
  local sf = CreateFrame("ScrollFrame", nil, inset, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 6, -6)
  sf:SetPoint("TOPRIGHT", -28, -6)
  sf:SetHeight(height)
  local child = CreateFrame("Frame", nil, sf)
  child:SetSize(W - 60, 1)
  sf:SetScrollChild(child)
  local empty = child:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  empty:SetPoint("TOP", 0, -50)
  empty:SetWidth(W - 120)
  empty:SetSpacing(4)
  return { sf = sf, child = child, empty = empty, rows = {} }
end

local function baseRow(list, i)
  local r = CreateFrame("Button", nil, list.child)
  r:SetSize(W - 60, ROW)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(34, 34)
  r.icon:SetPoint("LEFT", 6, 0)
  r.name = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, -2)
  r.name:SetWidth(250)
  r.name:SetJustifyH("LEFT")
  r.name:SetWordWrap(false)
  r.sub = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.sub:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 8, 2)
  r.sub:SetWidth(290)
  r.sub:SetJustifyH("LEFT")
  r.sub:SetWordWrap(false)
  r.right = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  r.right:SetPoint("TOPRIGHT", -196, -7)
  r.right:SetJustifyH("RIGHT")
  r.right2 = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  r.right2:SetPoint("BOTTOMRIGHT", -196, 8)
  r.right2:SetJustifyH("RIGHT")
  r.line = r:CreateTexture(nil, "BACKGROUND")
  r.line:SetColorTexture(1, 0.82, 0, 0.12)
  r.line:SetHeight(1)
  r.line:SetPoint("BOTTOMLEFT")
  r.line:SetPoint("BOTTOMRIGHT")
  r.sel = r:CreateTexture(nil, "BACKGROUND")
  r.sel:SetAllPoints()
  r.sel:SetColorTexture(1, 0.82, 0, 0.10)
  r.sel:Hide()
  r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  r:SetScript("OnEnter", function(self)
    if not self.id then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(self.id)
    if self.hint then GameTooltip:AddLine(self.hint, 0.6, 0.6, 0.6) end
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  list.rows[i] = r
  return r
end

local function show(list, n, emptyText)
  for i = n + 1, #list.rows do list.rows[i]:Hide() end
  list.child:SetHeight(math.max(1, n * ROW))
  list.empty:SetText(n == 0 and emptyText or "")
end

-- Deals tab ---------------------------------------------------------------------------------

local deals = newList(H - 60 - 200 - 24)
local selected

local function dealRow(i)
  local r = deals.rows[i] or baseRow(deals, i)
  if not r.buy then
    r.list = button(r, "Buy & List", 96)
    r.list:SetPoint("RIGHT", -4, 0)
    r.buy = button(r, "Buy", 60)
    r.buy:SetPoint("RIGHT", r.list, "LEFT", -4, 0)
    r.buy:SetScript("OnClick", function(self) ns.Buy(self:GetParent().deal, false) end)
    r.list:SetScript("OnClick", function(self) ns.Buy(self:GetParent().deal, true) end)
    r:SetScript("OnClick", function(self, mouse)
      if mouse == "RightButton" then ns.Ignore(self.id) return end
      selected = self.id
      ns.Refresh()
    end)
    r.hint = "Click: sales chart  ·  Right-click: ignore this item"
  end
  return r
end

local function fillDeals()
  local store, list = ns.Store(), ns.deals
  local free = ns.ahOpen and not ns.Scanning() and not ns.job
  for i, d in ipairs(list) do
    local r = dealRow(i)
    local name, icon, quality = ns.ItemInfo(d.id)
    r.id, r.deal = d.id, d
    r.icon:SetTexture(icon)
    r.name:SetText(colored(name, quality))
    r.sub:SetText(("Buy %d up to %s  ·  list at %s"):format(d.units, money(d.maxUnit), money(d.sell)))
    r.right:SetText(GREEN .. "+" .. money(d.profit) .. "|r")
    r.right2:SetText(("%d%%  ·  ~%d sold a day"):format(math.floor(d.roi * 100 + 0.5), math.floor(d.rate + 0.5)))
    r.sel:SetShown(d.id == selected)
    r.buy:SetEnabled(free)
    r.list:SetEnabled(free)
    r:Show()
  end
  local text
  if not store or not store.scanT then
    text = "Open the Auction House and press Scan.\n\nCoinhound learns prices and sales from your own scans. Deals show up from your second scan on."
  elseif not ns.Fresh() then
    text = "Your last scan is " .. ago(store.scanT) .. ". Scan again to see what is cheap right now."
  elseif ns.Learning() then
    text = "Learning prices. Scan again in 15 minutes: deals show up once Coinhound has seen what sold between two scans."
  else
    text = "No safe deals right now.\nScan again later, or lower your minimum profit in Settings."
  end
  show(deals, #list, text)
end

-- Sales chart ----------------------------------------------------------------------------------

local chart = CreateFrame("Frame", nil, inset, "BackdropTemplate")
chart:SetPoint("BOTTOMLEFT", 6, 6)
chart:SetPoint("BOTTOMRIGHT", -6, 6)
chart:SetHeight(200)
if chart.SetBackdrop and BACKDROP_TOOLTIP_0_16 then
  chart:SetBackdrop(BACKDROP_TOOLTIP_0_16)
  chart:SetBackdropColor(0, 0, 0, 0.35)
  chart:SetBackdropBorderColor(0.6, 0.5, 0.2, 0.8)
end
chart.title = chart:CreateFontString(nil, "OVERLAY", "GameFontNormal")
chart.title:SetPoint("TOPLEFT", 12, -10)
chart.title:SetWidth(380)
chart.title:SetJustifyH("LEFT")
chart.title:SetWordWrap(false)
chart.foot = chart:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
chart.foot:SetPoint("BOTTOMLEFT", 12, 8)
chart.foot:SetPoint("BOTTOMRIGHT", -12, 8)
chart.foot:SetJustifyH("LEFT")
chart.none = chart:CreateFontString(nil, "OVERLAY", "GameFontDisable")
chart.none:SetPoint("CENTER", 0, -4)
chart.none:SetWidth(W - 120)
chart.week = false
chart.dayBtn = button(chart, "24 hours", 80)
chart.weekBtn = button(chart, "7 days", 70)
chart.weekBtn:SetPoint("TOPRIGHT", -8, -6)
chart.dayBtn:SetPoint("RIGHT", chart.weekBtn, "LEFT", -2, 0)
chart.dayBtn:SetScript("OnClick", function() chart.week = false; ns.Refresh() end)
chart.weekBtn:SetScript("OnClick", function() chart.week = true; ns.Refresh() end)

local AREA_W, AREA_H = W - 70, 110
chart.area = CreateFrame("Frame", nil, chart)
chart.area:SetSize(AREA_W, AREA_H)
chart.area:SetPoint("BOTTOMLEFT", 22, 38)
chart.base = chart.area:CreateTexture(nil, "ARTWORK")
chart.base:SetColorTexture(1, 0.82, 0, 0.4)
chart.base:SetHeight(1)
chart.base:SetPoint("BOTTOMLEFT")
chart.base:SetPoint("BOTTOMRIGHT")
chart.top = chart.area:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
chart.top:SetPoint("BOTTOMLEFT", chart.area, "TOPLEFT", -12, 2)
chart.bars = {}

local function bar(i)
  local b = chart.bars[i]
  if b then return b end
  b = CreateFrame("Frame", nil, chart.area)
  b:EnableMouse(true)
  b.fill = b:CreateTexture(nil, "ARTWORK")
  b.fill:SetPoint("BOTTOMLEFT")
  b.fill:SetPoint("BOTTOMRIGHT")
  b.fill:SetColorTexture(1, 0.82, 0, 0.85)
  b.hi = b:CreateTexture(nil, "BACKGROUND")
  b.hi:SetAllPoints()
  b.hi:SetColorTexture(1, 1, 1, 0.08)
  b.hi:Hide()
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  b.label:SetPoint("TOP", b, "BOTTOM", 0, -3)
  b:SetScript("OnEnter", function(self)
    self.hi:Show()
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(self.when, 1, 0.82, 0)
    GameTooltip:AddLine(("%d sold (estimated)"):format(self.n), 1, 1, 1)
    if self.m then GameTooltip:AddLine("Price that day: " .. money(self.m), 1, 1, 1) end
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function(self) self.hi:Hide(); GameTooltip:Hide() end)
  chart.bars[i] = b
  return b
end

local function fillChart()
  local store = ns.Store()
  local it = selected and store and store.items[selected]
  chart.dayBtn:SetEnabled(chart.week)
  chart.weekBtn:SetEnabled(not chart.week)
  if not it then
    chart.title:SetText("Sales")
    chart.foot:SetText("")
    chart.top:SetText("")
    chart.none:SetText("Pick a deal to see how much of it sells.")
    for _, b in ipairs(chart.bars) do b:Hide() end
    return
  end
  local now = time()
  local name, _, quality = ns.ItemInfo(selected)
  chart.title:SetText(colored(name, quality) .. GREY .. (chart.week and "  ·  sold per day" or "  ·  sold per hour") .. "|r")
  local data = ns.Chart(it, now, chart.week)
  local most, total = 0, 0
  for _, p in ipairs(data) do most = math.max(most, p.n); total = total + p.n end
  local gap = chart.week and 10 or 3
  local w = (AREA_W - gap * (#data - 1)) / #data
  for i, p in ipairs(data) do
    local b = bar(i)
    b:SetSize(w, AREA_H)
    b:ClearAllPoints()
    b:SetPoint("BOTTOMLEFT", (i - 1) * (w + gap), 0)
    b.fill:SetHeight(math.max(1, most > 0 and p.n / most * AREA_H or 1))
    b.fill:SetAlpha(p.n > 0 and 1 or 0.25)
    b.n, b.m = p.n, p.m
    b.when = chart.week and date("%A %d %B", p.t) or (date("%H:%M", p.t) .. " - " .. date("%H:%M", p.t + 3599))
    local labelled = chart.week or (i % 4 == 0)
    b.label:SetText(labelled and (chart.week and date("%a", p.t) or date("%H:%M", p.t)) or "")
    b:Show()
  end
  for i = #data + 1, #chart.bars do chart.bars[i]:Hide() end
  chart.top:SetText(most > 0 and tostring(most) or "")
  chart.none:SetText(total == 0 and "No sales seen in this time yet. Sales show up between two scans." or "")
  local price = it.mk or it.m
  chart.foot:SetText(("Usual price %s  ·  ~%d sold a day  ·  %d listed now  ·  %s"):format(
    price and price > 0 and money(price) or "?", math.floor((it.rt or 0) + 0.5), it.q or 0,
    GREY .. "estimated from your scans|r"))
end

-- Flips tab -------------------------------------------------------------------------------------

local flips = newList(H - 60 - 24 - 44)
flips.sf:Hide()
local collect = button(inset, "Take flips from the mailbox", 220)
collect:SetPoint("BOTTOMRIGHT", -10, 10)
collect:SetScript("OnClick", function() ns.CollectMail() end)
collect:Hide()
local week = inset:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
week:SetPoint("BOTTOMLEFT", 12, 16)
week:SetWidth(W - 280)
week:SetJustifyH("LEFT")

local function flipRow(i)
  local r = flips.rows[i] or baseRow(flips, i)
  if not r.post then
    r.forget = CreateFrame("Button", nil, r, "UIPanelCloseButton")
    r.forget:SetSize(24, 24)
    r.forget:SetPoint("RIGHT", -2, 0)
    r.forget:SetScript("OnClick", function(self) ns.Forget(self:GetParent().entry) end)
    r.forget:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine("Remove from this list")
      GameTooltip:AddLine("The items stay in your bags or mailbox.", 0.6, 0.6, 0.6)
      GameTooltip:Show()
    end)
    r.forget:SetScript("OnLeave", GameTooltip_Hide)
    r.post = button(r, "List", 96)
    r.post:SetPoint("RIGHT", r.forget, "LEFT", -2, 0)
    r.post:SetScript("OnClick", function(self) ns.Post(self:GetParent().entry) end)
  end
  return r
end

local function fillFlips()
  local q = ns.Queue()
  for i, e in ipairs(q) do
    local r = flipRow(i)
    local name, icon, quality = ns.ItemInfo(e.id)
    local have = ns.InBags(e.id)
    r.id, r.entry = e.id, e
    r.icon:SetTexture(icon)
    r.name:SetText(colored(name, quality))
    r.sub:SetText(("%d bought for %s  ·  plan: %s each"):format(e.n, money(e.cost), money(e.sell)))
    local profit = math.floor(e.n * e.sell * (1 - ns.CUT) - e.cost)
    r.right:SetText(GREEN .. "+" .. money(profit) .. "|r")
    r.right2:SetText(have > 0 and (GOLD .. "In your bags|r") or "In your mailbox")
    r.post:SetEnabled(ns.ahOpen and have > 0 and not ns.job)
    r:Show()
  end
  show(flips, #q, "Nothing to list. Use Buy & List on a deal, then take it out of your mailbox.")
  local spent, listed, profit = ns.Week()
  week:SetText(("Last 7 days: bought for %s  ·  listed for %s\nProfit when it all sells: %s%s|r"):format(
    money(spent), money(listed), profit >= 0 and GREEN or RED, money(profit)))
  collect:SetShown(#q > 0 and MailFrame and MailFrame:IsShown() and not ns.Collecting())
end

-- Settings tab ------------------------------------------------------------------------------------

local settings = CreateFrame("Frame", nil, inset)
settings:SetAllPoints()
settings:Hide()

local FIELDS = {
  { key = "minProfit", label = "Minimum profit per deal", unit = "gold", get = function(v) return v / 10000 end, set = function(n) return math.floor(n * 10000) end, low = 0 },
  { key = "margin", label = "Minimum margin on what you pay", unit = "%", get = function(v) return v * 100 end, set = function(n) return n / 100 end, low = 0 },
  { key = "days", label = "Buy at most what sells in", unit = "days", get = function(v) return v end, set = function(n) return n end, low = 0.5 },
  { key = "reserve", label = "Always keep this much gold", unit = "gold", get = function(v) return v / 10000 end, set = function(n) return math.floor(n * 10000) end, low = 0 },
}

local function shortNumber(v)
  if v == math.floor(v) then return tostring(math.floor(v)) end
  return ("%.1f"):format(v)
end

for i, fd in ipairs(FIELDS) do
  local label = settings:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  label:SetPoint("TOPLEFT", 24, -24 - (i - 1) * 40)
  label:SetText(fd.label)
  local box = CreateFrame("EditBox", nil, settings, "InputBoxTemplate")
  box:SetSize(70, 20)
  box:SetPoint("TOPLEFT", 300, -20 - (i - 1) * 40)
  box:SetAutoFocus(false)
  box:SetMaxLetters(8)
  local unit = settings:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  unit:SetPoint("LEFT", box, "RIGHT", 6, 0)
  unit:SetText(fd.unit)
  local function revert(self) self:SetText(shortNumber(fd.get(ns.Cfg()[fd.key]))) end
  box:SetScript("OnEnterPressed", function(self)
    local n = tonumber(self:GetText())
    if n and n >= fd.low and n < 1e7 then ns.SetCfg(fd.key, fd.set(n)) end
    revert(self)
    self:ClearFocus()
  end)
  box:SetScript("OnEscapePressed", function(self) revert(self); self:ClearFocus() end)
  box:SetScript("OnEditFocusLost", revert)
  fd.box, fd.revert = box, revert
end

local ignored = settings:CreateFontString(nil, "OVERLAY", "GameFontNormal")
ignored:SetPoint("TOPLEFT", 24, -24 - #FIELDS * 40 - 10)
local clear = button(settings, "Clear", 80)
clear:SetPoint("TOPLEFT", 300, -20 - #FIELDS * 40 - 10)
clear:SetScript("OnClick", function() ns.ClearIgnore() end)

local help = settings:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
help:SetPoint("TOPLEFT", 24, -24 - #FIELDS * 40 - 60)
help:SetWidth(W - 90)
help:SetJustifyH("LEFT")
help:SetSpacing(4)
help:SetText(
  "Press Enter to save a value.\n\n" ..
  "Prices and sales are learned from your own scans. More scans give better numbers.\n" ..
  "Every purchase shows the real price before you confirm, and nothing is ever listed below what you paid plus the 5% cut.\n" ..
  "Right-click a deal to ignore that item.")

local function fillSettings()
  for _, fd in ipairs(FIELDS) do
    if not fd.box:HasFocus() then fd.revert(fd.box) end
  end
  local n = 0
  for _ in pairs(ns.DB.ignore) do n = n + 1 end
  ignored:SetText(("Ignored items: %d"):format(n))
  clear:SetEnabled(n > 0)
end

-- Tabs and refresh -----------------------------------------------------------------------------------

local function header()
  local store = ns.Store()
  local p = ns.Scanning()
  progress:SetShown(p ~= nil and p ~= false)
  status:SetShown(not p)
  if p then
    scanBtn:SetText(ns.ScanWaiting() and "Waiting for the server..." or ("Scanning... %d%%"):format(math.floor(p * 100)))
    scanBtn:Disable()
    progress:SetValue(p)
    return
  end
  local wait = ns.ScanWait()
  if not ns.ahOpen then scanBtn:SetText("Open the Auction House")
  elseif wait > 0 then scanBtn:SetText(("Scan again in %d:%02d"):format(math.floor(wait / 60), wait % 60))
  else scanBtn:SetText("Scan Auction House") end
  scanBtn:SetEnabled(ns.CanScan())
  if store and store.scanT then
    status:SetText(("Last scan %s  ·  %s auctions\nYour gold: %s"):format(ago(store.scanT),
      BreakUpLargeNumbers and BreakUpLargeNumbers(store.scanN or 0) or (store.scanN or 0), money(GetMoney())))
  else
    status:SetText("No scan yet.\nYour gold: " .. money(GetMoney()))
  end
  local cur = ns.Cfg().sort
  for _, b in ipairs(sorts) do b:SetEnabled(b.key ~= cur) end
end

function ns.Refresh()
  if not f:IsShown() or not ns.DB then return end
  header()
  local tab = f.tab
  deals.sf:SetShown(tab == 1)
  chart:SetShown(tab == 1)
  flips.sf:SetShown(tab == 2)
  week:SetShown(tab == 2)
  settings:SetShown(tab == 3)
  for _, b in ipairs(sorts) do b:SetShown(tab == 1) end
  sortLabel:SetShown(tab == 1)
  if tab == 1 then
    if not selected and ns.deals[1] then selected = ns.deals[1].id end
    fillDeals()
    fillChart()
    collect:Hide()
  elseif tab == 2 then
    fillFlips()
  else
    collect:Hide()
    fillSettings()
  end
  local q = #ns.Queue()
  f.tabs[2]:SetText(q > 0 and ("Flips (" .. q .. ")") or "Flips")
  if PanelTemplates_TabResize then PanelTemplates_TabResize(f.tabs[2], 0) end
end

-- Item names and bag changes arrive in bursts; redraw once when they settle.
local soon
function ns.SoonRefresh()
  if soon or not f:IsShown() then return end
  soon = true
  C_Timer.After(0.3, function() soon = nil; ns.Refresh() end)
end

local function selectTab(i)
  PanelTemplates_SetTab(f, i)
  f.tab = i
end

f.tabs = {}
for i, label in ipairs({ "Deals", "Flips", "Settings" }) do
  local t = CreateFrame("Button", "CoinhoundFrameTab" .. i, f, "PanelTabButtonTemplate")
  t:SetID(i)
  if i == 1 then t:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 12, 2) else t:SetPoint("LEFT", f.tabs[i - 1], "RIGHT", -14, 0) end
  t:SetText(label)
  if PanelTemplates_TabResize then PanelTemplates_TabResize(t, 0) end
  t:SetScript("OnClick", function()
    selectTab(i)
    PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
    ns.Refresh()
  end)
  f.tabs[i] = t
end
PanelTemplates_SetNumTabs(f, 3)
selectTab(1)

local tick = 0
f:SetScript("OnUpdate", function(_, elapsed)
  tick = tick + elapsed
  if tick >= 1 or (ns.Scanning() and tick >= 0.1) then tick = 0; header() end
end)
f:SetScript("OnShow", function() PlaySound(SOUNDKIT.IG_CHARACTER_INFO_OPEN); ns.Refresh() end)
f:SetScript("OnHide", function() PlaySound(SOUNDKIT.IG_CHARACTER_INFO_CLOSE) end)

function ns.Toggle() f:SetShown(not f:IsShown()) end

function ns.ShowChart(id)
  selected = id
  selectTab(1)
  f:Show()
  ns.Refresh()
end

-- Open next to the auction house, close with it.
function ns.OnAuctionHouse(open)
  if open then
    f:ClearAllPoints()
    if AuctionHouseFrame then f:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 8, 0) else f:SetPoint("CENTER") end
    f:Show()
  else
    f:Hide()
  end
  ns.Refresh()
end

function ns.OnMail(open)
  if open and #ns.Queue() > 0 then
    selectTab(2)
    f:ClearAllPoints()
    if MailFrame then f:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 8, 0) else f:SetPoint("CENTER") end
    f:Show()
  elseif not open and not ns.ahOpen and f.tab == 2 then
    f:Hide()
  end
  ns.Refresh()
end

-- Confirm window ------------------------------------------------------------------------------------------

local pop = CreateFrame("Frame", "CoinhoundConfirm", UIParent, "BackdropTemplate")
pop:SetSize(400, 150)
pop:SetPoint("TOP", 0, -160)
pop:SetFrameStrata("DIALOG")
pop:SetToplevel(true)
pop:EnableMouse(true)
if pop.SetBackdrop and BACKDROP_DIALOG_32_32 then pop:SetBackdrop(BACKDROP_DIALOG_32_32) end
pop:Hide()
pop.icon = pop:CreateTexture(nil, "ARTWORK")
pop.icon:SetSize(36, 36)
pop.icon:SetPoint("TOPLEFT", 24, -24)
pop.text = pop:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
pop.text:SetPoint("TOPLEFT", pop.icon, "TOPRIGHT", 12, 0)
pop.text:SetWidth(310)
pop.text:SetJustifyH("LEFT")
pop.text:SetSpacing(3)
pop.accept = button(pop, "Confirm", 120)
pop.cancel = button(pop, CANCEL or "Cancel", 120)
pop.accept:SetPoint("BOTTOMRIGHT", pop, "BOTTOM", -4, 20)
pop.cancel:SetPoint("BOTTOMLEFT", pop, "BOTTOM", 4, 20)
pop.accept:SetScript("OnClick", function() ns.Accept() end)
pop.cancel:SetScript("OnClick", function() ns.Cancel() end)

function ns.Popup(job, text, accept)
  if not job then pop:Hide(); ns.Refresh() return end
  local _, icon = ns.ItemInfo(job.id)
  pop.icon:SetTexture(icon)
  pop.text:SetText(text or "")
  pop.accept:SetShown(accept ~= nil)
  pop.accept:SetText(accept or "")
  pop.cancel:SetText(accept and (CANCEL or "Cancel") or (CLOSE or "Close"))
  pop.cancel:SetEnabled(not ns.Busy(job))  -- the click is on its way; wait for the answer
  pop:SetHeight(math.max(130, pop.text:GetStringHeight() + 96))
  if not pop:IsShown() then PlaySound(SOUNDKIT.IG_MAINMENU_OPEN) end
  pop:Show()
  ns.Refresh()
end
