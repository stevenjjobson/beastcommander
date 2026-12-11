-- Beast Commander's training window: opens in place of Blizzard's Beast Training window (the fly-out's
-- Beast Training button, or the spell itself).
--   left:  this pet's abilities, with a dot per rank (green: your pet knows it, blue: you can teach it,
--          hollow: you haven't learned it yet) and what to do next
--   right: the chosen ability: what it does, a Teach button, every rank with its level and cost, and the
--          beasts seen knowing a rank (recorded when you tame them), with a map pin
-- The game sends the ability list only while Beast Training is open, so Blizzard's window stays open behind
-- this one, faded out and shrunk; closing either closes both. Untick "Use Beast Commander's training
-- window" in the settings to get Blizzard's back.
local _, ns = ...

local Training = {}
ns.RegisterModule("Training", Training)

local BEAST_TRAINING = 5149
local TAME_BEAST = 1515
local PETOPIA = "https://www.wow-petopia.com/forever/abilities.php"
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local WHITE = "Interface\\Buttons\\WHITE8x8"
local QUESTION = 134400

local W, H = 620, 500
local LIST_W = 252
local ROW_H = 26
local ROWS = 14
local RANK_ROWS = 10
local TEACHER_ROWS = 3
local MAX_TEACHERS = 12            -- beasts kept per ability rank

local GOLD = { 1, 0.82, 0 }
local DIM = { 0.66, 0.64, 0.58 }
local COLORS = {
    teach = { 0.45, 0.75, 1 },     -- you can teach it now
    tame = { 1, 0.75, 0.3 },       -- learn it first (taming or a pet trainer)
    wait = { 0.6, 0.6, 0.6 },      -- needs a higher pet level
    tp = { 1, 0.45, 0.4 },         -- not enough training points
    done = { 0.45, 0.85, 0.35 },   -- top rank
}

-------------------------------------------------------------------------------
-- Small helpers
-------------------------------------------------------------------------------
local function Call(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, a, b, c, d, e, f, g = pcall(fn, ...)
    if ok then return a, b, c, d, e, f, g end
end

local R = ns.Readable

local function SpellName(id)
    if not id then return end
    local n = C_Spell and Call(C_Spell.GetSpellName, id) or Call(rawget(_G, "GetSpellInfo"), id)
    n = R(n)
    if type(n) == "string" and n ~= "" then return n end
end

local function SpellIcon(id)
    if not id then return end
    return R(C_Spell and Call(C_Spell.GetSpellTexture, id) or select(3, Call(rawget(_G, "GetSpellInfo"), id)))
end

local function RankOf(text)
    text = R(text)
    return type(text) == "string" and tonumber(text:match("(%d+)")) or nil
end

local function CharKey()
    return (UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "?")
end

local function Paint(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end

-------------------------------------------------------------------------------
-- The abilities by name: English (saved data, the table) and the client's own language
-------------------------------------------------------------------------------
local byEN, byTeach, byLocal = {}, {}, nil
for _, a in ipairs(ns.PetAbilities) do
    byEN[a.name] = a
    for rank, id in ipairs(a.teach or {}) do byTeach[id] = { a = a, rank = rank } end
end

local function LocalName(a)
    return a.teach and SpellName(a.teach[1]) or a.name
end

-- The English name for a name the client shows (Beast Training, the pet's spellbook); nil if not a pet ability.
local function ToEN(name)
    if type(name) ~= "string" then return end
    if byEN[name] then return name end
    if not byLocal then
        byLocal = {}
        for _, a in ipairs(ns.PetAbilities) do
            local n = LocalName(a)
            if n then byLocal[n] = a.name end
        end
    end
    return byLocal[name]
end

local function FamilyHas(a, family)
    if a.fam == "all" then return true end
    for _, f in ipairs(a.fam) do if f == family then return true end end
    return false
end

-------------------------------------------------------------------------------
-- Saved data: the ranks you know (per character), what Beast Training showed about each rank, and the
-- beasts seen knowing a rank
-------------------------------------------------------------------------------
local function KnownTable(create)
    local all = ns.db.known
    local key = CharKey()
    if create and not all[key] then all[key] = {} end
    return all[key]
end

local function AddKnown(en, rank)
    local t = KnownTable(true)
    t[en] = t[en] or {}
    if t[en][rank] then return false end
    t[en][rank] = true
    return true
end

local function Knows(en, rank)
    local t = KnownTable()
    return t and t[en] and t[en][rank] or false
end

-- Every rank you know, from the game (IsPlayerSpell on the Beast Training spells). Ignored when the game
-- says yes to nearly all of them: then it doesn't know these spells.
local function ScanKnown()
    if not IsPlayerSpell then return end
    local yes, all = {}, 0
    for id, e in pairs(byTeach) do
        all = all + 1
        if R(Call(IsPlayerSpell, id)) then yes[#yes + 1] = e end
    end
    if all == 0 or #yes > all * 0.9 then return end
    for _, e in ipairs(yes) do AddKnown(e.a.name, e.rank) end
end

-- A rank's pet level, cost and description: what Beast Training showed, else the table.
local function RankInfo(en, rank)
    local seen = ns.db.rankInfo[en] and ns.db.rankInfo[en][rank]
    local a = byEN[en]
    local row = a and a.r[rank]
    return {
        lv = (seen and seen.lv) or (row and row[1]),
        tp = (seen and seen.tp) or (row and row[2]),
        desc = seen and seen.desc,
    }
end

local function SaveRankInfo(en, rank, lv, tp, desc)
    local t = ns.db.rankInfo
    t[en] = t[en] or {}
    local e = t[en][rank] or {}
    if type(lv) == "number" and lv > 0 then e.lv = lv end
    if type(tp) == "number" then e.tp = tp end
    if type(desc) == "string" and desc ~= "" then e.desc = desc end
    t[en][rank] = e
end

local function AddTeacher(en, rank, beast)
    local t = ns.db.teachers
    t[en] = t[en] or {}
    t[en][rank] = t[en][rank] or {}
    local list = t[en][rank]
    for _, b in ipairs(list) do
        if b.n == beast.n then
            b.l, b.z, b.m, b.x, b.y = beast.l, beast.z, beast.m or b.m, beast.x or b.x, beast.y or b.y
            return
        end
    end
    table.insert(list, 1, beast)
    while #list > MAX_TEACHERS do table.remove(list) end
end

-------------------------------------------------------------------------------
-- What the game says now
-------------------------------------------------------------------------------
local craft = {}        -- [en] = { [rank] = { index, type, lv, tp, desc, icon } } while Beast Training is open
local extra = {}        -- abilities Beast Training lists that the table doesn't have: [name] = true

local function IsBeastTraining()
    local line = R(Call(rawget(_G, "GetCraftDisplaySkillLine")))
    if type(line) ~= "string" then return false end
    return line == "Beast Training" or line == SpellName(BEAST_TRAINING) or line == rawget(_G, "BEAST_TRAINING")
end

local function ScanCraft()
    wipe(craft)
    wipe(extra)
    local n = R(Call(rawget(_G, "GetNumCrafts"))) or 0
    for i = 1, n do
        local name, sub, kind, _, _, tp, lv = Call(GetCraftInfo, i)
        name, sub, kind, tp, lv = R(name), R(sub), R(kind), R(tp), R(lv)
        if type(name) == "string" and name ~= "" and kind ~= "header" then
            local en = ToEN(name)
            if not en then en = name; extra[name] = true end
            local rank = RankOf(sub) or 1
            local desc = R(Call(rawget(_G, "GetCraftDescription"), i))
            local icon = R(Call(rawget(_G, "GetCraftIcon"), i))
            craft[en] = craft[en] or {}
            craft[en][rank] = { index = i, type = kind, lv = lv, tp = tp, desc = desc, icon = icon }
            SaveRankInfo(en, rank, lv, tp, desc)
            AddKnown(en, rank)
        end
    end
end

-- The pet's abilities from its spellbook: [en] = rank (0 = the game gives no rank).
local function PetBook()
    local out = {}
    local SB = C_SpellBook
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
    local count = SB and R(Call(SB.HasPetSpells))
    if not (SB and bank and type(count) == "number") then return out end
    for i = 1, count do
        local info = Call(SB.GetSpellBookItemInfo, i, bank)
        local name = type(info) == "table" and R(info.name)
        local en = ToEN(name)
        if en then
            local rank = RankOf(info.subName)
            if not rank and info.spellID then
                rank = RankOf(C_Spell and Call(C_Spell.GetSpellSubtext, info.spellID))
            end
            out[en] = math.max(out[en] or 0, rank or 0)
        end
    end
    return out
end

local function TrainingPoints()
    local fn = (C_PetInfo and C_PetInfo.GetPetTrainingPoints) or rawget(_G, "GetPetTrainingPoints")
    local total, used = Call(fn)
    total, used = R(total), R(used)
    if type(total) ~= "number" then return nil end
    return total, used or 0
end

local function PetFamilyEN()
    local fam = R(UnitCreatureFamily("pet"))
    return type(fam) == "string" and fam or nil
end

-------------------------------------------------------------------------------
-- The model: one entry per ability this pet can learn
-------------------------------------------------------------------------------
local function Entry(en)
    local a = byEN[en]
    local seen = craft[en] or {}
    local maxRank = a and #a.r or 0
    for rank in pairs(seen) do if rank > maxRank then maxRank = rank end end
    local e = { en = en, a = a, trainer = a and a.trainer, maxRank = maxRank, craft = seen,
        name = a and LocalName(a) or en, pet = 0, youMax = 0 }
    for rank = 1, maxRank do
        if Knows(en, rank) then e.youMax = rank end
    end
    for rank, c in pairs(seen) do
        if c.type == "used" and rank > e.pet then e.pet = rank end
        if not e.icon and c.icon then e.icon = c.icon end
    end
    e.icon = e.icon or (a and a.teach and SpellIcon(a.teach[1])) or QUESTION
    return e
end

local function Status(e, level, free)
    local nextRank = e.pet + 1
    if nextRank > e.maxRank then return "Top rank", COLORS.done end
    local c = e.craft[nextRank]
    local info = RankInfo(e.en, nextRank)
    if c or Knows(e.en, nextRank) then
        local lv = (c and c.lv) or info.lv
        local tp = (c and c.tp) or info.tp
        if lv and level and lv > level then return "Level " .. lv, COLORS.wait end
        if tp and free and tp > free then return "Needs " .. tp .. " TP", COLORS.tp end
        if c then return "Teach " .. nextRank .. (tp and (" · " .. tp .. " TP") or ""), COLORS.teach, c.index end
        return "Rank " .. nextRank .. " known", COLORS.wait
    end
    if e.trainer then return "Pet trainer", COLORS.tame end
    return "Tame to learn", COLORS.tame
end

local function Model()
    local list = {}
    local family = PetFamilyEN()
    local book = PetBook()
    local seen = {}
    for _, a in ipairs(ns.PetAbilities) do
        if craft[a.name] or book[a.name] or (family and FamilyHas(a, family)) then
            local e = Entry(a.name)
            if book[a.name] and book[a.name] > e.pet then e.pet = book[a.name] end
            e.petHas = book[a.name] ~= nil or e.pet > 0
            list[#list + 1] = e
            seen[a.name] = true
        end
    end
    for name in pairs(extra) do
        if not seen[name] then list[#list + 1] = Entry(name) end
    end
    -- family abilities first, then the trainer's; each in the table's order
    local order = {}
    for i, a in ipairs(ns.PetAbilities) do order[a.name] = i end
    table.sort(list, function(x, y)
        if (x.trainer and 1 or 0) ~= (y.trainer and 1 or 0) then return not x.trainer end
        return (order[x.en] or 999) < (order[y.en] or 999)
    end)
    return list
end

-------------------------------------------------------------------------------
-- The window
-------------------------------------------------------------------------------
local win
local model = {}
local selected, selRank, filter, offset = nil, nil, "all", 0
local previewTP = 0

local function Text(parent, font, size)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    fs:SetJustifyH("LEFT")
    if size then fs:SetWidth(size) end
    return fs
end

local function Tex(parent, layer, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "ARTWORK")
    t:SetTexture(WHITE)
    t:SetVertexColor(r or 1, g or 1, b or 1, a or 1)
    return t
end

local function Button(parent, text, w, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, 22)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

local Refresh

local function ShowTip(owner, title, line)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(title, 1, 1, 1)
    if line and line ~= "" then GameTooltip:AddLine(line, nil, nil, nil, true) end
    GameTooltip:Show()
end

-- Map pin on a beast's spot.
local function Pin(b)
    if not (b.m and b.x and b.y and C_Map and C_Map.SetUserWaypoint and UiMapPoint) then return end
    if C_Map.CanSetUserWaypointOnMap and not Call(C_Map.CanSetUserWaypointOnMap, b.m) then
        ns.Print("The game doesn't allow a map pin in " .. (b.z or "that zone") .. ".")
        return
    end
    Call(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(b.m, b.x, b.y))
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        Call(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
    end
    ns.Print(("Map pin: %s, %s %.1f, %.1f"):format(b.n, b.z or "", b.x * 100, b.y * 100))
end

-- The Petopia link, in a box to copy from (the game can't open web pages).
local linkBox
local function ShowLink(e)
    if not linkBox then
        linkBox = CreateFrame("Frame", nil, win, "BackdropTemplate")
        linkBox:SetSize(W - 40, 54)
        linkBox:SetPoint("BOTTOM", 0, 40)
        linkBox:SetFrameLevel(win:GetFrameLevel() + 20)
        linkBox:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        linkBox:SetBackdropColor(0.05, 0.05, 0.06, 0.98)
        linkBox:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 0.6)
        local hint = Text(linkBox, "GameFontNormalSmall")
        hint:SetPoint("TOPLEFT", 10, -7)
        hint:SetText("Ctrl+C to copy, then paste it in your browser. Esc closes this.")
        local eb = CreateFrame("EditBox", nil, linkBox, "InputBoxTemplate")
        eb:SetSize(W - 70, 20)
        eb:SetPoint("BOTTOMLEFT", 14, 8)
        eb:SetAutoFocus(true)
        eb:SetScript("OnEscapePressed", function() linkBox:Hide() end)
        eb:SetScript("OnEditFocusLost", function() linkBox:Hide() end)
        eb:SetScript("OnTextChanged", function(self, user)
            if user then self:SetText(self.url); self:HighlightText() end
        end)
        linkBox.eb = eb
    end
    local anchor = e.en:lower():gsub("[%s']", "")
    linkBox.eb.url = PETOPIA .. "#" .. anchor
    linkBox:Show()
    linkBox.eb:SetText(linkBox.eb.url)
    linkBox.eb:SetFocus()
    linkBox.eb:HighlightText()
end

local function SetPreview(tp)
    previewTP = tp or 0
    if win then win:PaintPoints() end
end

local function BuildHeader()
    local portrait = win:CreateTexture(nil, "ARTWORK")
    portrait:SetSize(46, 46)
    portrait:SetPoint("TOPLEFT", 14, -12)
    win.portrait = portrait
    local mask = win:CreateMaskTexture()
    mask:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(portrait)
    portrait:AddMaskTexture(mask)

    win.title = Text(win, "GameFontNormalLarge")
    win.title:SetPoint("TOPLEFT", portrait, "TOPRIGHT", 10, -2)
    win.sub = Text(win, "GameFontHighlightSmall")
    win.sub:SetPoint("LEFT", win.title, "RIGHT", 8, -1)
    Paint(win.sub, DIM)

    local bar = CreateFrame("Frame", nil, win)
    bar:SetPoint("TOPLEFT", portrait, "TOPRIGHT", 10, -26)
    bar:SetSize(300, 10)
    bar.bg = Tex(bar, "BACKGROUND", 0.17, 0.16, 0.15, 1)
    bar.bg:SetAllPoints()
    bar.used = Tex(bar, "ARTWORK", 0.79, 0.64, 0.29, 1)
    bar.used:SetPoint("TOPLEFT")
    bar.used:SetPoint("BOTTOMLEFT")
    bar.prev = Tex(bar, "ARTWORK", 0.88, 0.44, 0.35, 1)
    bar.prev:SetPoint("TOPLEFT", bar.used, "TOPRIGHT")
    bar.prev:SetPoint("BOTTOMLEFT", bar.used, "BOTTOMRIGHT")
    win.bar = bar
    win.points = Text(win, "GameFontHighlight")
    win.points:SetPoint("LEFT", bar, "RIGHT", 10, 0)

    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    close:SetScript("OnClick", function() Training:Close() end)

    local line = Tex(win, "ARTWORK", GOLD[1], GOLD[2], GOLD[3], 0.35)
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", 8, -68)
    line:SetPoint("TOPRIGHT", -8, -68)
end

function Training:PaintPoints()
    if not win then return end
    local total, used = TrainingPoints()
    local bar = win.bar
    if not total or total <= 0 then
        bar.used:SetWidth(0.01)
        bar.prev:SetWidth(0.01)
        win.points:SetText(total and "No training points yet" or "")
        return
    end
    local w = bar:GetWidth()
    local free = total - used
    local prev = math.min(previewTP, free)
    bar.used:SetWidth(math.max(0.01, w * math.min(1, used / total)))
    bar.prev:SetWidth(math.max(0.01, w * prev / total))
    if previewTP > 0 then
        win.points:SetText(("%d of %d TP free after"):format(free - previewTP, total))
    else
        win.points:SetText(("%d of %d TP free"):format(free, total))
    end
end

local function BuildList()
    local list = CreateFrame("Frame", nil, win)
    list:SetPoint("TOPLEFT", 8, -74)
    list:SetPoint("BOTTOMLEFT", 8, 34)
    list:SetWidth(LIST_W)
    win.list = list
    local sep = Tex(win, "ARTWORK", GOLD[1], GOLD[2], GOLD[3], 0.2)
    sep:SetWidth(1)
    sep:SetPoint("TOPLEFT", list, "TOPRIGHT", 4, 0)
    sep:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 4, 0)

    win.filters = {}
    local x = 2
    for _, f in ipairs({ { "all", "All" }, { "teach", "Can teach" }, { "missing", "Missing" } }) do
        local b = CreateFrame("Button", nil, list)
        b:SetSize(f[1] == "all" and 40 or 72, 18)
        b:SetPoint("TOPLEFT", x, 0)
        x = x + b:GetWidth() + 4
        b.bg = Tex(b, "BACKGROUND", 1, 1, 1, 0.08)
        b.bg:SetAllPoints()
        b.text = Text(b, "GameFontHighlightSmall")
        b.text:SetPoint("CENTER")
        b.text:SetText(f[2])
        b.key = f[1]
        b:SetScript("OnClick", function() filter = f[1]; offset = 0; Refresh() end)
        win.filters[#win.filters + 1] = b
    end

    win.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, list)
        row:SetSize(LIST_W, ROW_H)
        row:SetPoint("TOPLEFT", 0, -22 - (i - 1) * ROW_H)
        row.sel = Tex(row, "BACKGROUND", GOLD[1], GOLD[2], GOLD[3], 0.18)
        row.sel:SetAllPoints()
        row:SetHighlightTexture(WHITE)
        row:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.06)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetPoint("LEFT", 4, 0)
        row.name = Text(row, "GameFontHighlightSmall")
        row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 1)
        row.status = Text(row, "GameFontHighlightSmall")
        row.status:SetPoint("RIGHT", -4, 0)
        row.status:SetJustifyH("RIGHT")
        row.pips = {}
        for p = 1, 10 do
            local t = Tex(row, "ARTWORK")
            t:SetSize(6, 6)
            t:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 6 + (p - 1) * 8, 1)
            row.pips[p] = t
        end
        row:SetScript("OnClick", function(self) selected = self.en; selRank = nil; Refresh() end)
        win.rows[i] = row
    end
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        offset = math.max(0, offset - delta)
        Refresh()
    end)

    win.headings = {}
end

local function BuildDetail()
    local d = CreateFrame("Frame", nil, win)
    d:SetPoint("TOPLEFT", win.list, "TOPRIGHT", 14, 0)
    d:SetPoint("BOTTOMRIGHT", -12, 34)
    win.detail = d
    local dw = W - LIST_W - 42

    d.icon = d:CreateTexture(nil, "ARTWORK")
    d.icon:SetSize(34, 34)
    d.icon:SetPoint("TOPLEFT", 0, 0)
    d.name = Text(d, "GameFontNormalLarge")
    d.name:SetPoint("TOPLEFT", d.icon, "TOPRIGHT", 8, -1)
    d.sub = Text(d, "GameFontHighlightSmall")
    d.sub:SetPoint("TOPLEFT", d.name, "BOTTOMLEFT", 0, -3)
    Paint(d.sub, DIM)

    d.desc = Text(d, "GameFontHighlight", dw)
    d.desc:SetPoint("TOPLEFT", 0, -42)
    d.desc:SetHeight(44)
    d.desc:SetJustifyV("TOP")
    d.desc:SetWordWrap(true)

    d.teach = Button(d, "Teach", 170, function(self)
        if self.index and DoCraft then
            Call(DoCraft, self.index)
            SetPreview(0)
        end
    end)
    d.teach:SetPoint("TOPLEFT", 0, -92)
    d.teach:SetScript("OnEnter", function(self) SetPreview(self.tp) end)
    d.teach:SetScript("OnLeave", function() SetPreview(0) end)
    d.gain = Text(d, "GameFontHighlightSmall", dw - 180)
    d.gain:SetPoint("LEFT", d.teach, "RIGHT", 10, 0)

    local top = -124
    local cols = { { "Rank", 0 }, { "Pet level", 44 }, { "TP", 112 }, { "", 150 } }
    for _, c in ipairs(cols) do
        local fs = Text(d, "GameFontNormalSmall")
        fs:SetPoint("TOPLEFT", c[2] + 4, top)
        fs:SetText(c[1])
    end
    d.ranks = {}
    for i = 1, RANK_ROWS do
        local row = CreateFrame("Button", nil, d)
        row:SetSize(dw, 15)
        row:SetPoint("TOPLEFT", 0, top - 14 - (i - 1) * 15)
        row.sel = Tex(row, "BACKGROUND", GOLD[1], GOLD[2], GOLD[3], 0.15)
        row.sel:SetAllPoints()
        row:SetHighlightTexture(WHITE)
        row:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.06)
        row.cells = {}
        for c = 1, 4 do
            local fs = Text(row, "GameFontHighlightSmall")
            fs:SetPoint("LEFT", cols[c][2] + 4, 0)
            row.cells[c] = fs
        end
        row:SetScript("OnClick", function(self) selRank = self.rank; Refresh() end)
        row:SetScript("OnEnter", function(self)
            if self.desc then ShowTip(self, self.title, self.desc) end
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        d.ranks[i] = row
    end

    local ttop = top - 14 - RANK_ROWS * 15 - 10
    d.tHead = Text(d, "GameFontNormal", dw)
    d.tHead:SetPoint("TOPLEFT", 0, ttop)
    d.teachers = {}
    for i = 1, TEACHER_ROWS do
        local row = CreateFrame("Frame", nil, d)
        row:SetSize(dw, 18)
        row:SetPoint("TOPLEFT", 0, ttop - 16 - (i - 1) * 18)
        row.text = Text(row, "GameFontHighlightSmall", dw - 50)
        row.text:SetPoint("LEFT", 2, 0)
        row.text:SetWordWrap(false)
        row.pin = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.pin:SetSize(44, 16)
        row.pin:SetPoint("RIGHT")
        row.pin:SetText("Map")
        row.pin:SetScript("OnClick", function(self) if self.beast then Pin(self.beast) end end)
        d.teachers[i] = row
    end
    d.tNote = Text(d, "GameFontHighlightSmall", dw)
    d.tNote:SetJustifyV("TOP")
    Paint(d.tNote, DIM)

    d.link = Button(d, "Where to tame (Petopia)", 170, function() if d.entry then ShowLink(d.entry) end end)
    d.link:SetPoint("BOTTOMRIGHT", 0, 0)
end

local function BuildFooter()
    local blizz = Button(win, "Blizzard's window", 130, function() Training:UseBlizzard() end)
    blizz:SetPoint("BOTTOMLEFT", 10, 8)
    local note = Text(win, "GameFontDisableSmall")
    note:SetPoint("LEFT", blizz, "RIGHT", 10, 0)
    note:SetText("Levels and costs of ranks you haven't learned: Petopia Forever")
end

local function Build()
    win = CreateFrame("Frame", "BeastCommanderTraining", UIParent, "BackdropTemplate")
    win:SetSize(W, H)
    win:SetFrameStrata("HIGH")
    win:SetClampedToScreen(true)
    win:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    win:SetBackdropColor(0.06, 0.055, 0.045, 0.97)
    win:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 0.45)
    win:EnableMouse(true)
    win:SetMovable(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        ns.db.trainPoint = { p, rp, x, y }
    end)
    win.PaintPoints = function() Training:PaintPoints() end
    BuildHeader()
    BuildList()
    BuildDetail()
    BuildFooter()
    win:Hide()
end

local function Place()
    win:ClearAllPoints()
    local p = ns.db.trainPoint
    if type(p) == "table" and p[1] then
        win:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        win:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 24, -110)
    end
end

-------------------------------------------------------------------------------
-- Filling it in
-------------------------------------------------------------------------------
local function Visible(list, level, free)
    local out = {}
    for _, e in ipairs(list) do
        local _, color = Status(e, level, free)
        if filter == "all" or (filter == "teach" and color == COLORS.teach)
            or (filter == "missing" and color == COLORS.tame) then
            out[#out + 1] = e
        end
    end
    return out
end

local function FillList(level, free)
    local shown = Visible(model, level, free)
    offset = math.max(0, math.min(offset, #shown - ROWS))
    for _, b in ipairs(win.filters) do
        b.bg:SetVertexColor(1, 1, 1, b.key == filter and 0.22 or 0.08)
    end
    for i, row in ipairs(win.rows) do
        local e = shown[i + offset]
        if e then
            row.en = e.en
            row.icon:SetTexture(e.icon)
            row.name:SetText(e.name)
            local text, color = Status(e, level, free)
            row.status:SetText(text)
            Paint(row.status, color)
            for p, t in ipairs(row.pips) do
                if p > e.maxRank then
                    t:Hide()
                else
                    t:Show()
                    if p <= e.pet then t:SetVertexColor(0.44, 0.75, 0.29, 1)
                    elseif Knows(e.en, p) then t:SetVertexColor(0.29, 0.64, 0.87, 1)
                    else t:SetVertexColor(0.85, 0.64, 0.22, 0.35) end
                end
            end
            row.sel:SetShown(e.en == selected)
            row:Show()
        else
            row:Hide()
        end
    end
    return shown
end

local function FillDetail(e, level, free)
    local d = win.detail
    d.entry = e
    if not e then d:Hide(); return end
    d:Show()
    local pet = UnitName("pet") or "Your pet"
    d.icon:SetTexture(e.icon)
    d.name:SetText(e.name)
    if e.pet > 0 then
        d.sub:SetText(("%s has rank %d of %d"):format(pet, e.pet, e.maxRank))
    elseif e.petHas then
        d.sub:SetText(pet .. " knows it (rank not shown by the game)")
    else
        d.sub:SetText(pet .. " doesn't know this yet")
    end

    local current = e.pet > 0 and RankInfo(e.en, e.pet) or nil
    local nextRank = e.pet + 1
    local nextInfo = nextRank <= e.maxRank and RankInfo(e.en, nextRank) or nil
    d.desc:SetText((current and current.desc) or (nextInfo and nextInfo.desc) or
        "What each rank does shows here once you've learned it.")

    local text, color, index = Status(e, level, free)
    d.gain:ClearAllPoints()
    if index then
        local tp = (e.craft[nextRank] and e.craft[nextRank].tp) or (nextInfo and nextInfo.tp)
        d.teach:SetText(tp and ("Teach rank %d · %d TP"):format(nextRank, tp) or ("Teach rank %d"):format(nextRank))
        d.teach.index, d.teach.tp = index, tp or 0
        d.teach:Show()
        d.gain:SetPoint("LEFT", d.teach, "RIGHT", 10, 0)
        d.gain:SetText(nextInfo and nextInfo.desc and current and ("Rank %d: hover it below"):format(nextRank) or "")
        Paint(d.gain, DIM)
    else
        d.teach:Hide()
        d.gain:SetPoint("TOPLEFT", 0, -96)
        d.gain:SetText(text)
        Paint(d.gain, color)
    end

    -- ranks
    if not selRank or selRank > e.maxRank then
        selRank = nil
        for rank = 1, e.maxRank do
            if not Knows(e.en, rank) then selRank = rank; break end
        end
        selRank = selRank or math.min(nextRank, e.maxRank)
    end
    for i, row in ipairs(d.ranks) do
        if i <= e.maxRank then
            local info = RankInfo(e.en, i)
            row.rank = i
            row.cells[1]:SetText(i)
            row.cells[2]:SetText(info.lv or "?")
            row.cells[3]:SetText(info.tp or "?")
            local label, lc
            if i <= e.pet then label, lc = "Pet knows", COLORS.done
            elseif Knows(e.en, i) then
                if info.lv and level and info.lv > level then label, lc = "Level " .. info.lv, COLORS.wait
                else label, lc = "Can teach", COLORS.teach end
            elseif e.trainer then label, lc = "Pet trainer", COLORS.tame
            else label, lc = "Tame to learn", COLORS.tame end
            row.cells[4]:SetText(label)
            Paint(row.cells[4], lc)
            local dim = info.lv and level and info.lv > level
            for c = 1, 3 do Paint(row.cells[c], dim and DIM or { 1, 1, 1 }) end
            row.title = e.name .. " rank " .. i
            row.desc = info.desc
            row.sel:SetShown(i == selRank)
            row:Show()
        else
            row:Hide()
        end
    end

    -- beasts seen knowing the chosen rank
    local list = (ns.db.teachers[e.en] or {})[selRank] or {}
    local unranked = (ns.db.teachers[e.en] or {})[0] or {}
    for _, row in ipairs(d.teachers) do row:Hide() end
    d.tNote:SetText("")
    if e.trainer then
        d.tHead:SetText(("Rank %d: from a pet trainer in a capital city"):format(selRank))
        d.link:Hide()
        return
    end
    d.link:Show()
    if Knows(e.en, selRank) then
        d.tHead:SetText(("Beasts seen with rank %d"):format(selRank))
    else
        d.tHead:SetText(("Learn rank %d by taming"):format(selRank))
    end
    local beasts = #list > 0 and list or unranked
    for i, row in ipairs(d.teachers) do
        local b = beasts[i]
        if b then
            row.text:SetText(("%s |cffa8a294level %s · %s%s|r"):format(b.n, b.l or "?", b.z or "?",
                beasts == unranked and " · rank unknown" or ""))
            row.pin.beast = b
            row.pin:SetShown(b.m and b.x and true or false)
            row:Show()
        end
    end
    d.tNote:ClearAllPoints()
    if #beasts > 0 then
        d.tNote:SetPoint("TOPLEFT", d.tHead, "BOTTOMLEFT", 0, -4 - math.min(#beasts, TEACHER_ROWS) * 18)
        d.tNote:SetText("Tame one and let it use the ability once; then you know the rank.")
    else
        d.tNote:SetPoint("TOPLEFT", d.tHead, "BOTTOMLEFT", 0, -4)
        d.tNote:SetText("None recorded yet. When you tame a beast, Beast Commander remembers the abilities it "
            .. "knows and where you found it. Petopia lists every beast that teaches each rank.")
    end
end

Refresh = function()
    if not (win and win:IsShown()) then return end
    model = Model()
    local level = R(UnitLevel("pet"))
    local total, used = TrainingPoints()
    local free = total and (total - used) or nil

    SetPortraitTexture(win.portrait, "pet")
    win.title:SetText(UnitName("pet") or "No pet")
    local fam = R(UnitCreatureFamily("pet"))
    local loyalty = ns.Look and ns.Look.Loyalty and ns.Look.Loyalty()
    win.sub:SetText(("Level %s %s%s"):format(level or "?", fam and fam:lower() or "pet",
        loyalty and (" · " .. loyalty) or ""))
    Training:PaintPoints()

    local found
    for _, e in ipairs(model) do if e.en == selected then found = e end end
    if not found then
        -- the first ability you can teach, else the first one
        for _, e in ipairs(model) do
            local _, color = Status(e, level, free)
            if color == COLORS.teach then found = e; break end
        end
        found = found or model[1]
        selected = found and found.en
        selRank = nil
    end
    FillList(level, free)
    FillDetail(found, level, free)
end

-------------------------------------------------------------------------------
-- Blizzard's window: kept open behind ours (the game ends Beast Training when it closes), faded and shrunk
-------------------------------------------------------------------------------
local hidden

local hooked

local function RestoreBlizzard()
    local f = rawget(_G, "CraftFrame")
    if f and hidden then
        f:SetAlpha(hidden.alpha or 1)
        f:SetScale(hidden.scale or 1)
    end
    hidden = nil
end

local function HideBlizzard()
    local f = rawget(_G, "CraftFrame")
    if not f or hidden then return end
    hidden = { alpha = f:GetAlpha(), scale = f:GetScale() }
    f:SetAlpha(0)
    f:SetScale(0.01)
    if not hooked then
        hooked = true
        -- closed by Esc or by the game: ours closes with it, and Blizzard's is put back for next time
        f:HookScript("OnHide", function()
            if hidden then
                RestoreBlizzard()
                if win then win:Hide() end
            end
        end)
    end
end

function Training:Close()
    if win then win:Hide() end
    if hidden then Call(rawget(_G, "CloseCraft")) end
end

-- This once: Blizzard's window instead of ours.
function Training:UseBlizzard()
    RestoreBlizzard()
    if win then win:Hide() end
end

local function OnCraftShow()
    if not IsBeastTraining() then RestoreBlizzard(); if win then win:Hide() end return end
    ScanKnown()
    ScanCraft()
    if ns.db.ownTraining == false then return end
    if not win then Build() end
    HideBlizzard()
    if not win:IsShown() then Place() end
    win:Show()
    Refresh()
end

-------------------------------------------------------------------------------
-- Remembering beasts: when you tame one, the abilities it knows and where it stood
-------------------------------------------------------------------------------
local tame

local function SnapshotTarget()
    local name = R(UnitName("target"))
    if type(name) ~= "string" then tame = nil; return end
    local b = { n = name, l = R(UnitLevel("target")), f = R(UnitCreatureFamily("target")),
        z = R(GetZoneText and GetZoneText()) }
    local map = C_Map and R(Call(C_Map.GetBestMapForUnit, "player"))
    if map then
        local pos = Call(C_Map.GetPlayerMapPosition, map, "player")
        local x, y = pos and R(pos.x), pos and R(pos.y)
        if x and y and x > 0 and y > 0 then b.m, b.x, b.y = map, x, y end
    end
    tame = { beast = b, at = GetTime() }
end

local function RecordTame()
    local t = tame
    if not (t and UnitExists("pet") and GetTime() - t.at < 60) then return end
    -- a pet keeps its level when tamed: anything else is a different pet (called, not tamed)
    local level = R(UnitLevel("pet"))
    if t.beast.l and level and level ~= t.beast.l then return end
    local book = PetBook()
    if next(book) == nil then return end   -- (its spellbook isn't there yet: try again on the next update)
    tame = nil
    for en, rank in pairs(book) do
        AddTeacher(en, rank, t.beast)
    end
    Refresh()
end

-------------------------------------------------------------------------------
-- Start
-------------------------------------------------------------------------------
function Training:Init()
    ns.On("CRAFT_SHOW", function() C_Timer.After(0, OnCraftShow) end)
    ns.On("CRAFT_UPDATE", function()
        if win and win:IsShown() and IsBeastTraining() then ScanCraft(); Refresh() end
    end)
    ns.On("CRAFT_CLOSE", function()
        if win then win:Hide() end
        -- (Blizzard's window is put back when it hides; this is for a window that never showed)
        C_Timer.After(0.2, function()
            local f = rawget(_G, "CraftFrame")
            if not (f and f:IsShown()) then RestoreBlizzard() end
        end)
    end)
    local function Later() C_Timer.After(0.3, Refresh) end
    ns.OnUnit("UNIT_PET", "player", function()
        C_Timer.After(1.5, RecordTame)
        Later()
    end)
    ns.OnUnit("UNIT_LEVEL", "pet", Later)
    ns.On("PET_BAR_UPDATE", function()
        if tame then RecordTame() end
        Later()
    end)

    local scanning
    ns.On("SPELLS_CHANGED", function()
        if scanning then return end
        scanning = true
        C_Timer.After(1, function() scanning = nil; ScanKnown(); Refresh() end)
    end)
    C_Timer.After(3, ScanKnown)

    ns.OnUnit("UNIT_SPELLCAST_CHANNEL_START", "player", function(_, _, _, spellID)
        if R(spellID) == TAME_BEAST then SnapshotTarget() end
    end)

    ns.debug.train = function()
        local known = KnownTable() or {}
        local n = 0
        for en, ranks in pairs(known) do
            local list = {}
            for r in pairs(ranks) do list[#list + 1] = r end
            table.sort(list)
            n = n + 1
            ns.Print(en .. ": " .. table.concat(list, ", "))
        end
        if n == 0 then ns.Print("No pet ability ranks recorded yet: open Beast Training once.") end
        local book = PetBook()
        for en, rank in pairs(book) do ns.Print("Pet spellbook: " .. en .. " rank " .. (rank > 0 and rank or "?")) end
    end
end
