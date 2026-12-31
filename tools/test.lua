-- Headless test of the PriceHistory addon under Lua 5.1 with a mocked WoW API.
-- Usage: lua5.1 test.lua <addon dir> <Data.lua> [DataExtra.lua]
local ADDON_DIR, DATA, EXTRA = arg[1], arg[2], arg[3]

-- Errors the addon reports through geterrorhandler (event listeners, list fetches, sheets).
local ERRORS = 0
geterrorhandler = function() return function(e) ERRORS = ERRORS + 1; print("ERROR: " .. tostring(e)) end end

-- Generic widget: unknown methods are no-ops; a few keep state.
local Obj = {}
local New
Obj.__index = function(t, k)
  local v = rawget(Obj, k)
  if v ~= nil then return v end
  if type(k) == "string" and k:match("^%u") then return function() end end -- widget methods only
end
function Obj:CreateTexture() return New(self) end
function Obj:CreateFontString() return New(self) end
function Obj:CreateLine() return New(self) end
function Obj:SetScript(n, fn) self.scripts[n] = fn end
function Obj:HookScript(n, fn)
  local old = self.scripts[n]
  self.scripts[n] = old and function(...) old(...); fn(...) end or fn
end
function Obj:GetScript(n) return self.scripts[n] end
function Obj:RegisterEvent(e) self.events = self.events or {}; self.events[e] = true end
function Obj:SetText(t)
  self.text_ = t; self.lines = { t }
  if self.isEdit and self.scripts.OnTextChanged then self.scripts.OnTextChanged(self) end
end
function Obj:GetText() return self.text_ or "" end
function Obj:Show() local was = self.shown; self.shown = true; if not was and self.scripts.OnShow then self.scripts.OnShow(self) end end
function Obj:Hide() local was = self.shown; self.shown = false; if was and self.scripts.OnHide then self.scripts.OnHide(self) end end
function Obj:IsShown() return self.shown end
function Obj:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
function Obj:SetShown(v) if v then self:Show() else self:Hide() end end
function Obj:SetParent(p) self.parent = p end
function Obj:GetParent() return self.parent end
function Obj:GetChecked() return self.checked end
function Obj:SetChecked(v) self.checked = v end
function Obj:HasFocus() return false end
function Obj:IsMouseOver() return self.mouse or false end
function Obj:GetLeft() return 0 end
function Obj:GetTop() return 0 end
function Obj:GetCenter() return 0, 0 end
function Obj:GetEffectiveScale() return 1 end
function Obj:GetFrameLevel() return self.level or 1 end
function Obj:SetFrameLevel(l) self.level = l end
function Obj:GetPoint() return "CENTER", nil, "CENTER", 0, 0 end
function Obj:SetSize(w, h) self.w, self.h = w, h end
function Obj:SetWidth(w) self.w = w end
function Obj:SetHeight(h) self.h = h end
function Obj:GetWidth() return self.w end
function Obj:GetHeight() return self.h end
function Obj:GetItem() return nil, self.link end
function Obj:SetOwner() self.lines = {} end
function Obj:AddLine(t, r, g, b) -- rgb[n]: the colour line n was added with
  self.lines[#self.lines + 1] = t or ""
  self.rgb = self.rgb or {}
  self.rgb[#self.lines] = r and { r, g, b } or nil
end
function Obj:AddDoubleLine(a, b) self.lines[#self.lines + 1] = (a or "") .. "  ||  " .. (b or "") end
function Obj:NumLines() return #self.lines end
function Obj:GetName() return self.name end
function Obj:SetFontObject(f) self.font = f end
New = function(parent) return setmetatable({ scripts = {}, lines = {}, shown = true, parent = parent }, Obj) end

local frames = {}
CreateFrame = function(kind, name, parent)
  local fr = New(parent)
  fr.kind = kind
  fr.isEdit = kind == "EditBox"
  frames[#frames + 1] = fr
  if name then _G[name] = fr end
  return fr
end
UIParent, GameTooltip, ItemRefTooltip, Minimap = New(), New(), New(), New()
GameTooltip.shown = false
-- The tooltip's line font strings, named as the game names them, and its body font.
GameTooltip.name, GameTooltipText = "GameTooltip", { font = "GameTooltipText" }
for i = 1, 40 do _G["GameTooltipTextLeft" .. i], _G["GameTooltipTextRight" .. i] = New(), New() end
UISpecialFrames, SlashCmdList = {}, {}
tinsert = table.insert
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
-- hooksecurefunc(table, name, hook) or hooksecurefunc(name, hook): the hook runs after the original.
hooksecurefunc = function(a, b, c)
  local t, name, hook = _G, a, b
  if type(a) == "table" then t, name, hook = a, b, c end
  local orig = t[name]
  t[name] = function(...) local r = { orig(...) }; hook(...); return unpack(r) end
end
GetTime = os.clock
time, date = os.time, os.date
GetCursorPosition = function() return CURSOR_X or 0, 0 end
GetRealmName = function() return "Test" end
UnitFactionGroup = function() return "Horde" end
UnitClass = function() return "Priest", "PRIEST" end
-- Like WoW Forever: UnitName gives the first name and the surname, and senders are "First Surname"
-- with no realm.
UnitName = function() return "Tester", "Smith" end
IsInGuild = function() return true end
Ambiguate = function(name) return (name:gsub("%-.*$", "")) end
-- Chat: what the addon sends is recorded. Like Forever's client, chat goes out through
-- C_ChatInfo.SendChatMessage and there's no global SendChatMessage. Addon messages (the claims
-- copies use to agree who answers) are recorded too, and the chat frame keeps what it shows.
-- Forever reports addon messages as restricted while guild addon messages still go out, so the
-- flag is on here and sends return ADDON_RESULT (0 = sent).
local SENT, ADDONMSG, SHOWN, CHAT_LOCKDOWN, ADDON_RESTRICTED, ADDON_RESULT = {}, {}, {}, false, true, 0
C_ChatInfo = {
  SendChatMessage = function(msg, chan, _, target) SENT[#SENT + 1] = { msg = msg, chan = chan, target = target } end,
  InChatMessagingLockdown = function() return CHAT_LOCKDOWN end,
  RegisterAddonMessagePrefix = function(p) C_ChatInfo.prefix = p; return true end,
  SendAddonMessage = function(prefix, text, chan)
    if ADDON_RESULT == 0 then ADDONMSG[#ADDONMSG + 1] = { prefix = prefix, text = text, chan = chan } end
    return ADDON_RESULT
  end,
  AreOutgoingAddonChatMessagesRestricted = function() return ADDON_RESTRICTED end,
}
SendChatMessage = nil
GetNormalizedRealmName = function() return "TestRealm" end
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) SHOWN[#SHOWN + 1] = m end }
local SECRET = {}
issecretvalue = function(v) return SECRET[v] or false end
RAID_CLASS_COLORS = { PRIEST = { colorStr = "ffffffff" }, WARRIOR = { colorStr = "ffc69b6d" } }
InCombatLockdown = function() return false end
Enum = { TooltipDataType = { Item = 0 } }
local tooltipCB
TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) tooltipCB = fn end }
local tickers, afters = {}, {}
C_Timer = {
  NewTicker = function(_, fn) local tk = { dead = false }; function tk:Cancel() self.dead = true end; tickers[#tickers + 1] = { tk, fn }; return tk end,
  After = function(_, fn) afters[#afters + 1] = fn end,
}
local function RunTimers()
  for _ = 1, 100000 do
    local busy = false
    for _, t in ipairs(tickers) do if not t[1].dead then busy = true; t[2]() end end
    local a = afters; afters = {}
    for _, fn in ipairs(a) do busy = true; fn() end
    if not busy then return end
  end
  error("timers never finished")
end

local NAMES = {}
C_Item = {
  GetItemInfoInstant = function(id) return id, "", "", "", 1, 7, 0 end, -- everything is trade goods
  GetItemQualityByID = function() return 1 end,
  IsItemDataCachedByID = function() return true end,
  GetItemNameByID = function(id) return NAMES[id] end,
  GetItemIconByID = function() return 134400 end,
}
-- Sell prices (what a vendor pays): Black Lotus 10s; everything else none.
local SELL = { [13468] = 1000 }
GetItemInfo = function(id) return NAMES[id], nil, 1, nil, nil, nil, nil, nil, nil, nil, SELL[id] or 0 end
ITEM_QUALITY_COLORS = {}
GetProfessions = function() return 1, 2 end
GetProfessionInfo = function(i) if i == 1 then return "Alchemy", nil, 300 else return "Herbalism", nil, 300 end end

-- Bags: Dreamfoil x20 and x15, Arcanite Bar x3, a soulbound item, Major Mana Potion x5.
local BAG = { { 13463, 20 }, { 12360, 3 }, { 6948, 1, true }, { 13444, 5 }, { 13463, 15 } }
C_Container = {
  GetContainerNumSlots = function(bag) return bag == 0 and #BAG or 0 end,
  GetContainerItemInfo = function(bag, slot)
    local b = BAG[slot]
    if bag ~= 0 or not b then return nil end
    return { itemID = b[1], stackCount = b[2], isBound = b[3] or false }
  end,
}

-- Mock Auctionator: the price database holds Dreamfoil only, with a one-off cheap listing in some
-- scans on day 2534 (l far below h) and a whole odd day on 2530 (all scans cheap). Tabs and the
-- public API record what Price History asks of them.
local function days(t) local o = {} for k, v in pairs(t) do o[tostring(k)] = v end return o end
-- Database.SetPrice records a price as Auctionator's own does (Source/Database/Mixin.lua, without
-- the pruning): under the day Auctionator numbered when it loaded (AUC.day; today when unset).
-- AUC.setPrice counts the calls; AUC.refuse makes it raise, AUC.ignore makes it keep nothing and
-- AUC.vanish makes the database's table go missing after the write.
local AUC = { tabs = {}, searches = {}, lists = {}, setPrice = 0 }
Auctionator = {
  State = { CurrentRealm = "EU PvP Horde" },
  SavedState = { TimeOfLastGetAllScan = os.time() - 1800 },
  Database = { db = { ["13463"] = {
    h = days({ [2527] = 4900, [2528] = 4950, [2529] = 4600, [2530] = 1200, [2531] = 4700, [2532] = 5300, [2533] = 6300, [2534] = 6400, [2535] = 7500, [2536] = 6900, [2537] = 7000 }),
    l = days({ [2534] = 1100, [2537] = 6800 }),
    a = days({ [2533] = 6100, [2534] = 13800, [2535] = 13600, [2536] = 19800, [2537] = 10700 }),
    m = 6800,
  } },
  SetPrice = function(self, dbKey, buyoutPrice, available)
    AUC.setPrice = AUC.setPrice + 1
    if AUC.refuse then error("SetPrice refused") end
    if AUC.ignore then return end
    local day = tostring(AUC.day or math.floor((time() - os.time({ year = 2020, month = 1, day = 1, hour = 0 })) / 86400))
    local p = self.db[dbKey]
    if not p then p = { l = {}, h = {}, a = {}, m = 0 }; self.db[dbKey] = p end
    p.m = buyoutPrice
    local hi = p.h[day]
    if hi == nil or buyoutPrice > hi then p.h[day] = buyoutPrice; hi = buyoutPrice end
    if buyoutPrice < hi and (p.l[day] == nil or buyoutPrice < p.l[day]) then p.l[day] = buyoutPrice end
    if available ~= nil then p.a[day] = math.max(p.a[day] or 0, available) end
    if AUC.vanish then self.db = nil end
  end },
  -- The tooltip's "Auction" line, as Source/Tooltips/Main.lua adds it. AUC.noAuctionTips: the
  -- player switched Auctionator's auction tooltips off.
  Config = { Options = { AUCTION_TOOLTIPS = "auction_tooltips" }, Get = function(o) return o == "auction_tooltips" and not AUC.noAuctionTips end },
  Tooltip = { AddAuctionTip = function(tt, price, countString, cannotAuction)
    if cannotAuction then return end
    if not Auctionator.Config.Get(Auctionator.Config.Options.AUCTION_TOOLTIPS) then return end
    tt:AddDoubleLine("Auction" .. (countString or ""), price and (price .. "c") or "unknown")
  end },
  Tabs = { State = { knownTabs = {} }, Register = function(d) table.insert(AUC.tabs, d) end },
  API = { v1 = {
    MultiSearchExact = function(_, terms) AUC.searches[#AUC.searches + 1] = terms[1] end,
    ConvertToSearchString = function(_, t) return '"' .. t.searchString .. '"' .. (t.maxPrice and (";;;;;;;;" .. t.maxPrice / 10000) or "") end,
    CreateShoppingList = function(_, name, terms) AUC.lists[name] = terms end,
    -- Auctionator's merchant cache: what vendors charge (Black Lotus at 45g, as a Forever
    -- vendor sells it; Imbued Vial at 20s).
    GetVendorPriceByItemID = function(_, id) return ({ [13468] = 450000, [18256] = 2000 })[id] end,
  } },
}

AUC.rawSetPrice = Auctionator.Database.SetPrice -- before Price History hooks it

local ns = {}
local function load(path)
  local fn = assert(loadfile(path))
  fn("PriceHistory", ns)
end
local t0 = os.clock()
load(DATA)
-- Without the live feed, the prices are the seed Data.lua's, which end in December 2026. The clock then
-- stands at noon on the day after its last one, so ranges like 7D find prices whenever the test runs.
if not EXTRA then
  local day0 = os.time({ year = 2020, month = 1, day = 1, hour = 0 }) -- as in PriceHistory.lua
  local now = day0 + (PriceHistory_Data.base + PriceHistory_Data.n) * 86400 + 43200
  time = function(t) return t and os.time(t) or now end
  Auctionator.SavedState.TimeOfLastGetAllScan = now - 1800
  print("clock set to " .. date("%d %b %Y %H:%M", now) .. ", the day after the seed's last prices")
end
for id, name in pairs(PriceHistory_Data.names) do NAMES[id] = name end
if EXTRA then load(EXTRA); for id, name in pairs(PriceHistory_Extra.names or {}) do NAMES[id] = NAMES[id] or name end end
print(string.format("data files loaded in %.2fs, Lua memory %.0f MB", os.clock() - t0, collectgarbage("count") / 1024))
-- Load in .toc order.
for line in io.lines(ADDON_DIR .. "/PriceHistory.toc") do
  if not line:match("^##") and line:match("%.lua$") and not line:match("^Data") then
    load(ADDON_DIR .. "/" .. line:gsub("\\", "/"))
  end
end
local UI = ns.UI

local ev
for _, fr in ipairs(frames) do if fr.scripts.OnEvent and not ev then ev = fr end end
ev.scripts.OnEvent(ev, "ADDON_LOADED", "PriceHistory")
ev.scripts.OnEvent(ev, "PLAYER_LOGIN")
RunTimers()

local function g(c) return c and string.format("%.2fg", c / 10000) or "-" end
local function dump(s, from)
  for _, e in ipairs(s) do
    if e.day >= from then
      print(string.format("  %s day %d  price %-7s low %-7s med %-7s qty %-6s %s%s%s", os.date("%d %b", ns.DAY0 + e.day * 86400 + 43200), e.day,
        g(e.price), g(e.low), g(e.med), tostring(e.qty or "-"), e.src, e.thin and "  THIN" or "", e.odd and "  ODD" or ""))
    end
  end
end
local function tip() for _, l in ipairs(GameTooltip.lines) do print("    " .. l) end end
local function rows(n)
  for i = 1, n do
    local r = UI.list.rows[i]
    if r and r.shown and r.item then print(string.format("    %-40s %-22s | %s  %s", r.name:GetText(), r.sub:GetText(), r.right:GetText(), r.right2:GetText())) end
  end
end
local function sheet(lines) for _, l in ipairs(lines) do print("    " .. l) end end
local function check(ok, what) print("  " .. (ok and "pass" or "FAIL") .. ": " .. what); if not ok then ERRORS = ERRORS + 1 end end

print("== Dreamfoil, external (Umbral) source")
local s = ns.Series("13463")
dump(s, 2529)
local sum = ns.Summary(s)
print("  latest", g(sum.last.price), "median", g(sum.med), "pct", sum.pct and string.format("%+.0f%%", sum.pct * 100), ns.Stamp(sum.last))

print("== Dreamfoil, Auctionator source")
SlashCmdList.PRICEHISTORY("source auctionator")
s = ns.Series("13463")
dump(s, 2527)
sum = ns.Summary(s)
print("  latest", g(sum.last.price), "median", g(sum.med), ns.Stamp(sum.last))
SlashCmdList.PRICEHISTORY("source external")

print("== Other auction houses (off by default)")
-- Only your own faction's house shows until the others are added in the settings.
local houseSettings = {}
for _, def in ipairs(UI.settings) do
  if def.kind == "toggle" and def.label:find("^Show the .* auction house$") then houseSettings[#houseSettings + 1] = def end
end
if EXTRA then
  local E = ns.Extra
  print("  settings:", (function() local t = {} for _, def in ipairs(houseSettings) do t[#t + 1] = def.label .. " = " .. tostring(def.get()) end return table.concat(t, "; ") end)())
  check(#houseSettings == #E.OtherHouseIDs() and #houseSettings > 0, "one setting per other house")
  local allOff = true
  for _, def in ipairs(houseSettings) do if def.get() then allOff = false end end
  check(allOff, "other houses are off by default")
  check(#E.OtherHouses("13463") == 0 and not E.Snap(E.NEUTRAL, 13463) and #E.HouseDays(E.NEUTRAL, 13463) == 0,
    "no prices from hidden houses")
  check(E.Snap(E.MAIN, 13463) ~= nil, "your own house still shows")
  SlashCmdList.PRICEHISTORY("13463")
  local ovh = UI.detailPane.pages.overview
  check(#(ovh.chart.spec.overlays or {}) == 0 and not ovh.houses:IsShown(), "no house lines on the chart, and no Houses button")
  local Mk = ns.Market
  Mk.Invalidate()
  local arbs = 0
  Mk.Ideas(function() end)
  RunTimers()
  local ideas = Mk.Ideas() or {}
  for _, r in ipairs(ideas) do if r.kind == "arb" then arbs = arbs + 1 end end
  check(#ideas > 0 and arbs == 0, "no cross-house flips without the neutral house (" .. arbs .. " of " .. #ideas .. " ideas)")
  -- Add them back; the rest of the test runs with every house shown.
  for _, def in ipairs(houseSettings) do def.set(true) end
  check(E.Snap(E.NEUTRAL, 13463) ~= nil and #E.OtherHouses("13463") == #houseSettings, "added houses show again")
else
  check(#houseSettings == 0, "no house settings without DataExtra.lua")
end

print("== Window: item page for Dreamfoil")
SlashCmdList.PRICEHISTORY("13463")
local win, d = PriceHistoryFrame, UI.detailPane
check(win:IsShown() and UI.host == "window", "standalone window shown")
print("  header:", d.header.name:GetText(), "/", d.header.sub:GetText())
local ov = d.pages.overview
print("  stats:", ov.statText)
print("  advice 1:", ov.advice.line1:GetText())
print("  advice 2:", ov.advice.line2:GetText())
local spec = ov.chart.spec
print(string.format("  chart: %d points, range %d-%d, style %s, volume %s, overlays %d (%s), legend main %s",
  #spec.points, spec.from, spec.to, spec.style, tostring(ov.chart.view and ov.chart.view.hasVol), #(spec.overlays or {}),
  (function() local t = {} for _, o in ipairs(spec.overlays or {}) do t[#t + 1] = o.label .. " " .. #o.points end return table.concat(t, ", ") end)(),
  tostring(spec.mainLabel)))
print("  header source:", UI.header.source.value, " status:", UI.header.status.text:GetText())

print("== Chart hover on 9 Dec")
local v = ov.chart.view
ov.chart.hit.mouse = true
CURSOR_X = (2534 - v.from) * v.bw + v.bw / 2
ov.chart.hit.scripts.OnUpdate(ov.chart.hit)
tip()
ov.chart.hit.mouse = false

print("== Chart range and options")
for _, b in ipairs(ov.ranges.buttons) do if b.value == "7D" then b.scripts.OnClick(b) end end
print("  7D:", #ov.chart.spec.points, "points, view", ov.chart.view.n, "days, stats", ov.statText)
ov.style.scripts.OnClick(ov.style)
print("  style now", ov.chart.spec.style, " button", ov.style.text:GetText())
ov.style.scripts.OnClick(ov.style)

print("== Hourly ranges")
-- Hourly prices live in DataExtra.lua; without it (CI) the chart says where they come from.
if not EXTRA then
  for _, b in ipairs(ov.ranges.buttons) do if b.value == "48H" then b.scripts.OnClick(b) end end
  local msg = ov.chart.spec.message
  print("  48H without DataExtra.lua:", (tostring(msg):gsub("\n", " / ")))
  check(msg and msg:find("Umbral feed") ~= nil, "hourly ranges explain they need the Umbral feed")
else
local hmeta = select(2, ns.Extra.Hourly(13463))
local scannedHours = {}
for x = 0, hmeta.n - 1 do if hmeta.scanned[x] then scannedHours[#scannedHours + 1] = date("%H:%M", hmeta.base + x * hmeta.step) end end
print(string.format("  feed: %d hours from %s, %d scans (header says %s): %s", hmeta.n, date("%d %b %H:%M", hmeta.base), #scannedHours, tostring(hmeta.scans), table.concat(scannedHours, " ")))
check(#scannedHours == hmeta.scans, "scanned hours found match the feed's scan count")
for _, rg in ipairs({ "12H", "24H", "48H" }) do
  for _, b in ipairs(ov.ranges.buttons) do if b.value == rg then b.scripts.OnClick(b) end end
  local sp, cv = ov.chart.spec, ov.chart.view
  print(string.format("  %s: %s", rg, sp.message or string.format("x %d..%d, %d points, labels %s .. %s, stats %s",
    sp.from, sp.to, #sp.points, sp.labelX(sp.from), sp.labelX(sp.to), ov.statText)))
  check(sp.gaps and cv and cv.n == tonumber(rg:match("%d+")), rg .. " spans " .. rg:match("%d+") .. " hours with gaps on")
end
-- Hover the newest hour (scanned) and the one before it (scanned or not).
local cv = ov.chart.view
ov.chart.hit.mouse = true
for _, x in ipairs({ cv.to, cv.to - 1 }) do
  ov.chart.hover = nil
  GameTooltip.lines = {}
  CURSOR_X = (x - cv.from) * cv.bw + cv.bw / 2
  ov.chart.hit.scripts.OnUpdate(ov.chart.hit)
  print("  hover hour " .. x .. (hmeta.scanned[x] and " (scanned)" or " (no scan)") .. ":")
  tip()
end
ov.chart.hit.mouse = false
check(GameTooltip.lines[1] and true, "hourly hover fills the tooltip")

-- Hours without hourly data (the PC was off): backfilled items have real points there, the
-- rest take the day's value as dimmed estimates that stay out of the stats.
for _, id in ipairs({ 13463, 13468 }) do
  local _, m = ns.Extra.Hourly(id)
  local sp, vw = UI.ChartSpec(tostring(id), "48H")
  local nEst, estOk, missing = 0, true, 0
  for _, e in ipairs(sp.points or {}) do
    if e.est then
      nEst = nEst + 1
      if m.Known(e.x) or not (e.price > 0) then estOk = false end
    end
  end
  for _, e in ipairs(vw) do if e.est then estOk = false end end
  for x = sp.from or 0, sp.to or -1 do if not m.Known(x) then missing = missing + 1 end end
  print(string.format("  %s: backfilled up to %s, %d hours without hourly data, %d daily estimates, %d real points, stats count %s",
    ns.NameOf(tostring(id)), tostring(m.known), missing, nEst, #vw, tostring(sp.countText)))
  check(estOk, ns.NameOf(tostring(id)) .. ": estimates only in hours without hourly data, none in the stats")
  check(missing == 0 or nEst > 0, ns.NameOf(tostring(id)) .. ": hours without hourly data are filled from the daily values")
  if nEst > 0 then
    ov.chart:SetData(sp)
    local cv = ov.chart.view
    for _, e in ipairs(sp.points) do
      if e.est then
        ov.chart.hit.mouse, ov.chart.hover, GameTooltip.lines = true, nil, {}
        CURSOR_X = (e.x - cv.from) * cv.bw + cv.bw / 2
        ov.chart.hit.scripts.OnUpdate(ov.chart.hit)
        ov.chart.hit.mouse = false
        print("  hover hour " .. e.x .. " (daily estimate):")
        tip()
        check(GameTooltip.lines[2] and GameTooltip.lines[2]:find("Day's market price") ~= nil, "an estimated hour says it shows the day's price")
        break
      end
    end
  end
end
end

print("== Hourly backfill list")
-- At logout the addon saves the items whose missed hours the feed app backfills.
local hdb = ns.GetDB()
local oldWatch, oldRecent = hdb.watch, hdb.recent
hdb.watch = { ["13468"] = true, ["13463"] = true }
hdb.recent = { "13463", "gr:12345:7", "12345:12718", "2589" }
ns.Extra.SaveHourlyWant()
print("  hourlyWant:", hdb.hourlyWant)
check(hdb.hourlyWant and hdb.hourlyWant:match("^13463,13468,2589") ~= nil, "watchlist, then recent base items, no variants or repeats")
hdb.recent = {}
for i = 1, 100 do hdb.recent[i] = tostring(1000 + i) end
ns.Extra.SaveHourlyWant()
local nWant = select(2, hdb.hourlyWant:gsub("%d+", ""))
check(nWant == 60, "at most 60 items (" .. nWant .. ")")
hdb.watch, hdb.recent, hdb.hourlyWant = oldWatch, oldRecent, nil
for _, b in ipairs(ov.ranges.buttons) do if b.value == "30D" then b.scripts.OnClick(b) end end

print("== Vendor prices")
local M = ns.Market
print("  Black Lotus: vendor pays", g(M.VendorPrice(13468)), " merchant charges", g(M.MerchantPrice(13468)), " price of", g((M.PriceOf(13468))))
check(M.VendorPrice(13468) == 1000, "vendor sell price comes from the game, not Auctionator's merchant cache")
local bl = M.Evaluate({ id = 13468, price = 110000, prev = { 110000, 112000, 111000, 109000 }, qtyNow = 400, qtyPrev = { 400, 420, 380, 410 }, presence = 1 }, { minProfit = 10000, minValue = 0, minLiq = 0, floor = 0 }, ns.Today())
check(bl.kind ~= "vendor", "Black Lotus at 11g is no vendor flip (" .. tostring(bl.verdict) .. ")")
local vf = M.Evaluate({ id = 13468, price = 500, prev = {}, qtyNow = 3, presence = 1 }, { minProfit = 1, minValue = 0, minLiq = 0, floor = 0 }, ns.Today())
check(vf.kind == "vendor" and vf.sell == 1000, "a listing below the 10s sell price is a vendor flip")
-- Comparing with the auction house needs today's prices from the live feed.
if EXTRA then
  local vp, vest = M.PriceOf(18256)
  print("  Imbued Vial: price of", g(vp), vest and "(vendor)" or "", " auction house", g(ns.Extra.Snap(ns.Extra.MAIN, 18256).mkt))
  check(vp == 2000 and vest, "Imbued Vial costs the merchant price, cheaper than the auction house")
  check(select(2, M.PriceOf(13468)) == false, "Black Lotus costs its auction house price, cheaper than the merchant")
else
  print("  (no auction house comparison without DataExtra.lua)")
end

print("== Item tooltip")
GameTooltip.lines = { "Dreamfoil", "Vendor  ||  12c" } -- the game's and Auctionator's lines come first
for i = 1, 40 do _G["GameTooltipTextLeft" .. i].font, _G["GameTooltipTextRight" .. i].font = nil, nil end
tooltipCB(GameTooltip, { id = 13463 })
tip()
do
  local L, all = GameTooltip.lines, table.concat(GameTooltip.lines, "\n")
  local function has(p) return all:find(p) ~= nil end
  local feed = ns.Summary(ns.Series("13463")).last.src == "feed"
  check(L[4] and L[4]:find("^|c%x+Price History|r  ||  per unit · ") ~= nil, "tooltip header says prices are per unit, with the data time")
  check(L[5] and L[5]:find(feed and "^Market price %(cheapest 15%%%)  ||  " or "^Lowest buyout  ||  ") ~= nil,
    "first price line names what the price is (" .. (feed and "feed: cheapest 15%" or "Auctionator: lowest buyout") .. ")")
  check(L[5] and L[5]:find("UI%-SilverIcon") ~= nil or L[5]:find("UI%-GoldIcon") ~= nil, "prices use coin icons like Auctionator")
  check(has("\n14%-day median  ||  "), "tooltip shows the 14-day median by that name")
  check(not has("Umbral"), "tooltip doesn't mention Umbral")
  check(not has("^Now  ||") and not has("\nUsual  ||") and not has("\nSupply  ||"), "old vague labels are gone")
  local fonts = true
  for i = 3, #L do
    if _G["GameTooltipTextLeft" .. i].font ~= GameTooltipText or _G["GameTooltipTextRight" .. i].font ~= GameTooltipText then fonts = false end
  end
  check(fonts and _G["GameTooltipTextLeft2"].font == nil, "our lines (only ours) use the tooltip's body font")
  -- "(outdated)" after the data time, once the feed's next scan should have reached this PC.
  local D = ns.Data
  local nxt0, every0, scanned0, ts0, n0 = D.next, D.every, D.scanned, D.ts, #L
  local function header(nxt, every, scanned)
    D.next, D.every = nxt, every
    if scanned then D.scanned = scanned end
    GameTooltip.lines = { "Dreamfoil", "Vendor  ||  12c" }
    tooltipCB(GameTooltip, { id = 13463 })
    D.next, D.every, D.scanned, D.ts = nxt0, every0, scanned0, ts0
    return GameTooltip.lines[4] or "", #GameTooltip.lines
  end
  local fresh, nf = header(time() + 600)
  local stale, nst = header(time() - 1)
  print("  current:", fresh)
  print("  overdue:", stale)
  check(not fresh:find("outdated", 1, true) and fresh:find("^|c%x+Price History|r  ||  per unit · ") ~= nil,
    "no \"(outdated)\" while the next scan isn't due")
  if feed then
    check(stale == fresh .. " " .. UI.ORANGE .. "(outdated)|r", "\"(outdated)\" follows the data time once the next scan is due")
    check(nf == n0 and nst == n0, "the mark adds no line to the tooltip")
    local now = time()
    check(header(nil, 3600, now - 3601):find("(outdated)", 1, true) ~= nil and not header(nil, 3600, now - 3000):find("outdated", 1, true),
      "without a next time, the scan time plus the feed's interval decides")
  else
    check(stale == fresh, "Auctionator prices are never marked outdated")
  end
  if feed and ns.SetSource("auctionator") then
    local own = header(time() - 1)
    ns.SetSource("external")
    print("  own scans:", own)
    check(not own:find("outdated", 1, true), "prices from your own Auctionator scans aren't marked, even with the feed overdue")
  end
  if EXTRA or ns.UseFeed() then
    check(has("\nUnits listed  ||  %d") or has("\nSold per day  ||  ~"), "tooltip shows units listed or sold per day from the feed")
  end
  print("  coins:", UI.TooltipCoins(10203), "/", UI.TooltipCoins(7038), "/", UI.TooltipCoins(5))
  check(UI.TooltipCoins(10203):find("^1 .-GoldIcon.- 02 .-SilverIcon.- 03 .-CopperIcon") ~= nil
    and UI.TooltipCoins(7038):find("^70 .-SilverIcon.- 38 .-CopperIcon") ~= nil and UI.TooltipCoins(5):find("^5 ") ~= nil,
    "coin amounts are written like Auctionator's")
end

-- A recipe's tooltip: the game gives the link of the item the recipe makes (GetItem) with the
-- recipe's own id. Our lines must be the recipe's, not the product's. Auctionator's key lookup is
-- what follows the link, so it's mocked here: one key, the link's item id.
print("== Item tooltip on a recipe (the tooltip's link is the product's)")
do
  local function block(link, id) -- our lines for a tooltip with this link and id
    GameTooltip.lines, GameTooltip.link = {}, link
    tooltipCB(GameTooltip, { id = id })
    GameTooltip.link = nil
    return table.concat(GameTooltip.lines, "\n")
  end
  local function linkOf(id) return "|cffffffff|Hitem:" .. id .. "::::::::60:::::|h[" .. (NAMES[id] or ("Item " .. id)) .. "]|h|r" end
  local function priced(id) return ns.Summary(ns.Series(tostring(id))) ~= nil end
  -- Any two priced items stand in for the pair; with the live feed, a real recipe and its product too.
  local pairsToTry = { { 13463, 13468, "Dreamfoil's id with Black Lotus's link" } }
  if EXTRA then
    local found
    for _, rc in ipairs(ns.Extra.Recipes()) do
      local t = rc.taught and rc.taught[1]
      if t and rc.product and priced(t) and priced(rc.product) then
        local a, b = ns.Summary(ns.Series(tostring(t))).last.price, ns.Summary(ns.Series(tostring(rc.product))).last.price
        if a ~= b then found = { t, rc.product, (NAMES[t] or t) .. " and the " .. (NAMES[rc.product] or rc.product) .. " it teaches" }; break end
      end
    end
    check(found ~= nil, "the feed has a recipe item priced differently from its product")
    pairsToTry[#pairsToTry + 1] = found
  end
  Auctionator.Utilities = { DBKeyFromLink = function(link, cb) cb({ (link:match("item:(%d+)")) }) end }
  for _, p in ipairs(pairsToTry) do
    local own, other, what = p[1], p[2], p[3]
    if priced(own) and priced(other) then
      local right, wrong, got = block(nil, own), block(linkOf(other), other), block(linkOf(other), own)
      print("  " .. what .. ":", (got:match("\n([^\n]-  ||  [^\n]-Icon[^\n]*)") or "?"))
      check(right ~= "" and right ~= wrong and got == right, "a recipe's tooltip shows the recipe's prices, not the product's (" .. what .. ")")
      check(block(linkOf(own), own) == right, "an item's own link still gives its own prices (" .. what .. ")")
    else
      print("  (no prices for both of " .. what .. ")")
    end
  end
  Auctionator.Utilities = nil
end

print("== Guild chat: !ph <item>")
local gev
for _, fr in ipairs(frames) do if fr.events and fr.events.CHAT_MSG_GUILD then gev = fr end end
check(gev ~= nil and gev.events.CHAT_MSG_ADDON and gev.events.CHAT_MSG_WHISPER and gev.events.CHAT_MSG_SAY, "a frame listens to guild chat, whispers, /say and addon messages")
check(C_ChatInfo.prefix == "PriceHistory", "addon message prefix registered")
local GU = UI.Guild
GU.BUDGET = 1000 -- the answer cap gets its own check below; everything here runs within a minute
-- say: a guild line. claim: another copy's claim (asker = their own question). run: let the claim
-- wait pass, returning what was sent. Each part uses its own askers, so cooldowns don't overlap.
local EVENT = "CHAT_MSG_GUILD"
local function say(msg, author) gev.scripts.OnEvent(gev, EVENT, msg, author) end
local function claim(asker, q, from, own)
  gev.scripts.OnEvent(gev, "CHAT_MSG_ADDON", "PriceHistory", "C:" .. (own and "1" or "0") .. ":" .. GU.ReqID(asker, q), "GUILD", from)
end
local function run(fromSent, fromShown, fromAddon)
  RunTimers()
  local out = { sent = {}, shown = {}, addon = {} }
  for i = fromSent + 1, #SENT do out.sent[#out.sent + 1] = SENT[i] end
  for i = fromShown + 1, #SHOWN do out.shown[#out.shown + 1] = SHOWN[i] end
  for i = fromAddon + 1, #ADDONMSG do out.addon[#out.addon + 1] = ADDONMSG[i] end
  return out
end
local function ask(msg, author, before)
  local s0, h0, a0 = #SENT, #SHOWN, #ADDONMSG
  say(msg, author)
  if before then before() end
  return run(s0, h0, a0)
end
check(GU.Mode() == "whisper", "answers go by whisper by default")
check(GU.IsMe("Tester Smith") and GU.IsMe("Tester Smith-TestRealm") and not GU.IsMe("Tester") and not GU.IsMe("Tester Smithers"), "own name recognised as First Surname, like Forever's senders")

-- Our own question: shown in our chat window, no whisper to ourselves, others told to stand down.
local r = ask("!ph Dreamfoil", "Tester Smith")
print("  own ask, shown here:", r.shown[1])
check(#r.shown == 1 and #r.sent == 0, "own question answered in the chat window, nothing sent")
check(r.addon[1] and r.addon[1].text == "C:1:" .. GU.ReqID("Tester Smith", "Dreamfoil") and r.addon[1].chan == "GUILD", "own question claimed for the asker")
local m = r.shown[1] or ""
check(m:find("^%[PH%] %[Dreamfoil%] ") ~= nil, "reply names the item")
check(m:find("as of %d%d %a%a%a") ~= nil, "reply carries a timestamp")
check(#m <= 255, "reply fits in one chat message (" .. #m .. " chars)")
local sum = ns.Summary(ns.Series("13463"))
check(m:find(ns.Short(sum.last.price), 1, true) ~= nil, "reply shows the current price " .. ns.Short(sum.last.price))
if ns.UseFeed() then
  check(not m:find("Umbral", 1, true), "chat answers leave out the Umbral credit")
  check(m:find("%d%d:%d%d %(") ~= nil, "feed reply has the scan time and its age")
end

-- A guild member asks and no other copy claims it: we whisper them.
r = ask("!ph Dreamfoil", "Guildie Smithers")
print("  whisper:", r.sent[1] and (r.sent[1].chan .. " to " .. tostring(r.sent[1].target) .. ": " .. r.sent[1].msg))
check(r.addon[1] and r.addon[1].text == "C:0:" .. GU.ReqID("Guildie Smithers", "Dreamfoil"), "claims the request before answering")
check(#r.sent == 1 and r.sent[1].chan == "WHISPER" and r.sent[1].target == "Guildie Smithers", "answers a guild member by whisper, to the name exactly as the game gave it")
check(ADDON_RESTRICTED, "(the addon-message restricted flag is on, as on Forever)")
r = ask("!ph Dreamfoil", "Guildie Smithers")
check(#r.sent == 0, "the same request isn't answered again within the cooldown")

-- Two copies claim: the first Name-Realm answers, whichever claim arrived first.
r = ask("!ph Dreamfoil", "Guildie2 Smithers", function() claim("Guildie2 Smithers", "Dreamfoil", "Aaron Smithers") end)
check(#r.sent == 0, "stays quiet when a copy that sorts first claimed too")
r = ask("!ph Dreamfoil", "Guildie3 Smithers", function() claim("Guildie3 Smithers", "Dreamfoil", "Zed Smithers") end)
check(#r.sent == 1, "answers when it sorts first among the claims")
claim("Guildie4 Smithers", "Dreamfoil", "Aaron Smithers")
r = ask("!ph Dreamfoil", "Guildie4 Smithers")
check(#r.sent == 0, "a claim that arrives before the guild line counts too")
r = ask("!ph Dreamfoil", "Guildie5 Smithers", function() claim("Guildie5 Smithers", "Dreamfoil", "Guildie5 Smithers", true) end)
check(#r.sent == 0, "stays quiet when the asker's own copy answers")

-- Links: Forever colours them by quality name (|cnIQ1:); echo the whole link, never a partial one.
r = ask("!PH |cffffffff|Hitem:12360::::::::60:::::|h[Arcanite Bar]|h|r", "Guildie6 Smithers")
check(#r.sent == 1 and r.sent[1].msg:find("|Hitem:12360:", 1, true) ~= nil, "answers a shift-clicked link with the link")
local nlink = "|cnIQ1:|Hitem:20404::::::::60:::::|h[Encrypted Twilight Text]|h|r"
r = ask("!ph " .. nlink, "Big Sweb")
print("  quality-named link:", r.sent[1] and r.sent[1].msg)
check(#r.sent == 1 and r.sent[1].msg:find(nlink, 1, true) ~= nil, "echoes a |cnIQ link whole")
check(#r.sent == 1 and r.sent[1].msg:find("%[Encrypted Twilight Text%]|h|r %d") ~= nil, "prices Encrypted Twilight Text from its link")
r = ask("!ph |Hitem:13444::::::::60:::::|h[Major Mana Potion]|h", "Guildie7 Smithers")
check(#r.sent == 1 and not r.sent[1].msg:find("|H", 1, true), "doesn't echo a partial link")
r = ask("!ph idiots", "Stanko Markovic")
print("  unknown:", r.sent[1] and r.sent[1].msg)
check(#r.sent == 1 and r.sent[1].chan == "WHISPER" and r.sent[1].msg == GU.PREFIX .. GU.NO_ITEM, "says privately when no item matches")
check(#r.sent == 1 and not r.sent[1].msg:find("idiots", 1, true), "doesn't repeat the request text")
-- Someone else's link with a made-up name: priced by its item, but neither learnt nor echoed.
local fake = "|cffffffff|Hitem:13463::::::::60:::::|h[Totally Not Dreamfoil]|h|r"
r = ask("!ph " .. fake, "Link Faker")
print("  crafted link:", r.sent[1] and r.sent[1].msg)
check(#r.sent == 1 and r.sent[1].msg:find("[Dreamfoil]", 1, true) ~= nil and not r.sent[1].msg:find("Totally", 1, true), "prices a crafted link under the item's own name")
check(ns.NameOf("13463") == "Dreamfoil" and ns.GetDB().names["13463"] == nil, "doesn't learn the name of someone else's link")
local mine = GU.Answer(fake, true)
check(mine and mine:find(fake, 1, true) ~= nil and ns.GetDB().names["13463"] == "Totally Not Dreamfoil", "learns and echoes the link in our own question")
ns.GetDB().names["13463"] = nil
r = ask("what does !ph do", "Guildie8 Smithers")
check(#r.sent == 0 and #r.addon == 0, "only lines starting with !ph are answered")

-- Restrictions: chat lockdown, addon messages blocked (we can't agree, so stay quiet), secrets.
CHAT_LOCKDOWN = true
r = ask("!ph Black Lotus", "Guildie9 Smithers")
check(#r.sent == 0 and #r.addon == 0, "sends nothing during chat lockdown")
CHAT_LOCKDOWN = false
r = ask("!ph Black Lotus", "Guildie9 Smithers")
check(#r.sent == 1, "answers again once the lockdown ends")
-- A claim that can't be sent: answer anyway after a random wait, and in guild mode stay quiet if
-- another copy's answer shows up in guild chat first.
ADDON_RESULT = 9
r = ask("!ph Black Lotus", "Guildie10 Smithers")
check(#r.sent == 1 and r.sent[1].target == "Guildie10 Smithers" and #r.addon == 0, "answers anyway when its claim can't be sent")
SlashCmdList.PRICEHISTORY("guild guild")
r = ask("!ph Black Lotus", "Guildie13 Smithers", function() say("[PH] [Black Lotus] 11g · as of 13 Dec 11:00 (5m ago)", "Old Copy") end)
check(#r.sent == 0, "without claims, stays quiet when another copy answered in guild chat")
SlashCmdList.PRICEHISTORY("guild whisper")
ADDON_RESULT = 0
-- Our own claim's echo shows how others see our name; the order follows that name.
r = ask("!ph Arcanite Bar", "Guildie14 Smithers", function()
  -- Our guess is "Tester Smith"; the echo says others see "Tester Smith-TestRealm". "Tester Smith Jr"
  -- sorts between the two, so it wins only once the echo is used.
  gev.scripts.OnEvent(gev, "CHAT_MSG_ADDON", "PriceHistory", "C:0:" .. GU.ReqID("Guildie14 Smithers", "Arcanite Bar"), "GUILD", "Tester Smith-TestRealm")
  claim("Guildie14 Smithers", "Arcanite Bar", "Tester Smith Jr")
end)
check(#r.sent == 0, "orders claims by the name others see for us (echo of our own claim)")
GU.Reset()
SECRET["!ph Black Lotus"] = true
r = ask("!ph Black Lotus", "Guildie11 Smithers")
check(#r.sent == 0 and #r.addon == 0, "ignores chat text it isn't allowed to read (secret values)")
SECRET["!ph Black Lotus"] = nil

-- The channel choice: guild chat, off, and back to whisper.
GU.Reset()
SlashCmdList.PRICEHISTORY("guild guild")
check(GU.Mode() == "guild", "/ph guild guild answers in guild chat")
r = ask("!ph Dreamfoil", "Guildie Smithers")
check(#r.sent == 1 and r.sent[1].chan == "GUILD" and not r.sent[1].target, "guild mode answers a member in guild chat")
r = ask("!ph Arcanite Bar", "Tester Smith")
check(#r.sent == 1 and r.sent[1].chan == "GUILD" and #r.shown == 0, "guild mode answers our own question in guild chat")
r = ask("!ph I owe everyone 500g, first to whisper me gets it", "Guildie Prankster")
print("  guild mode, no item:", r.sent[1] and r.sent[1].msg)
check(#r.sent == 1 and r.sent[1].chan == "GUILD" and r.sent[1].msg == GU.PREFIX .. GU.NO_ITEM, "guild mode never posts the request text")
r = ask("!ph |cffff0000|Hspell:12345|h[Fake]|h|r", "Guildie Prankster2", function() say(GU.PREFIX .. GU.NO_ITEM, "Other Copy") end)
check(#r.sent == 0, "stays quiet when another copy already said no item matches")
SlashCmdList.PRICEHISTORY("guild off")
r = ask("!ph Black Lotus", "Guildie12 Smithers")
check(#r.sent == 0 and #r.addon == 0, "/ph guild off: no answers and no claims")
SlashCmdList.PRICEHISTORY("guild")
check(GU.Mode() == "whisper", "/ph guild turns answers back on, by whisper")
for _, line in ipairs(GU.Status()) do print("  status: " .. line) end
local choices, cur = UI.settings[1] and nil, nil
for _, d in ipairs(UI.settings) do if d.section == "Price checks (!ph)" and d.kind == "choice" then choices, cur = d.choices() end end
check(choices and #choices == 3 and cur == "whisper", "settings offer whisper, guild chat and off")
GU.Reset()

print("== !ph whispered to you, and in /say")
check(UI.Opt("whisperReply") == true and UI.Opt("sayReply") == true, "whisper and /say answers are on by default")
EVENT = "CHAT_MSG_WHISPER"
r = ask("!ph Dreamfoil", "Friend-OtherRealm")
print("  whispered ask:", r.sent[1] and (r.sent[1].chan .. " to " .. tostring(r.sent[1].target) .. ": " .. r.sent[1].msg))
check(#r.sent == 1 and r.sent[1].chan == "WHISPER" and r.sent[1].target == "Friend-OtherRealm", "a whispered !ph is whispered back")
check(#r.addon == 0, "no claim for a whisper: only we got it")
check(r.sent[1] and r.sent[1].msg:find("as of %d%d %a%a%a") ~= nil, "whispered answer carries the timestamp")
r = ask("!ph Dreamfoil", "Friend-OtherRealm")
check(#r.sent == 0, "the same whispered request isn't answered again within the cooldown")
r = ask("!ph Dreamfoil", "Holycorpse Rustinpeace")
check(#r.sent == 1 and r.sent[1].target == "Holycorpse Rustinpeace", "a Forever name (First Surname, no realm) is whispered back exactly")
r = ask("!ph Arcanite Bar", "Tester Smith")
check(#r.sent == 0 and #r.shown == 1, "whispering yourself !ph shows the answer here")
GU.Reset() -- the per-person cooldown would hold back the own /say question below
r = ask("hey, what's Dreamfoil worth?", "Friend2-OtherRealm")
check(#r.sent == 0, "ordinary whispers are left alone")
SlashCmdList.PRICEHISTORY("guild off")
r = ask("!ph Arcanite Bar", "Friend3-OtherRealm")
check(#r.sent == 1, "whispers are answered with guild answers off")
SlashCmdList.PRICEHISTORY("guild guild")
r = ask("!ph Black Lotus", "Friend4-OtherRealm")
check(#r.sent == 1 and r.sent[1].chan == "WHISPER", "whispers are answered by whisper in guild mode too")
SlashCmdList.PRICEHISTORY("guild whisper")
UI.SetOpt("whisperReply", false)
r = ask("!ph Black Lotus", "Friend5-OtherRealm")
check(#r.sent == 0, "whisper answers can be turned off")
UI.SetOpt("whisperReply", true)

EVENT = "CHAT_MSG_SAY"
r = ask("!ph Dreamfoil", "Stranger-OtherRealm")
print("  /say ask:", r.sent[1] and (r.sent[1].chan .. " to " .. tostring(r.sent[1].target)))
check(#r.sent == 1 and r.sent[1].chan == "WHISPER" and r.sent[1].target == "Stranger-OtherRealm", "a /say !ph is answered by whisper")
check(r.addon[1] and r.addon[1].text:find("^C:0:") ~= nil, "a /say request is claimed, so nearby guild members' copies don't all answer")
r = ask("!ph Dreamfoil", "Stranger2-OtherRealm", function() claim("Stranger2-OtherRealm", "Dreamfoil", "Aaron Smithers") end)
check(#r.sent == 0, "stays quiet when a guild member's copy that sorts first claimed the /say")
r = ask("!ph Arcanite Bar", "Tester Smith")
check(#r.shown == 1 and #r.sent == 0, "own /say question answered in the chat window")
SlashCmdList.PRICEHISTORY("guild guild")
r = ask("!ph Black Lotus", "Stranger3-OtherRealm")
check(#r.sent == 1 and r.sent[1].chan == "WHISPER", "/say is answered by whisper even in guild mode")
SlashCmdList.PRICEHISTORY("guild whisper")
UI.SetOpt("sayReply", false)
r = ask("!ph Black Lotus", "Stranger4-OtherRealm")
check(#r.sent == 0 and #r.addon == 0, "/say answers can be turned off")
UI.SetOpt("sayReply", true)
EVENT = "CHAT_MSG_GUILD"
GU.Reset()

print("== !ph limits")
-- However many people ask, at most GU.BUDGET answers go out per GU.BUDGET_SECS.
EVENT = "CHAT_MSG_WHISPER"
GU.BUDGET = 3
local capped = 0
for i = 1, 6 do capped = capped + #ask("!ph Dreamfoil", "Budget Asker" .. i).sent end
check(capped == 3, "at most GU.BUDGET answers a minute, however many ask (" .. capped .. " of 6 sent)")
GU.BUDGET = 1000
GU.Reset()
-- Cooldowns that ran out are forgotten, so the tables don't grow with every name that asks.
local realGetTime, fakeNow = GetTime, 1000
GetTime = function() return fakeNow end
for i = 1, 50 do ask("!ph Dreamfoil", "Passer By" .. i) end
local reqs, askers = GU.Tracked()
fakeNow = fakeNow + GU.ITEM_COOLDOWN + 1
ask("!ph Dreamfoil", "Late Asker")
local reqs2, askers2 = GU.Tracked()
check(reqs == 50 and askers == 50 and reqs2 == 1 and askers2 == 1, "expired cooldowns are forgotten (" .. reqs .. " -> " .. reqs2 .. ")")
GetTime = realGetTime
GU.Reset()
-- Only digits are an item ID; "inf", "1e999" or "0x10" are searched as names.
check(GU.Resolve("12360") == "12360", "digits are an item ID")
check(GU.Resolve("inf") ~= "inf" and GU.Resolve("1e999") ~= "inf" and GU.Resolve("0x10") ~= "16", "inf, 1e999 and 0x10 aren't taken as item IDs")
check(not (GU.Answer("nan") or ""):find("Item nan", 1, true), "!ph nan doesn't answer for an item called nan")
-- A "the asker answered" claim counts only from the asker.
EVENT = "CHAT_MSG_GUILD"
r = ask("!ph Dreamfoil", "Spoof Victim", function() claim("Spoof Victim", "Dreamfoil", "Spoof Troll", true) end)
check(#r.sent == 1 and r.sent[1].target == "Spoof Victim", "someone else claiming to be the asker doesn't silence the answer")
r = ask("!ph Dreamfoil", "Spoof Victim2", function() claim("Spoof Victim2", "Dreamfoil", "Spoof Victim2-TestRealm", true) end)
check(#r.sent == 0, "the asker's own claim counts with or without a realm")
GU.Reset()

print("== Flips view")
SlashCmdList.PRICEHISTORY("flips")
print("  while analysing:", UI.listPane.empty:GetText())
RunTimers()
local ideas = ns.Market.Ideas()
print("  flip ideas:", #ideas, " status:", UI.listPane.status:GetText(), " badge:", UI.viewById.flips.badge())
for i = 1, math.min(8, #ideas) do
  local r = ideas[i]
  print(string.format("  %-32s buy<=%-9s sell %-9s +%-8s liq %s %s", NAMES[r.id] or r.key, g(r.buyUnder), g(r.sell), g(r.profit), ns.Market.LIQ_LABEL[r.liq], r.thinNote and "(thin)" or ""))
end
if ideas[1] then
  GameTooltip.lines = {}
  tooltipCB(GameTooltip, { id = ideas[1].id })
  print("  item tooltip of the top idea:")
  tip()
  local fline
  for _, l in ipairs(GameTooltip.lines) do if l:find("Flip:") then fline = l end end
  check(fline and fline:find("at or under") and (fline:find("relist at") or fline:find("sell to a vendor for") or fline:find("sell on the"))
    and fline:find("each") ~= nil, "the top idea's item tooltip spells out the flip and its profit per unit")
end
print("  rows:")
rows(5)
UI.list.rows[1].scripts.OnEnter(UI.list.rows[1])
print("  row 1 tooltip:")
tip()
local tb = UI.viewById.flips.filters[1]
tb.pick("arb"); UI.RefreshList()
print("  cross-house only:", UI.listPane.status:GetText())
rows(3)
tb.pick("vendor"); UI.RefreshList()
print("  vendor only:", UI.listPane.status:GetText())
tb.pick("all"); UI.RefreshList()
UI.viewById.flips.actions[1].run(UI.list.items)
local fl = AUC.lists["Price History flips"]
print("  shopping list:", fl and (#fl .. " terms, first " .. fl[1]) or "none")

print("== A market pass invalidated mid-run")
-- The minimum profit changes while a pass runs: the pass starts over instead of keeping the
-- ideas it found with the old minimum.
local Mk, mo = ns.Market, ns.GetDB().opts
local oldMin, baseline = mo.minProfit, #(ns.Market.Ideas() or {})
Mk.Invalidate()
Mk.Ideas(function() end)
mo.minProfit = 1e9
Mk.Invalidate()
RunTimers()
local during = Mk.Ideas() or {}
check(#during == 0, "a pass invalidated mid-run uses the new settings (" .. #during .. " of " .. baseline .. " ideas at a 100,000g minimum)")
mo.minProfit = oldMin
Mk.Invalidate()
Mk.Ideas(function() end)
RunTimers()
check(#(Mk.Ideas() or {}) == baseline, "the same ideas come back with the old minimum (" .. baseline .. ")")

print("== Market view")
for _, mode in ipairs({ "moves", "up", "down", "value", "supply" }) do
  local list, total = ns.Market.Snapshot(mode)
  local out = {}
  for i = 1, math.min(3, #list) do
    local r = list[i]
    out[#out + 1] = (NAMES[r.id] or r.key) .. " " .. g(r.price) .. (r.move and string.format(" %+.0f%%", r.move * 100) or "") .. (mode == "supply" and (" x" .. r.qtyNow) or "")
  end
  print("  " .. mode .. " (" .. #list .. " of " .. total .. "): " .. table.concat(out, "; "))
end
SlashCmdList.PRICEHISTORY("market")
print("  status:", UI.listPane.status:GetText())
rows(3)

print("== Crafting view")
local all, mine = ns.Market.Crafts(false), ns.Market.Crafts(true)
print("  profitable crafts: all " .. #all .. ", mine (Alchemy/Herbalism 300) " .. #mine)
for i = 1, math.min(5, #mine) do
  local c = mine[i]
  print(string.format("  %-30s %-12s cost %-8s sells %-8s +%-8s liq %s%s", c.recipe.name, c.prof, g(c.cost), g(c.value * c.qty), g(c.profit), ns.Market.LIQ_LABEL[c.liq], c.est and " (vendor est)" or ""))
end
SlashCmdList.PRICEHISTORY("craft")
print("  status:", UI.listPane.status:GetText())
rows(3)
UI.list.rows[1].scripts.OnEnter(UI.list.rows[1])
print("  row 1 tooltip:")
tip()
UI.viewById.craft.filters[3].pick("alchemy"); UI.RefreshList()
print("  alchemy only:", UI.listPane.status:GetText())
UI.viewById.craft.filters[3].pick("all"); UI.RefreshList()

print("== Craft estimator")
local K = ns.Craft
-- A made-up enchant from two vendor reagents (Auctionator's merchant cache has both), so the math
-- runs without DataExtra.lua too: cost = each reagent's price x count, charge = cost + fee, rounded up.
local fake = { name = "Enchant Test - Shiny", prof = "enchanting", reagents = { [18256] = 3, [13468] = 1 }, spell = 1, taught = {} }
local fe = K.Estimate(fake)
local want = ns.Market.PriceOf(18256) * 3 + ns.Market.PriceOf(13468)
print(string.format("  test enchant: cost %s usual %s charge %s fee only %s (fee %d%%)", g(fe.cost), g(fe.usual), g(fe.charge), g(fe.feeOnly), fe.fee * 100))
check(fe.enchant and fe.kind == "enchant" and fe.cost == want, "an enchant costs its reagents (" .. g(want) .. ")")
check(fe.charge == K.Nice(want * 1.1) and fe.charge >= want * 1.1 and fe.feeOnly == K.Nice(want * 0.1), "price to charge is reagents + 10% fee, rounded up")
check(K.Nice(123456) == 130000 and K.Nice(54321) == 55000 and K.Nice(4321) == 4400, "rounding: whole gold over 10g, 10s over 1g, 1s below")
check(select(1, K.SlotOf("Enchant Chest - Greater Stats")) == "Chest" and select(2, K.SlotOf("Enchant Off-Hand - Shield")) == "Shield", "slot parsed from the enchant name")
local missing = K.Estimate({ name = "Enchant Test - Unpriced", prof = "enchanting", reagents = { [999999] = 1 } })
check(missing.cost == nil and missing.missing == 1 and missing.kind == "unknown", "a reagent without a price leaves the cost unknown")

if EXTRA then
  local E = ns.Extra
  -- Every recipe is priced in a pass spread over frames.
  check(K.All(function() end) == nil, "the full pass runs over frames")
  RunTimers()
  local allE = K.All()
  local nEnch, priced = 0, 0
  for _, e in ipairs(allE) do if e.enchant and e.prof == "enchanting" then nEnch = nEnch + 1; if e.cost then priced = priced + 1 end end end
  print(string.format("  %d recipes estimated, %d enchants (%d with every reagent priced)", #allE, nEnch, priced))
  check(#allE == #E.Recipes() and nEnch > 100 and priced > nEnch / 2, "every recipe estimated, most enchants priced")
  -- One real enchant, checked by hand.
  local mi
  for _, e in ipairs(allE) do if e.name == "Enchant 2H Weapon - Major Intellect" then mi = e end end
  if mi and mi.cost then
    local sumNow = 0
    for rid, n in pairs(mi.recipe.reagents) do sumNow = sumNow + ns.Market.PriceOf(rid) * n end
    print(string.format("  2H Major Intellect: reagents %s (usually %s, %+.0f%%), charge %s", g(mi.cost), g(mi.usual), (mi.trend or 0) * 100, g(mi.charge)))
    check(math.abs(mi.cost - sumNow) < 1 and mi.charge == K.Nice(sumNow * 1.1), "Major Intellect priced from its reagents' live prices")
  else
    check(false, "Enchant 2H Weapon - Major Intellect has a price")
  end
  -- Craft or buy for a few items, against the auction house.
  for _, id in ipairs({ 12360, 13444, 12655 }) do
    local fi = K.ForItem(id)[1]
    if fi then print(string.format("  %-24s craft %-9s AH %-9s (usually %s)  %s", NAMES[id] or id, g(fi.unit), g(fi.value), g(fi.valueUsual), fi.verdict)) end
  end
  local ab = K.ForItem(12360)[1]
  check(ab and ab.unit and ab.value and math.abs(ab.save - (ab.value - ab.unit)) < 1 and ab.kind ~= "unknown", "Arcanite Bar: craft cost compared with the auction house")
  -- A product listed far off its usual price is judged on the usual price.
  local odd = 0
  for _, e in ipairs(allE) do
    if e.odd then
      odd = odd + 1
      if not (e.value == e.valueUsual and (e.valueNow > e.value * 3 or e.valueNow < e.value * 0.5)) then check(false, e.name .. " one-off handled") end
      if odd <= 3 then print(string.format("  one-off: %-28s today %s, usually %s: %s", e.name, g(e.valueNow), g(e.value), e.kind)) end
    end
  end
  print("  products with a one-off price today:", odd)
  collectgarbage("collect")
  local withPass = collectgarbage("count")
  K.Invalidate(); collectgarbage("collect")
  print(string.format("  the estimates hold %.1f MB", (withPass - collectgarbage("count")) / 1024))
  K.All(function() end); RunTimers()
else
  check(K.All(function() end) == nil, "pass starts")
  RunTimers()
  check(#K.All() == 0, "no recipes without DataExtra.lua")
end

print("== Enchants view")
SlashCmdList.PRICEHISTORY("enchants")
check(UI.page == "enchant", "/ph enchants opens the Enchants view")
RunTimers(); UI.RefreshList()
print("  status:", UI.listPane.status:GetText())
if EXTRA then
  rows(6)
  local ev2 = UI.viewById.enchant
  UI.list.rows[1].scripts.OnEnter(UI.list.rows[1])
  print("  row 1 tooltip:")
  tip()
  ev2.filters[2].pick("Chest"); UI.RefreshList()
  local chestOnly, n = true, 0
  for _, it in ipairs(UI.list.items) do n = n + 1; if not it.title:find("^Enchant Chest %- ") then chestOnly = false end end
  print("  chest only:", UI.listPane.status:GetText())
  check(n > 0 and chestOnly, "slot filter keeps only chest enchants")
  ev2.filters[3].pick("cost"); UI.RefreshList()
  local sorted, last = true, math.huge
  for _, it in ipairs(UI.list.items) do
    local c = it.data.cost
    if c then if c > last then sorted = false end; last = c end
  end
  check(sorted, "most expensive first")
  rows(3)
  -- Clicking an enchant opens its recipe page; picking an item goes back to the item page.
  local first = UI.list.rows[1]
  first.scripts.OnClick(first, "LeftButton")
  check(UI.state.recipe == first.item.recipe and UI.state.key == nil, "clicking an enchant selects its recipe")
  check(d.header.name:GetText():find(first.item.title, 1, true) ~= nil and not d.header.watch:IsShown() and not d.tabs:IsShown(), "recipe page header: enchant name, no watch button or tabs")
  check(first.sel:IsShown(), "the enchant row is highlighted")
  print("  header:", d.header.name:GetText(), "/", d.header.sub:GetText())
  print("  -- recipe page")
  sheet(d.recipePage.sheet.lines)
  local hasCharge = false
  for _, l in ipairs(d.recipePage.sheet.lines) do if l == "## Price to charge" then hasCharge = true end end
  check(hasCharge, "recipe page shows the price to charge")
  -- The right-click menu sends the reagents to a shopping list.
  local entries = {}
  ev2.rowMenu(first.item, function(e) entries[#entries + 1] = e end)
  for _, e in ipairs(entries) do if e.text == "Reagents to a shopping list" then e.func() end end
  local sl = AUC.lists["Price History: " .. first.item.title]
  local nReag = 0
  for _ in pairs(first.item.recipe.reagents) do nReag = nReag + 1 end
  check(sl and #sl == nReag, "reagents sent to a shopping list (" .. (sl and #sl or 0) .. " of " .. nReag .. ")")
  -- The fee setting changes the price to charge.
  local feeDef
  for _, def in ipairs(UI.settings) do if def.label == "Enchanting fee" then feeDef = def end end
  feeDef.set(0.2)
  local e20 = K.Estimate(first.item.recipe)
  check(e20.fee == 0.2 and e20.charge == K.Nice(e20.cost * 1.2), "a 20% fee raises the price to charge (" .. g(e20.charge) .. ")")
  feeDef.set(0.1)
  ev2.filters[2].pick("all"); ev2.filters[3].pick("slot")
  -- The item that teaches a recipe comes from taught, not the recipe number.
  for _, rc in ipairs(ns.Extra.Recipes()) do
    if rc.name == "Enchant 2H Weapon - Lesser Intellect" then
      check(UI.TaughtBy(rc) == "Formula: Enchant 2H Weapon - Lesser Intellect", "learned from the formula (" .. tostring(UI.TaughtBy(rc)) .. ")")
    end
  end
  UI.Select("13463")
  check(UI.state.recipe == nil and d.header.watch:IsShown() and d.tabs:IsShown(), "picking an item leaves the recipe page")
else
  check(#UI.list.items == 0 and UI.listPane.empty:GetText():find("DataExtra.lua", 1, true) ~= nil, "no enchants without DataExtra.lua, and the list says why")
end

print("== Crafting view: craft or buy")
SlashCmdList.PRICEHISTORY("craft")
local cv = UI.viewById.craft
cv.filters[1].pick("craft"); UI.RefreshList(); RunTimers(); UI.RefreshList()
check(not cv.filters[4].shown() and cv.filters[5].shown == nil, "the profit filter hides outside Profitable; liquidity stays")
print("  cheaper to craft:", UI.listPane.status:GetText())
rows(4)
local allSave, ordered, liquid, prev = true, true, true, math.huge
for _, it in ipairs(UI.list.items) do
  local e = it.data
  if e.save < 0 then allSave = false end
  if e.save > prev + 1e-9 then ordered = false end
  if (e.liq or 0) < ns.GetDB().opts.minLiq or e.odd then liquid = false end
  prev = e.save
end
check(allSave and ordered and liquid, "every row is cheaper to craft, sells and has no one-off price; most gold saved first")
if EXTRA then
  check(#UI.list.items > 0, "some items are cheaper to craft")
  UI.list.rows[1].scripts.OnEnter(UI.list.rows[1])
  print("  row 1 tooltip:")
  tip()
end
cv.filters[1].pick("buy"); UI.RefreshList()
print("  cheaper to buy:", UI.listPane.status:GetText())
rows(3)
local allBuy = true
for _, it in ipairs(UI.list.items) do if it.data.save >= 0 then allBuy = false end end
check(allBuy, "every row is cheaper to buy")
cv.filters[1].pick("profit"); UI.RefreshList()
check(cv.filters[4].shown(), "profit filter back in Profitable")

print("== Item page tabs for Arcanite Bar")
UI.Select("12360")
print("  advice 1:", ov.advice.line1:GetText())
print("  advice 2:", ov.advice.line2:GetText())
for _, t in ipairs(d.tabs.tabs) do if t.id == "market" then t.scripts.OnClick(t) end end
print("  -- Market tab")
sheet(d.pages.market.sheet.lines)
for _, t in ipairs(d.tabs.tabs) do if t.id == "craft" then t.scripts.OnClick(t) end end
-- The Crafting tab needs recipes from DataExtra.lua; without it the page is never built.
local function craftSheet()
  if d.pages.craft then sheet(d.pages.craft.sheet.lines)
  else check(not EXTRA, "Crafting tab built"); print("    (no Crafting tab without DataExtra.lua)") end
end
print("  -- Crafting tab")
craftSheet()
if EXTRA then
  local heads = {}
  for _, l in ipairs(d.pages.craft.sheet.lines) do if l:find("^## ") then heads[#heads + 1] = l end end
  check(heads[1] == "## Craft or buy", "Crafting tab opens with craft or buy (" .. tostring(heads[1]) .. ")")
end
print("  -- Crafting tab, Dreamfoil (a reagent)")
UI.Select("13463")
craftSheet()
for _, t in ipairs(d.tabs.tabs) do if t.id == "overview" then t.scripts.OnClick(t) end end

print("== Search")
UI.listPane.search:SetText("dreamf")
print("  status:", UI.listPane.status:GetText())
rows(2)
UI.listPane.search:SetText("")

print("== Raid view")
SlashCmdList.PRICEHISTORY("raid")
local rv = UI.viewById.raid
check(UI.page == "raid", "/ph raid opens the Raid view")
check(UI.RaidSpec().class == "PRIEST", "kit starts on the player's class (" .. UI.RaidSpec().name .. ")")
print("  status:", UI.listPane.status:GetText())
rows(12)
UI.list.rows[1].scripts.OnEnter(UI.list.rows[1])
print("  row 1 tooltip:")
tip()
-- Every spec, raid and depth builds; print the totals and what has no price.
local nospec, bad = {}, 0
for _, sp in ipairs(ns.Raid.SPECS) do
  local parts = {}
  for _, r in ipairs(ns.Raid.RAIDS) do
    for _, dp in ipairs({ "ess", "full" }) do
      local lines, total, missing = ns.Raid.Kit(sp.id, r.id, dp)
      local flasks = 0
      for _, l in ipairs(lines) do
        if l.entry.cat == "Flask" then flasks = flasks + 1 end
        if not l.total then nospec[ns.NameOf(tostring(l.id))] = true end
        if l.n < 1 then bad = bad + 1 end
      end
      if flasks ~= 1 then bad = bad + 1; print("  FLASKS " .. flasks .. ": " .. sp.id .. " " .. r.id .. " " .. dp) end
      parts[#parts + 1] = string.format("%s/%s %s%s", r.id, dp, g(total), missing > 0 and ("+" .. missing .. "?") or "")
    end
  end
  print(string.format("  %-28s %s", sp.class .. " " .. sp.name, table.concat(parts, "  ")))
end
check(bad == 0, "every kit has exactly one flask and positive counts")
local np = {}
for n in pairs(nospec) do np[#np + 1] = n end
table.sort(np)
print("  no price in any kit:", #np > 0 and table.concat(np, ", ") or "none")
-- Warrior, Fury, Hyjal, full kit: two weapons, natural flask, protection potions.
rv.filters[1].pick("WARRIOR"); rv.filters[3].pick("hyjal"); rv.filters[4].pick("full"); UI.RefreshList()
check(UI.RaidSpec().id == "arms", "picking a class resets the spec to its first")
rv.filters[2].pick("fury"); UI.RefreshList()
print("  Fury, Hyjal Summit, full:", UI.listPane.status:GetText())
rows(16)
local fl, ston = {}, nil
for _, it in ipairs(UI.list.items) do
  fl[it.key] = it.count
end
check(fl["274275"] == 2 and not fl["13510"], "Hyjal uses the natural flask, 2 for 3 hours")
check(fl["18262"] == 12 and not fl["12404"], "full kit: Elemental Sharpening Stone for both weapons (6 x 2)")
check(fl["13458"] == 2, "Hyjal adds 2 Greater Nature Protection Potions")
rv.filters[3].pick("ony"); rv.filters[4].pick("ess"); UI.RefreshList()
print("  Fury, Onyxia, essentials:", UI.listPane.status:GetText())
rows(8)
fl = {}
for _, it in ipairs(UI.list.items) do fl[it.key] = it.count end
check(fl["13510"] == 1 and not fl["274275"], "Onyxia swaps to Flask of the Titans")
check(not fl["13457"], "fire protection for non-tanks is full kit only")
rv.filters[2].pick("protwarr"); UI.RefreshList()
fl = {}
for _, it in ipairs(UI.list.items) do fl[it.key] = it.count end
check(fl["13457"] == 2, "Onyxia tanks bring 2 Greater Fire Protection Potions")
rv.actions[1].run(UI.list.items)
print("  raid kit shopping list:", table.concat(AUC.lists["Price History raid kit"] or {}, ", "))
rv.filters[1].pick("PRIEST"); rv.filters[3].pick("barrow"); UI.RefreshList()

print("== Bags view")
SlashCmdList.PRICEHISTORY("bags")
print("  status:", UI.listPane.status:GetText())
rows(5)
-- Bags describes itself with a text `tip` and has no row tooltip of its own: hovering a row must not call the text.
check(UI.list.rows[1].item ~= nil and type(UI.viewById.bags.tip) == "string", "the Bags view has a row to hover and a text tip")
UI.list.rows[1].scripts.OnEnter(UI.list.rows[1])
print("  row 1 tooltip:")
tip()
check(GameTooltip.lines[#GameTooltip.lines] == "Right-click for options", "hovering a Bags row shows its tooltip")
for _, v in ipairs(UI.views) do
  check(type(v.tip) == "string" and (v.rowTip == nil or type(v.rowTip) == "function"),
    "view " .. v.id .. ": tip is text for the rail, rowTip a function")
end

print("== Watchlist and recent")
UI.ToggleWatch("13463")
SlashCmdList.PRICEHISTORY("watch")
print("  badge:", UI.viewById.watch.badge(), " status:", UI.listPane.status:GetText(), " star on row:", tostring(UI.list.rows[1].watch.shown))
rows(1)
UI.viewById.watch.actions[1].run(UI.list.items)
print("  watchlist shopping list:", table.concat(AUC.lists["Price History watchlist"] or {}, ", "))
SlashCmdList.PRICEHISTORY("recent")
print("  recent:", UI.listPane.status:GetText())

print("== Settings page")
SlashCmdList.PRICEHISTORY("settings")
check(UI.settingsPane.shown and not UI.listPane.shown, "settings page replaces the lists")
sheet(UI.settingsPane.lines)
SlashCmdList.PRICEHISTORY("flips")

print("== Compact layout")
UI.app:SetWidth(740)
UI.Layout()
check(UI.compact == true, "narrow window uses the icon rail")
UI.app:SetWidth(nil)
UI.Layout()
check(UI.compact == false, "wide window shows rail labels")

print("== Auction house: dock")
check(#AUC.tabs == 1 and AUC.tabs[1].tabFrameName == "PriceHistoryAHTab", "Price History tab registered with Auctionator")
win:Hide()
AuctionFrame = CreateFrame("Frame", "AuctionFrame", UIParent)
local host = CreateFrame("Frame", "PriceHistoryAHTab", AuctionFrame) -- what Auctionator builds from the registration
host.shown = false
ev.scripts.OnEvent(ev, "AUCTION_HOUSE_SHOW")
RunTimers()
check(UI.docked and win:IsShown() and UI.host == "window", "window docked beside the auction house")
ns.Fire("AUCTIONATOR_ITEM", "|cffffffff|Hitem:12360::::::::60:::::|h[Arcanite Bar]|h|r")
check(UI.state.key == "12360", "follows the item picked in Auctionator")
check(d.header.ah.shown, "Search AH button shown at the auction house")
d.header.ah.scripts.OnClick(d.header.ah)
check(AUC.searches[1] == "Arcanite Bar", "Search AH asks Auctionator for an exact search")

print("== Auction house: tab")
host:Show()
check(UI.host == "tab" and UI.app.parent == host and not win:IsShown() and not UI.docked, "interface moved into the auction house tab")
check(not UI.header.close.shown and not UI.header.title.shown, "tab host hides the window title and close button")
host:Hide()
check(UI.host == "window" and UI.docked and win:IsShown(), "leaving the tab docks the window again")
AuctionFrame.shown = false
ev.scripts.OnEvent(ev, "AUCTION_HOUSE_CLOSED")
RunTimers()
check(not UI.docked and not win:IsShown(), "closing the auction house undocks and hides the window")

print("== Random-suffix variant from a link")
local vlink = "|cff1eff00|Hitem:10057::::::::60::::1:12718|h[" .. (NAMES[10057] or "Item") .. " of the Eagle]|h|r"
GameTooltip.lines = {}
GameTooltip.link = vlink
tooltipCB(GameTooltip, { id = 10057 })
tip()
GameTooltip.link = nil
UI.OpenLink(vlink)
print("  item page:", d.header.name:GetText(), "/", d.header.sub:GetText())
print("  advice:", ov.advice.line1:GetText())

print("== Outlier check across all feed items (latest day)")
local thin, odd, n = 0, 0, 0
for id in pairs(ns.Data.d) do
  local ss = ns.Series(tostring(id), true)
  local last = ss[#ss]
  if last then n = n + 1; if last.thin then thin = thin + 1 end; if last.odd then odd = odd + 1 end end
end
print(string.format("  %d items; latest day thin (few cheap units): %d; odd: %d", n, thin, odd))

print("== Cross-house flips in the idea list")
ns.Market.Ideas(function() end) -- closing the auction house cleared the last pass
RunTimers()
local arbs = 0
for _, r in ipairs(ns.Market.Ideas()) do
  if r.kind == "arb" then
    arbs = arbs + 1
    if arbs <= 5 then
      print(string.format("  %-30s buy on %-10s <= %-9s sell on %-10s at %-9s +%s", NAMES[r.id] or r.key,
        ns.Extra.HouseName(r.buyHouse), g(r.buyUnder), ns.Extra.HouseName(r.sellHouse), g(r.sell), g(r.profit)))
    end
  end
end
print("  cross-house ideas:", arbs)

print("== PriceHistoryAPI: sold per day for other addons")
check(type(PriceHistoryAPI) == "table" and type(PriceHistoryAPI.Sales) == "function" and type(PriceHistoryAPI.Credit) == "function",
  "PriceHistoryAPI offers Sales and Credit")
check(PriceHistoryAPI.Sales(nil) == nil and PriceHistoryAPI.Sales(-1) == nil and PriceHistoryAPI.Sales("no item") == nil,
  "Sales gives nothing for no item and for one the feed doesn't know")
do
  local t = ns.Extra.TSM(13463)
  local sold, rate = PriceHistoryAPI.Sales(13463)
  if t then
    check(sold == t.sold and rate == t.rate and sold >= 0 and rate >= 0 and rate <= 1, "Sales gives the feed's sold per day and share of auctions that sell")
    check(PriceHistoryAPI.Sales("13463") == t.sold, "Sales takes the item id as text too")
    check(ns.CREDIT ~= nil and PriceHistoryAPI.Credit() == ns.CREDIT, "Credit gives the feed's credit line")
    print("  Dreamfoil:", sold, "a day,", rate, "of auctions sell;", PriceHistoryAPI.Credit())
  else
    check(not EXTRA, "TSM's region sales are in DataExtra.lua")
    check(sold == nil and PriceHistoryAPI.Credit() == nil, "Sales and Credit give nothing without the feed's figures")
  end
end

print("== PriceHistoryAPI: the usual price for other addons")
check(type(PriceHistoryAPI.Usual) == "function", "PriceHistoryAPI offers Usual")
check(PriceHistoryAPI.Usual(nil) == nil and PriceHistoryAPI.Usual(-1) == nil and PriceHistoryAPI.Usual("no item") == nil
  and PriceHistoryAPI.Usual(987654321) == nil, "Usual gives nothing for no item and for one without prices")
do
  local s = ns.Series("13463")
  local want, first = {}, ns.Today() - 21
  for _, e in ipairs(s) do
    if e.day > first and not e.odd then want[#want + 1] = e.thin and e.price or e.low end
  end
  local usual, days = PriceHistoryAPI.Usual(13463)
  if #want >= 5 then
    local lo, hi = math.huge, 0
    for _, v in ipairs(want) do lo, hi = math.min(lo, v), math.max(hi, v) end
    check(days == #want and usual == ns.Median(want), "Usual is the median of the last 21 days' cheapest buyouts")
    check(usual >= lo and usual <= hi, "and lies between the cheapest and the dearest of them")
    check(PriceHistoryAPI.Usual("13463") == usual, "Usual takes the item id as text too")
    print("  Dreamfoil: usually", g(usual), "over", days, "days")
  else
    check(usual == nil, "Usual gives nothing with fewer than 5 days of prices")
  end
  -- a few days only: nothing
  local real = ns.Series
  ns.Series = function() local t = {} for i = 1, 4 do t[i] = { day = ns.Today() - i, low = 100, price = 110 } end return t end
  check(PriceHistoryAPI.Usual(13463) == nil, "four days are too few for a usual price")
  -- odd days are left out, thin days count at the day's market price, old days do not count
  ns.Series = function()
    local today = ns.Today()
    return {
      { day = today - 30, low = 9000, price = 9000 }, -- too old
      { day = today - 6, low = 100, price = 100 },
      { day = today - 5, low = 120, price = 130 },
      { day = today - 4, low = 10, price = 140, thin = true }, -- counts as 140
      { day = today - 3, low = 5000, price = 5000, odd = "high" }, -- left out
      { day = today - 2, low = 110, price = 115 },
      { day = today - 1, low = 150, price = 150 },
    }
  end
  local u, n = PriceHistoryAPI.Usual(13463)
  check(u == 120 and n == 5, "Usual leaves out outlier and old days and takes a thin day at its market price")
  ns.Series = real
end

print("== Auctionator mode hides external data")
SlashCmdList.PRICEHISTORY("source auctionator")
check(PriceHistoryAPI.Sales(13463) == nil and PriceHistoryAPI.Credit() == nil,
  "PriceHistoryAPI gives nothing while the price data is your Auctionator scans")
print("  TSM:", tostring(ns.Extra.TSM(13463)), " other houses:", #ns.Extra.OtherHouses("13463"))
UI.Open("13463")
print("  overlays in Auctionator mode:", ov.chart.spec.overlays and #ov.chart.spec.overlays or 0, " source button:", UI.header.source.value)
SlashCmdList.PRICEHISTORY("source external")
SlashCmdList.PRICEHISTORY("")
check(not win:IsShown(), "/ph toggles the window closed")
-- The seed Data.lua (CI) is an old Auctionator snapshot, not an Umbral feed, so it shows no credit.
if ns.UseFeed() or EXTRA then -- a live feed run must show the credit
  check(UI.header.credit:GetText():find("Data by Umbral Market") ~= nil, "Umbral credit in the header")
else
  check(UI.header.credit:GetText() == "Your Auctionator scans", "no feed: header names Auctionator scans")
end

print("== Share feed prices with Auctionator")
-- Off by default. When it's on for this realm and faction, the lowest buyouts of the feed's latest
-- scan are copied into Auctionator with Database:SetPrice: plain items, random-suffix gear (by
-- suffix where Auctionator keeps a price per suffix) and each suffix item's cheapest of any suffix.
-- An item Auctionator read itself after the feed's scan is left alone, and Price History doesn't
-- read its own copies back.
local function shareTests()
  local S, X, DBo, adb = ns.Share, ns.Extra, ns.GetDB(), Auctionator.Database
  local shareDef, shareInfo
  for _, def in ipairs(UI.settings) do
    if def.section == "Data" and def.order == 60 then shareDef = def end
    if def.section == "Data" and def.order == 70 then shareInfo = def end
  end
  local function nkeys(t) local n = 0 for _ in pairs(t or {}) do n = n + 1 end return n end
  local function why() return S.Last() and S.Last().why or nil end
  local realTime, realFaction, realRealm, realOwn = time, UnitFactionGroup, Auctionator.State.CurrentRealm, Auctionator.SavedState.TimeOfLastGetAllScan
  local dreamfoil = adb.db["13463"]
  local function copy(t) local o = {} for k, v in pairs(t) do o[k] = type(v) == "table" and copy(v) or v end return o end
  local function resetDB() adb.db = { ["13463"] = copy(dreamfoil) } end
  resetDB()

  check(shareDef ~= nil and shareDef.kind == "toggle" and shareDef.get() == false and not S.On() and nkeys(DBo.opts.share) == 0,
    "sharing is a setting, and off by default")
  check(AUC.setPrice == 0, "off: nothing was written to Auctionator at login or since")
  check(S.Run() == false and AUC.setPrice == 0 and not S.Running(), "off: a pass doesn't start")
  check(shareInfo ~= nil and shareInfo.text():find("^Not sharing") ~= nil, "off: the settings page says Auctionator only has your scans")
  adb:SetPrice("13463", 6800, 1)
  check(nkeys(DBo.own) == 0, "off: Auctionator's own readings aren't noted")
  resetDB(); AUC.setPrice = 0

  if not EXTRA then
    shareDef.set(true)
    check(S.On() and not S.Running() and AUC.setPrice == 0 and why() == "the feed app's data isn't loaded",
      "without the feed app's data, switching it on copies nothing")
    print("    " .. shareInfo.text())
    shareDef.set(false)
    check(not S.On() and nkeys(DBo.opts.share) == 0, "and it switches off again")
    return
  end

  local house = X.houses[X.MAIN]
  local scanned = house.scanned
  local Faction = house.faction:sub(1, 1):upper() .. house.faction:sub(2)
  check(house.faction == "alliance" or house.faction == "horde", "the feed's own house is a faction's (" .. tostring(house.label) .. ")")
  -- The clock: so many seconds after the feed's scan.
  local function at(after) time = function(t) if t then return realTime(t) end return scanned + after end end
  at(1800)
  local today = ns.Today()
  local T = tostring(today)
  Auctionator.SavedState.TimeOfLastGetAllScan = scanned - 3600

  -- Every reason not to copy.
  UnitFactionGroup = function() return house.faction == "horde" and "Alliance" or "Horde" end
  shareDef.set(true)
  check(S.On() and shareDef.get() == true and (why() or ""):find("not this character's faction", 1, true) ~= nil,
    "the other faction's character: the feed's house isn't copied")
  print("    " .. shareInfo.text())
  UnitFactionGroup = function() return Faction end
  Auctionator.SavedState.TimeOfLastGetAllScan = scanned + 600
  S.Run()
  check((why() or ""):find("your own Auctionator scan", 1, true) ~= nil, "a feed scan older than your own full scan isn't copied")
  Auctionator.SavedState.TimeOfLastGetAllScan = scanned - 3600
  for _, field in ipairs({ "TimeOfLastBrowseScan", "TimeOfLastReplicateScan" }) do
    Auctionator.SavedState[field] = scanned + 600
    S.Run()
    check((why() or ""):find("your own Auctionator scan", 1, true) ~= nil, "nor one older than the modern auction house's scan (" .. field .. ")")
    Auctionator.SavedState[field] = nil
  end
  at(S.MAX_AGE + 60)
  S.Run()
  check((why() or ""):find("over 3 hours old", 1, true) ~= nil, "a scan over 3 hours old isn't copied")
  at(1800)
  SlashCmdList.PRICEHISTORY("source auctionator")
  check((why() or ""):find("price data setting", 1, true) ~= nil, "switching the price data to your Auctionator scans says why nothing is copied")
  S.Run()
  check((why() or ""):find("price data setting", 1, true) ~= nil, "nothing is copied while the Umbral source is off")
  local setPrice = adb.SetPrice
  adb.SetPrice = nil
  SlashCmdList.PRICEHISTORY("source external") -- back on the feed a pass starts by itself
  check(why() == "Auctionator's price database isn't loaded", "an Auctionator without SetPrice is left alone")
  adb.SetPrice = setPrice
  check(AUC.setPrice == 0 and nkeys(adb.db) == 1 and ns.SharedDays() == nil, "none of those wrote to Auctionator or marked a day")

  -- What the feed's scan holds: plain items, and random-suffix gear as "id:bkey" variants.
  local ids = X.MainSnapIDs()
  local vids, variants = X.MainSnapVariants()
  local hasVariants = {}
  for _, id in ipairs(vids) do hasVariants[id] = true end
  local plainN, fresh, strings = 0, nil, 0
  for _, id in ipairs(ids) do
    if type(id) ~= "number" then strings = strings + 1 end
    if not hasVariants[id] and X.Snap(X.MAIN, id) then
      plainN = plainN + 1
      if not fresh and not adb.db[tostring(id)] then fresh = tostring(id) end
    end
  end
  -- Each suffix item's cheapest of any suffix and all its units, as Auctionator's scan records it.
  local base, baseN, rowsN, sorted = {}, 0, 0, true
  for n, id in ipairs(vids) do
    if type(id) ~= "number" or (n > 1 and vids[n - 1] >= id) then sorted = false end
    local p, q = nil, 0
    local plain = X.Snap(X.MAIN, id)
    if plain then p, q = plain.minp, plain.qty or 0 end
    for _, bk in ipairs(variants[id]) do
      local s = X.Snap(X.MAIN, id .. ":" .. bk)
      if s then
        rowsN = rowsN + 1
        if not p or s.minp < p then p = s.minp end
        q = q + (s.qty or 0)
      end
    end
    if p then base[id] = { p, q }; baseN = baseN + 1 end
  end
  local expect = plainN + baseN -- for an Auctionator that keeps no price per suffix, like this mock so far
  check(plainN > 1000 and strings == 0 and fresh ~= nil, "the feed's scan lists " .. plainN .. " plain items")
  check(baseN > 100 and rowsN > baseN and sorted, "and " .. baseN .. " random-suffix items in " .. rowsN .. " variants")
  local function sig(key)
    ns.ClearCache()
    local s = ns.Series(key, true)
    local l = s[#s]
    return #s .. " days, last " .. (l and (l.day .. " " .. l.price .. " " .. l.src) or "-")
  end
  local function marketLatest() ns.Market.Invalidate(); ns.Market.Ideas(function() end); RunTimers(); return ns.Market.latest end
  local extDream, extFresh, extLatest = sig("13463"), sig(fresh), marketLatest()
  -- The option itself, not the slash command: with sharing on, switching back to the feed would start a pass.
  DBo.opts.source = "auctionator"
  local aucDream, aucFresh, aucLatest = sig("13463"), sig(fresh), marketLatest()
  DBo.opts.source = "external"
  DBo.lastSync[ns.RealmKey()] = 0
  ns.Sync(); RunTimers()
  local archived = ns.ArchiveCount()

  -- Login with the option on.
  ns.Fire("LOGIN")
  check(S.Running() and AUC.setPrice == 300, "at login the first 300 prices go in at once, the rest over later frames")
  check(ns.SharedDays() ~= nil and ns.SharedDays()[today] == true, "today is marked as a day of copied prices from the start")
  RunTimers()
  local r = S.Last()
  check(not S.Running() and r ~= nil and r.why == nil and r.n == expect and AUC.setPrice == expect and r.scanned == scanned and r.suffixed == 0 and r.kept == 0,
    "every plain item and every suffix item's base price was copied, once (" .. tostring(r and r.n) .. ")")
  local wrong, variantKeys = 0, 0
  for _, id in ipairs(ids) do
    local s, d = X.Snap(X.MAIN, id), adb.db[tostring(id)]
    if s and not hasVariants[id] and not (d and d.m == s.minp and d.h[T] == s.minp and (s.qty == nil or d.a[T] == s.qty)) then wrong = wrong + 1 end
  end
  for k in pairs(adb.db) do if k:find(":", 1, true) then variantKeys = variantKeys + 1 end end
  check(wrong == 0, "a plain item: its current price in Auctionator, with today's history entry and quantity")
  wrong = 0
  for id, e in pairs(base) do
    local d = adb.db[tostring(id)]
    if not (d and d.m == e[1] and d.h[T] == e[1] and d.a[T] == e[2]) then wrong = wrong + 1 end
  end
  check(wrong == 0, "a suffix item: the cheapest of any suffix under the item itself, with all their units")
  check(variantKeys == 0 and nkeys(adb.db) == expect + (X.Snap(X.MAIN, 13463) and 0 or 1), "no per-suffix keys for an Auctionator that keeps none")
  local df = X.Snap(X.MAIN, 13463)
  if df then
    print(string.format("    Dreamfoil in Auctionator: was %s, now %s (%s units), history days %d", g(dreamfoil.m), g(adb.db["13463"].m), tostring(adb.db["13463"].a[T]), nkeys(adb.db["13463"].h)))
    check(adb.db["13463"].m == df.minp and nkeys(adb.db["13463"].h) == nkeys(dreamfoil.h) + 1 and adb.db["13463"].h["2537"] == 7000,
      "an item you scanned before keeps its history and gains today")
  end
  check(nkeys(DBo.own[ns.RealmKey()]) == 0, "the copies aren't noted as Auctionator's own readings")

  -- Price History doesn't read its own copies back.
  check(sig("13463") == extDream and sig(fresh) == extFresh and marketLatest() == extLatest, "Umbral source: series and the Market tab's latest day are unchanged")
  SlashCmdList.PRICEHISTORY("source auctionator")
  check(sig("13463") == aucDream and sig(fresh) == aucFresh and marketLatest() == aucLatest,
    "Auctionator source: the copies don't show as your scans (" .. aucDream .. ")")
  local marks = DBo.shared[ns.RealmKey()]
  DBo.shared[ns.RealmKey()] = nil
  local leak = sig(fresh)
  check(leak == "1 days, last " .. today .. " " .. adb.db[fresh].m .. " auc" and marketLatest() == today,
    "(control: unmarked, a copy would read back as your scan of today: " .. leak .. ")")
  DBo.shared[ns.RealmKey()] = marks
  SlashCmdList.PRICEHISTORY("source external")
  DBo.lastSync[ns.RealmKey()] = 0
  ns.Sync(); RunTimers()
  check(ns.ArchiveCount() == archived and DBo.realms[ns.RealmKey()][fresh] == nil, "the archive of your scans doesn't take the copies")
  -- The login order: the archive pass starts first, and the realm's first share marks the day after.
  DBo.shared[ns.RealmKey()] = nil
  DBo.lastSync[ns.RealmKey()] = 0
  AUC.setPrice = 0
  ns.Sync(); ns.Fire("LOGIN"); RunTimers()
  check(AUC.setPrice == expect and ns.ArchiveCount() == archived and DBo.realms[ns.RealmKey()][fresh] == nil,
    "nor when the archive pass and the first copy run together at login")

  -- The settings page.
  local function settingsLines()
    SlashCmdList.PRICEHISTORY("settings")
    local toggle, line
    for _, l in ipairs(UI.settingsPane.lines) do
      if l:find("Share feed prices with Auctionator", 1, true) then toggle = l end
      if l:find("copied into Auctionator", 1, true) then line = l end
    end
    SlashCmdList.PRICEHISTORY("flips")
    return toggle, line
  end
  local toggle, line = settingsLines()
  print("    " .. tostring(toggle)); print("    " .. tostring(line))
  check(toggle ~= nil and toggle:find("^%[x%] ") ~= nil, "the setting shows as on")
  check(line ~= nil and line:find("^" .. expect .. " prices scanned ") ~= nil and line:find(house.label, 1, true) ~= nil
    and line:find(ns.RealmKey(), 1, true) ~= nil and line:find("Data by Umbral Market", 1, true) ~= nil
    and not line:find("suffix", 1, true) and not line:find("left alone", 1, true),
    "the settings page says what was copied and where, with the Umbral credit")

  -- The same scan again, and the day Auctionator records under.
  local before = copy(adb.db[fresh])
  S.Run(); RunTimers()
  local after = adb.db[fresh]
  check(S.Last().n == expect and after.m == before.m and after.h[T] == before.h[T] and nkeys(after.h) == 1 and nkeys(after.l) == 0 and after.a[T] == before.a[T],
    "copying the same scan again changes nothing")
  resetDB(); AUC.day = today - 1
  S.Run(); RunTimers()
  check(why() == nil and S.Last().n == expect and ns.SharedDays()[today - 1] == true and adb.db[fresh].h[tostring(today - 1)] ~= nil,
    "a session that began before midnight: the day Auctionator records under is marked too")
  resetDB(); AUC.day = today - 9
  S.Run(); RunTimers()
  check(why() == "Auctionator recorded the price under an unexpected day" and S.Last().n == 1 and nkeys(adb.db) == 2,
    "a price recorded under any other day stops the pass at once")
  AUC.day = nil

  -- Auctionator misbehaving never raises, and stops the pass.
  local errors = ERRORS
  resetDB(); AUC.refuse = true; AUC.setPrice = 0
  S.Run(); RunTimers()
  check(why() == "Auctionator didn't accept a price" and S.Last().n == 0 and AUC.setPrice == 1 and ERRORS == errors, "an error inside SetPrice stops the pass quietly")
  AUC.refuse = nil; AUC.ignore = true; AUC.setPrice = 0
  S.Run(); RunTimers()
  check(why() == "Auctionator didn't keep the price as expected" and S.Last().n == 0 and AUC.setPrice == 1, "a SetPrice that keeps nothing stops it too")
  print("    " .. shareInfo.text())
  AUC.ignore = nil
  resetDB(); AUC.vanish = true; AUC.setPrice = 0
  S.Run(); RunTimers()
  check(why() == "it ran into an error" and not S.Running() and AUC.setPrice == 1 and ERRORS == errors + 1,
    "an error in the pass itself is reported once and ends it")
  ERRORS = errors -- the one error was the point
  AUC.vanish = nil
  resetDB()
  local snapIDs, snapVariants = X.MainSnapIDs, X.MainSnapVariants
  X.MainSnapIDs, X.MainSnapVariants = function() return {} end, function() return {}, {} end
  AUC.setPrice = 0
  S.Run()
  check(why() == "the feed has no scan of your auction house" and AUC.setPrice == 0, "a feed without a scan of your house copies nothing")
  X.MainSnapIDs, X.MainSnapVariants = snapIDs, snapVariants
  check(nkeys(DBo.own[ns.RealmKey()]) == 0, "none of those passes noted a copy as Auctionator's own reading")

  -- Random-suffix gear where Auctionator keeps a price per suffix: Forever with the modern auction
  -- house, under "gr:<id>:<its number for the suffix name>". Here it numbers every name in the feed
  -- but one, and gives two names the same number, as it does for bonus ids that share a name.
  local nameCount, nameList = {}, {}
  for _, id in ipairs(vids) do
    for _, bk in ipairs(variants[id]) do
      local nm = X.SuffixName(id .. ":" .. bk)
      if nm and X.Snap(X.MAIN, id .. ":" .. bk) then
        if not nameCount[nm] then nameCount[nm] = 0; nameList[#nameList + 1] = nm end
        nameCount[nm] = nameCount[nm] + 1
      end
    end
  end
  table.sort(nameList, function(a, b) if nameCount[a] ~= nameCount[b] then return nameCount[a] > nameCount[b] end return a < b end)
  check(#nameList >= 4, "the variants carry " .. #nameList .. " suffix names")
  local numbers = {}
  for n = 1, #nameList - 1 do numbers[nameList[n]] = n end -- the rarest name stays unknown to Auctionator
  numbers[nameList[2]] = 1                                -- the two commonest names share a number
  local unknown = nameList[#nameList]
  local per, perN, merged, unknownRows = {}, 0, 0, 0
  for _, id in ipairs(vids) do
    for _, bk in ipairs(variants[id]) do
      local s = X.Snap(X.MAIN, id .. ":" .. bk)
      local nm = X.SuffixName(id .. ":" .. bk)
      if s and nm == unknown then unknownRows = unknownRows + 1 end
      local number = s and numbers[nm]
      if number then
        local k = "gr:" .. id .. ":" .. number
        local e = per[k]
        if e then
          if not e[3] then merged = merged + 1; e[3] = true end
          e[1], e[2] = math.min(e[1], s.minp), e[2] + (s.qty or 0)
        else
          per[k] = { s.minp, s.qty or 0 }; perN = perN + 1
        end
      end
    end
  end
  local function perSuffixKeys()
    local keys, bad = 0, 0
    for k, d in pairs(adb.db) do
      if k:find(":", 1, true) then
        keys = keys + 1
        local e = per[k]
        if not (e and d.m == e[1] and d.h[T] == e[1] and d.a[T] == e[2]) then bad = bad + 1 end
      end
    end
    return keys, bad
  end
  Auctionator.Constants = { IsForever = true, IsLegacyAH = false }
  Auctionator.Utilities = { SuffixesToLabel = numbers }
  resetDB(); AUC.setPrice = 0
  S.Run(); RunTimers()
  r = S.Last()
  check(r.why == nil and r.suffixed == perN and r.n == expect + perN and AUC.setPrice == expect + perN and perN > baseN and not r.noNames,
    "with a price per suffix: " .. perN .. " suffix prices on top of the " .. expect)
  local keys, bad = perSuffixKeys()
  check(keys == perN and bad == 0, "each under Auctionator's key for the suffix name, with that suffix's lowest buyout and units")
  check(merged > 0 and unknownRows > 0, "(" .. merged .. " keys join two variants that share a number; " .. unknownRows .. " variants have a name Auctionator doesn't number: no key)")
  wrong = 0
  for id, e in pairs(base) do
    local d = adb.db[tostring(id)]
    if not (d and d.m == e[1] and d.h[T] == e[1] and d.a[T] == e[2]) then wrong = wrong + 1 end
  end
  check(wrong == 0, "the item itself still gets the cheapest of every suffix, numbered or not")
  toggle, line = settingsLines()
  print("    " .. tostring(line))
  check(line ~= nil and line:find("^" .. (expect + perN) .. " prices scanned ") ~= nil and line:find(", " .. perN .. " of them for suffix gear", 1, true) ~= nil,
    "the settings page counts the suffix prices")
  -- Auctionator learns the suffix names from the server at login: a pass waits for them.
  local arrived, pausedAt = 0, nil
  Auctionator.Utilities.SuffixesToLabel = {}
  local function arrive()
    if AUC.setPrice < plainN then C_Timer.After(0, arrive) return end -- the plain items are still going in
    arrived = arrived + 1
    if arrived == 3 then pausedAt = S.Running() and AUC.setPrice end
    if arrived < 5 then C_Timer.After(0, arrive) return end
    for nm, number in pairs(numbers) do Auctionator.Utilities.SuffixesToLabel[nm] = number end
  end
  resetDB(); AUC.setPrice = 0; S.WAIT = 600
  C_Timer.After(0, arrive)
  S.Run(); RunTimers()
  keys, bad = perSuffixKeys()
  check(pausedAt == plainN and S.Last().suffixed == perN and keys == perN and bad == 0 and not S.Last().noNames,
    "a pass waits for Auctionator's suffix names, then copies by suffix")
  Auctionator.Utilities.SuffixesToLabel = {}
  resetDB(); AUC.setPrice = 0; S.WAIT = 0
  S.Run(); RunTimers()
  keys = perSuffixKeys()
  check(S.Last().why == nil and S.Last().noNames == true and S.Last().suffixed == 0 and S.Last().n == expect and keys == 0,
    "names that never arrive: suffix gear gets its base price only, and the pass says so")
  toggle, line = settingsLines()
  check(line ~= nil and line:find("suffix names weren't ready", 1, true) ~= nil, "the settings page says to reload")
  S.WAIT = 10
  Auctionator.Utilities.SuffixesToLabel = numbers
  Auctionator.Constants.IsLegacyAH = true
  resetDB(); AUC.setPrice = 0
  S.Run(); RunTimers()
  keys = perSuffixKeys()
  check(S.Last().suffixed == 0 and S.Last().n == expect and keys == 0 and not S.Last().noNames, "the legacy auction house keeps no price per suffix: base prices only")
  Auctionator.Constants.IsLegacyAH = false

  -- An item listed both plain and with suffixes (none in a usual scan, so one is made up here): it's
  -- recorded once, with the suffix items, as the cheapest of all and every unit.
  local both = vids[1]
  local realSnap, realIDs = X.Snap, X.MainSnapIDs
  X.Snap = function(h, key) if key == both then return { minp = base[both][1] + 5000, qty = 7 } end return realSnap(h, key) end
  X.MainSnapIDs = function() local t = realIDs(); table.insert(t, 1, both); return t end
  resetDB(); AUC.setPrice = 0
  S.Run(); RunTimers()
  local d = adb.db[tostring(both)]
  check(S.Last().why == nil and d.m == base[both][1] and d.h[T] == base[both][1] and nkeys(d.l) == 0 and d.a[T] == base[both][2] + 7
    and AUC.setPrice == expect + perN, "an item listed plain and with suffixes is recorded once, as the cheapest of all")
  X.Snap, X.MainSnapIDs = realSnap, realIDs

  -- Newest wins, per item. Auctionator reads a plain item and a suffix item itself 15 minutes after
  -- the feed's scan (it records a suffix item under both keys), and another plain item before it.
  local realm = ns.RealmKey()
  local suffixKey, suffixBase
  for k in pairs(per) do if not suffixKey or k < suffixKey then suffixKey = k end end
  suffixBase = suffixKey:match("^gr:(%d+):")
  local older
  for _, id in ipairs(ids) do
    if not hasVariants[id] and tostring(id) ~= fresh and tostring(id) ~= "13463" and X.Snap(X.MAIN, id) then older = tostring(id); break end
  end
  resetDB()
  at(-600); adb:SetPrice(older, 555, 2)
  at(900); adb:SetPrice(fresh, 777, 5); adb:SetPrice(suffixKey, 888, 1); adb:SetPrice(suffixBase, 888, 1)
  at(1800)
  local own = DBo.own[realm]
  check(nkeys(own) == 4 and own[fresh] == scanned + 900 and own[suffixKey] == scanned + 900 and own[suffixBase] == scanned + 900 and own[older] == scanned - 600,
    "while sharing is on, the time of each of Auctionator's own readings is noted")
  -- The tooltip says where Auctionator's price is from in a grey note right under Auctionator's
  -- Auction line, with no price: its own reading, or the feed. The tooltip is built as in game: the
  -- game's lines, Auctionator's Auction line, the lines of other addons (between), then our block.
  local function tipLine(id, between, cannotAuction)
    local found, pos
    local d = adb.db[tostring(id)]
    GameTooltip.lines, GameTooltip.rgb = { "Item" }, {}
    GameTooltip.link = "item:" .. id
    Auctionator.Tooltip.AddAuctionTip(GameTooltip, d and d.m, "", cannotAuction or false)
    GameTooltip.link = nil
    for _, l in ipairs(between or {}) do GameTooltip:AddLine(l) end
    tooltipCB(GameTooltip, { id = id })
    for i, l in ipairs(GameTooltip.lines) do
      if l:find("^from ") then found, pos = l, i end
    end
    return found, pos
  end
  local readLine = "from Auctionator, today " .. date("%H:%M", scanned + 900)
  -- The note is a setting, off by default.
  do
    local def
    for _, d in ipairs(UI.settings) do if d.section == "Tooltips" and d.order == 20 then def = d end end
    check(def ~= nil and def.kind == "toggle" and def.get() == false and DBo.opts.tipSource == nil and tipLine(tonumber(fresh)) == nil,
      "showing where Auctionator's price is from is a setting, off by default: no note")
    def.set(true)
    check(def.get() == true and DBo.opts.tipSource == true, "switched on in the settings")
  end
  tipLine(tonumber(fresh)); tip()
  local noteLine, notePos = tipLine(tonumber(fresh))
  check(noteLine == readLine, "the tooltip of an item Auctionator read after the feed's scan says so, with the time and no price")
  do
    local tl, c = GameTooltip.lines, notePos and GameTooltip.rgb[notePos]
    check(notePos == 3 and tl[4] == " " and tl[5]:find("Price History|r  ||  per unit", 1, true) ~= nil,
      "the note sits right under Auctionator's lines, above the Price History block")
    check(c ~= nil and c[1] == c[2] and c[2] == c[3] and c[1] < 0.8, "the note is grey, not a label of the block")
    check(not table.concat(tl, "\n", 5):find("Auctionator", 1, true), "the Price History block itself no longer names Auctionator")
  end
  do
    -- Another addon's block between Auctionator's lines and ours, as Mastercraft's is in game.
    local line, pos = tipLine(tonumber(fresh), { "Mastercraft", "Pays 22c more than vendoring." })
    local tl = GameTooltip.lines
    print("    " .. table.concat(tl, " / ", 1, 7))
    check(line == readLine and pos == 3 and tl[2]:find("^Auction") ~= nil and tl[4] == "Mastercraft" and tl[6] == " "
      and tl[7]:find("Price History|r  ||  per unit", 1, true) ~= nil, "lines other addons add stay below the note: it keeps to Auctionator's Auction line")
    AUC.noAuctionTips = true
    check(tipLine(tonumber(fresh)) == nil and GameTooltip.lines[2] == " ", "no note when Auctionator's auction line is switched off")
    AUC.noAuctionTips = nil
    check(tipLine(tonumber(fresh), nil, true) == nil, "nor for an item Auctionator shows no auction price for")
    -- A recipe's tooltip: Auctionator's line is the recipe's, but the tooltip's link is the product's.
    -- The note follows the id in the game's tooltip data, as the block below it does.
    local function recipeNote(recipe, product)
      local d = adb.db[tostring(recipe)]
      GameTooltip.lines, GameTooltip.rgb = { "Item" }, {}
      GameTooltip.link = "item:" .. product
      GameTooltip.processingInfo = { tooltipData = { id = tonumber(recipe), type = Enum.TooltipDataType.Item } }
      Auctionator.Tooltip.AddAuctionTip(GameTooltip, d and d.m, "", false)
      GameTooltip.link, GameTooltip.processingInfo = nil, nil
      return GameTooltip.lines[3]
    end
    print("    recipe read after the scan, product not: " .. tostring(recipeNote(fresh, older))
      .. " / the other way round: " .. tostring(recipeNote(older, fresh)))
    check(recipeNote(fresh, older) == readLine, "a recipe's note is about the recipe: read by Auctionator after the scan, whatever its product's price is")
    check(recipeNote(older, fresh) == nil, "and never the product's: no note for a recipe whose product Auctionator read after the scan")
    GameTooltip.link, GameTooltip.processingInfo = "item:" .. fresh, { tooltipData = { id = 1234, type = 1 } }
    GameTooltip.lines = { "Item" }
    Auctionator.Tooltip.AddAuctionTip(GameTooltip, 777, "", false)
    check(GameTooltip.lines[3] == readLine, "tooltip data that isn't an item's leaves the link as it is")
    GameTooltip.link, GameTooltip.processingInfo = nil, nil
    GameTooltip.GetItem = function() error("no item") end
    local quiet = pcall(Auctionator.Tooltip.AddAuctionTip, GameTooltip, 777, "", false)
    GameTooltip.GetItem = nil
    check(quiet, "a failure in the note never reaches Auctionator")
  end
  -- A price that is neither a reading after the scan nor a copy made since: Auctionator's own when
  -- it last recorded the item on a day without copies, and not said when that day has copies.
  print("    " .. tostring(tipLine(tonumber(older))) .. " / " .. tostring(tipLine(13463)))
  check(tipLine(tonumber(older)) == nil, "an item it read before the scan, on a day with copies, gets no note: it can't be told")
  do
    local keep = adb.db[older]
    adb.db[older] = { l = {}, h = { [tostring(today - 30)] = 5, [tostring(today - 40)] = 6 }, a = {}, m = 5 }
    check(tipLine(tonumber(older)) == "from Auctionator, " .. ns.When(nil, today - 30),
      "an older price from a day without copies is Auctionator's own, with the day")
    adb.db[older] = keep
  end
  -- A suffix item: Auctionator's tooltip shows the first of its keys that has a price.
  local suffixLink = "item:" .. suffixBase .. string.rep(":", 12) .. "1:1"
  local linkKeys = { suffixKey, suffixBase }
  Auctionator.Utilities.DBKeyFromLink = function(_, cb) cb(linkKeys) end
  check(S.ReadAt(suffixLink, tonumber(suffixBase)) == scanned + 900, "a suffix item goes by Auctionator's own key for the link")
  linkKeys = { "gr:" .. suffixBase .. ":99999", suffixBase }
  check(S.ReadAt(suffixLink, tonumber(suffixBase)) == scanned + 900, "or by the item's key when Auctionator has no price for the suffix")
  adb.db[older] = { l = {}, h = { [T] = 1 }, a = {}, m = 1 }
  linkKeys = { older, suffixBase }
  check(S.ReadAt(suffixLink, tonumber(suffixBase)) == nil, "and not by a later key when the price it shows is an earlier key's")
  Auctionator.Utilities.DBKeyFromLink = nil
  AUC.setPrice = 0
  S.Run(); RunTimers()
  r = S.Last()
  check(r.why == nil and r.kept == 3 and r.n == expect + perN - 3 and AUC.setPrice == expect + perN - 3, "a pass leaves the three read after the scan alone")
  check(adb.db[fresh].m == 777 and adb.db[suffixKey].m == 888 and adb.db[suffixBase].m == 888 and nkeys(adb.db[fresh].h) == 1 and adb.db[fresh].h[T] == 777,
    "they keep Auctionator's own price and history")
  check(adb.db[older].m == X.Snap(X.MAIN, tonumber(older)).minp, "the one read before the scan takes the feed's newer price")
  print("    " .. tostring(tipLine(tonumber(older))))
  check(tipLine(tonumber(older)) == "from PriceHistory's feed", "and its tooltip says the price is from the feed, without a time")
  do
    local tl = GameTooltip.lines
    check(tl[3] == "from PriceHistory's feed" and tl[5]:find("per unit · today " .. date("%H:%M", scanned), 1, true) ~= nil,
      "the scan's time is in the Price History header two lines down")
  end
  do -- with the feed's next scan due: the note stays, and the header's time is marked
    local D, nxt0 = ns.Data, ns.Data.next
    D.next = time() - 1
    local noteLine = tipLine(tonumber(older))
    local tl = GameTooltip.lines
    D.next = nxt0
    print("    " .. tostring(tl[5]))
    check(noteLine == "from PriceHistory's feed" and tl[3] == noteLine
      and tl[5]:find("per unit · today " .. date("%H:%M", scanned) .. " " .. UI.ORANGE .. "(outdated)|r", 1, true) ~= nil,
      "once the next scan is due, the note stays and the header's time is marked outdated")
  end
  do
    local _, pos = tipLine(tonumber(older))
    local c = pos and GameTooltip.rgb[pos]
    check(pos == 3 and c ~= nil and c[1] == c[2] and c[2] == c[3] and c[1] < 0.8, "in the same place and grey")
    at(-300); adb:SetPrice(older, 4321, 1); at(1800) -- a reading of Auctionator's, timed before the scan
    check(tipLine(tonumber(older)) == nil, "a reading that replaces the copy ends the feed note")
    DBo.own[realm][older] = nil
    S.Run(); RunTimers() -- back to the state after the pass
    check(S.Last().kept == 3 and tipLine(tonumber(older)) == "from PriceHistory's feed", "until the next pass copies it again")
    AUC.setPrice = expect + perN - 3
  end
  check(nkeys(DBo.own[realm]) == 3 and DBo.own[realm][older] == nil, "that reading is forgotten, and the copies still aren't noted as own readings")
  check(tipLine(tonumber(fresh)) == readLine, "the tooltip line stays after the pass")
  -- Only while the price data is the feed. On "Your Auctionator scans" the feature rests: nothing
  -- is copied and no note shows; back on the feed a pass runs and the notes return.
  do
    local feedLine = "from PriceHistory's feed"
    AUC.setPrice = 0
    check(ns.SetSource("auctionator") and not ns.UseFeed(), "the price data setting is switched to your Auctionator scans")
    RunTimers()
    check(not S.Running() and AUC.setPrice == 0 and why() == "the price data setting is on your Auctionator scans",
      "on Auctionator scans: nothing is copied, and the result says why")
    check(S.Source(nil, tonumber(fresh)) == nil and S.Source(nil, tonumber(older)) == nil and S.ReadAt(nil, tonumber(fresh)) == nil
      and tipLine(tonumber(fresh)) == nil and tipLine(tonumber(older)) == nil, "and the tooltip has no source note")
    -- The two checkboxes of a setting: the share box and the tooltip note's.
    local function boxes()
      local share, note
      for _, c in ipairs(UI.settingsPane.controls) do
        if c.def == shareDef then share = c end
        if c.def.section == "Tooltips" and c.def.order == 20 then note = c end
      end
      return share, note
    end
    do
      local said
      SlashCmdList.PRICEHISTORY("settings")
      for _, l in ipairs(UI.settingsPane.lines) do
        if l:find("nothing was copied: the price data setting is on your Auctionator scans", 1, true) then said = l end
      end
      print("    " .. tostring(said))
      check(said ~= nil, "the settings page says so")
      local share, note = boxes()
      check(share ~= nil and note ~= nil and share.off == true and note.off == true, "and greys out the share box and the tooltip note's box")
      check(share.tip:find("^Not in use while Price data is on your Auctionator scans%.\n\nCopies the feed's") ~= nil
        and note.tip:find("^Not in use while Price data is on your Auctionator scans%.") ~= nil, "their tooltips start with why")
      share.scripts.OnClick(share); note.scripts.OnClick(note)
      check(S.On() and DBo.opts.tipSource == true and shareDef.get() == true, "a greyed-out box doesn't change on a click, and still shows what is saved")
      SlashCmdList.PRICEHISTORY("flips")
    end
    check(S.Run() == false and AUC.setPrice == 0, "a pass doesn't start there")
    check(DBo.own[realm][fresh] == scanned + 900, "Auctionator's own readings stay noted meanwhile")
    check(ns.SetSource("external") and ns.UseFeed(), "and back to the feed")
    RunTimers()
    check(why() == nil and S.Last().kept == 3 and AUC.setPrice == expect + perN - 3, "back on the feed a pass copies again, leaving the same three alone")
    check(tipLine(tonumber(fresh)) == readLine and tipLine(tonumber(older)) == feedLine, "and the notes are back")
    do
      SlashCmdList.PRICEHISTORY("settings")
      local share, note = boxes()
      check(share.off == false and note.off == false and share.tip:find("^Copies the feed's") ~= nil, "and both boxes are live again")
      DBo.opts.tooltip = false
      UI.settingsPane:Update()
      check(note.off == true and share.off == false and note.tip:find("^Not in use: prices in item tooltips are off") ~= nil,
        "the note's box is also greyed out while prices in item tooltips are off")
      DBo.opts.tooltip = true
      UI.settingsPane:Update()
      SlashCmdList.PRICEHISTORY("flips")
    end
    -- Switched while a pass is running: it stops there.
    AUC.setPrice = 0
    S.Run() -- the first chunk runs at once, the rest on the ticker
    local first = AUC.setPrice
    DBo.opts.source = "auctionator"
    RunTimers()
    check(first > 0 and AUC.setPrice == first and not S.Running() and why() == "the price data setting is on your Auctionator scans",
      "a pass that is running when the setting is switched stops at once (" .. first .. " prices in)")
    DBo.opts.source = "external"
    S.Run(); RunTimers()
    check(why() == nil and S.Last().kept == 3, "and the next pass on the feed is whole again")
    AUC.setPrice = expect + perN - 3
  end
  toggle, line = settingsLines()
  print("    " .. tostring(line))
  check(line ~= nil and line:find("; 3 left alone, read by Auctionator since", 1, true) ~= nil, "the settings page counts the ones left alone")
  -- The next feed scan is newer than those readings.
  house.scanned = scanned + 3600
  at(3600 + 600)
  check(tipLine(tonumber(fresh)) == nil, "once a newer feed scan is loaded the tooltip line goes")
  DBo.opts.tipSource = nil -- back to the default
  S.Run(); RunTimers()
  r = S.Last()
  check(r.kept == 0 and adb.db[fresh].m == X.Snap(X.MAIN, tonumber(fresh)).minp and adb.db[suffixKey].m == per[suffixKey][1] and adb.db[suffixBase].m == base[tonumber(suffixBase)][1],
    "a feed scan newer than the readings replaces them")
  check(nkeys(DBo.own[realm]) == 0, "and the readings it has overtaken are forgotten")
  -- A feed that has stopped: a reading newer than its old scan is kept and shown, whatever its age.
  house.scanned = scanned
  at(4 * 3600); adb:SetPrice(fresh, 777, 5)
  at(8 * 3600)
  S.Run()
  check((why() or ""):find("over 3 hours old", 1, true) ~= nil and DBo.own[realm][fresh] == scanned + 4 * 3600 and S.ReadAt(nil, tonumber(fresh)) == scanned + 4 * 3600,
    "a reading newer than a stale feed's scan is kept, by a pass that copies nothing too")
  house.scanned = nil
  S.Run()
  check(why() == "the feed doesn't say when it was scanned" and nkeys(DBo.own[realm]) == 0, "without a scan time, readings are dropped after 3 hours")
  house.scanned = scanned
  at(1800)
  -- A database Auctionator made anew (its reset command) is hooked again by the next pass.
  local old = Auctionator.Database
  Auctionator.Database = { db = {}, SetPrice = AUC.rawSetPrice }
  adb = Auctionator.Database
  S.Run(); RunTimers()
  at(2000); adb:SetPrice(fresh, 999, 1); at(1800)
  check(S.Last().why == nil and DBo.own[realm][fresh] == scanned + 2000, "a new Auctionator database is hooked by the next pass")
  Auctionator.Database = old
  adb = old
  DBo.own[realm] = {}

  -- Per realm and faction; switching off.
  Auctionator.State.CurrentRealm = "Another Realm " .. Faction
  AUC.setPrice = 0
  check(not S.On() and shareDef.get() == false, "it's on only for the realm and faction it was switched on for")
  ns.Fire("LOGIN"); RunTimers()
  check(AUC.setPrice == 0 and ns.SharedDays() == nil, "a character on another realm copies nothing at login")
  adb:SetPrice(fresh, 1, 1)
  check(DBo.own["Another Realm " .. Faction] == nil, "and its readings aren't noted")
  Auctionator.State.CurrentRealm = realRealm
  resetDB(); AUC.setPrice = 0
  adb:SetPrice(fresh, 777, 5)
  check(nkeys(DBo.own[realm]) == 1, "(a reading is noted again on the first realm)")
  check(S.ReadAt(nil, tonumber(fresh)) ~= nil, "(and shows in the tooltip)")
  DBo.opts.share[realm] = nil
  check(S.ReadAt(nil, tonumber(fresh)) == nil, "not while sharing is off for the realm, even with a noted reading left over")
  DBo.opts.share[realm] = true
  shareDef.set(false)
  check(not S.On() and nkeys(DBo.opts.share) == 0 and S.Last() == nil and DBo.own[realm] == nil, "switching it off clears the setting and the noted readings")
  check(S.ReadAt(nil, tonumber(fresh)) == nil, "and the tooltip line with them")
  AUC.setPrice = 0
  ns.Fire("LOGIN"); RunTimers()
  check(AUC.setPrice == 0 and ns.SharedDays()[today] == true, "nothing is copied once it's off, and the copied days stay marked")
  resetDB()
  shareDef.set(true)
  check(S.Running() and AUC.setPrice == 300, "switching it on starts a pass straight away")
  shareDef.set(false); RunTimers()
  check(not S.Running() and AUC.setPrice == 300 and nkeys(adb.db) <= 301, "switching it off mid-pass stops it")
  shareDef.set(true); RunTimers()
  check(why() == nil and S.Last().n == expect + perN, "and on again copies the whole scan")
  shareDef.set(false)
  Auctionator.Constants, Auctionator.Utilities = nil, nil

  -- Marked days are kept for 400 days.
  Auctionator.State.CurrentRealm = "Mark Test"
  ns.MarkShared(100); ns.MarkShared(450); ns.MarkShared(600); ns.MarkShared(600)
  local m = ns.SharedDays()
  check(m[100] == nil and m[450] == true and m[600] == true and nkeys(m) == 2, "marks older than 400 days are dropped")
  DBo.shared["Mark Test"] = nil
  Auctionator.State.CurrentRealm = realRealm

  time, UnitFactionGroup = realTime, realFaction
  Auctionator.SavedState.TimeOfLastGetAllScan = realOwn
  resetDB()
  ns.ClearCache(); ns.Market.Invalidate()
end
shareTests()
Auctionator.Database.db = { ["13463"] = Auctionator.Database.db["13463"] }

collectgarbage("collect")
print(string.format("Lua memory at end %.0f MB", collectgarbage("count") / 1024))
if ERRORS > 0 then print(ERRORS .. " error(s)"); os.exit(1) end
print("OK")
