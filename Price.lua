-- Prices, estimated sales and deals. Pure math: no game calls except time()
-- and date(), so the tests run all of it outside the game.
local _, ns = ...

ns.CUT = 0.05          -- the auction house keeps 5% of every sale
ns.DAY = 86400
ns.HOUR = 3600
local KEEP_DAYS = 8     -- a week of history, plus today
local KEEP_HOURS = 25
local POINTS = 12      -- cheapest price points remembered per item
local GAP = 2 * 86400  -- scans further apart than this tell us nothing about sales
local floor, max, min = math.floor, math.max, math.min

-- Weapons, armor and battle pets: every copy can differ (item level, stats,
-- breed), so one item ID does not mean one price. They are left out.
ns.SKIP_CLASS = { [2] = true, [4] = true, [17] = true }

-- Days follow your own clock, so "today" on the chart is your today.
local function tzOffset(t)
  local u, l = date("!*t", t), date("*t", t)
  local d = (l.hour - u.hour) * 3600 + (l.min - u.min) * 60
  local ld, ud = l.year * 1000 + l.yday, u.year * 1000 + u.yday
  if ld > ud then d = d + 86400 elseif ld < ud then d = d - 86400 end
  return d
end
ns.TZ = tzOffset(time())
function ns.Day(t) return floor((t + ns.TZ) / ns.DAY) end
function ns.DayStart(day) return day * ns.DAY - ns.TZ end

-- Posting only accepts gold and silver, so prices end in 00 copper.
function ns.Silver(p) return floor(p / 100) * 100 end
function ns.SilverUp(p) return math.ceil(p / 100) * 100 end
-- The highest price that is still below `p`.
function ns.Undercut(p) return floor((p - 1) / 100) * 100 end

-- {[unitPrice] = qty} -> { {price, qty}, ... } cheapest first, and the total.
local function sorted(prices)
  local pts, total, n = {}, 0, 0
  for p, q in pairs(prices) do n = n + 1; pts[n] = { p, q }; total = total + q end
  if n > 1 then table.sort(pts, function(a, b) return a[1] < b[1] end) end
  return pts, total
end

-- What the item sells for right now: the average of its cheapest 15% of units.
-- One silly cheap listing barely moves it, and the day-to-day median below
-- smooths the rest.
function ns.Snapshot(pts, total)
  local want, n, sum = max(1, math.ceil(total * 0.15)), 0, 0
  for _, pq in ipairs(pts) do
    local take = min(pq[2], want - n)
    n, sum = n + take, sum + take * pq[1]
    if n >= want then break end
  end
  return n > 0 and floor(sum / n) or 0
end

-- Listings that were cheap at the last scan and are gone now were most likely
-- bought. Pricier ones that vanish are more likely cancelled, so they do not
-- count. Our own purchases were already taken off `it.pts` (ns.Consume).
local function estimate(it, prices, now)
  if not it.pts or not it.t or now - it.t > GAP then return end
  local cap, sold = (it.m or 0) * 1.3, 0
  for _, pq in ipairs(it.pts) do
    if pq[1] <= cap then sold = sold + max(0, pq[2] - (prices[pq[1]] or 0)) end
  end
  if sold == 0 then return end
  local hour, day = floor(now / ns.HOUR), ns.Day(now)
  it.h[hour] = (it.h[hour] or 0) + sold
  local d = it.d[day] or { m = it.m or 0, n = 0, s = 0 }
  d.s = d.s + sold
  it.d[day] = d
end

-- The usual price: the median of the daily prices of the last 7 days.
-- From the first day on: until a second day is seen, it is that day's price.
function ns.Market(it, now)
  local today, vals, n = ns.Day(now), {}, 0
  for day, d in pairs(it.d) do
    if d.n > 0 and day > today - 7 then n = n + 1; vals[n] = d.m end
  end
  if n == 0 then return nil end
  table.sort(vals)
  local mid = floor((n + 1) / 2)
  return n % 2 == 1 and vals[mid] or floor((vals[mid] + vals[mid + 1]) / 2)
end

-- Estimated units sold per day over the last 7 days. Divides by at least one
-- day, so a short first evening of scans can only make it look slower, never faster.
function ns.Rate(it, now)
  local today, sold = ns.Day(now), 0
  for day, d in pairs(it.d) do
    if day > today - 7 then sold = sold + d.s end
  end
  local from = max(it.f or now, ns.DayStart(today - 6))
  return sold / max(1, (now - from) / ns.DAY)
end

local function prune(it, now)
  local day, hour = ns.Day(now), floor(now / ns.HOUR)
  for k in pairs(it.d) do if k <= day - KEEP_DAYS then it.d[k] = nil end end
  for k in pairs(it.h) do if k <= hour - KEEP_HOURS then it.h[k] = nil end end
end

-- Takes one full scan: seen = { [itemID] = { [unitPrice] = qty } }.
-- Also stores each item's usual price (it.mk) and sales a day (it.rt), so
-- deals and tooltips do not work them out again and again.
-- The work is split in steps (IngestStep) so a big auction house never
-- freezes the game for more than a moment.
function ns.IngestJob(items, seen, now)
  local ids, n = {}, 0
  for id in pairs(seen) do n = n + 1; ids[n] = id end
  return { items = items, seen = seen, now = now, day = ns.Day(now), ids = ids, i = 0, phase = 1 }
end

-- Does up to `count` items; returns true when the whole scan is in.
function ns.IngestStep(job, count)
  local items, seen, now, ids = job.items, job.seen, job.now, job.ids
  local i, last = job.i, math.min(job.i + count, #ids)
  if job.phase == 1 then
    local day = job.day
    while i < last do
      i = i + 1
      local id = ids[i]
      local prices = seen[id]
      local it = items[id]
      if not it then it = { d = {}, h = {}, f = now }; items[id] = it end
      estimate(it, prices, now)
      local pts, total = sorted(prices)
      local m = ns.Snapshot(pts, total)
      for k = #pts, POINTS + 1, -1 do pts[k] = nil end
      it.pts, it.q, it.m, it.t = pts, total, m, now
      local d = it.d[day] or { m = 0, n = 0, s = 0 }
      d.m = floor((d.m * d.n + m) / (d.n + 1))
      d.n = d.n + 1
      it.d[day] = d
    end
    job.i = i
    if i < #ids then return false end
    -- phase 2: every item we know, seen or not
    local all, n = {}, 0
    for id in pairs(items) do n = n + 1; all[n] = id end
    job.ids, job.i, job.phase = all, 0, 2
    return false
  end
  while i < last do
    i = i + 1
    local id = ids[i]
    local it = items[id]
    if not seen[id] then
      estimate(it, {}, now)           -- sold out, or every listing ended
      it.pts, it.q, it.t = nil, 0, now
    end
    prune(it, now)
    if next(it.d) then
      it.mk, it.rt = ns.Market(it, now), ns.Rate(it, now)
    else
      items[id] = nil
    end
  end
  job.i = i
  return i >= #ids
end

-- The whole scan in one go (tests, and small auction houses).
function ns.Ingest(items, seen, now)
  local job = ns.IngestJob(items, seen, now)
  while not ns.IngestStep(job, math.huge) do end
end

-- Units sold per hour for the last 24 hours, or per day for the last 7 days.
function ns.Chart(it, now, week)
  local out = {}
  if week then
    local today = ns.Day(now)
    for i = 6, 0, -1 do
      local d = it.d[today - i]
      out[#out + 1] = { t = ns.DayStart(today - i), n = d and d.s or 0, m = d and d.n > 0 and d.m or nil }
    end
  else
    local hour = floor(now / ns.HOUR)
    for i = 23, 0, -1 do out[#out + 1] = { t = (hour - i) * ns.HOUR, n = it.h[hour - i] or 0 } end
  end
  return out
end

-- The best way to flip one item, or nil.
-- We buy the cheapest listings, then list just under the next seller who is
-- left, but never above the usual price. We only buy as many as sold in
-- `cfg.days` days, every unit must clear `cfg.margin`, and it must fit in `gold`.
function ns.Flip(it, cfg, gold)
  local pts, market = it.pts, it.mk
  if not pts or not pts[1] or not market then return nil end
  local rate = it.rt or 0
  local most = floor(rate * cfg.days)
  -- quick exit for most items: even the cheapest unit is not cheap enough
  if most < 1 or pts[1][1] * (1 + cfg.margin) > market * (1 - ns.CUT) then return nil end
  local stored = 0
  for i = 1, #pts do stored = stored + pts[i][2] end
  local best
  local units, cost = 0, 0
  for k = 1, #pts do
    local pq = pts[k]
    local take = min(pq[2], most - units)
    if take <= 0 then break end
    units, cost = units + take, cost + take * pq[1]
    if cost > gold then break end
    -- who is left to sell against us
    local rival
    if take < pq[2] then rival = pq[1]
    elseif pts[k + 1] then rival = pts[k + 1][1]
    elseif stored < (it.q or 0) then break end   -- more listings we did not keep: unknown rival
    local sell = market
    if rival and rival <= sell then sell = ns.Undercut(rival) end
    sell = ns.Silver(sell)
    local net = sell * (1 - ns.CUT)
    local profit = floor(units * net - cost)
    if sell > 0 and pq[1] * (1 + cfg.margin) <= net and profit >= cfg.minProfit
      and (not best or profit > best.profit) then
      best = { units = units, cost = cost, maxUnit = pq[1], sell = sell, profit = profit,
        roi = profit / cost, rate = rate, market = market }
    end
  end
  return best
end

local ORDER = {
  profit = function(a, b) return a.profit > b.profit end,
  roi = function(a, b) return a.roi > b.roi end,
  speed = function(a, b) return a.rate > b.rate end,
}

-- The best deals, sorted by cfg.sort (profit, roi or speed). Items in
-- `ignore` are skipped.
function ns.Deals(items, cfg, gold, limit, ignore)
  local out, n = {}, 0
  for id, it in pairs(items) do
    if it.pts and it.mk and not (ignore and ignore[id]) then
      local d = ns.Flip(it, cfg, gold)
      if d then d.id = id; n = n + 1; out[n] = d end
    end
  end
  local first = ORDER[cfg.sort] or ORDER.profit
  table.sort(out, function(a, b)
    if first(a, b) then return true end
    if first(b, a) then return false end
    return a.id < b.id
  end)
  for i = n, (limit or 100) + 1, -1 do out[i] = nil end
  return out
end

-- After we buy, those listings are gone: take them off so the deal does not
-- show again, and so the next scan does not count them as other people's sales.
function ns.Consume(it, units)
  while units > 0 and it.pts and it.pts[1] do
    local pq = it.pts[1]
    local take = min(units, pq[2])
    pq[2], units, it.q = pq[2] - take, units - take, max(0, (it.q or 0) - take)
    if pq[2] == 0 then table.remove(it.pts, 1) end
  end
end

-- The price to list at now: the planned price, or just under a cheaper seller,
-- but never below what we paid plus the cut. nil means hold, it would lose money.
function ns.ListPrice(plan, rival, costUnit)
  local p = plan
  if rival and rival <= p then p = ns.Undercut(rival) end
  p = ns.Silver(p)
  local least = ns.SilverUp(costUnit / (1 - ns.CUT))
  if p < least or p < 100 then return nil, least end
  return p, least
end
