-- Settings window: opened by clicking the ring in Edit Mode, or with /beastcommander.
-- Widgets follow HunterKit's Options.lua (plain Blizzard templates that work on Forever).
local _, ns = ...

local Options = {}
ns.Options = Options

local win
local refreshers = {}

-------------------------------------------------------------------------------
-- Blizzard's pet bar and pet frame (the small portrait under yours): hidden by moving them under a hidden
-- frame, out of combat, as Dominos does (bars/petBar.lua). Hide() would be undone by Blizzard's own code,
-- and is blocked in combat.
-------------------------------------------------------------------------------
local hider
local HIDEABLE = {
    petbar = { setting = "hidePetBar", names = { "PetActionBar", "PetActionBarFrame" } },
    petframe = { setting = "hidePetFrame", names = { "PetFrame" } },
}

local function Find(which)
    for _, name in ipairs(HIDEABLE[which].names) do
        local f = rawget(_G, name)
        if f then return f end
    end
end

-- Whether Blizzard's pet bar ("petbar") or pet frame ("petframe") is where Blizzard put it.
function Options.BlizzardShown(which)
    local f = Find(which)
    return not (f and hider and f:GetParent() == hider)
end
function Options.PetBarShown() return Options.BlizzardShown("petbar") end

function Options.ApplyBlizzard()
    ns.RunOutOfCombat(function()
        for which, h in pairs(HIDEABLE) do
            local f = Find(which)
            if f then
                if ns.db[h.setting] then
                    if not hider then
                        hider = CreateFrame("Frame", nil, UIParent)
                        hider:SetAllPoints(UIParent)
                        hider:Hide()
                    end
                    if f:GetParent() ~= hider then
                        h.parent = f:GetParent()
                        f:SetParent(hider)
                    end
                    -- Blizzard's own code puts these frames back under their old parent now and then
                    -- (zoning, a new pet, leaving Edit Mode): whenever it does, hide them again.
                    if not h.hooked then
                        h.hooked = true
                        hooksecurefunc(f, "SetParent", function(_, parent)
                            if ns.db[h.setting] and parent ~= hider then Options.ApplyBlizzard() end
                        end)
                    end
                elseif hider and f:GetParent() == hider then
                    f:SetParent(h.parent or UIParent)
                end
            end
        end
    end, "blizzard")
end
Options.ApplyPetBar = Options.ApplyBlizzard

ns.RegisterModule("Options", Options)
function Options:Init()
    Options.ApplyBlizzard()
    ns.On("PLAYER_ENTERING_WORLD", Options.ApplyBlizzard)
    ns.OnUnit("UNIT_PET", "player", Options.ApplyBlizzard)
    if EventRegistry and EventRegistry.RegisterCallback then
        EventRegistry:RegisterCallback("EditMode.Exit", Options.ApplyBlizzard, Options)
    end
    Options.RegisterSettings()
end

-------------------------------------------------------------------------------
-- Widgets
-------------------------------------------------------------------------------
local function Label(parent, text, font)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    fs:SetText(text)
    fs:SetJustifyH("LEFT")
    return fs
end

local function Button(parent, text, w, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w or 120, 22)
    b:SetText(text)
    if onClick then ns.Script(b, "OnClick", "Options: OnClick", onClick) end
    return b
end

local function Tip(widget, title, tip)
    ns.Script(widget, "OnEnter", "Options: OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title, 1, 1, 1)
        GameTooltip:AddLine(tip, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    ns.Script(widget, "OnLeave", "Options: OnLeave", function() GameTooltip:Hide() end)
end

local function Checkbox(parent, y, text, get, set, tip)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("TOPLEFT", 12, y)
    local lbl = Label(parent, text)
    lbl:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    ns.Script(cb, "OnClick", "Options: OnClick", function(self)
        if set(self:GetChecked() and true or false) == false then self:SetChecked(get() and true or false) end
    end)
    if tip then Tip(cb, text, tip) end
    table.insert(refreshers, function() cb:SetChecked(get() and true or false) end)
    return cb
end

-- Click to cycle forward, right-click to go back (used only if the client has no dropdown template).
local function Cycle(parent, y, text, values, get, set)
    local lbl = Label(parent, text)
    lbl:SetPoint("TOPLEFT", 16, y - 4)
    local b = Button(parent, "", 180)
    b:SetPoint("TOPLEFT", 140, y)
    local function upd()
        local cur = get()
        b:SetText("?")
        for _, v in ipairs(values()) do
            if v[1] == cur then b:SetText(v[2]) end
        end
    end
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ns.Script(b, "OnClick", "Options: OnClick", function(_, button)
        local vals, cur, idx = values(), get(), 0
        if #vals == 0 then return end
        for i, v in ipairs(vals) do if v[1] == cur then idx = i end end
        if button == "RightButton" then idx = idx - 2 end
        idx = (idx % #vals) + 1
        set(vals[idx][1])
        upd()
    end)
    Tip(b, text, "Click for the next one, right-click for the previous one.")
    table.insert(refreshers, upd)
end

-- Blizzard's dropdown (WowStyle1DropdownTemplate + SetupMenu / CreateRadio, as Questie and Auctionator
-- use on Forever). values() -> { { value, label }, ... }, rebuilt each time the menu opens.
local function Dropdown(parent, y, text, values, get, set)
    local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    if not ok or not dd or not dd.SetupMenu then return Cycle(parent, y, text, values, get, set) end
    local lbl = Label(parent, text)
    lbl:SetPoint("TOPLEFT", 16, y - 4)
    dd:SetPoint("TOPLEFT", 140, y + 2)
    dd:SetWidth(180)
    dd:SetupMenu(function(_, root)
        for _, v in ipairs(values()) do
            root:CreateRadio(v[2], function() return get() == v[1] end, function() set(v[1]) end, v[1])
        end
    end)
    -- (regenerating updates the text shown on the closed dropdown)
    table.insert(refreshers, function() dd:GenerateMenu() end)
end

-- [-] value [+]
local function Stepper(parent, y, text, min, max, step, get, set, fmt)
    local lbl = Label(parent, text)
    lbl:SetPoint("TOPLEFT", 16, y - 4)
    local minus = Button(parent, "-", 24)
    minus:SetPoint("TOPLEFT", 140, y)
    local val = Label(parent, "")
    val:SetWidth(60)
    val:SetJustifyH("CENTER")
    val:SetPoint("LEFT", minus, "RIGHT", 4, 0)
    local plus = Button(parent, "+", 24)
    plus:SetPoint("LEFT", val, "RIGHT", 4, 0)
    local function upd() val:SetText((fmt or "%d"):format(get())) end
    ns.Script(minus, "OnClick", "Options: OnClick", function() set(math.max(min, get() - step)); upd() end)
    ns.Script(plus, "OnClick", "Options: OnClick", function() set(math.min(max, get() + step)); upd() end)
    table.insert(refreshers, upd)
end

local function Refresh()
    for _, f in ipairs(refreshers) do f() end
end

-- Plays the current pet's hungry sound, or says why it can't.
local function TestHungrySound()
    if not UnitExists("pet") then
        ns.Print("Call your pet first, then test its sound.")
        return
    end
    local has, played = ns.Ring:HungrySound(true)
    if not has then
        ns.Print("No hungry sound for this pet's family yet.")
    elseif not played then
        ns.Print("The game didn't play the sound. Check that sound is on in the game's Audio options.")
    end
end

-------------------------------------------------------------------------------
-- The controls, built into a frame: once for the Edit Mode window, once for the AddOns options page.
-------------------------------------------------------------------------------
local function BuildControls(parent)
    Checkbox(parent, 0, "Hide Blizzard's pet bar",
        function() return ns.db.hidePetBar end,
        function(hide)
            ns.db.hidePetBar = hide
            Options.ApplyBlizzard()
            if InCombatLockdown() then ns.Print("Blizzard's pet bar changes when combat ends.") end
            Refresh()
        end,
        "Beast Commander does everything the pet bar does. Untick to bring it back.")

    Checkbox(parent, -28, "Hide Blizzard's pet frame",
        function() return ns.db.hidePetFrame end,
        function(hide)
            ns.db.hidePetFrame = hide
            Options.ApplyBlizzard()
            if InCombatLockdown() then ns.Print("Blizzard's pet frame changes when combat ends.") end
            Refresh()
        end,
        "The small pet portrait and health bar under your own. Beast Commander's ring shows the same. "
            .. "Untick to bring it back.")

    Checkbox(parent, -56, "Larger slices for abilities you press",
        function() return ns.db.bigManual end,
        function(on)
            ns.db.bigManual = on
            ns.Ring:Refresh()
            Refresh()
        end,
        "Abilities not on autocast get a slice reaching further out, so the ones you press yourself stand "
            .. "out from the ones your pet uses on its own.")

    Checkbox(parent, -84, "Show the ring with Lone Wolf",
        function() return ns.db.loneWolfShow end,
        function(on)
            ns.db.loneWolfShow = on
            ns.Ring:ApplyVisibility()
            if InCombatLockdown() then ns.Print("The ring changes when combat ends.") end
            Refresh()
        end,
        "With the Lone Wolf talent and no pet out, the ring hides. Tick to keep the portrait (Call Pet) "
            .. "showing anyway. Without Lone Wolf this does nothing.")

    Checkbox(parent, -112, "Show Beast Commander's training panel",
        function() return ns.db.ownTraining ~= false end,
        function(on)
            ns.db.ownTraining = on
            Refresh()
        end,
        "Beside Blizzard's Beast Training window, a panel for the ability you select: every rank with its level "
            .. "and cost, which ones your pet has, the training points left after, and where to tame the ones you're "
            .. "missing. Untick to leave Blizzard's window on its own.")

    Checkbox(parent, -140, "Sound when your pet gets hungry",
        function() return ns.db.hungrySound ~= false end,
        function(on)
            ns.db.hungrySound = on
            if on and UnitExists("pet") then TestHungrySound() end
            Refresh()
        end,
        "When your pet's happiness drops, it lets you know with a sound for its family: a growl, roar, "
            .. "whimper, screech, hiss and more, for every family. The Test button plays your pet's.")

    local test = Button(parent, "Test", 56, TestHungrySound)
    test:SetPoint("TOPLEFT", 268, -141)
    Tip(test, "Test the hungry sound", "Plays the sound for the pet you have out, even with the setting off.")

    -- how often it plays again while the pet isn't happy
    local rl = Label(parent, "Repeat every", "GameFontHighlightSmall")
    rl:SetPoint("TOPLEFT", 40, -170)
    local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    eb:SetSize(40, 18)
    eb:SetPoint("LEFT", rl, "RIGHT", 10, 0)
    eb:SetAutoFocus(false)
    eb:SetNumeric(true)
    eb:SetMaxLetters(4)
    local rs = Label(parent, "seconds (0: only when it drops)", "GameFontDisableSmall")
    rs:SetPoint("LEFT", eb, "RIGHT", 6, 0)
    local function save(self)
        local n = tonumber(self:GetText())
        if n then ns.db.hungryRepeat = math.max(0, math.min(3600, math.floor(n))) end
        self:SetText(tostring(ns.db.hungryRepeat or 60))
        self:ClearFocus()
    end
    ns.Script(eb, "OnEnterPressed", "Options: OnEnterPressed", save)
    ns.Script(eb, "OnEditFocusLost", "Options: OnEditFocusLost", save)
    ns.Script(eb, "OnEscapePressed", "Options: OnEscapePressed", function(self) self:SetText(tostring(ns.db.hungryRepeat or 60)); self:ClearFocus() end)
    ns.Script(eb, "OnEnter", "Options: OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Repeat the hungry sound")
        GameTooltip:AddLine("While your pet isn't happy, play its sound again every this many seconds, out of "
            .. "combat. 0 plays it only when its happiness drops.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    ns.Script(eb, "OnLeave", "Options: OnLeave", function() GameTooltip:Hide() end)
    table.insert(refreshers, function()
        if not eb:HasFocus() then eb:SetText(tostring(ns.db.hungryRepeat or 60)) end
        local on = ns.db.hungrySound ~= false
        eb:SetEnabled(on)
        rl:SetFontObject(on and "GameFontHighlightSmall" or "GameFontDisableSmall")
    end)

    Dropdown(parent, -200, "Background", ns.Look.BackgroundChoices,
        function() return ns.Look.BackgroundSetting() end,
        function(v) ns.db.background = v; ns.Ring:Paint(); Refresh() end)

    Stepper(parent, -234, "Opacity", 20, 100, 10,
        function() return ns.db.bgOpacity or 100 end,
        function(v) ns.db.bgOpacity = v; ns.Ring:Paint(); Refresh() end, "%d%%")

    Stepper(parent, -266, "Brightness", 40, 160, 10,
        function() return ns.db.bgBrightness or 100 end,
        function(v) ns.db.bgBrightness = v; ns.Ring:Paint(); Refresh() end, "%d%%")

    Stepper(parent, -298, "Size", 60, 160, 10,
        function() return math.floor(ns.db.scale * 100 + 0.5) end,
        function(v) ns.db.scale = v / 100; ns.Ring:ApplyPosition(); Refresh() end, "%d%%")

    Dropdown(parent, -330, "Debuff bar", function() return ns.Auras.Spots end,
        function() return ns.db.debuffBar end,
        function(v)
            ns.db.debuffBar = v
            ns.Auras:Update()
            Refresh()
        end)

    local reset = Button(parent, "Reset position", 120, function()
        for i = 1, 4 do ns.db.point[i] = ns.defaults.point[i] end
        ns.Ring:ApplyPosition()
    end)
    reset:SetPoint("TOPLEFT", 140, -364)
end

-------------------------------------------------------------------------------
-- Window (opened by clicking the ring in Edit Mode, or /beastcommander)
-------------------------------------------------------------------------------
local function Build()
    win = CreateFrame("Frame", "BeastCommanderOptions", UIParent, "BackdropTemplate")
    win:SetSize(340, 446)
    win:SetPoint("CENTER")
    win:SetFrameStrata("FULLSCREEN_DIALOG")
    win:SetClampedToScreen(true)
    win:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    win:SetBackdropColor(0.06, 0.06, 0.08, 0.97)
    win:SetBackdropBorderColor(0.67, 0.83, 0.45, 0.6)
    win:EnableMouse(true)
    win:SetMovable(true)
    win:RegisterForDrag("LeftButton")
    ns.Script(win, "OnDragStart", "Options: OnDragStart", win.StartMoving)
    ns.Script(win, "OnDragStop", "Options: OnDragStop", win.StopMovingOrSizing)
    table.insert(UISpecialFrames, "BeastCommanderOptions") -- Esc closes it

    local title = Label(win, ns.COLOR .. "Beast Commander|r  " .. ns.version, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 14, -12)
    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)

    local content = CreateFrame("Frame", nil, win)
    content:SetPoint("TOPLEFT", 0, -40)
    content:SetPoint("BOTTOMRIGHT")
    BuildControls(content)

    -- While the window is open the ring can be dragged, as in Edit Mode.
    ns.Script(win, "OnShow", "Options: OnShow", function()
        Refresh()
        ns.Ring.optionsOpen = true
        ns.Ring:ApplyLock()
    end)
    ns.Script(win, "OnHide", "Options: OnHide", function()
        ns.Ring.optionsOpen = nil
        ns.Ring:ApplyLock()
    end)
    win:Hide()
end

-- nextToRing: place the window beside the ring (opened from Edit Mode).
function Options:Show(nextToRing)
    if not win then Build() end
    local ring = ns.Ring.root
    win:ClearAllPoints()
    if nextToRing and ring then
        local x = ring:GetCenter() or 0
        if x * ring:GetEffectiveScale() > (UIParent:GetWidth() * UIParent:GetEffectiveScale()) / 2 then
            win:SetPoint("RIGHT", ring, "LEFT", -12, 0)
        else
            win:SetPoint("LEFT", ring, "RIGHT", 12, 0)
        end
    else
        win:SetPoint("CENTER")
    end
    win:Show()
    Refresh()
end

function Options:Hide()
    if win then win:Hide() end
end

function Options:Toggle()
    if win and win:IsShown() then win:Hide() else self:Show(false) end
end

-------------------------------------------------------------------------------
-- Esc -> Options -> AddOns -> Beast Commander (the same controls, on the game's own options page)
-------------------------------------------------------------------------------
function Options.RegisterSettings()
    if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return end
    local panel = CreateFrame("Frame")
    local title = Label(panel, ns.COLOR .. "Beast Commander|r  " .. ns.version, "GameFontHighlightLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    local about = Label(panel, "A round hunter pet bar. Move it in Edit Mode; click it there for these settings too.",
        "GameFontNormal")
    about:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    local content = CreateFrame("Frame", nil, panel)
    content:SetPoint("TOPLEFT", 4, -70)
    content:SetSize(400, 410)
    BuildControls(content)
    ns.Script(panel, "OnShow", "Options: OnShow", Refresh)
    local category = Settings.RegisterCanvasLayoutCategory(panel, "Beast Commander")
    Settings.RegisterAddOnCategory(category)
    Options.category = category
end
