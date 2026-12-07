-- The window: tabs, rows, buttons, settings, chart and the confirm window.
local T = ...
local expect = T.expect

local function byText(E, text)
  for _, o in ipairs(E.created) do if o._text == text then return o end end
end

local E = T.boot()
local ns = E.ns
expect(not CoinhoundFrame:IsShown(), "the window starts closed")
SlashCmdList.COINHOUND("")
expect(CoinhoundFrame:IsShown(), "/coinhound opens it")
local scanBtn = byText(E, "Open the Auction House")
expect(scanBtn and not scanBtn:IsEnabled(), "Scan is off away from the auction house")
SlashCmdList.COINHOUND("")
expect(not CoinhoundFrame:IsShown(), "/coinhound closes it")

E.fire("AUCTION_HOUSE_SHOW")
expect(CoinhoundFrame:IsShown(), "opens next to the auction house")
expect(scanBtn._text == "Scan Auction House" and scanBtn:IsEnabled(), "Scan is ready")
local emptyDeals = byText(E, "Open the Auction House and press Scan.\n\nCoinhound learns prices and sales from your own scans. Deals show up from your second scan on.")
expect(emptyDeals, "explains what to do before the first scan")

-- progress bar while scanning
for i = 1, 5000 do E.list(1, 1, 30000) end
ns.Scan()
CoinhoundFrame._scripts.OnUpdate(CoinhoundFrame, 1)
expect(scanBtn._text == "Waiting for the server..." and not scanBtn:IsEnabled(), "says it waits for the server: " .. scanBtn._text)
E.answer()
CoinhoundFrame._scripts.OnUpdate(CoinhoundFrame, 1)
expect(scanBtn._text == ("Scanning... %d%%"):format(math.floor(ns.Scanning() * 100)) and not scanBtn:IsEnabled(),
  "the button shows the scan is running, with its percentage: " .. scanBtn._text)
E.run(0)
CoinhoundFrame._scripts.OnUpdate(CoinhoundFrame, 1)
expect(scanBtn._text:find("Scan again in 15:00"), "then counts down to the next scan: " .. scanBtn._text)

-- a full game with deals
E = T.boot()
ns = E.ns
T.history(E)
E.market({ { 1, 10, 10000 }, { 1, 10, 30000 }, { 1, 150, 31000 }, { 2, 1, 200000 }, { 2, 1, 520000 }, { 2, 1, 530000 } })
E.scan()
local rows = E.rows("deal")
expect(#rows == 2, "two deal rows, got " .. #rows)
local first = rows[1]
expect(first.name._text:find("Recipe") and first.right._text:find("+"), "best profit first, with a green profit")
expect(first.sub._text:find("Buy 1 up to") and first.right2._text:find("sold a day"), "row says what to buy and how fast it sells")
expect(first.buy:IsEnabled() and first.list:IsEnabled(), "Buy and Buy & List are ready")

-- sort buttons
local speed = byText(E, "Speed")
speed:Click()
expect(E.DB.cfg.sort == "speed" and not speed:IsEnabled(), "Speed sort is on")
rows = E.rows("deal")
expect(rows[1].name._text:find("Silk"), "the faster seller is first now")
byText(E, "Profit"):Click()

-- clicking a row picks it for the chart; right-click ignores it
rows = E.rows("deal")
rows[2]:Click("LeftButton")
expect(rows[2].sel:IsShown() and not rows[1].sel:IsShown(), "a clicked row is highlighted")
local week7 = byText(E, "7 days")
week7:Click()
expect(not week7:IsEnabled() and byText(E, "24 hours"):IsEnabled(), "chart switches to 7 days")
rows[1]:Click("RightButton")
expect(E.DB.ignore[2] and #E.rows("deal") == 1, "right-click ignores the item")

-- Buy & List from the row: the confirm window
rows = E.rows("deal")
rows[1].list:Click()
expect(CoinhoundConfirm:IsShown() and CoinhoundConfirm.text:GetText():find("Asking"), "the confirm window opens")
expect(not rows[1].buy:IsEnabled(), "other Buy buttons wait while a purchase runs")
E.ah.search = { { unitPrice = 10000, quantity = 10 }, { unitPrice = 30000, quantity = 10 } }
E.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
E.fire("COMMODITY_PRICE_UPDATED", 10000, 100000)
expect(CoinhoundConfirm.accept:GetText() == "Confirm" and CoinhoundConfirm.cancel:IsEnabled(), "Confirm and Cancel")
CoinhoundConfirm.accept:Click()
expect(not CoinhoundConfirm.cancel:IsEnabled(), "Cancel is off while the purchase is on its way")
E.fire("COMMODITY_PURCHASE_SUCCEEDED")
expect(not CoinhoundConfirm:IsShown(), "the confirm window closes")

-- Flips tab
CoinhoundFrameTab2:Click()
expect(CoinhoundFrameTab2._text == "Flips (1)", "the tab counts the flips")
local flip = E.rows("entry")[1]
expect(flip and flip.right2._text == "In your mailbox" and not flip.post:IsEnabled(), "in the mailbox: List is off")
E.bags[1] = 10
ns.Refresh()
expect(flip.right2._text:find("In your bags") and flip.post:IsEnabled(), "in the bags: List is on")
local summary
for _, o in ipairs(E.created) do if type(o._text) == "string" and o._text:find("Last 7 days") then summary = o end end
expect(summary and summary._text:find("bought for 10g00s00c"), "the weekly summary shows what was spent")
flip.forget:Click()
expect(#E.DB.queue == 0 and #E.rows("entry") == 0, "the X removes the flip")

-- mailbox opens the Flips tab when there is something to collect
E.DB.queue[1] = { id = 1, n = 10, cost = 100000, sell = 29900, t = E.now }
E.fire("AUCTION_HOUSE_CLOSED")
expect(not CoinhoundFrame:IsShown(), "closes with the auction house")
E.bags[1] = nil
MailFrame:Show()
E.fire("MAIL_SHOW")
local collect = byText(E, "Take flips from the mailbox")
expect(CoinhoundFrame:IsShown() and CoinhoundFrame.tab == 2 and collect:IsShown(), "the mailbox opens the Flips tab with the collect button")
MailFrame:Hide()
E.fire("MAIL_CLOSED")
expect(not CoinhoundFrame:IsShown(), "and closes with the mailbox")

-- Settings tab
CoinhoundFrame:Show()
CoinhoundFrameTab3:Click()
local boxes = {}
for _, o in ipairs(E.created) do if o._scripts.OnEnterPressed then boxes[#boxes + 1] = o end end
expect(#boxes == 4, "four settings")
expect(boxes[1]._text == "1" and boxes[2]._text == "20" and boxes[3]._text == "2" and boxes[4]._text == "0", "they show the current values")
boxes[1]:SetText("7"); boxes[1]._scripts.OnEnterPressed(boxes[1])
boxes[2]:SetText("35"); boxes[2]._scripts.OnEnterPressed(boxes[2])
boxes[3]:SetText("1.5"); boxes[3]._scripts.OnEnterPressed(boxes[3])
boxes[4]:SetText("250"); boxes[4]._scripts.OnEnterPressed(boxes[4])
local c = E.DB.cfg
expect(c.minProfit == 70000 and math.abs(c.margin - 0.35) < 1e-9 and c.days == 1.5 and c.reserve == 2500000, "Enter saves each value")
expect(boxes[3]._text == "1.5", "a decimal stays a decimal")
boxes[3]:SetText("0.1"); boxes[3]._scripts.OnEnterPressed(boxes[3])
boxes[1]:SetText("abc"); boxes[1]._scripts.OnEnterPressed(boxes[1])
boxes[2]:SetText("-5"); boxes[2]._scripts.OnEnterPressed(boxes[2])
expect(c.days == 1.5 and c.minProfit == 70000 and boxes[1]._text == "7" and boxes[2]._text == "35", "bad values are refused and the box shows the old value")
local clear = byText(E, "Clear")
expect(clear:IsEnabled(), "Clear is on while an item is ignored")
clear:Click()
expect(next(E.DB.ignore) == nil and not clear:IsEnabled(), "Clear empties the ignore list")

-- nothing breaks when the window is closed
CoinhoundFrame:Hide()
ns.Refresh()
ns.SoonRefresh()
E.fire("BAG_UPDATE_DELAYED")
E.fire("GET_ITEM_INFO_RECEIVED")
E.run(1)
expect(true, "refreshing a closed window is harmless")
