-- Price History lines in item tooltips.

local ADDON, ns = ...
local UI = ns.UI

-- Money the way Auctionator writes it in the same tooltip: digits with coin icons.
local COIN = "|TInterface\\MoneyFrame\\UI-%sIcon:12:12:0:0|t"
local GOLD_I, SILVER_I, COPPER_I = COIN:format("Gold"), COIN:format("Silver"), COIN:format("Copper")
local function Coins(c)
  if not c or c <= 0 then return "n/a" end
  c = math.floor(c + 0.5)
  local g, s, k = math.floor(c / 10000), math.floor(c % 10000 / 100), c % 100
  if g > 0 then return string.format("%d %s %02d %s %02d %s", g, GOLD_I, s, SILVER_I, k, COPPER_I) end
  if s > 0 then return string.format("%d %s %02d %s", s, SILVER_I, k, COPPER_I) end
  return string.format("%d %s", k, COPPER_I)
end
UI.TooltipCoins = Coins

-- Counts with thousands separators: 8,194.
local function Count(n)
  local txt = ns.Market.Count(n)
  if not txt:find("^%d+$") then return txt end
  return (txt:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

-- Our lines in the tooltip's normal body font, the one Auctionator's lines use. Tooltip lines are
-- reused, and lines added late can carry a smaller font from an earlier tooltip.
local function BodyFont(tt, from)
  local name, font = tt.GetName and tt:GetName(), GameTooltipText
  local n = tt.NumLines and tt:NumLines()
  if not (name and font and n) then return end
  for i = from, n do
    for _, side in ipairs({ "Left", "Right" }) do
      local fs = _G[name .. "Text" .. side .. i]
      if fs and fs.SetFontObject then fs:SetFontObject(font) end
    end
  end
end

-- The link of the item a tooltip is for. On a recipe (a blueprint, pattern, plan, formula) the
-- tooltip's own GetItem gives the link of the item the recipe makes, while the id the game passes is
-- the recipe's. The id is the item hovered, so a link for another item gives way to the recipe's own
-- (nil while the game hasn't loaded it; the id alone finds the prices then).
local function OwnLink(link, id)
  if not (link and id) then return link end
  if tonumber(string.match(link, "item:(%d+)")) == id then return link end
  return GetItemInfo and select(2, GetItemInfo(id)) or nil
end

-- With feed prices shared into Auctionator, and the setting for it on (off by default): a grey note
-- saying where the price Auctionator shows is from, its own reading or the feed's scan. No time for
-- the feed: it's the scan our own header shows.
local GREY = { 0.65, 0.65, 0.65 }
local function SourceNote(tt, link, id)
  local DB = ns.GetDB()
  if not (DB and DB.opts.tooltip and DB.opts.tipSource and ns.Share and ns.Share.Source) then return end
  local src, at, day = ns.Share.Source(link, id)
  if not src then return end
  tt:AddLine(src == "feed" and "from PriceHistory's feed" or ("from Auctionator, " .. ns.When(at, day)), GREY[1], GREY[2], GREY[3])
  BodyFont(tt, tt.NumLines and tt:NumLines() or 1)
end

-- The id of the item a tooltip is being built for, from the game's tooltip data: Auctionator adds
-- its lines while the game processes that data, and gives its hook no item. nil when the client
-- keeps no such data or it isn't an item's.
local function TipID(tt)
  local info = tt.info or tt.processingInfo
  local data = type(info) == "table" and info.tooltipData or nil
  if type(data) ~= "table" and tt.GetPrimaryTooltipData then data = tt:GetPrimaryTooltipData() end
  if type(data) ~= "table" or type(data.id) ~= "number" then return nil end
  local item = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
  if item ~= nil and data.type ~= nil and data.type ~= item then return nil end
  return data.id
end

-- The note goes directly under Auctionator's "Auction" line: a hook that runs right after Auctionator
-- adds that line, so the lines other addons add later (Mastercraft's block) can't come between.
-- hooked stays false without Auctionator or when its function is gone; the note then leads our block.
local hooked = false
local function HookAuctionLine()
  local T = Auctionator and Auctionator.Tooltip
  if hooked or type(T) ~= "table" or type(T.AddAuctionTip) ~= "function" then return end
  hooked = pcall(hooksecurefunc, T, "AddAuctionTip", function(tt, price, _, cannotAuction)
    pcall(function() -- never raise into Auctionator
      if price == nil or cannotAuction then return end -- no price shown, or no line at all
      if tt ~= GameTooltip and tt ~= ItemRefTooltip then return end
      local C = Auctionator.Config
      if type(C) == "table" and C.Get and C.Options and not C.Get(C.Options.AUCTION_TOOLTIPS) then return end
      local _, link = tt:GetItem()
      local id = TipID(tt)
      link = OwnLink(link, id) -- a recipe's tooltip: Auctionator's line is the recipe's, the link its product's
      if link or id then SourceNote(tt, link, id) end
    end)
  end)
end

local function AddInfo(tt, link, id)
  local DB = ns.GetDB()
  if not (DB and DB.opts.tooltip) then return end
  link = OwnLink(link, id)
  local key = ns.KeyFor(link, id)
  if not key then return end
  local s = ns.Series(key)
  local sum = ns.Summary(s)
  if not sum then return end
  ns.Learn(key, link)
  local last = sum.last
  local first = (tt.NumLines and tt:NumLines() or 0) + 1
  -- Labels in the game's yellow and values in white, like Auctionator's Vendor and Auction lines.
  local L, W, N = { 1, 0.82, 0 }, { 1, 1, 1 }, GREY
  local function row(l, r, rc)
    rc = rc or W
    tt:AddDoubleLine(l, r, L[1], L[2], L[3], rc[1], rc[2], rc[3])
  end
  local function note(text, c) c = c or N; tt:AddLine(text, c[1], c[2], c[3], true) end
  -- Only when the note couldn't be hooked under Auctionator's own line: above our block, so it
  -- isn't taken for where our prices come from.
  if not hooked then SourceNote(tt, link, id) end
  tt:AddLine(" ")
  -- A feed price is outdated once the next scan should have reached this PC: the game reads the
  -- feed files only when the interface loads, so the newer prices wait for a reload.
  local nxt = last.src == "feed" and ns.NextData()
  local old = nxt and time() >= nxt and (" " .. UI.ORANGE .. "(outdated)|r") or ""
  tt:AddDoubleLine(UI.GOLD .. "Price History|r", "per unit · " .. ns.DataWhen(last) .. old, 1, 1, 1, N[1], N[2], N[3])
  -- The latest day's price: the feed's average of the cheapest 15% of listings, or Auctionator's
  -- lowest buyout. Then the median of the 14 days before it, and how far today is from that.
  row(last.src == "feed" and "Market price (cheapest 15%)" or "Lowest buyout", Coins(last.price))
  if sum.med then row("14-day median", Coins(sum.med)) end
  if sum.pct and math.abs(sum.pct) >= 0.03 then
    local up = sum.pct > 0
    row("Compared with median", string.format("%.0f%% %s", math.abs(sum.pct) * 100, up and "higher" or "lower"),
      up and { 1, 0.38, 0.38 } or { 0.38, 1, 0.38 })
  end
  if last.thin and last.low then row("Cheapest (only a few units)", Coins(last.low), { 1, 0.55, 0.15 }) end
  if last.odd then note("This price is far from the days around it, so it may be a single listing.") end
  -- How much is listed and how fast it sells.
  local E, M = ns.Extra, ns.Market
  if last.qty then row("Units listed", Count(last.qty)) end
  local t = E and E.TSM(ns.KeyID(key))
  if t then row("Sold per day", "~" .. Count(t.sold)) end
  for _, o in ipairs(E and E.OtherHouses(key) or {}) do
    row(E.HouseName(o.house) .. " auction house", Coins(o.mkt))
  end
  -- One idea at most: a flip, or who uses it. Profits are per unit at today's price.
  local ok, r = pcall(M.Analyze, key)
  if ok and r then
    local best = r.arb and (not r.flip or r.arb.profit > (r.profit or 0)) and r.arb or r
    local flip = UI.GREEN .. "Flip:|r "
    local gain = best.profit and best.profit > 0 and (" (+" .. ns.Short(best.profit) .. " each") or nil
    if best.flip and best.kind == "arb" then
      note(flip .. "buy on the " .. E.HouseName(best.buyHouse) .. " auction house at or under " .. ns.Short(best.buyUnder)
        .. ", sell on the " .. E.HouseName(best.sellHouse) .. " one at " .. ns.Short(best.sell)
        .. (gain and (gain .. " after the auction house cut)") or ""), W)
    elseif best.flip and best.kind == "vendor" then
      note(flip .. "buy at or under " .. ns.Short(best.buyUnder) .. ", sell to a vendor for " .. ns.Short(best.sell)
        .. (gain and (gain .. ")") or ""), W)
    elseif best.flip then
      note(flip .. "buy at or under " .. ns.Short(best.buyUnder) .. ", relist at " .. ns.Short(best.sell)
        .. (gain and (gain .. " after the auction house cut)") or ""), W)
    elseif r.use then
      note(r.usage, { 0.6, 0.8, 1 })
    end
  end
  BodyFont(tt, first)
  tt:Show()
end
UI.AddTooltipInfo = AddInfo

local function HookTooltips()
  local ok = pcall(function()
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
      if tt ~= GameTooltip and tt ~= ItemRefTooltip then return end
      local _, link = tt:GetItem()
      AddInfo(tt, link, data and data.id)
    end)
  end)
  if not ok then
    for _, tt in ipairs({ GameTooltip, ItemRefTooltip }) do
      tt:HookScript("OnTooltipSetItem", function(self)
        local _, link = self:GetItem()
        AddInfo(self, link)
      end)
    end
  end
end

ns.On("READY", function() HookTooltips(); HookAuctionLine() end)
