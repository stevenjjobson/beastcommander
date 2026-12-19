-- Your pet's auras:
--   debuffs  a small bar attached to the ring, at a spot set in the settings (every 45 degrees, or off). A
--            button at its ring end collapses it to a count. Hidden while the pet has no debuffs.
--   buffs    listed on the portrait's tooltip (Ring:PetLines calls Auras:BuffLines).
-- In combat the game hides aura details (name, spell, time left) from addon code. The icons, stack counts and
-- countdown sweeps are still drawn: the hidden values go straight to the game's own widgets, which may show
-- them. Everything is in pcall, so a value the game refuses just leaves that part blank.
local _, ns = ...

local Auras = {}
ns.RegisterModule("Auras", Auras)

local MAX = 8                 -- debuff icons
local ICON = 22
local GAP = 2
local RADIUS = 110            -- from the ring's centre to the bar's near end (the ring's frame is 208 across)
local WHITE = "Interface\\Buttons\\WHITE8x8"
local QUESTION = 134400

-- Spots for the bar, clockwise from the top: { setting, label }.
Auras.Spots = {
    { 0, "Top" }, { 45, "Top right" }, { 90, "Right" }, { 135, "Bottom right" },
    { 180, "Bottom" }, { 225, "Bottom left" }, { 270, "Left" }, { 315, "Top left" }, { "off", "Off" },
}

local R = ns.Readable
local test = false            -- /beastcommander debuffs: the bar shows buffs instead, to try it out
local FILTER = function() return test and "HELPFUL" or "HARMFUL" end

-------------------------------------------------------------------------------
-- Reading auras
-------------------------------------------------------------------------------
-- The pet's aura instance IDs for a filter ("HELPFUL" / "HARMFUL"), at most max.
local function AuraIDs(filter, max)
    local out = {}
    local CU = C_UnitAuras
    if not (CU and UnitExists("pet")) then return out end
    if CU.GetUnitAuraInstanceIDs then
        local ok, ids = pcall(CU.GetUnitAuraInstanceIDs, "pet", filter, max)
        if ok and type(ids) == "table" then
            for i = 1, math.min(#ids, max) do out[#out + 1] = ids[i] end
            return out
        end
    end
    if CU.GetAuraDataByIndex then
        for i = 1, max do
            local ok, a = pcall(CU.GetAuraDataByIndex, "pet", i, filter)
            if not ok or not a then break end
            out[#out + 1] = a.auraInstanceID
        end
    end
    return out
end

local function AuraData(id)
    local CU = C_UnitAuras
    if not (CU and CU.GetAuraDataByAuraInstanceID) then return end
    local ok, a = pcall(CU.GetAuraDataByAuraInstanceID, "pet", id)
    return ok and a or nil
end

local function TimeLeft(a)
    local exp, dur = R(a.expirationTime), R(a.duration)
    if type(exp) ~= "number" or type(dur) ~= "number" or dur <= 0 or exp <= 0 then return "" end
    local left = exp - GetTime()
    if left <= 0 then return "" end
    if left >= 3600 then return ("%d hr"):format(math.floor(left / 3600 + 0.5)) end
    if left >= 60 then return ("%d min"):format(math.floor(left / 60 + 0.5)) end
    return ("%d sec"):format(math.ceil(left))
end

-------------------------------------------------------------------------------
-- Buffs on the portrait's tooltip
-------------------------------------------------------------------------------
function Auras:BuffLines()
    local ids = AuraIDs("HELPFUL", 16)
    if #ids == 0 then return end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Buffs", 1, 0.82, 0)
    local hidden = 0
    for _, id in ipairs(ids) do
        local a = AuraData(id)
        local name = a and R(a.name)
        if type(name) == "string" then
            local icon = R(a.icon) or QUESTION
            GameTooltip:AddDoubleLine(("|T%s:14:14:0:0:64:64:5:59:5:59|t %s"):format(tostring(icon), name),
                TimeLeft(a), 1, 1, 1, 0.7, 0.7, 0.7)
        else
            hidden = hidden + 1
        end
    end
    if hidden > 0 then
        GameTooltip:AddLine(("%d %s: the game hides the details in combat"):format(hidden,
            hidden == 1 and "buff" or "buffs"), 0.6, 0.6, 0.6, true)
    end
end

-------------------------------------------------------------------------------
-- The debuff bar
-------------------------------------------------------------------------------
local bar, handle, count
local icons = {}

-- Dispel type colours, as a curve the game can read a hidden dispel type through (0 none, 1 magic, 2 curse,
-- 3 disease, 4 poison).
local DISPEL = { [0] = { 0.8, 0.1, 0.1 }, { 0.2, 0.6, 1 }, { 0.6, 0, 1 }, { 0.6, 0.4, 0 }, { 0, 0.6, 0 } }
local DISPEL_BY_NAME = { Magic = 1, Curse = 2, Disease = 3, Poison = 4 }
local curve
local function DispelCurve()
    if curve ~= nil then return curve or nil end
    curve = false
    if not (C_CurveUtil and C_CurveUtil.CreateColorCurve and CreateColor) then return end
    local ok, c = pcall(C_CurveUtil.CreateColorCurve)
    if not ok or not c then return end
    if Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step then pcall(c.SetType, c, Enum.LuaCurveType.Step) end
    for id = 0, 4 do
        local col = DISPEL[id]
        pcall(c.AddPoint, c, id, CreateColor(col[1], col[2], col[3], 1))
    end
    curve = c
    return c
end

local function PaintBorder(f, id, a)
    -- out of combat the dispel type reads plainly; in combat ask the game to colour it
    local kind = a and R(a.dispelName)
    local col = DISPEL[(type(kind) == "string" and DISPEL_BY_NAME[kind]) or 0]
    if type(kind) ~= "string" and C_UnitAuras.GetAuraDispelTypeColor and DispelCurve() then
        local ok, c = pcall(C_UnitAuras.GetAuraDispelTypeColor, "pet", id, DispelCurve())
        if ok and c and c.GetRGBA and pcall(function() f.border:SetVertexColor(c:GetRGBA()) end) then return end
    end
    f.border:SetVertexColor(col[1], col[2], col[3], 1)
end

local function MakeIcon(i)
    local f = CreateFrame("Button", nil, bar)
    f:SetSize(ICON, ICON)
    f.border = f:CreateTexture(nil, "BACKGROUND")
    f.border:SetTexture(WHITE)
    f.border:SetAllPoints()
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetPoint("TOPLEFT", 1, -1)
    f.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f.cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
    f.cd:SetAllPoints(f.icon)
    f.cd:SetReverse(true)
    f.cd:SetDrawEdge(false)
    pcall(f.cd.SetHideCountdownNumbers, f.cd, true)
    f.count = f:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    f.count:SetPoint("BOTTOMRIGHT", 1, 0)
    ns.Script(f, "OnEnter", "Auras: OnEnter", function(self)
        if not self.auraID then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        if not (GameTooltip.SetUnitDebuffByAuraInstanceID
            and pcall(GameTooltip.SetUnitDebuffByAuraInstanceID, GameTooltip, "pet", self.auraID, FILTER())) then
            GameTooltip:SetText("Debuff")
        end
        GameTooltip:Show()
    end)
    ns.Script(f, "OnLeave", "Auras: OnLeave", function() GameTooltip:Hide() end)
    icons[i] = f
    return f
end

local function Spot()
    local s = ns.db.debuffBar
    if s == "off" then return nil end
    return tonumber(s) or 45
end

-- Lay the handle and n icons out from the ring outwards at the chosen spot.
local function Layout(n)
    local angle = Spot()
    local root = ns.Ring and ns.Ring.root
    if not (angle and root) then return end
    local rad = math.rad(angle)
    local sx, sy = math.sin(rad), math.cos(rad)
    local x, y = sx * RADIUS, sy * RADIUS
    local h = (sx > 0.1 and "LEFT") or (sx < -0.1 and "RIGHT") or ""
    local v = (sy > 0.1 and "BOTTOM") or (sy < -0.1 and "TOP") or ""
    local point = (v .. h ~= "") and (v .. h) or "CENTER"
    local grow = (h == "RIGHT") and -1 or 1       -- away from the ring; top and bottom grow to the right
    local shown = ns.db.debuffsCollapsed and 0 or n
    bar:SetSize(16 + GAP + shown * (ICON + GAP), ICON)
    bar:ClearAllPoints()
    bar:SetPoint(point, root, "CENTER", x, y)
    handle:ClearAllPoints()
    handle:SetPoint(grow > 0 and "LEFT" or "RIGHT", bar, grow > 0 and "LEFT" or "RIGHT", 0, 0)
    for i, f in ipairs(icons) do
        f:ClearAllPoints()
        local off = 16 + GAP + (i - 1) * (ICON + GAP)
        f:SetPoint(grow > 0 and "LEFT" or "RIGHT", bar, grow > 0 and "LEFT" or "RIGHT", grow * off, 0)
    end
    count:ClearAllPoints()
    count:SetPoint(grow > 0 and "LEFT" or "RIGHT", handle, grow > 0 and "RIGHT" or "LEFT", grow * 3, 0)
end

local function Preview()
    local opts = rawget(_G, "BeastCommanderOptions")
    return (ns.Ring and ns.Ring.editMode) or (opts and opts:IsShown()) or false
end

function Auras:Update()
    if not bar then return end
    local ids = Spot() and AuraIDs(FILTER(), MAX) or {}
    local preview = Spot() and #ids == 0 and Preview()
    local n = preview and 3 or #ids
    if n == 0 then bar:Hide(); return end
    for i = 1, MAX do
        local f = icons[i] or MakeIcon(i)
        local id = ids[i]
        if i <= n and not ns.db.debuffsCollapsed then
            f.auraID = id
            if id then
                local a = AuraData(id)
                if not (a and pcall(f.icon.SetTexture, f.icon, a.icon)) then f.icon:SetTexture(QUESTION) end
                local CU = C_UnitAuras
                local ok, text = pcall(CU.GetAuraApplicationDisplayCount, "pet", id, 2)
                if not (ok and pcall(f.count.SetText, f.count, text)) then f.count:SetText("") end
                local okd, dur = pcall(CU.GetAuraDuration, "pet", id)
                if not (okd and dur and pcall(f.cd.SetCooldownFromDurationObject, f.cd, dur)) then f.cd:Clear() end
                PaintBorder(f, id, a)
            else
                f.icon:SetTexture(QUESTION)      -- (preview while placing it)
                f.count:SetText("")
                f.cd:Clear()
                f.border:SetVertexColor(0.8, 0.1, 0.1, 1)
            end
            f:Show()
        else
            f.auraID = nil
            f:Hide()
        end
    end
    count:SetText(ns.db.debuffsCollapsed and tostring(n) or "")
    handle.tex:SetTexture(ns.db.debuffsCollapsed and "Interface\\Buttons\\UI-PlusButton-Up"
        or "Interface\\Buttons\\UI-MinusButton-Up")
    Layout(n)
    bar:Show()
end

function Auras:Init()
    local root = ns.Ring and ns.Ring.root
    if not root then return end
    bar = CreateFrame("Frame", "BeastCommanderDebuffs", root)
    bar:SetFrameLevel(root:GetFrameLevel() + 30)
    bar:Hide()
    handle = CreateFrame("Button", nil, bar)
    handle:SetSize(16, 16)
    handle.tex = handle:CreateTexture(nil, "ARTWORK")
    handle.tex:SetAllPoints()
    handle:SetHighlightTexture("Interface\\Buttons\\UI-PlusButton-Hilight", "ADD")
    ns.Script(handle, "OnClick", "Auras: OnClick", function()
        ns.db.debuffsCollapsed = not ns.db.debuffsCollapsed
        Auras:Update()
    end)
    ns.Script(handle, "OnEnter", "Auras: OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:SetText("Pet debuffs")
        GameTooltip:AddLine(ns.db.debuffsCollapsed and "Click to show them." or "Click to fold them away.",
            0.8, 0.8, 0.8)
        GameTooltip:AddLine("Move or turn off the bar in the settings.", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    ns.Script(handle, "OnLeave", "Auras: OnLeave", function() GameTooltip:Hide() end)
    count = handle:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    count:SetTextColor(1, 0.35, 0.3)
    for i = 1, MAX do MakeIcon(i) end

    local function Later() ns.After(0, function() Auras:Update() end) end
    ns.OnUnit("UNIT_AURA", "pet", function() Auras:Update() end)
    ns.OnUnit("UNIT_PET", "player", Later)
    ns.On("PLAYER_ENTERING_WORLD", Later)
    -- (the preview shows while the ring is being placed: Edit Mode, or the settings window open)
    local preview = false
    C_Timer.NewTicker(0.5, function()
        ns.Try("Auras: preview check", function()
            local p = Preview()
            if p ~= preview then preview = p; Auras:Update() end
        end)
    end)
    Auras:Update()

    -- Try the bar without a debuff: it shows the pet's buffs (Mend Pet, Feed Pet's effect) until typed again.
    ns.debug.debuffs = function()
        test = not test
        if test then
            ns.Print("Debuff bar test: it shows your pet's buffs now. Cast Mend Pet (in a fight too) to see an "
                .. "icon with its countdown. Type /bcmd debuffs again to stop.")
            if not Spot() then ns.Print("The debuff bar is off in the settings: pick a spot for it first.") end
        else
            ns.Print("Debuff bar test off: it shows debuffs again.")
        end
        Auras:Update()
    end
end
