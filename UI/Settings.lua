-- Settings page, built from UI.RegisterSetting entries (other files add their own).

local ADDON, ns = ...
local UI = ns.UI
local C = UI.C

local function Reg(section, sectionOrder, def)
  def.section, def.sectionOrder = section, sectionOrder
  UI.RegisterSetting(def)
end

-- Data -------------------------------------------------------------------------------------
Reg("Data", 10, { kind = "choice", order = 10, label = "Price data", width = 220,
  tip = "Umbral Market: every auction on your realm, refreshed hourly by the PriceHistory Feed app.\nAuctionator: only your own scans.",
  choices = function()
    return { { value = "external", text = "Umbral Market (preferred)" }, { value = "auctionator", text = "Your Auctionator scans" } },
      ns.UseFeed() and "external" or "auctionator"
  end,
  set = function(v) if not ns.SetSource(v) then ns.Print("no external data loaded; Data.lua isn't from the feed") end end })
Reg("Data", 10, { kind = "info", order = 20, text = function()
  if not ns.HAS_FEED then return "No Umbral feed is loaded. Install the PriceHistory Feed app to get every auction, other houses, TSM sales and recipes." end
  local nxt, scanned = ns.NextData()
  local D = ns.Data
  local left = nxt and nxt - time()
  return "Loaded: " .. (D.label or "Umbral") .. ", scanned " .. ns.When(scanned)
    .. (nxt and ("  ·  next update " .. (left > 0 and ("in " .. UI.Countdown(left)) or "probably here")) or "")
end })
-- Other auction houses: off by default, so only your own faction's house shows.
do
  local E = ns.Extra
  for i, h in ipairs(E and E.OtherHouseIDs() or {}) do
    Reg("Data", 10, { kind = "toggle", order = 24 + i, label = "Show the " .. E.HouseName(h) .. " auction house",
      tip = "Its prices in tooltips, as a line on the chart, on the Market tab and in cross-house flips. Off: only your own house (" .. E.HouseName(E.MAIN) .. ").",
      get = function() return E.Shown(h) end,
      set = function(v) E.SetShown(h, v); if UI.Refresh then UI.Refresh() end end })
  end
end
Reg("Data", 10, { kind = "button", order = 30, label = "Reload UI for new data", width = 170,
  tip = "WoW only reads the feed files when the interface loads.", run = function() UI.ReloadUI() end })
Reg("Data", 10, { kind = "info", order = 40, text = function()
  if not ns.AucDB() then return "Auctionator isn't loaded, so there's no archive of your own scans." end
  local DB = ns.GetDB()
  local last = DB.lastSync[ns.RealmKey()]
  return (ns.IsSyncing() and "Archiving Auctionator data now..." or (ns.ArchiveCount() .. " items in your long-term archive of Auctionator prices"))
    .. (last and ("  ·  last archived " .. ns.DayDate(last, "%d %b")) or "")
end })
Reg("Data", 10, { kind = "button", order = 50, label = "Archive Auctionator data now", width = 200,
  tip = "Copies Auctionator's daily prices into the archive (also runs at login and when the auction house closes).",
  run = function()
    local started = ns.Sync(function(changed, total) ns.Print(string.format("archived %d of %d Auctionator items with new days", changed, total)) end)
    if not started then ns.Print(ns.AucDB() and "already archiving" or "Auctionator's database isn't loaded") end
    UI.RefreshDetail()
  end })
-- Sharing with Auctionator (Share.lua): off by default, switched on per realm and faction.
-- Share.lua is a newer .toc entry, which a running client only loads after a full restart.
-- Greyed out while Price data is on your Auctionator scans: the feature rests then.
local function OnFeed()
  if ns.Extra and ns.Extra.Active and ns.Extra.Active() then return true end
  return false, "Not in use while Price data is on your Auctionator scans."
end
if ns.Share then
  Reg("Data", 10, { kind = "toggle", order = 60, label = "Share feed prices with Auctionator (this realm and faction)",
    enabled = OnFeed,
    tip = "Copies the feed's lowest buyouts into Auctionator's price database at login and after a reload: every plain item, and "
      .. "random-suffix gear by suffix. Auctionator, and addons that take their prices from it, then have current prices without a scan.\n\n"
      .. "Newest wins: an item Auctionator read itself after the feed's scan (a search, a scan, the selling tab) keeps that price, "
      .. "and the tooltip can say which its price is (Tooltips, below).\n\n"
      .. "Auctionator keeps a copied price like a scan made today, mixed with your own scans, and it can't be taken back out. "
      .. "Price History keeps using the feed, and leaves Auctionator's entries for those days out of its own charts and archive.\n\n"
      .. "Only while Price data (above) is Umbral Market: on your Auctionator scans nothing is copied and the tooltip note isn't shown. "
      .. "Turn it on only on characters that use the feed's auction house. " .. UI.CREDIT_LINE .. ".",
    get = function() return ns.Share.On() end,
    set = function(v) ns.Share.Set(v) end })
  Reg("Data", 10, { kind = "info", order = 70, text = function()
    local S = ns.Share
    if not S.On() then return "Not sharing: Auctionator only has the prices from your own scans." end
    if S.Running() then return "Copying feed prices into Auctionator..." end
    local r = S.Last()
    if not r then return "Sharing is on: prices are copied at login and after a reload." end
    local n, kept = r.n or 0, r.kept or 0
    local done
    if n + kept > 0 then
      done = string.format("%d prices scanned %s (%s) copied into Auctionator for %s", n, ns.When(r.scanned), ns.Data.label or "Umbral", ns.RealmKey())
      if (r.suffixed or 0) > 0 then done = done .. string.format(", %d of them for suffix gear", r.suffixed) end
      if kept > 0 then done = done .. string.format("; %d left alone, read by Auctionator since", kept) end
      if r.noNames then done = done .. "; suffix gear got its base price only, Auctionator's suffix names weren't ready (reload to retry)" end
      done = done .. "  ·  " .. UI.CREDIT_LINE
    end
    if r.why then return (done and (done .. ". Stopped: ") or "Sharing is on, but nothing was copied: ") .. r.why .. "." end
    return done or "Sharing is on, but the feed listed nothing to copy."
  end })
end

-- Tooltips --------------------------------------------------------------------------------------
Reg("Tooltips", 20, { kind = "toggle", order = 10, label = "Show prices in item tooltips",
  tip = "Per unit: market price, 14-day median, units listed and sold per day, other houses' prices and a flip hint",
  get = function() return UI.Opt("tooltip") end, set = function(v) UI.SetOpt("tooltip", v) end })
-- Off by default: only of use with feed prices shared into Auctionator (Data, above).
if ns.Share then
  Reg("Tooltips", 20, { kind = "toggle", order = 20, label = "Show where Auctionator's price is from",
    enabled = function()
      local on, why = OnFeed()
      if not on then return false, why end
      if not ns.Share.On() then return false, "Not in use: feed prices aren't shared with Auctionator (Data, above)." end
      if not UI.Opt("tooltip") then return false, "Not in use: prices in item tooltips are off (above)." end
      return true
    end,
    tip = "While feed prices are shared with Auctionator and Price data is Umbral Market (Data, above): a grey note right under Auctionator's Auction line in the tooltip. "
      .. "\"from PriceHistory's feed\" for a price copied from the feed's scan, \"from Auctionator\" with the time for one Auctionator read itself. "
      .. "Needs the prices in item tooltips, above.",
    get = function() return UI.Opt("tipSource") and true or false end, set = function(v) UI.SetOpt("tipSource", v and true or nil) end })
end

-- Auction house -----------------------------------------------------------------------------------
Reg("Auction house", 30, { kind = "toggle", order = 10, label = "Dock the window beside the auction house",
  tip = "Opens Price History next to the auction house and closes it with it",
  get = function() return UI.Opt("dock") end, set = function(v) UI.SetOpt("dock", v) end })
Reg("Auction house", 30, { kind = "toggle", order = 20, label = "Price History tab in the auction house (needs a reload)",
  tip = "Adds a Price History tab next to Auctionator's tabs, with the whole interface inside the auction house. Needs Auctionator.",
  get = function() return UI.Opt("ahTab") end, set = function(v) UI.SetOpt("ahTab", v); ns.Print("the auction house tab changes after /reload") end })
Reg("Auction house", 30, { kind = "toggle", order = 30, label = "Open items picked in Auctionator",
  tip = "Follow the item you click in Auctionator's Selling, Buying and Shopping views",
  get = function() return UI.Opt("follow") end, set = function(v) UI.SetOpt("follow", v) end })

-- Crafting -----------------------------------------------------------------------------------------
Reg("Crafting", 35, { kind = "choice", order = 10, label = "Enchanting fee", width = 120,
  tip = "Added to the reagents' cost in the price to charge for an enchant. When the customer brings the reagents, the fee alone is the price.",
  choices = function()
    local out = {}
    for _, f in ipairs(ns.Craft.FEES) do out[#out + 1] = { value = f, text = f == 0 and "None" or (math.floor(f * 100 + 0.5) .. "%") } end
    return out, ns.Craft.Fee()
  end,
  set = function(v) UI.SetOpt("enchantFee", v); ns.Craft.Invalidate() end })

-- Window -------------------------------------------------------------------------------------------
Reg("Window", 40, { kind = "choice", order = 10, label = "Scale", width = 120,
  choices = function()
    local out = {}
    for _, s in ipairs({ 0.8, 0.9, 1, 1.1, 1.2, 1.3 }) do out[#out + 1] = { value = s, text = math.floor(s * 100 + 0.5) .. "%" } end
    return out, UI.Opt("scale") or 1
  end,
  set = function(v) UI.SetScale(v) end })
Reg("Window", 40, { kind = "button", order = 90, label = "Reset position and size", width = 170,
  run = function() UI.ResetWindow() end })

-- Chart ---------------------------------------------------------------------------------------------
Reg("Chart", 50, { kind = "choice", order = 10, label = "Style", width = 120,
  choices = function() return { { value = "line", text = "Line" }, { value = "bars", text = "Bars" } }, UI.Opt("chart") end,
  set = function(v) UI.SetOpt("chart", v) end })
Reg("Chart", 50, { kind = "choice", order = 20, label = "Range", width = 120,
  choices = function()
    local out = {}
    for _, r in ipairs(UI.RANGES) do out[#out + 1] = { value = r.value, text = r.text } end
    return out, UI.Opt("range")
  end,
  set = function(v) UI.SetOpt("range", v) end })
Reg("Chart", 50, { kind = "toggle", order = 30, label = "Units listed (volume) under the chart",
  get = function() return UI.Opt("showVolume") end, set = function(v) UI.SetOpt("showVolume", v) end })
Reg("Chart", 50, { kind = "toggle", order = 40, label = "Other auction houses as lines (the ones shown above)",
  get = function() return UI.Opt("showHouses") end, set = function(v) UI.SetOpt("showHouses", v) end })

-- About ----------------------------------------------------------------------------------------------
Reg("About", 90, { kind = "info", order = 10, text = function()
  local v = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version"))
    or (GetAddOnMetadata and GetAddOnMetadata(ADDON, "Version")) or "?"
  return "Price History " .. v .. "  ·  /ph help lists the commands"
end })
Reg("About", 90, { kind = "info", order = 20, text = function()
  return "Price data: " .. (ns.CREDIT or "Data by Umbral Market (umbralmarket.com/forever)") .. ". Pre-raid BiS lists: timesaver.gg."
end })

-- The page ---------------------------------------------------------------------------------------------
function UI.BuildSettings(page)
  local sf = CreateFrame("ScrollFrame", nil, page)
  sf:SetPoint("TOPLEFT", 16, -12); sf:SetPoint("BOTTOMRIGHT", -16, 12)
  local child = CreateFrame("Frame", nil, sf)
  child:SetSize(560, 10)
  sf:SetScrollChild(child)
  sf:EnableMouseWheel(true)
  sf.scroll = 0
  sf:SetScript("OnMouseWheel", function(self, delta)
    local max = math.max(0, (child:GetHeight() or 0) - (self:GetHeight() or 0))
    self.scroll = math.max(0, math.min(max, self.scroll - delta * 40))
    self:SetVerticalScroll(self.scroll)
  end)

  local title = UI.Text(child, "GameFontNormalLarge", "LEFT")
  title:SetPoint("TOPLEFT", 0, 0)
  title:SetText("Settings")
  local y = 30
  local controls, section = {}, nil
  for _, def in ipairs(UI.settings) do
    if def.section ~= section then
      section = def.section
      y = y + 10
      local h = UI.Text(child, "GameFontNormalSmall", "LEFT", C.gold)
      h:SetPoint("TOPLEFT", 0, -y); h:SetText(section)
      local line = UI.Divider(child); line:SetPoint("TOPLEFT", 0, -(y + 15)); line:SetWidth(560)
      y = y + 22
    end
    local c
    if def.kind == "toggle" then
      c = UI.Checkbox(child, def.label, def.get, function(v) def.set(v); UI.Refresh() end, def.tip, 540, def.enabled)
      c:SetPoint("TOPLEFT", 4, -y); y = y + 22
    elseif def.kind == "choice" then
      local l = UI.Text(child, "GameFontHighlightSmall", "LEFT")
      l:SetPoint("TOPLEFT", 6, -(y + 4)); l:SetText(def.label)
      c = UI.Dropdown(child, def.width or 160, nil, def.choices, function(v) def.set(v); UI.Refresh() end, def.tip)
      c:SetPoint("TOPLEFT", 140, -y); y = y + 26
    elseif def.kind == "button" then
      c = UI.Button(child, def.label, def.width or 160, 20, { tip = def.tip })
      c:SetPoint("TOPLEFT", 4, -y); y = y + 26
      c:SetScript("OnClick", function() def.run(); UI.Refresh() end)
    else
      c = UI.Text(child, "GameFontDisableSmall", "LEFT")
      c:SetPoint("TOPLEFT", 6, -y); c:SetWidth(540); c:SetWordWrap(true)
      y = y + 30
    end
    c.def = def
    controls[#controls + 1] = c
  end
  child:SetHeight(y + 10)
  page.controls = controls

  -- Plain text of every control, for the headless test.
  function page:Update()
    local lines = {}
    for _, c in ipairs(self.controls) do
      local d = c.def
      if d.kind == "info" then c:SetText(d.text()); lines[#lines + 1] = d.text()
      elseif d.kind == "toggle" then c:Update(); lines[#lines + 1] = (d.get() and "[x] " or "[ ] ") .. d.label
      elseif d.kind == "choice" then c:Update(); lines[#lines + 1] = d.label .. ": " .. tostring(select(2, d.choices()))
      else lines[#lines + 1] = "(" .. d.label .. ")" end
    end
    self.lines = lines
  end
end
