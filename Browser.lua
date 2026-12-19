-- The Beast Browser: tameable beasts by family (rares first, or only), with a 3D model, where they are and the
-- ability ranks they teach. Opened from the training panel's "Beast browser" button, the ring's fly-out and
-- /bcmd beasts. Also the model tooltip the training panel shows when you point at a beast.
--
-- The beasts are Petopia's (TamingData.lua), players' checked finds (TamingExtra.lua) and your own tames.
-- QuestieDB, when installed, tells which are rare, gives each one's creature id (for the model) and where it spawns.
local _, ns = ...

local Browser = {}
ns.RegisterModule("Browser", Browser)

local W, H = 800, 510
local TOP, BOTTOM = 58, 26          -- (the panes sit between the header row and the bottom bar)
local PETOPIA_URL = "https://www.wow-petopia.com/forever/"
local QUESTIEDB_URL = "https://github.com/Questie/QuestieDB"
local FAM_W, LIST_W = 122, 330      -- (LIST_W: the list's width at the default size; it grows with the window)
local ROW_H, MAX_ROWS = 18, 48
local MIN_W, MIN_H, MAX_W, MAX_H = 780, 430, 1600, 1100
local WHITE = "Interface\\Buttons\\WHITE8x8"
local GOLD = { 1, 0.82, 0 }
local DIM = { 0.66, 0.64, 0.58 }
local RARE = { 0.72, 0.6, 1 }
local TAME_ICON = "Interface\\Icons\\Ability_Hunter_BeastTaming"

-- What each family eats (Classic; Forever's new families are left out until confirmed).
local DIET = {
    Bat = "Fruit, Fungus", Bear = "Meat, Fish, Bread, Cheese, Fruit, Fungus",
    Boar = "Meat, Fish, Bread, Cheese, Fruit, Fungus", ["Bird of Prey"] = "Meat", ["Carrion Bird"] = "Meat, Fish",
    Cat = "Meat, Fish", Crab = "Fish, Bread, Fruit, Fungus", Crocolisk = "Meat, Fish", Gorilla = "Fruit, Fungus",
    Hyena = "Meat, Fruit", Raptor = "Meat", Scorpid = "Meat", Spider = "Meat",
    Tallstrider = "Cheese, Fruit, Fungus", Turtle = "Fish, Fruit, Fungus", ["Wind Serpent"] = "Fish, Bread, Cheese",
    Wolf = "Meat",
}

local function API() return ns.TrainingAPI end

-- A family's abilities: the ones only it learns first, then those it shares; trainer abilities (Growl,
-- Great Stamina, resistances ...) are every pet's, so they're left out. { { a, own = true }, ... }
local function FamilyAbilities(family)
    local own, shared = {}, {}
    if not family then return own end
    for _, a in ipairs(ns.PetAbilities or {}) do
        if not a.trainer and API().FamilyHas(a, family) then
            if type(a.fam) == "table" and #a.fam == 1 then own[#own + 1] = { a = a, own = true }
            else shared[#shared + 1] = { a = a } end
        end
    end
    table.sort(own, function(x, y) return x.a.name < y.a.name end)
    table.sort(shared, function(x, y) return x.a.name < y.a.name end)
    for _, e in ipairs(shared) do own[#own + 1] = e end
    return own
end

local function Plural(family)
    return ({ Wolf = "Wolves", Fox = "Foxes", ["Bird of Prey"] = "Birds of Prey" })[family] or (family .. "s")
end

-- What a rank does (Petopia's text), or nil.
local function RankDesc(en, rank)
    local f = ns.RankFacts and ns.RankFacts[en] and ns.RankFacts[en][rank]
    return f and f[3]
end

local function Paint(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end

-- Beast Commander's look: the ring's background texture, opacity and brightness behind everything, and the pet colour for
-- the accents (strips, selections, scrollbars), as the ring uses it for its edges (ns.Look's theme paints them).
local function Accent(tex, alpha, shade) return ns.Look.Accent(tex, alpha, shade) end

local function Text(parent, font, width)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    fs:SetJustifyH("LEFT")
    if width then fs:SetWidth(width) end
    return fs
end

-------------------------------------------------------------------------------
-- A creature's model by its id. A creature the game hasn't seen shows a stand-in (your own appearance, or a
-- blank model's) while the game asks the server, and a model keeps answering GetDisplayInfo with the creature it
-- held before until the new one has loaded. So: ask, and keep asking once a second, until it answers with a
-- display that's neither the old one nor a stand-in; remember that display, so the creature shows at once
-- next time. Give up quietly after a few seconds.
-------------------------------------------------------------------------------
local displayOf = {}          -- creature id -> the display the game answered with
local probes

local function Read(model)
    if not model then return end
    local ok, d = pcall(model.GetDisplayInfo, model)
    return ok and type(d) == "number" and d > 0 and d or nil
end

local function StandIns()
    if not probes then
        probes = {}
        local ok, own = pcall(CreateFrame, "PlayerModel")
        local ok2, blank = pcall(CreateFrame, "PlayerModel")
        if ok and own then own:Hide(); pcall(own.SetUnit, own, "player"); probes.own = own end
        if ok2 and blank then blank:Hide(); probes.blank = blank end
    end
    return Read(probes.own), Read(probes.blank)
end

-- How far back the camera sits: the window sets a base for the frame's shape; the mouse wheel over the model
-- zooms from there.
local function Frame(model)
    if model.SetCamDistanceScale then
        pcall(model.SetCamDistanceScale, model, (model.camScale or 1.15) * (model.zoom or 1))
    end
end

local function Spin(self, elapsed)
    self.facing = ((self.facing or 0) + elapsed * 0.4) % (2 * math.pi)
    self:SetFacing(self.facing)
end

local function LoadCreature(model, id, status)
    ns.Script(model, "OnUpdate", "Bestiary: model", Spin)
    if displayOf[id] then
        model.want = nil
        if model.ClearModel then model:ClearModel() end
        pcall(model.SetDisplayInfo, model, displayOf[id])
        Frame(model)
        if status then status:Hide() end
        return
    end
    local before = Read(model)
    model.want, model.waited, model.nextAsk = id, 0, 1
    if model.ClearModel then model:ClearModel() end
    pcall(model.SetCreature, model, id)
    if status then status:SetText("Loading model...") status:Show() end
    ns.Script(model, "OnUpdate", "Bestiary: model", function(self, elapsed)
        Spin(self, elapsed)
        if not self.want then return end
        self.waited = self.waited + elapsed
        local d = Read(self)
        local own, blank = StandIns()
        local real = d and d ~= own and d ~= blank
        if real and d ~= before then
            displayOf[self.want] = d
            self.want = nil
            Frame(self)
            if status then status:Hide() end
            return
        end
        if self.waited > 5 then
            -- (the same display as before is fine when it's a real one: two beasts can share a look)
            if real then displayOf[self.want] = d; if status then status:Hide() end
            elseif status then status:SetText("No model from the game.") end
            self.want = nil
            return
        end
        if self.waited >= self.nextAsk then
            self.nextAsk = self.nextAsk + 1
            pcall(self.SetCreature, self, self.want)
        end
    end)
end

-------------------------------------------------------------------------------
-- The beasts: one entry per name, with the ranks it teaches
-------------------------------------------------------------------------------
local beasts            -- list of { n, f, l, z, teaches = { { en, rank } }, find, own = { m, x, y } }

local function BuildBeasts()
    local api = API()
    local byName = {}
    beasts = {}
    local function entry(n, f, l, z)
        local key = n:lower()
        local b = byName[key]
        if not b then
            b = { n = n, f = f, l = l, z = z, teaches = {}, seen = {} }
            byName[key] = b
            beasts[#beasts + 1] = b
        end
        b.f = b.f or f
        b.l = b.l or l
        b.z = b.z or z
        return b
    end
    local function teach(b, en, rank)
        local k = en .. rank
        if not b.seen[k] then b.seen[k] = true; b.teaches[#b.teaches + 1] = { en, rank } end
    end
    local abilities = {}
    for en in pairs(ns.TamingSources or {}) do abilities[en] = true end
    for en in pairs(ns.TamingExtra or {}) do abilities[en] = true end
    for en in pairs(abilities) do
        local ranks = {}
        for r in pairs(ns.TamingSources and ns.TamingSources[en] or {}) do ranks[r] = true end
        for r in pairs(ns.TamingExtra and ns.TamingExtra[en] or {}) do ranks[r] = true end
        for rank in pairs(ranks) do
            for _, t in ipairs(api.RankSources(en, rank)) do
                local b = entry(t.n, t.f, t.l, t.z)
                if t.find then
                    b.find = true
                    if t.x and not b.own then
                        local place = api.ZonePlaces()[api.CleanZone(t.z or "")]
                        if place then b.own = { m = place.map, x = t.x / 100, y = t.y / 100 } end
                    end
                end
                teach(b, en, rank)
            end
        end
    end
    -- your own tames, with where you tamed them
    for en, ranks in pairs(ns.db.teachers or {}) do
        local a = api.byEN[en]
        if not (a and a.trainer) then
            for rank, list in pairs(ranks) do
                for _, t in ipairs(list) do
                    if type(t.n) == "string" then
                        local b = entry(t.n, t.f, t.l and tostring(t.l), t.z)
                        b.tamed = true
                        if t.m and t.x then b.own = { m = t.m, x = t.x, y = t.y } end
                        teach(b, en, rank)
                    end
                end
            end
        end
    end
    for _, b in ipairs(beasts) do
        table.sort(b.teaches, function(x, y) return x[1] == y[1] and x[2] < y[2] or x[1] < y[1] end)
        b.lo = tonumber(tostring(b.l or ""):match("^(%d+)")) or 0
        b.seen = nil
    end
end

-- Where a beast is (for its pin and distance): your tame's spot, a find's, or one of its spawns from QuestieDB.
local function Spot(b)
    if b.own then return b.own end
    if b.m and b.x then return { m = b.m, x = b.x, y = b.y } end     -- (a training-panel row already has one)
    return API().BeastSpot(b.n, b.z)
end

local function Npc(b) return API().BeastNpc(b.n, b.z) end

-------------------------------------------------------------------------------
-- The model tooltip (the training panel's beast rows, and the browser's list)
-------------------------------------------------------------------------------
local BeastModel = {}
ns.BeastModel = BeastModel

local function TipLines(b)
    local api = API()
    local npc = Npc(b)
    GameTooltip:SetText(b.n, npc and npc.rare and RARE[1] or 1, npc and npc.rare and RARE[2] or 1,
        npc and npc.rare and RARE[3] or 1)
    if npc and npc.rare then GameTooltip:AddLine(npc.elite and "Rare elite" or "Rare", RARE[1], RARE[2], RARE[3]) end
    GameTooltip:AddLine(("%s · level %s"):format(b.f or "Beast", b.l or "?"), 1, 1, 1)
    local at = Spot(b)
    GameTooltip:AddLine(api.ZoneLabel(b.z) .. (at and (" |cffa8a294%.1f, %.1f|r"):format(at.x * 100, at.y * 100) or ""),
        DIM[1], DIM[2], DIM[3])
    return npc
end

function BeastModel:Build()
    if self.frame then return end
    local f = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    f:SetFrameStrata("TOOLTIP")
    f:SetSize(190, 190)
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    f:SetBackdropColor(0.04, 0.04, 0.05, 0.94)
    f:SetBackdropBorderColor(0.5, 0.45, 0.35, 0.8)
    local m = CreateFrame("PlayerModel", nil, f)
    m:SetPoint("TOPLEFT", 3, -3)
    m:SetPoint("BOTTOMRIGHT", -3, 3)
    f.model = m
    f.status = Text(f, "GameFontDisableSmall")
    f.status:SetPoint("CENTER")
    f:Hide()
    self.frame = f
    ns.HookScript(GameTooltip, "OnHide", "Browser: OnHide", function() f:Hide() end)
end

-- Point at a beast: after a short pause, its tooltip with its model under it.
function BeastModel:Show(owner, b)
    self:Build()
    self.owner, self.beast = owner, b
    local token = {}
    self.token = token
    ns.After(0.25, function()
        if self.token ~= token or not owner:IsMouseOver() then return end
        GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
        local npc = TipLines(b)
        if Spot(b) then GameTooltip:AddLine("Map: pin it and open the map.", 0.6, 0.6, 0.6) end
        GameTooltip:Show()
        local f = self.frame
        if npc and npc.id then
            f:ClearAllPoints()
            f:SetPoint("TOPLEFT", GameTooltip, "BOTTOMLEFT", 0, -2)
            f:SetWidth(math.max(190, GameTooltip:GetWidth()))
            f:Show()
            LoadCreature(f.model, npc.id, f.status)
        else
            f:Hide()
        end
    end)
end

function BeastModel:Hide()
    self.token = nil
    if self.frame then self.frame:Hide() end
    GameTooltip:Hide()
end

-------------------------------------------------------------------------------
-- The window
-------------------------------------------------------------------------------
local win
local state = { family = "All", rares = true, sel = nil, offset = 0, sort = "level", search = "" }

local function Button(parent, text, w, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, 20)
    b:SetText(text)
    ns.Script(b, "OnClick", "Browser: OnClick", onClick)
    return b
end

-- The scroll position of the beast list and the abilities list (the mouse wheel scrolls them). The bar itself
-- is never shown: the lists scroll by wheel alone.
-- bar:Set(range, value, page): range = how far it can scroll, page = how much shows at once.
local function ScrollBar(parent, onChange)
    local bar = CreateFrame("Slider", nil, parent)
    bar:SetWidth(8)
    bar:SetOrientation("VERTICAL")
    bar:SetValueStep(1)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetTexture(WHITE)
    track:SetAllPoints()
    track:SetVertexColor(0, 0, 0, 0.35)
    local thumb = bar:CreateTexture(nil, "OVERLAY")
    thumb:SetTexture(WHITE)
    Accent(thumb, 0.8)
    thumb:SetSize(8, 30)
    bar:SetThumbTexture(thumb)
    bar:EnableMouseWheel(true)
    ns.Script(bar, "OnValueChanged", "Browser: OnValueChanged", function(self, v)
        if not self.lock then onChange(v) end
    end)
    function bar:Set(range, value, page)
        self.lock = true
        self:SetMinMaxValues(0, math.max(0, range))
        self:SetValue(math.max(0, math.min(range, value)))
        self.lock = false
        local h = self:GetHeight() or 0
        if range > 0 and h > 0 then thumb:SetHeight(math.max(16, h * page / (page + range))) end
        self:Hide()
    end
    bar:Hide()
    return bar
end

-- A shaded strip behind a row of the details (name and diet; zone and map buttons).
local function Strip(parent)
    local t = parent:CreateTexture(nil, "BACKGROUND", nil, 1)
    t:SetTexture(WHITE)
    Accent(t, 0.5, 0.3)
    local line = parent:CreateTexture(nil, "BACKGROUND", nil, 2)
    line:SetTexture(WHITE)
    Accent(line, 0.4)
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT", t, "BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT")
    return t
end

local function Inset(parent, x, w)
    local ok, f = pcall(CreateFrame, "Frame", nil, parent, "InsetFrameTemplate")
    if not ok then
        f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
        f:SetBackdrop({ bgFile = WHITE })
        f:SetBackdropColor(0, 0, 0, 0.3)
    end
    if f.Bg then f.Bg:SetAlpha(0.55) end
    f:SetPoint("TOPLEFT", x, -TOP)
    f:SetPoint("BOTTOMLEFT", x, BOTTOM)
    f:SetWidth(w)
    return f
end

-- The header row: three filters, a search box and the sort order.
local function BuildTop(c)
    local x = 58
    local function check(key, label, tip)
        local cb = CreateFrame("CheckButton", nil, c, "UICheckButtonTemplate")
        cb:SetSize(22, 22)
        cb:SetPoint("TOPLEFT", x, -30)
        cb.label = Text(cb, "GameFontNormalSmall")
        cb.label:SetPoint("LEFT", cb, "RIGHT", 0, 1)
        cb.label:SetText(label)
        ns.Script(cb, "OnClick", "Browser: OnClick", function(self)
            state[key] = self:GetChecked() and true or false
            state.offset = 0
            Browser:Refresh()
        end)
        ns.Script(cb, "OnEnter", "Browser: OnEnter", function(self) API().ShowTip(self, label, tip) end)
        ns.Script(cb, "OnLeave", "Browser: OnLeave", function() GameTooltip:Hide() end)
        x = x + 26 + cb.label:GetStringWidth() + 12
        return cb
    end
    c.rares = check("rares", "Rares only", "Only rare beasts (needs QuestieDB).")
    c.tameable = check("tameable", "Can tame now", "Only beasts at or below your level.")
    c.newOnly = check("newOnly", "New ranks", "Only beasts that teach a rank you don't know yet.")
    local search = CreateFrame("EditBox", nil, c, "InputBoxTemplate")
    search:SetSize(140, 18)
    search:SetPoint("TOPRIGHT", -14, -32)
    search:SetAutoFocus(false)
    search.hint = Text(search, "GameFontDisableSmall")
    search.hint:SetPoint("LEFT", 2, 0)
    search.hint:SetText("Search name or zone")
    ns.Script(search, "OnTextChanged", "Browser: OnTextChanged", function(self)
        local text = self:GetText() or ""
        self.hint:SetShown(text == "")
        state.search = text:lower()
        state.offset = 0
        Browser:Refresh()
    end)
    ns.Script(search, "OnEscapePressed", "Browser: OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
    ns.Script(search, "OnEnterPressed", "Browser: OnEnterPressed", function(self) self:ClearFocus() end)
    c.search = search
    c.sorts = {}
    -- the sort buttons, centred between the filters and the search box
    local gap = CreateFrame("Frame", nil, c)
    gap:SetHeight(18)
    gap:SetPoint("TOPLEFT", x, -32)
    gap:SetPoint("RIGHT", search, "LEFT", -10, 0)
    local group = CreateFrame("Frame", nil, gap)
    group:SetHeight(18)
    group:SetPoint("CENTER")
    local sortLabel = Text(group, "GameFontNormalSmall")
    sortLabel:SetPoint("LEFT", 0, 0)
    sortLabel:SetText("Sort:")
    local last, width = sortLabel, sortLabel:GetStringWidth() + 4
    for i = 1, 3 do
        local key, label = unpack(({ { "level", "Level" }, { "name", "Name" }, { "zone", "Zone" } })[i])
        local b = Button(group, label, 50, function()
            state.sort = key
            Browser:Refresh()
        end)
        b:SetHeight(18)
        b:SetPoint("LEFT", last, "RIGHT", i == 1 and 4 or 2, 0)
        width = width + 50 + (i == 1 and 0 or 2)
        b.key = key
        ns.Script(b, "OnEnter", "Browser: OnEnter", function(self)
            API().ShowTip(self, "Sort by " .. label:lower(), key == "zone" and "Nearest zones first, then lowest level."
                or key == "name" and "A to Z." or "Lowest level first.")
        end)
        ns.Script(b, "OnLeave", "Browser: OnLeave", function() GameTooltip:Hide() end)
        last = b
        c.sorts[#c.sorts + 1] = b
    end
    group:SetWidth(width)
end

local function BuildFamilies(c)
    local box = Inset(c, 6, FAM_W)
    c.famBox = box
    c.famRows = {}
    for i = 1, 22 do
        local r = CreateFrame("Button", nil, box)
        r:SetSize(FAM_W - 8, 17)
        r:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 17)
        r.text = Text(r, "GameFontHighlightSmall", FAM_W - 14)
        r.text:SetPoint("LEFT", 4, 0)
        r.sel = r:CreateTexture(nil, "BACKGROUND")
        r.sel:SetTexture(WHITE)
        r.sel:SetAllPoints()
        Accent(r.sel, 0.22)
        local hl = r:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(WHITE)
        hl:SetAllPoints()
        hl:SetVertexColor(1, 1, 1, 0.07)
        ns.Script(r, "OnClick", "Browser: OnClick", function(self)
            state.family = self.family
            state.offset = 0
            state.sel = nil              -- (the top beast of the family opens)
            Browser:Refresh()
        end)
        c.famRows[i] = r
    end
end

local function BuildList(c)
    local box = Inset(c, FAM_W + 14, LIST_W)
    c.listBox = box
    c.rows = {}
    for i = 1, MAX_ROWS do
        local r = CreateFrame("Button", nil, box)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", 4, -4 - (i - 1) * ROW_H)
        r.name = Text(r, "GameFontHighlightSmall")
        r.name:SetPoint("LEFT", 4, 0)
        r.name:SetWordWrap(false)
        r.level = Text(r, "GameFontHighlightSmall", 36)
        r.zone = Text(r, "GameFontDisableSmall")
        r.zone:SetWordWrap(false)
        r.sel = r:CreateTexture(nil, "BACKGROUND")
        r.sel:SetTexture(WHITE)
        r.sel:SetAllPoints()
        Accent(r.sel, 0.22)
        local hl = r:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(WHITE)
        hl:SetAllPoints()
        hl:SetVertexColor(1, 1, 1, 0.07)
        ns.Script(r, "OnClick", "Browser: OnClick", function(self)
            state.sel = self.beast
            c.model.shown = nil          -- (a click always loads the model again: a retry if it didn't come)
            Browser:Refresh()
        end)
        c.rows[i] = r
    end
    local function scrollTo(v)
        state.offset = math.max(0, math.min(state.maxOffset or 0, math.floor(v + 0.5)))
        Browser:Refresh()
    end
    c.listBar = ScrollBar(box, scrollTo)
    c.listBar:SetPoint("TOPRIGHT", -4, -4)
    c.listBar:SetPoint("BOTTOMRIGHT", -4, 22)
    local function wheel(_, delta) scrollTo(state.offset - delta * 3) end
    box:EnableMouseWheel(true)
    ns.Script(box, "OnMouseWheel", "Browser: OnMouseWheel", wheel)
    ns.Script(c.listBar, "OnMouseWheel", "Browser: OnMouseWheel", wheel)
    c.note = Text(box, "GameFontDisableSmall")
    c.note:SetPoint("BOTTOMLEFT", 6, 5)
    c.note:SetPoint("BOTTOMRIGHT", -6, 5)
    c.note:SetWordWrap(true)
end

local function BuildDetail(c)
    local box = Inset(c, 0, 10)
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", c.listBox, "TOPRIGHT", 8, 0)
    box:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -6, BOTTOM)
    c.detail = box
    -- the model fills a full-width area; the camera steps back further the wider and shorter it is
    local area = CreateFrame("Frame", nil, box)
    area:SetPoint("TOPLEFT", 4, -44)
    area:SetPoint("TOPRIGHT", -4, -44)
    area:SetHeight(140)
    c.modelArea = area
    local m = CreateFrame("PlayerModel", nil, area)
    m:SetAllPoints(area)
    m:EnableMouseWheel(true)
    ns.Script(m, "OnMouseWheel", "Browser: OnMouseWheel", function(self, delta)
        self.zoom = math.max(0.6, math.min(2.5, (self.zoom or 1) - delta * 0.1))
        Frame(self)
    end)
    c.model = m
    c.modelStatus = Text(box, "GameFontDisableSmall")
    c.modelStatus:SetPoint("CENTER", m, "CENTER")
    -- top: name, then rare / family / level on the same line; what it eats under them; the model below
    c.dName = Text(box, "GameFontNormalLarge")
    c.dName:SetPoint("TOPLEFT", 8, -8)
    c.dName:SetWordWrap(false)
    c.dSub = Text(box, "GameFontHighlightSmall")
    c.dSub:SetPoint("BOTTOMLEFT", c.dName, "BOTTOMRIGHT", 8, 1)
    c.dSub:SetPoint("RIGHT", box, "RIGHT", -8, 0)
    c.dSub:SetWordWrap(false)
    local head = Strip(box)
    head:SetPoint("TOPLEFT", 3, -3)
    head:SetPoint("TOPRIGHT", -3, -3)
    head:SetHeight(39)
    local zoneStrip = Strip(box)
    zoneStrip:SetPoint("TOPLEFT", area, "BOTTOMLEFT", -1, -2)
    zoneStrip:SetPoint("TOPRIGHT", area, "BOTTOMRIGHT", 1, -2)
    zoneStrip:SetHeight(24)
    c.dDiet = Text(box, "GameFontDisableSmall")
    c.dDiet:SetPoint("TOPLEFT", 8, -28)
    c.dDiet:SetPoint("RIGHT", box, "RIGHT", -8, 0)
    c.dZone = Text(box, "GameFontHighlightSmall")
    c.dZone:SetPoint("TOPLEFT", area, "BOTTOMLEFT", 4, -8)
    c.dZone:SetPoint("RIGHT", box, "RIGHT", -124, 0)
    c.dZone:SetWordWrap(false)
    c.pin = Button(box, "Map", 54, function()
        local b = state.sel
        local at = b and Spot(b)
        if not at then return end
        local spot = { n = b.n, z = b.z, m = at.m, x = at.x, y = at.y }
        if API().IsPinned(spot) or API().Pin(spot) then API().OpenMapAt(at.m) end
        Browser:Refresh()
    end)
    c.pin:SetPoint("TOPRIGHT", area, "BOTTOMRIGHT", -4, -4)
    c.unpin = Button(box, "Unpin", 54, function()
        if C_Map.ClearUserWaypoint then API().Call(C_Map.ClearUserWaypoint) end
        Browser:Refresh()
    end)
    c.unpin:SetPoint("RIGHT", c.pin, "LEFT", -2, 0)
    -- the abilities, one per line with its icon and what it does, in a scrolling area
    local scroll = CreateFrame("ScrollFrame", nil, box)
    scroll:SetPoint("TOPLEFT", area, "BOTTOMLEFT", 2, -30)
    scroll:SetPoint("BOTTOMRIGHT", -8, 6)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(200, 10)
    scroll:SetScrollChild(child)
    c.aScroll, c.aChild, c.aWidth, c.aRows = scroll, child, 200, {}
    local function scrollTo(v)
        local range = c.aRange or 0
        v = math.max(0, math.min(range, v))
        scroll:SetVerticalScroll(v)
        c.aBar:Set(range, v, scroll:GetHeight() or 0)
    end
    c.aBar = ScrollBar(box, scrollTo)
    c.aBar:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 4, 0)
    c.aBar:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", 4, 0)
    local function wheel(_, delta) scrollTo(scroll:GetVerticalScroll() - delta * 40) end
    scroll:EnableMouseWheel(true)
    ns.Script(scroll, "OnMouseWheel", "Browser: OnMouseWheel", wheel)
    ns.Script(c.aBar, "OnMouseWheel", "Browser: OnMouseWheel", wheel)
end

-- One line of the abilities list: a heading, or an icon with a title and what it does under it.
local function AbilityRow(c, i)
    local r = c.aRows[i]
    if r then return r end
    r = CreateFrame("Frame", nil, c.aChild)
    r:SetWidth(c.aWidth)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)
    r.icon:SetPoint("TOPLEFT", 0, -1)
    r.title = Text(r, "GameFontHighlightSmall", c.aWidth - 24)
    r.desc = Text(r, "GameFontDisableSmall", c.aWidth - 24)
    r.desc:SetPoint("TOPLEFT", r.title, "BOTTOMLEFT", 0, -1)
    c.aRows[i] = r
    return r
end

local function FillAbilities(c, b)
    local api = API()
    local items = {}
    local function head(text) items[#items + 1] = { head = text } end
    local function item(icon, title, desc) items[#items + 1] = { icon = icon, title = title, desc = desc } end
    local petFam = api.PetFamilyEN()
    if #b.teaches > 0 then
        head("Teaches when tamed")
        for _, t in ipairs(b.teaches) do
            local a = api.byEN[t[1]]
            local note = api.Knows(t[1], t[2]) and "|cffa8a294you know it|r" or "|cff73d95anew for you|r"
            if petFam and a and not api.FamilyHas(a, petFam) then
                note = note .. " |cffa8a294· not for your " .. petFam:lower() .. "|r"
            end
            item(a and a.teach and api.SpellIcon(a.teach[1]) or TAME_ICON,
                ("%s %d  %s"):format(a and api.LocalName(a) or t[1], t[2], note), RankDesc(t[1], t[2]))
        end
    end
    local fam = FamilyAbilities(b.f)
    if #fam > 0 then
        head(Plural(b.f) .. " learn")
        for _, e in ipairs(fam) do
            local a = e.a
            item(a.teach and api.SpellIcon(a.teach[1]) or TAME_ICON,
                (e.own and "|cffffd100%s|r  |cffa8a294only " .. Plural(b.f):lower() .. "|r" or "%s"):format(api.LocalName(a)),
                RankDesc(a.name, 1))
        end
    end
    items[#items + 1] = { note = b.tamed and "You've tamed one." or b.find and "Reported by players." or "From Petopia." }

    local function place(width)
    c.aChild:SetWidth(width)
    local y = 0
    for i, it in ipairs(items) do
        local r = AbilityRow(c, i)
        r:SetWidth(width)
        r.title:SetWidth(width - 24)
        r.desc:SetWidth(width - 24)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -y)
        r.title:ClearAllPoints()
        if it.head or it.note then
            r.icon:Hide()
            r.title:SetPoint("TOPLEFT", 0, 0)
            r.title:SetFontObject(it.head and "GameFontNormalSmall" or "GameFontDisableSmall")
            r.title:SetText(it.head or it.note)
            r.desc:SetText("")
            r.desc:Hide()
        else
            r.icon:Show()
            r.icon:SetTexture(it.icon)
            r.title:SetPoint("TOPLEFT", 24, 0)
            r.title:SetFontObject("GameFontHighlightSmall")
            r.title:SetText(it.title)
            r.desc:SetText(it.desc or "")
            r.desc:SetShown(it.desc ~= nil)
        end
        local h = (r.title:GetStringHeight() or 12) + (r.desc:IsShown() and (r.desc:GetStringHeight() or 0) + 2 or 0)
        if not (it.head or it.note) then h = math.max(h, 20) end
        r:SetHeight(h)
        r:Show()
        y = y + h + (it.head and 4 or 6)
        if items[i + 1] and items[i + 1].head and i > 1 then y = y + 4 end
    end
    return y
    end
    local page = c.aScroll:GetHeight() or 0
    local y = place(c.aWidth)

    for i = #items + 1, #c.aRows do c.aRows[i]:Hide() end
    c.aChild:SetHeight(math.max(10, y))
    c.aRange = math.max(0, math.ceil(y - page))
    c.aScroll:SetVerticalScroll(0)
    c.aBar:Set(c.aRange, 0, page)
end

local function Build()
    local ok, f = pcall(CreateFrame, "Frame", "BeastCommanderBrowser", UIParent, "ButtonFrameTemplate")
    if not ok then
        f = CreateFrame("Frame", "BeastCommanderBrowser", UIParent, "BackdropTemplate")
        f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        f:SetBackdropColor(0.06, 0.055, 0.045, 0.97)
        f:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 0.45)
        local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -2, -2)
    end
    win = f
    win:SetSize(W, H)
    win:SetPoint("CENTER")
    win:SetClampedToScreen(true)
    win:EnableMouse(true)
    win:SetMovable(true)
    win:RegisterForDrag("LeftButton")
    ns.Script(win, "OnDragStart", "Browser: OnDragStart", win.StartMoving)
    ns.Script(win, "OnDragStop", "Browser: OnDragStop", win.StopMovingOrSizing)
    win:SetFrameStrata("HIGH")
    if win.Inset then win.Inset:Hide() end
    if win.SetTitle then win:SetTitle("Beast Commander - Bestiary") end
    if not (win.SetPortraitToAsset and pcall(win.SetPortraitToAsset, win, ns.MEDIA .. "logo")) then
        local tex = win.GetPortrait and win:GetPortrait()
        if tex then tex:SetTexture(ns.MEDIA .. "logo") end
    end
    table.insert(UISpecialFrames, "BeastCommanderBrowser")    -- Esc closes it
    local c = CreateFrame("Frame", nil, win)
    c:SetAllPoints()
    win.content = c
    BuildTop(c)
    BuildFamilies(c)
    BuildList(c)
    BuildDetail(c)
    ns.Look.Themed(win, { c.famBox, c.listBox, c.detail })
    -- the bottom bar: thanks, with each site's link (click: a box to copy it from; the game can't open web pages)
    local bar = CreateFrame("Frame", nil, c)
    bar:SetHeight(14)
    bar:SetPoint("CENTER", c, "BOTTOM", 0, BOTTOM / 2 + 1)
    local prev, width = nil, 0
    local function piece(text, url)
        local f
        if url then
            f = CreateFrame("Button", nil, c)
            f.text = Text(f, "GameFontNormalSmall")
            f.text:SetPoint("LEFT")
            f.text:SetText("|cff8fc3ff" .. text .. "|r")
            f:SetSize(f.text:GetStringWidth() + 2, 14)
            ns.Script(f, "OnClick", "Browser: OnClick", function() Browser:ShowLink(url) end)
            ns.Script(f, "OnEnter", "Browser: OnEnter", function(self) API().ShowTip(self, text, url .. "\nClick to copy the link.") end)
            ns.Script(f, "OnLeave", "Browser: OnLeave", function() GameTooltip:Hide() end)
        else
            f = Text(c, "GameFontDisableSmall")
            f:SetText(text)
        end
        if prev then f:SetPoint("LEFT", prev, "RIGHT", 4, 0) else f:SetPoint("LEFT", bar, "LEFT", 0, 0) end
        prev = f
        width = width + (url and f:GetWidth() or f:GetStringWidth()) + (width > 0 and 4 or 0)
    end
    piece("Thanks to")
    piece("Petopia Forever", PETOPIA_URL)
    piece("for the beasts, and")
    piece("QuestieDB", QUESTIEDB_URL)
    piece("for rares, models and spawns.")
    bar:SetWidth(width)
    -- resizing: drag the corner; the size is remembered
    if win.SetResizeBounds then win:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
    elseif win.SetMinResize then win:SetMinResize(MIN_W, MIN_H); win:SetMaxResize(MAX_W, MAX_H) end
    win:SetResizable(true)
    local grip = CreateFrame("Button", nil, win)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -4, 4)
    grip:SetFrameLevel(win:GetFrameLevel() + 20)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    ns.Script(grip, "OnMouseDown", "Browser: OnMouseDown", function() win:StartSizing("BOTTOMRIGHT") end)
    ns.Script(grip, "OnMouseUp", "Browser: OnMouseUp", function()
        win:StopMovingOrSizing()
        win.content.model.shown = nil      -- (load the model again, framed for its new size)
        Browser:Refresh()
        ns.db.bestiarySize = { math.floor(win:GetWidth() + 0.5), math.floor(win:GetHeight() + 0.5) }
    end)
    local size = ns.db.bestiarySize
    if type(size) == "table" and size[1] then
        win:SetSize(math.max(MIN_W, math.min(MAX_W, size[1])), math.max(MIN_H, math.min(MAX_H, size[2])))
    end
    ns.Script(win, "OnSizeChanged", "Browser: OnSizeChanged", function() Browser:Layout(); Browser:Refresh() end)
    ns.Script(win, "OnHide", "Browser: OnHide", function()
        BeastModel:Hide()
        if win.linkBox then win.linkBox:Hide() end
    end)
    win:Hide()
end

-------------------------------------------------------------------------------
-- Filling it in
-------------------------------------------------------------------------------
local function Filtered()
    local api = API()
    local ready = api.NameIndexReady()
    local out, counts, total = {}, {}, 0
    for _, b in ipairs(beasts) do
        local rare = ready and (Npc(b) or {}).rare
        local keep = not state.rares or rare
        if keep and state.tameable and b.lo > (UnitLevel("player") or 0) then keep = false end
        if keep and state.newOnly then
            local new = false
            for _, t in ipairs(b.teaches) do if not api.Knows(t[1], t[2]) then new = true break end end
            keep = new
        end
        if keep and state.search ~= "" then
            keep = b.n:lower():find(state.search, 1, true) or (b.z or ""):lower():find(state.search, 1, true)
        end
        if keep then
            local fam = b.f or "?"
            counts[fam] = (counts[fam] or 0) + 1
            total = total + 1
            if state.family == "All" or state.family == fam then out[#out + 1] = b end
        end
    end
    return out, counts, total
end

local function FillFamilies(c, counts, total)
    local fams = {}
    for fam in pairs(counts) do fams[#fams + 1] = fam end
    table.sort(fams)
    table.insert(fams, 1, "All")
    counts.All = total
    local mine = API().PetFamilyEN()
    for i, r in ipairs(c.famRows) do
        local fam = fams[i]
        if fam then
            r.family = fam
            local label = fam == "All" and "All families" or fam
            if fam == mine then label = "|cff8fc3ff" .. label .. "|r" end
            r.text:SetText(("%s |cffa8a294(%d)|r"):format(label, counts[fam] or 0))
            r.sel:SetShown(state.family == fam)
            r:Show()
        else
            r:Hide()
        end
    end
end

local function FillDetail(c)
    local b = state.sel
    local api = API()
    local box = c.detail
    if not b then
        for _, k in ipairs({ "dName", "dSub", "dZone", "dDiet" }) do c[k]:SetText("") end
        c.dName:SetText("No beast here")
        c.pin:Hide(); c.unpin:Hide()
        for _, r in ipairs(c.aRows) do r:Hide() end
        c.model:Hide(); c.modelStatus:Hide()
        return
    end
    local npc = Npc(b)
    c.dName:SetText(b.n)
    Paint(c.dName, npc and npc.rare and RARE or GOLD)
    local me = UnitLevel("player") or 0
    c.dSub:SetText(("%s%s · level %s"):format(npc and npc.rare and (npc.elite and "Rare elite " or "Rare ") or "",
        b.f or "Beast", b.lo > me and ("|cffff6060" .. (b.l or "?") .. "|r") or (b.l or "?")))
    local at = Spot(b)
    c.dZone:SetText(api.ZoneLabel(b.z) .. (at and (" |cffa8a294%.1f, %.1f|r"):format(at.x * 100, at.y * 100) or ""))
    local spot = at and { m = at.m, x = at.x, y = at.y }
    c.pin:SetShown(spot and true or false)
    local pinned = spot and api.IsPinned(spot)
    c.unpin:SetShown(pinned and true or false)
    local fs = c.pin:GetFontString()
    if fs then if pinned then fs:SetTextColor(0.45, 0.85, 0.35) else fs:SetTextColor(1, 0.82, 0) end end
    c.dDiet:SetText(DIET[b.f or ""] and ("|cffd8c9a0Diet:|r " .. DIET[b.f]) or "")
    if c.aShown ~= b then c.aShown = b; FillAbilities(c, b) end
    -- its model
    if npc and npc.id then
        c.model:Show()
        if c.model.shown ~= npc.id then
            c.model.shown = npc.id
            LoadCreature(c.model, npc.id, c.modelStatus)
        end
    else
        c.model:Hide()
        c.model.shown = nil
        c.modelStatus:SetText(api.HasQuestie() and "Finding its model..." or "Install QuestieDB to see models.")
        c.modelStatus:Show()
    end
end

function Browser:Refresh()
    if not (win and win:IsShown()) then return end
    local api = API()
    local c = win.content
    if not beasts then BuildBeasts() end
    local hasQ = api.HasQuestie()
    if not hasQ then state.rares = false end
    c.rares:SetChecked(state.rares)
    c.rares:SetEnabled(hasQ)
    c.tameable:SetChecked(state.tameable and true or false)
    c.newOnly:SetChecked(state.newOnly and true or false)
    for _, b in ipairs(c.sorts) do
        local fs = b:GetFontString()
        if fs then if state.sort == b.key then fs:SetTextColor(1, 0.82, 0) else fs:SetTextColor(0.66, 0.64, 0.58) end end
    end
    local ready = api.NameIndexReady()
    if hasQ and not ready then api.StartNameIndex() end
    local list, counts, total = Filtered()
    FillFamilies(c, counts, total)
    -- Zone: the nearest zones first (by each zone's centre, so a zone's beasts stay together)
    if state.sort == "zone" then
        local here = api.MyPlace()
        for _, b in ipairs(list) do b.zoneDist = api.Distance(here, { z = b.z }) end
    end
    table.sort(list, function(x, y)
        if state.sort == "name" then
            if x.n ~= y.n then return x.n < y.n end
        elseif state.sort == "zone" then
            if x.zoneDist ~= y.zoneDist then return x.zoneDist < y.zoneDist end
            local zx, zy = api.CleanZone(x.z or "~"), api.CleanZone(y.z or "~")
            if zx ~= zy then return zx < zy end
        end
        if x.lo ~= y.lo then return x.lo < y.lo end
        return x.n < y.n
    end)
    -- the selected beast, or the top one when it isn't in this list (a new family, Rares only changed)
    local inList = false
    for _, b in ipairs(list) do if b == state.sel then inList = true break end end
    if not inList then state.sel = list[1]; c.model.shown = nil end
    local shown = c.visRows or 20
    state.maxOffset = math.max(0, #list - shown)
    state.offset = math.min(state.offset, state.maxOffset)
    c.listBar:Set(state.maxOffset, state.offset, shown)
    local rowW = c.rowW or 300
    for _, r in ipairs(c.rows) do r:SetWidth(rowW) end
    local me = UnitLevel("player") or 0
    for i, r in ipairs(c.rows) do
        local b = i <= shown and list[i + state.offset]
        if b then
            local npc = ready and Npc(b)
            r.beast = b
            r.name:SetText(b.n .. (b.tamed and " |cff73d95a+|r" or "") .. (b.find and " |cff8fc3ff*|r" or ""))
            Paint(r.name, npc and npc.rare and RARE or { 1, 1, 1 })
            r.level:SetText(b.l or "?")
            Paint(r.level, b.lo > me and { 1, 0.38, 0.38 } or { 1, 1, 1 })
            r.zone:SetText(api.ZoneLabel(b.z))
            r.sel:SetShown(state.sel == b)
            r:Show()
        else
            r:Hide()
        end
    end
    if hasQ and not ready and state.rares then
        c.note:SetText("Finding the rares (QuestieDB is indexing creature names)...")
    elseif not hasQ then
        c.note:SetText("Install QuestieDB to pick out rares, see models and pin spawns.")
    elseif #list == 0 then
        c.note:SetText("No beast matches these filters.")
    else
        local tamed, find = false, false
        for _, b in ipairs(list) do tamed = tamed or b.tamed; find = find or b.find end
        local legend = {}
        if tamed then legend[#legend + 1] = "|cff73d95a+|r you've tamed one" end
        if find then legend[#legend + 1] = "|cff8fc3ff*|r reported by players" end
        c.note:SetText(table.concat(legend, "   "))
    end
    FillDetail(c)
end

-- Sizes that follow the window: the list and details share the width past the family pane; the list shows
-- as many rows as fit; the model grows a little with the height.
function Browser:Layout()
    if not win then return end
    local c = win.content
    local w, h = win:GetWidth(), win:GetHeight()
    local avail = w - (FAM_W + 14) - 8 - 6
    local listW = math.floor(math.max(300, math.min(avail - 330, avail * 0.46)))
    c.listBox:SetWidth(listW)
    local rowW = listW - 8
    c.rowW = rowW
    local nameW = math.floor(rowW * 0.5) - 6
    for _, r in ipairs(c.rows) do
        r:SetWidth(rowW)
        r.name:SetWidth(nameW)
        r.level:ClearAllPoints()
        r.level:SetPoint("LEFT", nameW + 8, 0)
        r.zone:ClearAllPoints()
        r.zone:SetPoint("LEFT", nameW + 46, 0)
        r.zone:SetPoint("RIGHT", r, "RIGHT", -2, 0)
    end
    local listH = h - TOP - BOTTOM
    c.visRows = math.max(5, math.min(MAX_ROWS, math.floor((listH - 8 - 18) / ROW_H)))
    local detailW = avail - listW
    c.aWidth = detailW - 26
    -- the model takes a share of the details pane's height (and all its width), and refits its camera
    local mh = math.floor(math.max(120, math.min(520, listH * 0.4)))
    c.modelArea:SetHeight(mh)
    c.model.camScale = 1.3 * math.max(1, ((detailW - 16) / mh) / 1.8)
    if c.model.RefreshCamera then pcall(c.model.RefreshCamera, c.model) end
    Frame(c.model)
    c.aShown = nil                -- (the abilities are laid out again at the new width)
end

-- A small box with a link selected, to copy (the game can't open web pages).
function Browser:ShowLink(url)
    if not win.linkBox then
        local box = CreateFrame("Frame", nil, win, "BackdropTemplate")
        box:SetSize(360, 54)
        box:SetPoint("BOTTOM", 0, 28)
        box:SetFrameLevel(win:GetFrameLevel() + 30)
        box:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        box:SetBackdropColor(0.05, 0.05, 0.06, 0.98)
        Accent(box, 0.6)
        local hint = Text(box, "GameFontNormalSmall")
        hint:SetPoint("TOPLEFT", 10, -7)
        hint:SetText("Ctrl+C to copy, then paste it in your browser. Esc closes this.")
        local eb = CreateFrame("EditBox", nil, box, "InputBoxTemplate")
        eb:SetSize(330, 20)
        eb:SetPoint("BOTTOMLEFT", 16, 8)
        eb:SetAutoFocus(false)
        ns.Script(eb, "OnEscapePressed", "Browser: OnEscapePressed", function() box:Hide() end)
        local close = CreateFrame("Button", nil, box, "UIPanelCloseButton")
        close:SetSize(22, 22)
        close:SetPoint("TOPRIGHT", 1, 1)
        ns.Script(eb, "OnTextChanged", "Browser: OnTextChanged", function(self, user)
            if user then self:SetText(box.url or ""); self:HighlightText() end
        end)
        box.eb = eb
        win.linkBox = box
    end
    local box = win.linkBox
    box.url = url
    box:Show()
    box.eb:SetText(url)
    box.eb:SetFocus()
    box.eb:HighlightText()
end

function Browser:Toggle()
    if not win then Build() end
    if win:IsShown() then win:Hide() return end
    beasts = nil                 -- (your tames may have changed)
    self:Layout()
    win:Show()
    self:Refresh()
end

function Browser:Init()
    ns.On("USER_WAYPOINT_UPDATED", function() self:Refresh() end)
end
