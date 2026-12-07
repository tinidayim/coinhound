-- Speed at the size of a busy auction house: 300,000 auctions of 25,000 items.
-- Measured with the real clock. WoW's Lua is slower than this one, so the
-- limits leave room: what matters is that no single frame freezes the game.
local T = ...
local expect = T.expect
local out = io.stdout

local ITEMS, AUCTIONS = 25000, 300000
for id = 100, 100 + ITEMS do T.ITEMS[id] = T.ITEMS[id] or { name = "Item " .. id, class = 7, commodity = true } end

local E = T.boot({ realClock = true })
local ns = E.ns
E.fire("AUCTION_HOUSE_SHOW")

local rnd = 12345
local function random(n) rnd = (rnd * 1103515245 + 12345) % 2147483648; return rnd % n end
local function fill(shift)
  local l = {}
  for i = 1, AUCTIONS do
    local id = 100 + random(ITEMS)
    local base = 10000 + (id % 500) * 1000
    local count = 1 + random(20)
    l[i] = { id = id, count = count, buyout = count * (base + random(base // 2) + shift) }
  end
  E.ah.listings = l
  collectgarbage()   -- the fake auction house's own garbage is not the addon's
end

-- Runs the scan one frame at a time and times every frame.
local function timedScan()
  local frames, worst, last = 0, 0, 0
  local t0 = os.clock()
  ns.Scan()
  E.fire("REPLICATE_ITEM_LIST_UPDATE")
  E.seconds(4)        -- the rows hold still...
  local s = os.clock()
  E.second()          -- ...and reading starts with its first slice
  worst = (os.clock() - s) * 1000
  frames = 1
  while #E.timers > 0 do
    local t = table.remove(E.timers, 1)
    if t.d == 0 then
      s = os.clock()
      t.fn()
      last = (os.clock() - s) * 1000
      frames = frames + 1
      if last > worst then worst = last end
    end
  end
  return (os.clock() - t0) * 1000, frames, worst, last
end

fill(0)
timedScan()
E.now = E.now + 86400
fill(300)
timedScan()
E.now = E.now + 3600
fill(0)
local total, frames, worst, last = timedScan()

local items = 0
for _ in pairs(E.store().items) do items = items + 1 end
out:write(("  scan: %d auctions, %d items, %.0f ms over %d frames\n"):format(AUCTIONS, items, total, frames))
out:write(("  slowest frame %.1f ms; the last frame (prices + deals for all items) %.1f ms\n"):format(worst, last))
expect(frames > 5, "the scan is spread over many frames, got " .. frames)
expect(worst < 40, ("no frame takes long enough to notice (slowest %.1f ms)"):format(worst))

local s = os.clock()
for _ = 1, 10 do ns.Deals(E.store().items, E.DB.cfg, 1e12, 100, {}) end
local dealsMs = (os.clock() - s) * 100
out:write(("  finding deals among %d items: %.1f ms\n"):format(items, dealsMs))
expect(dealsMs < 60, ("finding deals is fast (%.1f ms)"):format(dealsMs))

local tip = { AddDoubleLine = function() end }
s = os.clock()
for i = 1, 100000 do E.tooltipHook(tip, { id = 100 + i % ITEMS }) end
local tipUs = (os.clock() - s) * 1e6 / 100000
out:write(("  tooltip line: %.2f microseconds\n"):format(tipUs))
expect(tipUs < 20, "the tooltip line is instant")

local numbers = 0
local function count(t) for _, v in pairs(t) do if type(v) == "table" then count(v) else numbers = numbers + 1 end end end
count(E.store().items)
out:write(("  saved price data: about %d values (~%.1f MB)\n"):format(numbers, numbers * 12 / 1e6))
expect(numbers < 3e6, "saved data stays small")
