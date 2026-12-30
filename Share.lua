-- Optional, off by default: copy the Umbral feed's lowest buyouts into Auctionator's price
-- database, so Auctionator and the addons that take their prices from it (crafting helpers, for
-- example) have current prices without an auction house scan.
--
-- Auctionator's public API only reads prices, so this calls Auctionator.Database:SetPrice, the
-- function Auctionator's own scans record a price with. A copied price is kept like a scan made
-- today: it becomes the item's current price and today's entry in Auctionator's history, mixed
-- with your own scans of that day. It can't be taken back out.
--
-- Price History doesn't read its own copies back: the day is marked with ns.MarkShared first, and
-- the series, the archive and the Market tab leave Auctionator's entries for marked days out.
--
-- It's switched on per realm and faction, because Auctionator keeps one database for each. A pass
-- runs at login, after a reload and when the option is switched on, and only when the feed's own
-- house is this character's faction, its scan is recent and it's newer than your last full scan.
-- Only plain items are copied; random-suffix variants have no matching Auctionator key.
-- Feed price data, so nothing is copied while the Umbral source is off (E.Active).

local ADDON, ns = ...
local E = ns.Extra

local S = {}
ns.Share = S

local CHUNK = 300        -- items per frame
local MAX_AGE = 3 * 3600 -- an older scan isn't recorded as today's price
S.MAX_AGE = MAX_AGE

local ticker -- the running pass
local last   -- the last pass: { n = prices copied, scanned = time of the feed's scan, why = reason it stopped }

local function Flags()
  local DB = ns.GetDB()
  return DB and DB.opts and DB.opts.share
end

function S.On()
  local f = Flags()
  return f and f[ns.RealmKey()] and true or false
end
function S.Running() return ticker ~= nil end
function S.Last() return last end

-- Why prices can't be copied right now, or nil when they can.
function S.Blocked()
  local adb = Auctionator and Auctionator.Database
  if not (adb and type(adb.SetPrice) == "function" and type(adb.db) == "table") then
    return "Auctionator's price database isn't loaded"
  end
  local house = E and E.has and E.MAIN and E.houses[E.MAIN]
  if not house then return "the feed app's data isn't loaded" end
  if not E.Active() then return "the price data setting is on your Auctionator scans" end
  local faction = UnitFactionGroup and UnitFactionGroup("player")
  if type(faction) ~= "string" or string.lower(faction) ~= house.faction then
    return "the feed is for " .. (house.label or E.HouseName(E.MAIN)) .. ", not this character's faction"
  end
  local scanned = tonumber(house.scanned)
  if not scanned then return "the feed doesn't say when it was scanned" end
  if time() - scanned > MAX_AGE then return "the feed's scan (" .. ns.When(scanned) .. ") is over 3 hours old" end
  local own = Auctionator.SavedState and Auctionator.SavedState.TimeOfLastGetAllScan
  if type(own) == "number" and own > scanned then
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
  local why = S.Blocked()
  if why then Finish({ why = why }); return false end

  local adb, house = Auctionator.Database, E.MAIN
  local scanned = tonumber(E.houses[house].scanned)
  local ids = E.MainSnapIDs()
  if #ids == 0 then Finish({ why = "the feed has no scan of your auction house" }); return false end
  local today = ns.Today()
  local i, n, checked = 1, 0, false
  ns.MarkShared(today) -- before the first write, so nothing here reads a copy back as a scan

  local function Stop(why)
    i = #ids + 1
    Finish({ n = n, scanned = scanned, why = why })
  end
  local function Step()
    if i > #ids then return end
    local stop = math.min(i + CHUNK - 1, #ids)
    for j = i, stop do
      local snap = E.Snap(house, ids[j]) -- nil once the source is switched off mid-pass
      if snap then
        local key, price = tostring(ids[j]), math.floor(snap.minp)
        if not pcall(adb.SetPrice, adb, key, price, snap.qty) then
          return Stop("Auctionator didn't accept a price")
        end
        if not checked then
          -- Check the first price went where Auctionator's readers look for it.
          checked = true
          local d = adb.db[key]
          if not (type(d) == "table" and d.m == price and type(d.h) == "table") then
            return Stop("Auctionator didn't keep the price as expected")
          end
          -- Auctionator numbers the day when it loads, so a session that began before midnight
          -- still records under yesterday.
          if d.h[tostring(today)] == nil then
            if d.h[tostring(today - 1)] == nil then
              n = n + 1 -- this one price is in Auctionator, under a day that isn't marked
              return Stop("Auctionator recorded the price under an unexpected day")
            end
            ns.MarkShared(today - 1)
          end
        end
        n = n + 1
      end
    end
    i = stop + 1
    if i > #ids then Stop(nil) end
  end

  -- A step that raises ends the pass, so a ticker never raises on every frame.
  local function Safe()
    local ok, err = pcall(Step)
    if not ok then
      Stop("it ran into an error")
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
    ns.Fire("SHARED", 0)
  end
end

ns.On("LOGIN", function() S.Run() end)
