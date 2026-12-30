-- Optional, off by default: copy the Umbral feed's lowest buyouts into Auctionator's price
-- database, so Auctionator and the addons that take their prices from it (crafting helpers, for
-- example) have current prices without an auction house scan.
--
-- Auctionator's public API only reads prices, so this calls Auctionator.Database:SetPrice, the
-- function Auctionator's own scans record a price with. A copied price is kept like a scan made
-- today: it becomes the item's current price and today's entry in Auctionator's history, mixed
-- with your own scans of that day. It can't be taken back out.
--
-- What is copied, under the keys Auctionator's own scan records:
--   a plain item        its item id
--   random-suffix gear  "gr:<id>:<n>" for each suffix, where Auctionator keeps a price per suffix
--                       (Forever with the modern auction house; n is its number for the suffix
--                       name), and the item id: the cheapest of any suffix, with all their units
--
-- Newest wins, per item. PriceHistory.lua's hook on SetPrice calls S.Seen whenever Auctionator
-- records a price itself (a search, a scan, the selling tab), and a pass leaves an item alone
-- when that reading is newer than the feed's scan. A whole pass is skipped when your own full
-- scan is newer than the feed's. S.Source tells the tooltip which of the two a shown price is.
--
-- Price History doesn't read its own copies back: the day is marked with ns.MarkShared first, and
-- the series, the archive and the Market tab leave Auctionator's entries for marked days out.
--
-- It's switched on per realm and faction, because Auctionator keeps one database for each. A pass
-- runs at login, after a reload and when the option is switched on, and only when the feed's own
-- house is this character's faction and its scan is recent.
-- Feed price data, so the whole feature rests while the price data setting is on your Auctionator
-- scans (E.Active): nothing is copied, a running pass stops, and the tooltip note isn't shown.
-- Auctionator's own readings are still noted then, so a later pass doesn't replace a newer one.
-- Switching the setting back starts a pass.

local ADDON, ns = ...
local E = ns.Extra

local S = {}
ns.Share = S

local CHUNK = 300        -- feed rows per frame
local MAX_AGE = 3 * 3600 -- an older scan isn't recorded as today's price
S.MAX_AGE = MAX_AGE
S.WAIT = 10              -- seconds a pass waits for Auctionator's suffix names after login

local ticker          -- the running pass
local last            -- the last pass: { n, suffixed, kept, scanned, why, noNames }
local writing = false -- a SetPrice call of ours is running, not one of Auctionator's own readings
local copied = {}     -- [Auctionator key] = the price a pass of this session copied, for S.Source

local function Flags()
  local DB = ns.GetDB()
  return DB and DB.opts and DB.opts.share
end

function S.On()
  local f = Flags()
  return f and f[ns.RealmKey()] and true or false
end
function S.Running() return ticker ~= nil end
local OFF_SOURCE = "the price data setting is on your Auctionator scans"
local function FeedOn() return E and E.Active and E.Active() and true or false end
function S.Last() return last end

-- Auctionator's own readings ---------------------------------------------------
-- [Auctionator key] = when it last recorded the item itself, on this realm. Kept only while
-- sharing is on, and only while the reading is newer than the feed's loaded scan: after that the
-- next copy replaces the price, and no later scan can be older than the reading.
local function Own(create)
  local DB = ns.GetDB()
  if not (DB and DB.own) then return nil end
  local realm = ns.RealmKey()
  local t = DB.own[realm]
  if not t and create then t = {}; DB.own[realm] = t end
  return t
end

function S.Seen(key)
  if writing or type(key) ~= "string" then return end
  copied[key] = nil -- Auctionator's own reading has replaced the copy
  if not S.On() then return end
  local t = Own(true)
  if t then t[key] = time() end
end

local function FeedScan()
  local house = E and E.has and E.MAIN and E.houses[E.MAIN]
  return house and tonumber(house.scanned) or nil
end

local function PruneOwn()
  local t = Own()
  if not t then return {} end
  local now, scanned = time(), FeedScan()
  for k, at in pairs(t) do
    if type(at) ~= "number" or at > now + 300 or (scanned and at <= scanned) or (not scanned and at <= now - MAX_AGE) then
      t[k] = nil
    end
  end
  return t
end

-- The key whose price Auctionator's tooltip shows for this item, and its entry: the first of
-- Auctionator's keys for the link that has a price, in the order its tooltip tries them.
local function ShownKey(link, id)
  local adb = ns.AucDB()
  if not adb then return nil end
  local keys
  local U = Auctionator and Auctionator.Utilities
  if link and type(U) == "table" and U.DBKeyFromLink then
    pcall(U.DBKeyFromLink, link, function(k) keys = k end)
  end
  if type(keys) ~= "table" or #keys == 0 then
    id = id or (link and tonumber(string.match(link, "item:(%d+)")))
    keys = id and { tostring(id) } or {}
  end
  for _, k in ipairs(keys) do
    if adb[k] ~= nil then return k, adb[k] end
  end
  return nil
end

-- When Auctionator itself read the price it shows for this item, if that was after the feed's
-- scan, so the price is its own reading and not a copy. nil otherwise.
function S.ReadAt(link, id)
  if not (S.On() and FeedOn()) then return nil end
  local own = Own()
  local k = own and ShownKey(link, id)
  local at, scanned = k and own[k], FeedScan()
  if type(at) == "number" and (not scanned or at > scanned) then return at end
  return nil
end

-- For the tooltip, while sharing is on: where the price Auctionator shows for this item is from.
--   "own", time        Auctionator read it itself, after the feed's scan
--   "feed", time       a pass of this session copied it from the feed's scan of that time
--   "own", nil, day    neither, and Auctionator last recorded the item on a day without copies
-- nil when that can't be told: an older price from a day that has copies.
function S.Source(link, id)
  if not (S.On() and FeedOn()) then return nil end
  local at = S.ReadAt(link, id)
  if at then return "own", at end
  local k, d = ShownKey(link, id)
  if not k or type(d) ~= "table" then return nil end
  local scanned = FeedScan() -- the feed files load once a session, so every pass copied this scan
  if scanned and copied[k] ~= nil and d.m == copied[k] then return "feed", scanned end
  local newest
  for day in pairs(type(d.h) == "table" and d.h or {}) do
    day = tonumber(day)
    if day and (not newest or day > newest) then newest = day end
  end
  local shared = ns.SharedDays and ns.SharedDays()
  if newest and not (shared and shared[newest]) then return "own", nil, newest end
  return nil
end

-- Your own last full scan: the legacy auction house's, or the modern one's scan or replicate scan.
local function OwnScan()
  local st, newest = Auctionator.SavedState, nil
  if type(st) ~= "table" then return nil end
  for _, field in ipairs({ "TimeOfLastGetAllScan", "TimeOfLastBrowseScan", "TimeOfLastReplicateScan" }) do
    local t = st[field]
    if type(t) == "number" and (not newest or t > newest) then newest = t end
  end
  return newest
end

-- Why prices can't be copied right now, or nil when they can.
function S.Blocked()
  local adb = Auctionator and Auctionator.Database
  if not (adb and type(adb.SetPrice) == "function" and type(adb.db) == "table") then
    return "Auctionator's price database isn't loaded"
  end
  local house = E and E.has and E.MAIN and E.houses[E.MAIN]
  if not house then return "the feed app's data isn't loaded" end
  if not E.Active() then return OFF_SOURCE end
  local faction = UnitFactionGroup and UnitFactionGroup("player")
  if type(faction) ~= "string" or string.lower(faction) ~= house.faction then
    return "the feed is for " .. (house.label or E.HouseName(E.MAIN)) .. ", not this character's faction"
  end
  local scanned = tonumber(house.scanned)
  if not scanned then return "the feed doesn't say when it was scanned" end
  if time() - scanned > MAX_AGE then return "the feed's scan (" .. ns.When(scanned) .. ") is over 3 hours old" end
  local own = OwnScan()
  if own and own > scanned then
    return "your own Auctionator scan (" .. ns.When(own) .. ") is newer than the feed's"
  end
  return nil
end

local function Finish(result)
  if ticker then ticker:Cancel(); ticker = nil end
  last = result
  ns.Fire("SHARED", result.n or 0)
end

-- Start a pass. Returns true when one started.
function S.Run()
  if ticker then return false end
  if not S.On() then last = nil; return false end
  local own = PruneOwn() -- at every login, also when nothing can be copied
  local why = S.Blocked()
  if why then Finish({ why = why }); return false end
  if ns.HookAuctionator then ns.HookAuctionator() end -- S.Seen needs the hook on this database

  local adb, house = Auctionator.Database, E.MAIN
  local scanned = tonumber(E.houses[house].scanned)
  local ids = E.MainSnapIDs()
  local vids, variants = E.MainSnapVariants()
  if #ids == 0 and #vids == 0 then Finish({ why = "the feed has no scan of your auction house" }); return false end
  local today = ns.Today()
  local i, v, done = 1, 1, false
  local n, suffixed, kept, checked = 0, 0, 0, false
  local names, deadline, noNames -- names: Auctionator's number for each suffix name, false when it keeps none
  ns.MarkShared(today) -- before the first write, so nothing here reads a copy back as a scan

  local function Stop(why)
    done = true
    Finish({ n = n, suffixed = suffixed, kept = kept, scanned = scanned, why = why, noNames = noNames })
  end

  -- Record one price, unless Auctionator's own reading of the item is newer than the scan.
  -- Returns false when the pass has stopped.
  local function Put(key, price, qty)
    local at = own[key]
    if at and at > scanned then kept = kept + 1; return true end
    writing = true
    local ok = pcall(adb.SetPrice, adb, key, price, qty)
    writing = false
    if not ok then Stop("Auctionator didn't accept a price"); return false end
    if not checked then
      -- Check the first price went where Auctionator's readers look for it.
      checked = true
      local d = adb.db[key]
      if not (type(d) == "table" and d.m == price and type(d.h) == "table") then
        Stop("Auctionator didn't keep the price as expected"); return false
      end
      -- Auctionator numbers the day when it loads, so a session that began before midnight
      -- still records under yesterday.
      if d.h[tostring(today)] == nil then
        if d.h[tostring(today - 1)] == nil then
          n = n + 1 -- this one price is in Auctionator, under a day that isn't marked
          Stop("Auctionator recorded the price under an unexpected day"); return false
        end
        ns.MarkShared(today - 1)
      end
    end
    n = n + 1
    copied[key] = price
    return true
  end

  -- Whether Auctionator keeps a price per suffix here, the way its own key functions decide:
  -- on Forever with the modern auction house, under its number for the suffix name. It learns the
  -- names from the server at login, so a pass waits a little for them. nil: still waiting.
  local function SuffixNames()
    local U, C = Auctionator.Utilities, Auctionator.Constants
    if not (type(U) == "table" and type(C) == "table" and C.IsForever and not C.IsLegacyAH
        and type(U.SuffixesToLabel) == "table") then
      return false
    end
    if next(U.SuffixesToLabel) ~= nil then return U.SuffixesToLabel end
    deadline = deadline or (GetTime() + S.WAIT)
    if GetTime() < deadline then return nil end
    noNames = true
    return false
  end

  local function Step()
    if done then return end
    if not FeedOn() then Stop(OFF_SOURCE); return end -- the setting was switched mid-pass
    local budget = CHUNK
    -- Plain items.
    while budget > 0 and i <= #ids do
      local id = ids[i]
      i, budget = i + 1, budget - 1
      if not variants[id] then -- an item that also comes with suffixes is recorded with them below
        local snap = E.Snap(house, id) -- nil once the source is switched off mid-pass
        if snap and not Put(tostring(id), math.floor(snap.minp), snap.qty) then return end
      end
    end
    if budget <= 0 then return end
    -- Random-suffix gear, an item at a time.
    if v <= #vids and names == nil then
      names = SuffixNames()
      if names == nil then return end
    end
    while budget > 0 and v <= #vids do
      local id = vids[v]
      local bks = variants[id]
      v, budget = v + 1, budget - #bks
      local base, units, per, order
      local plain = E.Snap(house, id)
      if plain then base, units = math.floor(plain.minp), plain.qty or 0 end
      for _, bk in ipairs(bks) do
        local key = id .. ":" .. bk
        local snap = E.Snap(house, key)
        if snap then
          local price, qty = math.floor(snap.minp), snap.qty or 0
          if not base or price < base then base = price end
          units = (units or 0) + qty
          local name = names and E.SuffixName(key)
          local index = name and names[name]
          if index then
            -- Variants with the same suffix name share Auctionator's key, as in its own scan.
            local akey = "gr:" .. id .. ":" .. index
            per, order = per or {}, order or {}
            local e = per[akey]
            if e then
              if price < e[1] then e[1] = price end
              e[2] = e[2] + qty
            else
              per[akey] = { price, qty }
              order[#order + 1] = akey
            end
          end
        end
      end
      for _, akey in ipairs(order or {}) do
        local before = n
        if not Put(akey, per[akey][1], per[akey][2]) then return end
        suffixed = suffixed + (n - before)
      end
      if base and not Put(tostring(id), base, units) then return end
    end
    if i > #ids and v > #vids then Stop(nil) end
  end

  -- A step that raises ends the pass, so a ticker never raises on every frame.
  local function Safe()
    local ok, err = pcall(Step)
    if not ok then
      writing = false
      if not done then Stop("it ran into an error") end
      if geterrorhandler then geterrorhandler()(err) end
    end
  end
  ticker = C_Timer.NewTicker(0, Safe)
  Safe() -- the first chunk now: the day is marked and checked before anything else runs
  return true
end

-- Switch sharing on or off for this character's realm and faction.
function S.Set(on)
  local f = Flags()
  if not f then return end
  f[ns.RealmKey()] = on and true or nil
  if on then
    S.Run()
  else
    if ticker then ticker:Cancel(); ticker = nil end
    last = nil
    wipe(copied)
    local DB = ns.GetDB()
    if DB and DB.own then DB.own[ns.RealmKey()] = nil end
    ns.Fire("SHARED", 0)
  end
end

ns.On("LOGIN", function() S.Run() end)
-- The price data setting: off the feed, the result says why nothing is copied; back on it, a pass.
ns.On("SOURCE_CHANGED", function() if S.On() then S.Run() end end)
