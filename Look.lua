-- Where the ring's colours and fill come from.
-- Pet colour and health colours: ClassAct's own settings when ClassAct is installed (read only; its
-- notes in the wow-forever-addon skill list the fields), else the hunter class colour.
-- Fill texture: SidePane's background when SidePane is installed and the fill option asks for it.
local _, ns = ...

local Look = {}
ns.Look = Look

local HUNTER = { r = 0.67, g = 0.83, b = 0.45 }
local HEALTH = {
    full = { r = 0.40, g = 0.74, b = 0.20 },
    half = { r = 0.90, g = 0.77, b = 0.23 },
    low = { r = 0.86, g = 0.10, b = 0.10 },
}
local FRIENDLY = { r = 0.20, g = 0.80, b = 0.20 }
local MOOD = {                       -- happiness 1 unhappy, 2 content, 3 happy
    [1] = { r = 0.86, g = 0.22, b = 0.18 },
    [2] = { r = 0.94, g = 0.78, b = 0.22 },
    [3] = { r = 0.30, g = 0.76, b = 0.30 },
}
Look.MOOD = MOOD

local function Loaded(name)
    return C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(name) or false
end

local function ValidColor(c)
    return type(c) == "table" and type(c.r) == "number" and type(c.g) == "number" and type(c.b) == "number"
end

-- ClassAct's active settings table (per character by default), or nil.
function Look.ClassActDB()
    if not Loaded("ClassAct") then return nil end
    local char = rawget(_G, "ClassActCharDB")
    if type(char) == "table" and char.useOwn and type(char.settings) == "table" then return char.settings end
    local acct = rawget(_G, "ClassActDB")
    if type(acct) == "table" then return acct end
end

-- ClassAct's brightness / saturation sliders for the pet (the player's unless the pet has its own).
local function Adjust(c, db)
    local secs = type(db.sections) == "table" and db.sections
    local sec = secs and secs.pet
    if not (type(sec) == "table" and sec.custom) then sec = secs and secs.player end
    local r, g, b = c.r, c.g, c.b
    if type(sec) ~= "table" then return r, g, b end
    local sat, bright = (tonumber(sec.saturation) or 100) / 100, (tonumber(sec.brightness) or 100) / 100
    if sat ~= 1 then
        local gray = 0.299 * r + 0.587 * g + 0.114 * b
        r, g, b = gray + (r - gray) * sat, gray + (g - gray) * sat, gray + (b - gray) * sat
    end
    local function c01(v) return math.max(0, math.min(1, v * bright)) end
    return c01(r), c01(g), c01(b)
end

local function ClassColor(db)
    local c = db and type(db.classColors) == "table" and db.classColors.HUNTER
    if ValidColor(c) then return c end
    c = (rawget(_G, "CUSTOM_CLASS_COLORS") or {}).HUNTER or (RAID_CLASS_COLORS and RAID_CLASS_COLORS.HUNTER)
    return ValidColor(c) and c or HUNTER
end

-- Happiness 1 unhappy / 2 content / 3 happy, then the damage percentage that goes with it and the loyalty
-- rate (above 0 gaining loyalty, below 0 losing it). nil when the game doesn't say.
function Look.Happiness()
    local fn = (C_PetInfo and C_PetInfo.GetPetHappiness) or rawget(_G, "GetPetHappiness")
    if not fn or not UnitExists("pet") then return nil end
    local ok, h, dmg, rate = pcall(fn)
    if not ok then return nil end
    h = ns.Readable(h)
    if h == 1 or h == 2 or h == 3 then return h, ns.Readable(dmg), ns.Readable(rate) end
end

Look.MOOD_NAME = { "Unhappy", "Content", "Happy" }

-- Happiness faces, drawn for Beast Commander (tools/make_textures.py): media/mood_1 unhappy, 2 content, 3 happy.
function Look.MoodIcon(mood)
    if mood == 1 or mood == 2 or mood == 3 then return ns.MEDIA .. "mood_" .. mood end
end

-- The pet's loyalty as the game words it (e.g. "Loyalty Level 6"), and what it eats, as text; nil if unknown.
function Look.Loyalty()
    local fn = (C_PetInfo and C_PetInfo.GetPetLoyalty) or rawget(_G, "GetPetLoyalty")
    if not fn or not UnitExists("pet") then return nil end
    local ok, name = pcall(fn)
    name = ok and ns.Readable(name) or nil
    if type(name) == "string" and name ~= "" then return name end
end

function Look.Diet()
    local fn = (C_PetInfo and C_PetInfo.GetPetFoodTypes) or rawget(_G, "GetPetFoodTypes")
    if not fn or not UnitExists("pet") then return nil end
    local ok, a, b2, c, d, e, f = pcall(fn)
    if not ok then return nil end
    local list = type(a) == "table" and a or { a, b2, c, d, e, f }
    local out = {}
    for _, v in ipairs(list) do
        v = ns.Readable(v)
        if type(v) == "string" and v ~= "" then out[#out + 1] = v end
    end
    if #out > 0 then return table.concat(out, ", ") end
end

-- The pet colour, as r, g, b, and where it came from (for /beastcommander look).
function Look.PetColor()
    local db = Look.ClassActDB()
    local pet = db and type(db.pet) == "table" and db.pet
    if not pet then
        local c = ClassColor(nil)
        return c.r, c.g, c.b, "hunter class colour (no ClassAct)"
    end
    local mode = pet.color
    local c
    if mode == "class" then
        c = ClassColor(db)
    elseif mode == "custom" then
        c = ValidColor(pet.custom) and pet.custom
    elseif mode == "happiness" then
        c = MOOD[Look.Happiness() or 0]
    elseif mode == "family" then
        local fam = UnitExists("pet") and ns.Readable(UnitCreatureFamily("pet"))
        -- ClassAct fills families[] itself the first time it colours that family.
        c = fam and type(pet.families) == "table" and pet.families[fam]
        c = ValidColor(c) and c
    else
        local rc = type(db.reactionColors) == "table" and db.reactionColors.friendly
        c = ValidColor(rc) and rc or FRIENDLY
        mode = "reaction"
    end
    if not c then c, mode = ClassColor(db), tostring(mode) .. " (not known yet: class colour)" end
    local r, g, b = Adjust(c, db)
    return r, g, b, "ClassAct pet colour: " .. tostring(mode)
end

function Look.HealthColors()
    local db = Look.ClassActDB()
    local h = db and type(db.healthColors) == "table" and db.healthColors
    if h and ValidColor(h.full) and ValidColor(h.half) and ValidColor(h.low) then return h, true end
    return HEALTH, false
end

-- Beast Commander's own backgrounds (media/backgrounds: the same seamless textures SidePane ships, made by
-- SidePane/tools/make_backgrounds.py), so the choice works without SidePane too.
local BACKGROUNDS = {
    { "Slate", "Slate" }, { "Granite", "Granite" }, { "Obsidian", "Obsidian" }, { "Midnight", "Midnight" },
    { "MossStone", "Moss stone" }, { "Leather", "Leather" }, { "DarkMarble", "Dark marble" },
    { "DarkWood", "Dark wood" },
}
local OWN = {}
for _, b in ipairs(BACKGROUNDS) do OWN[b[1]] = ns.MEDIA .. "backgrounds\\" .. b[1] end
local DEFAULT_BG = "Slate"
local PLAIN = { color = { 0.05, 0.05, 0.06 } }

-- The background choices for the options' cycle button: { { value, label }, ... }.
-- Match SidePane is added when SidePane is installed.
function Look.BackgroundChoices()
    local out = {}
    if Loaded("SidePane") then out[#out + 1] = { "match", "Match SidePane" } end
    for _, b in ipairs(BACKGROUNDS) do out[#out + 1] = b end
    out[#out + 1] = { "plain", "Plain dark" }
    return out
end

-- The setting as the options show it ("match" reads as the default texture without SidePane).
function Look.BackgroundSetting()
    local choice = ns.db.background
    if choice == "match" and not Loaded("SidePane") then return DEFAULT_BG end
    if choice ~= "match" and choice ~= "plain" and not OWN[choice] then return DEFAULT_BG end
    return choice
end

-- The background's opacity (0.2 .. 1), brightness (0.4 .. 1.6) as set; and from the brightness, the colour to
-- multiply the fill by (at most 1) and how much white to add over it (above 100%).
function Look.Shade()
    local a = math.max(20, math.min(100, tonumber(ns.db.bgOpacity) or 100)) / 100
    local b = math.max(40, math.min(160, tonumber(ns.db.bgBrightness) or 100)) / 100
    return a, math.min(1, b), math.max(0, b - 1) * 0.5
end

-- The ring's fill now: { file = path } or { color = { r, g, b } }.
function Look.Background()
    local choice = Look.BackgroundSetting()
    if choice == "match" then return Look.SidePaneBackground() or PLAIN end
    if choice == "plain" then return PLAIN end
    return { file = OWN[choice] }
end

-- SidePane's background as it is painted now: { file = path } or { color = {r, g, b} }, or nil.
function Look.SidePaneBackground()
    if not Loaded("SidePane") then return nil end
    local api = rawget(_G, "SidePane_GetBackground")
    if type(api) == "function" then
        local ok, bg = pcall(api)
        if ok and type(bg) == "table" then return bg end
    end
    -- Older SidePane: read the pane's own texture.
    local pane = rawget(_G, "SidePaneFrame")
    local tex = pane and pane.bg
    local file = tex and tex.GetTexture and tex:GetTexture()
    if file and file ~= "" then return { file = file } end
    return { color = { 0, 0, 0 } }
end

-------------------------------------------------------------------------------
-- The windows' theme (the Bestiary and the training panel): the ring's background with its opacity and
-- brightness behind each window, and the pet colour on their accents. Ring:Paint repaints them all.
-------------------------------------------------------------------------------
local themed, accents = {}, {}

-- Give a ButtonFrameTemplate window the background (under its border and portrait). It stops at the bottom
-- bar (26 up: where the windows' insets end), which keeps Blizzard's own texture.
-- The background goes behind each pane only: the top bar, the bottom bar and the gaps between the panes keep
-- Blizzard's own frame.
function Look.Themed(win, panes)
    for _, pane in ipairs(panes) do
        local bg = win:CreateTexture(nil, "BACKGROUND", nil, 6)
        bg:SetPoint("TOPLEFT", pane, "TOPLEFT", 2, -2)
        bg:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -2, 2)
        local lift = win:CreateTexture(nil, "BACKGROUND", nil, 7)
        lift:SetAllPoints(bg)
        lift:SetTexture("Interface\\Buttons\\WHITE8x8")
        lift:SetBlendMode("ADD")
        themed[#themed + 1] = { bg = bg, lift = lift }
    end
    Look.PaintThemes()
end

-- An accent in the pet colour: a texture, or a backdrop frame's border ("fill": its background instead).
function Look.Accent(obj, alpha, shade, fill)
    if not obj then return obj end
    accents[#accents + 1] = { obj, alpha, shade or 1, fill }
    Look.PaintAccent(accents[#accents])
    return obj
end

function Look.PaintAccent(a, r, g, b)
    if not r then r, g, b = Look.PetColor() end
    local obj, alpha, k, fill = a[1], a[2], a[3], a[4]
    if fill then obj:SetBackdropColor(r * k, g * k, b * k, alpha)
    elseif obj.SetBackdropBorderColor then obj:SetBackdropBorderColor(r * k, g * k, b * k, alpha)
    else obj:SetVertexColor(r * k, g * k, b * k, alpha) end
end

function Look.PaintThemes()
    local r, g, b = Look.PetColor()
    for _, a in ipairs(accents) do Look.PaintAccent(a, r, g, b) end
    local back = Look.Background()
    local alpha, mult, lift = Look.Shade()
    for _, t in ipairs(themed) do
        if back.file then t.bg:SetTexture(back.file)
        else
            local c = back.color or {}
            t.bg:SetColorTexture(c[1] or 0, c[2] or 0, c[3] or 0, 0.95)
        end
        t.bg:SetVertexColor(mult, mult, mult, alpha)
        t.lift:SetVertexColor(1, 1, 1, lift * alpha)
        t.lift:SetShown(lift > 0)
    end
end

