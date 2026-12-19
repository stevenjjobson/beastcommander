-- The bottom button's fly-out: right-click Mend / Revive / Call Pet for a short arc of buttons beside it.
--   Feed Pet        click: feed the chosen food (out of combat only, as the game allows);
--                   right-click: choose the food (Auto, or one from your bags the pet eats)
--   Beast Training  opens Beast Training, with Beast Commander's panel beside it
--   Dismiss Pet
--   Revive Pet
--   Bestiary        opens the Bestiary (tameable beasts and rares by family)
-- The fly-out and its buttons are secure, so it opens, closes and casts in combat too. It closes after a
-- left-click on one of its buttons, another right-click on the bottom button, or 3 seconds with the mouse
-- away from the ring and the fly-out.
local _, ns = ...

local Flyout = {}
ns.RegisterModule("Flyout", Flyout)

local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local BUTTON = 40                 -- button size; the ring is 208 across at scale 1
local RADIUS = 134                -- distance from the ring's centre (clear of the ring's edge at 100)
local STEP = 19                   -- degrees between buttons (about 44 px apart at that radius)
local AUTOHIDE = 3                -- seconds the mouse can be away from the ring and fly-out before it closes

-- Toggle the fly-out from the bottom button's right-click; the click itself does nothing else. Once open,
-- the game's secure auto-hide closes it after AUTOHIDE seconds with the mouse away from the ring (the
-- fly-out frame covers it) and its buttons; this works in combat too.
local TOGGLE = ([[
    if button == "RightButton" then
        local f = self:GetFrameRef("flyout")
        if f:IsShown() then
            f:UnregisterAutoHide()
            f:Hide()
        else
            f:Show()
            f:RegisterAutoHide(%d)
            f:AddToAutoHide(self)
            for i = 1, 5 do
                local b = self:GetFrameRef("fly" .. i)
                if b then f:AddToAutoHide(b) end
            end
        end
        return false
    end
]]):format(AUTOHIDE)

-------------------------------------------------------------------------------
-- Food. Happiness gain falls off as food gets lower level than the pet: under 10 levels below gives
-- full happiness, under 20 reduced, under 30 low, and below that the pet won't eat it.
-------------------------------------------------------------------------------
local BAND = {
    [3] = { "full happiness", 0.4, 1, 0.4 },
    [2] = { "reduced happiness", 0.94, 0.78, 0.22 },
    [1] = { "low happiness", 1, 0.45, 0.35 },
}

local function Band(petLevel, foodLevel)
    if type(petLevel) ~= "number" or type(foodLevel) ~= "number" then return 2 end
    local gap = petLevel - foodLevel
    if gap < 10 then return 3 end
    if gap < 20 then return 2 end
    if gap < 30 then return 1 end
    return 0
end

local function CanEat(itemID)
    local fn = C_PetInfo and C_PetInfo.CanPetEatItem
    if not fn then return false end
    local ok, yes = pcall(fn, itemID)
    return ok and ns.Readable(yes) and true or false
end

local function ItemInfo(itemID)
    local get = (C_Item and C_Item.GetItemInfo) or rawget(_G, "GetItemInfo")
    local name, level
    if get then
        local n, _, _, lvl = get(itemID)
        name, level = n, lvl
    end
    local icon = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(itemID)) or 134400
    local count = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID))
        or (rawget(_G, "GetItemCount") and GetItemCount(itemID)) or 0
    return name, level, icon, count
end

-- Every food in your bags this pet eats: { itemID, name, level, icon, count, band }, best for Auto first
-- (best happiness, then the cheapest food in it, then the smallest stack, to use it up).
function Flyout:Foods()
    local list, seen = {}, {}
    if not (UnitExists("pet") and C_Container and C_Container.GetContainerNumSlots) then return list end
    local petLevel = ns.Readable(UnitLevel("pet"))
    -- (just the item ID: GetContainerItemInfo makes a new table for every slot, every time the bags change,
    -- which was most of Beast Commander's garbage in /bcmd mem's count)
    local idOf = C_Container.GetContainerItemID
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local id
            if idOf then
                id = idOf(bag, slot)
            else
                local info = C_Container.GetContainerItemInfo(bag, slot)
                id = info and info.itemID
            end
            if id and not seen[id] then
                seen[id] = true
                if CanEat(id) then
                    local name, level, icon, count = ItemInfo(id)
                    local band = Band(petLevel, level)
                    list[#list + 1] = { itemID = id, name = name or ("item " .. id), level = level or 0,
                        icon = icon, count = count, band = band }
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.band ~= b.band then return a.band > b.band end
        if a.level ~= b.level then return a.level < b.level end
        if a.count ~= b.count then return a.count < b.count end
        return a.itemID < b.itemID
    end)
    return list
end

local function PetKey()
    return ns.Ring and ns.Ring.PetKey and ns.Ring:PetKey()
end

-- The food Feed Pet will use now, and whether it's the pet's picked food (false = Auto's choice).
function Flyout:Food()
    local foods = self:Foods()
    local key = PetKey()
    local picked = key and ns.db.food[key]
    if picked then
        for _, f in ipairs(foods) do
            if f.itemID == picked and f.band > 0 then return f, true, foods end
        end
    end
    -- Auto, or the picked food has run out: the best one in the bags the pet will eat.
    local best = foods[1]
    if best and best.band == 0 then best = nil end
    return best, false, foods
end

function Flyout:UpdateFeed()
    local b = self.buttons and self.buttons.feed
    if not b then return end
    local food = self:Food()
    self.food = food
    b.icon:SetTexture(food and food.icon or ns.Ring.SpellIcon("feed"))
    b.icon:SetDesaturated(food == nil)
    b.count:SetText(food and food.count > 1 and food.count or "")
    ns.RunOutOfCombat(function()
        local f = self.food
        b:SetAttribute("*type1", f and "macro" or nil)
        b:SetAttribute("*macrotext1", f and ("/cast " .. ns.Ring.SpellName("feed") .. "\n/use item:" .. f.itemID)
            or nil)
    end, "flyout-feed")
end

function Flyout:Pick(itemID)
    local key = PetKey()
    if not key then return end
    ns.db.food[key] = itemID
    self:UpdateFeed()
end

-- The food menu: Auto first, then each food in the bags the pet eats, with how much happiness it gives.
function Flyout:FoodMenu(owner)
    local foods = self:Foods()
    local key = PetKey()
    local function Selected(id) return key and ns.db.food[key] == id end
    local function Build(_, root)
        root:CreateTitle("Food for " .. (key or "your pet"))
        root:CreateRadio("Auto: the best for happiness", function() return key and ns.db.food[key] == nil end,
            function() self:Pick(nil) end)
        if #foods == 0 then
            root:CreateTitle("No food in your bags that your pet eats")
        end
        for _, f in ipairs(foods) do
            local band = BAND[f.band]
            local text = ("|T%s:16|t %s (%d)"):format(f.icon, f.name, f.count)
            if band then
                text = text .. (" |cff%02x%02x%02x%s|r"):format(band[2] * 255, band[3] * 255, band[4] * 255, band[1])
            else
                text = text .. " |cff888888too low level|r"
            end
            local r = root:CreateRadio(text, function() return Selected(f.itemID) end,
                function() self:Pick(f.itemID) end)
            if f.band == 0 and r.SetEnabled then r:SetEnabled(false) end
        end
    end
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(owner, Build)
    elseif #foods > 0 then
        -- (no menu system: step through the foods instead)
        local cur = key and ns.db.food[key]
        local nextID = foods[1].itemID
        for i, f in ipairs(foods) do
            if f.itemID == cur then nextID = foods[i + 1] and foods[i + 1].itemID or nil end
        end
        self:Pick(nextID)
        ns.Print("Food: " .. (nextID and select(1, ItemInfo(nextID)) or "Auto"))
    end
end

-------------------------------------------------------------------------------
-- Building
-------------------------------------------------------------------------------
local function Hint(left, right)
    GameTooltip:AddDoubleLine(left, right, 0.67, 0.83, 0.45, 0.9, 0.9, 0.9)
end

local function Anchor(owner)
    if GameTooltip_SetDefaultAnchor then
        GameTooltip_SetDefaultAnchor(GameTooltip, owner)
    else
        GameTooltip:SetOwner(owner, "ANCHOR_TOP")
    end
end

function Flyout:Tooltip(key, b)
    Anchor(b)
    local Ring = ns.Ring
    if key == "feed" then
        GameTooltip:SetText(Ring.SpellName("feed"))
        local food, picked = self:Food()
        if food then
            local band = BAND[food.band]
            GameTooltip:AddLine(("|T%s:16|t %s (%d)%s"):format(food.icon, food.name, food.count,
                picked and "" or "  - Auto"), 1, 1, 1)
            if band then GameTooltip:AddLine("Gives " .. band[1], band[2], band[3], band[4]) end
        else
            GameTooltip:AddLine("No food in your bags that your pet eats.", 1, 0.45, 0.35, true)
        end
        if Ring.FeedLines then Ring:FeedLines(true) end
        Hint("Click", "Feed")
        Hint("Right-click", "Choose the food")
        GameTooltip:AddLine("Not in combat: the game doesn't allow feeding then.", 0.6, 0.6, 0.6, true)
    elseif key == "browser" then
        GameTooltip:SetText("Bestiary")
        GameTooltip:AddLine("Tameable beasts and rares by family and level: a 3D model, where they are, and the ranks they teach.", 1, 1, 1, true)
        Hint("Click", "Open it")
    else
        GameTooltip:SetSpellByID(Ring.SPELL[key])
    end
    GameTooltip:Show()
end

function Flyout:MakeButton(key, parent)
    local b = CreateFrame("Button", "BeastCommanderFly" .. key:gsub("^%l", string.upper), parent,
        "SecureActionButtonTemplate")
    b:SetSize(BUTTON, BUTTON)
    b:RegisterForClicks("AnyUp")
    b:SetAttribute("useOnKeyDown", false)
    -- a round button: a pet-coloured rim, a dark disc, the icon cut round
    b.rim = b:CreateTexture(nil, "BACKGROUND", nil, 0)
    b.rim:SetTexture(CIRCLE)
    b.rim:SetAllPoints()
    b.disc = b:CreateTexture(nil, "BACKGROUND", nil, 1)
    b.disc:SetTexture(CIRCLE)
    b.disc:SetPoint("CENTER")
    b.disc:SetSize(BUTTON - 3, BUTTON - 3)
    b.disc:SetVertexColor(0.05, 0.05, 0.07, 0.95)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("CENTER")
    b.icon:SetSize(BUTTON - 7, BUTTON - 7)
    local m = b:CreateMaskTexture()
    m:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    m:SetAllPoints(b.icon)
    b.icon:AddMaskTexture(m)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(CIRCLE)
    hl:SetAllPoints(b.icon)
    hl:SetBlendMode("ADD")
    hl:SetVertexColor(1, 1, 1, 0.18)
    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    b.count:SetPoint("BOTTOMRIGHT", -1, 1)
    ns.HookScript(b, "OnEnter", "Flyout: OnEnter", function() self:Tooltip(key, b) end)
    ns.HookScript(b, "OnLeave", "Flyout: OnLeave", function() GameTooltip:Hide() end)
    -- A left-click closes the fly-out once the button has done its work.
    ns.Ring.root:WrapScript(b, "OnClick", [[ return nil, button ]],
        [[ if message == "LeftButton" then
            local f = self:GetParent()
            f:UnregisterAutoHide()
            f:Hide()
        end ]])
    return b
end

-- Where the buttons go: an arc under the bottom slice; if the ring sits low on the screen, up its side
-- instead, towards the middle of the screen. Done when the fly-out opens out of combat (and at login).
function Flyout:Layout()
    if InCombatLockdown() or not self.frame then return end
    local root = ns.Ring.root
    local scale = root:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local cx, cy = root:GetCenter()
    local angles = { 180 + 2 * STEP, 180 + STEP, 180, 180 - STEP, 180 - 2 * STEP }
    if cx and cy and (cy - RADIUS - BUTTON) * scale < 0 then
        local leftSide = cx * scale > UIParent:GetWidth() / 2
        for i = 1, 5 do
            angles[i] = leftSide and (180 + STEP * (i + 0.3)) or (180 - STEP * (i + 0.3))
        end
    end
    for i, key in ipairs(self.order) do
        local a = math.rad(angles[i])
        local b = self.buttons[key]
        b:ClearAllPoints()
        b:SetPoint("CENTER", root, "CENTER", RADIUS * math.sin(a), RADIUS * math.cos(a))
    end
end

function Flyout:Paint()
    if not self.buttons then return end
    local Ring = ns.Ring
    local r, g, b = Ring.petR or 0.67, Ring.petG or 0.83, Ring.petB or 0.45
    for key, btn in pairs(self.buttons) do
        btn.rim:SetVertexColor(r, g, b, 0.85)
        if key == "browser" then
            btn.icon:SetTexture(ns.MEDIA .. "logo")
        elseif key ~= "feed" then
            btn.icon:SetTexture(Ring.SpellIcon(key))
        end
    end
end

function Flyout:Init()
    local Ring = ns.Ring
    local mend = Ring and Ring.root and Ring:Segment("mend")
    if not mend then return end            -- (not a hunter: no ring)

    local f = CreateFrame("Frame", "BeastCommanderFlyout", Ring.root, "SecureHandlerBaseTemplate")
    f:SetAllPoints(Ring.root)
    f:SetFrameLevel(Ring.root:GetFrameLevel() + 8)
    f:Hide()
    self.frame = f

    self.order = { "feed", "train", "dismiss", "revive", "browser" }
    self.buttons = {}
    for _, key in ipairs(self.order) do self.buttons[key] = self:MakeButton(key, f) end
    local spells = { train = "train", dismiss = "dismiss", revive = "revive" }
    for key, spell in pairs(spells) do
        local b = self.buttons[key]
        b:SetAttribute("*type1", "spell")
        b:SetAttribute("*spell1", Ring.SpellName(spell))
    end
    -- Beast Browser: a plain window, so it opens in combat too.
    ns.HookScript(self.buttons.browser, "OnClick", "Flyout: OnClick", function(_, button)
        if button == "LeftButton" and ns.Browser then ns.Browser:Toggle() end
    end)
    -- Feed: right-click picks the food (a plain menu: it only changes a setting).
    ns.HookScript(self.buttons.feed, "OnClick", "Flyout: OnClick", function(b, button)
        if button == "RightButton" then self:FoodMenu(b) end
    end)

    local mb = mend.button
    mb:SetFrameRef("flyout", f)
    for i, key in ipairs(self.order) do mb:SetFrameRef("fly" .. i, self.buttons[key]) end
    Ring.root:WrapScript(mb, "OnClick", TOGGLE)

    ns.HookScript(f, "OnShow", "Flyout: OnShow", function() self:Layout(); self:UpdateFeed() end)
    self:Paint()
    self:Layout()
    self:UpdateFeed()

    local function Feed() self:UpdateFeed() end
    ns.On("BAG_UPDATE_DELAYED", Feed)
    ns.On("PLAYER_ENTERING_WORLD", Feed)
    ns.OnUnit("UNIT_PET", "player", Feed)
    ns.OnUnit("UNIT_LEVEL", "pet", Feed)
    -- (item names and levels can arrive after login)
    ns.On("GET_ITEM_INFO_RECEIVED", function()
        if not self.infoPending then
            self.infoPending = true
            ns.After(1, function() self.infoPending = nil; Feed() end)
        end
    end)
    hooksecurefunc(Ring, "Paint", function() ns.Try("Flyout: repaint with the ring", self.Paint, self) end)
    hooksecurefunc(Ring, "ApplyPosition", function() ns.Try("Flyout: layout", self.Layout, self) end)
end
