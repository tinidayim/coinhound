-- Prices, estimated sales and deals. No game calls in here except time(),
-- so tests can run all of it outside the game.
local _, ns = ...

ns.CUT = 0.05          -- the auction house keeps 5% of every sale
ns.DAY = 86400
ns.HOUR = 3600
local KEEP_DAYS = 14
local KEEP_HOURS = 48
local POINTS = 12      -- cheapest price points remembered per item
local GAP = 2 * 86400  -- scans further apart than this tell us nothing about sales

-- Weapons, armor and battle pets: every copy can differ (item level, stats,
-- breed), so one item ID does not mean one price. They are left out.
ns.SKIP_CLASS = { [2] = true, [4] = true, [17] = true }

-- Posting only accepts gold and silver, so prices end in 00 copper.
function ns.Silver(p) return math.floor(p / 100) * 100 end
function ns.SilverUp(p) return math.ceil(p / 100) * 100 end
-- The highest price that is still below `p`.
function ns.Undercut(p) return math.floor((p - 1) / 100) * 100 end

-- {[unitPrice] = qty} -> { {price, qty}, ... } cheapest first, and the total.
local function sorted(prices)
  local pts, total = {}, 0
  for p, q in pairs(prices) do pts[#pts + 1] = { p, q }; total = total + q end
  table.sort(pts, function(a, b) return a[1] < b[1] end)
  return pts, total
end

-- What the item sells for right now: the average of its cheapest 15% of units.
-- One silly cheap listing barely moves it, and the day-to-day median below
-- smooths the rest.
function ns.Snapshot(pts, total)
  local want, n, sum = math.max(1, math.ceil(total * 0.15)), 0, 0
  for _, pq in ipairs(pts) do
    local take = math.min(pq[2], want - n)
    n, sum = n + take, sum + take * pq[1]
    if n >= want then break end
  end
  return n > 0 and math.floor(sum / n) or 0
end

-- Listings that were cheap at the last scan and are gone now were most likely
-- bought. Pricier ones that vanish are more likely cancelled, so they do not count.
-- Units we bought ourselves (`it.b`) are taken off.
local function estimate(it, prices, now)
  if not it.pts or not it.t or now - it.t > GAP then return end
  local cap, sold = (it.m or 0) * 1.3, 0
  for _, pq in ipairs(it.pts) do
    if pq[1] <= cap then sold = sold + math.max(0, pq[2] - (prices[pq[1]] or 0)) end
  end
  sold = math.max(0, sold - (it.b or 0))
  if sold == 0 then return end
  local hour, day = math.floor(now / ns.HOUR), math.floor(now / ns.DAY)
  it.h[hour] = (it.h[hour] or 0) + sold
  local d = it.d[day] or { m = it.m or 0, n = 0, s = 0 }
  d.s = d.s + sold
  it.d[day] = d
end

local function prune(it, now)
  local day, hour = math.floor(now / ns.DAY), math.floor(now / ns.HOUR)
  for k in pairs(it.d) do if k <= day - KEEP_DAYS then it.d[k] = nil end end
  for k in pairs(it.h) do if k <= hour - KEEP_HOURS then it.h[k] = nil end end
end

-- Takes one full scan: seen = { [itemID] = { [unitPrice] = qty } }.
function ns.Ingest(items, seen, now)
  local day = math.floor(now / ns.DAY)
  for id, prices in pairs(seen) do
    local it = items[id] or { d = {}, h = {}, f = now }
    items[id] = it
    estimate(it, prices, now)
    local pts, total = sorted(prices)
    local m = ns.Snapshot(pts, total)
    for i = #pts, POINTS + 1, -1 do pts[i] = nil end
    it.pts, it.q, it.m, it.t, it.b = pts, total, m, now, nil
    local d = it.d[day] or { m = 0, n = 0, s = 0 }
    d.m = math.floor((d.m * d.n + m) / (d.n + 1))
    d.n = d.n + 1
    it.d[day] = d
  end
  for id, it in pairs(items) do
    if not seen[id] then
      estimate(it, {}, now)           -- sold out, or every listing ended
      it.pts, it.q, it.t, it.b = nil, 0, now, nil
    end
    prune(it, now)
    if not next(it.d) then items[id] = nil end
  end
end

-- The usual price: the median of the daily prices of the last 7 days.
-- Needs two different days, so one odd scan cannot fool it.
function ns.Market(it, now)
  local today, vals = math.floor(now / ns.DAY), {}
  for day, d in pairs(it.d) do
    if d.n > 0 and day > today - 7 then vals[#vals + 1] = d.m end
  end
  if #vals < 2 then return nil end
  table.sort(vals)
  local mid = math.floor((#vals + 1) / 2)
  return #vals % 2 == 1 and vals[mid] or math.floor((vals[mid] + vals[mid + 1]) / 2)
end

-- Estimated units sold per day over the last 7 days. Divides by at least one
-- day, so a short first evening of scans can only make it look slower, never faster.
function ns.Rate(it, now)
  local today, sold = math.floor(now / ns.DAY), 0
  for day, d in pairs(it.d) do
    if day > today - 7 then sold = sold + d.s end
  end
  local from = math.max(it.f or now, (today - 6) * ns.DAY)
  return sold / math.max(1, (now - from) / ns.DAY)
end

-- Units sold per hour for the last 24 hours, or per day for the last 7 days.
function ns.Chart(it, now, week)
  local out = {}
  if week then
    local today = math.floor(now / ns.DAY)
    for i = 6, 0, -1 do
      local d = it.d[today - i]
      out[#out + 1] = { t = (today - i) * ns.DAY, n = d and d.s or 0, m = d and d.n > 0 and d.m or nil }
    end
  else
    local hour = math.floor(now / ns.HOUR)
    for i = 23, 0, -1 do out[#out + 1] = { t = (hour - i) * ns.HOUR, n = it.h[hour - i] or 0 } end
  end
  return out
end

-- The best way to flip one item, or nil.
-- We buy the cheapest listings, then list just under the next seller who is
-- left, but never above the usual price. We only buy as many as sold in
-- `cfg.days` days, every unit must clear `cfg.margin`, and it must fit in `gold`.
function ns.Flip(it, now, cfg, gold)
  if not it.pts or not it.pts[1] then return nil end
  local market = ns.Market(it, now)
  if not market then return nil end
  local rate = ns.Rate(it, now)
  local most = math.floor(rate * cfg.days)
  if most < 1 then return nil end
  local stored = 0
  for _, pq in ipairs(it.pts) do stored = stored + pq[2] end
  local best
  local units, cost = 0, 0
  for k, pq in ipairs(it.pts) do
    local take = math.min(pq[2], most - units)
    if take <= 0 then break end
    units, cost = units + take, cost + take * pq[1]
    if cost > gold then break end
    -- who is left to sell against us
    local rival
    if take < pq[2] then rival = pq[1]
    elseif it.pts[k + 1] then rival = it.pts[k + 1][1]
    elseif stored < (it.q or 0) then break end   -- more listings we did not keep: unknown rival
    local sell = market
    if rival then sell = math.min(sell, ns.Undercut(rival)) end
    sell = ns.Silver(sell)
    local net = sell * (1 - ns.CUT)
    local profit = math.floor(units * net - cost)
    if sell > 0 and pq[1] * (1 + cfg.margin) <= net and profit >= cfg.minProfit
      and (not best or profit > best.profit) then
      best = { units = units, cost = cost, maxUnit = pq[1], sell = sell, profit = profit,
        roi = profit / cost, rate = rate, market = market }
    end
  end
  return best
end

function ns.Deals(items, now, cfg, gold, limit)
  local out = {}
  for id, it in pairs(items) do
    local d = ns.Flip(it, now, cfg, gold)
    if d then d.id = id; out[#out + 1] = d end
  end
  table.sort(out, function(a, b)
    if a.profit ~= b.profit then return a.profit > b.profit end
    return a.id < b.id
  end)
  for i = #out, (limit or 100) + 1, -1 do out[i] = nil end
  return out
end

-- After we buy, those listings are gone: take them off so the deal does not show again.
function ns.Consume(it, units)
  it.b = (it.b or 0) + units
  while units > 0 and it.pts and it.pts[1] do
    local pq = it.pts[1]
    local take = math.min(units, pq[2])
    pq[2], units, it.q = pq[2] - take, units - take, math.max(0, (it.q or 0) - take)
    if pq[2] == 0 then table.remove(it.pts, 1) end
  end
end

-- The price to list at now: the planned price, or just under a cheaper seller,
-- but never below what we paid plus the cut. nil means hold, it would lose money.
function ns.ListPrice(plan, rival, costUnit)
  local p = plan
  if rival and rival <= p then p = ns.Undercut(rival) end
  p = ns.Silver(p)
  local floor = ns.SilverUp(costUnit / (1 - ns.CUT))
  if p < floor or p < 100 then return nil, floor end
  return p, floor
end
