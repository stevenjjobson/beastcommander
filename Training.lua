-- Beast Commander's training panel, docked beside Blizzard's Beast Training window (the fly-out's Beast
-- Training button, or the spell itself). Blizzard's window does the teaching: on Forever only Blizzard's own
-- code may teach a trainer line, and an addon can't scroll or resize its list without the teach being blocked
-- (see the wow-forever-addon skill's notes). The panel follows what's selected in Blizzard's list and shows,
-- over your pet's model: what the ability does, every rank with its pet level, cost and state (your pet has
-- it, you can teach it, you still need it), the training points it would leave, and the beasts seen knowing a
-- rank (recorded when you tame them) with a map pin. On Forever, Beast Training is the class trainer window as
-- a pet trainer (C_Trainer.GetTrainerType() == Pet, no trainer NPC); the old craft window (CRAFT_SHOW) is
-- handled too. Untick "Show Beast Commander's training panel" in the settings to leave Blizzard's alone.
local _, ns = ...

local Training = {}
ns.RegisterModule("Training", Training)

local BEAST_TRAINING = 5149
local TAME_BEAST = 1515
local PETOPIA = "https://www.wow-petopia.com/forever/abilities.php"
local WHITE = "Interface\\Buttons\\WHITE8x8"
local QUESTION = 134400

local W, H = 600, 424                -- (the height follows Blizzard's window)
local LIST_W = 236
local ROW_H = 24
local ROWS = 13
local RANK_ROWS = 10
local TEACHER_ROWS = 2
local MAX_TEACHERS = 12            -- beasts kept per ability rank

local GOLD = { 1, 0.82, 0 }
local DIM = { 0.66, 0.64, 0.58 }
local COLORS = {
    teach = { 0.45, 0.75, 1 },     -- you can teach it now
    tame = { 1, 0.75, 0.3 },       -- learn it first (taming or a pet trainer)
    wait = { 0.6, 0.6, 0.6 },      -- needs a higher pet level
    tp = { 1, 0.45, 0.4 },         -- not enough training points
    done = { 0.45, 0.85, 0.35 },   -- top rank
    learn = { 1, 0.82, 0 },        -- your pet has a rank you haven't learned yet: it teaches you by using it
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
    -- the game's answer is the truth: a rank marked known before but not known now is dropped (an earlier
    -- version took your pet's ranks as yours)
    local t = KnownTable(true)
    for id, e in pairs(byTeach) do
        local name = e.a.name
        if R(Call(IsPlayerSpell, id)) then
            t[name] = t[name] or {}
            t[name][e.rank] = true
        elseif t[name] then
            t[name][e.rank] = nil
        end
    end
end

-- A rank's pet level, full cost and description: what Beast Training showed, else the table. The full cost
-- is what a pet without the ability pays; a pet with a lower rank pays only the difference (the trainer's
-- line says so: see Offered), so the table's cost comes first and a saved one only fills its gaps.
local function RankInfo(en, rank)
    local seen = ns.db.rankInfo[en] and ns.db.rankInfo[en][rank]
    local a = byEN[en]
    local row = a and a.r[rank]
    local fact = ns.RankFacts and ns.RankFacts[en] and ns.RankFacts[en][rank]
    return {
        lv = (seen and seen.lv) or (row and row[1]) or (fact and fact[1]),
        tp = (row and row[2]) or (fact and fact[2]) or (seen and seen.tp),
        desc = (seen and seen.desc) or (fact and fact[3]),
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
local unranked = {}     -- abilities Beast Training lists without a rank we could work out: [en] = true
local lineAbility = {}  -- Beast Training's lines: [index] = ability (English name, or the client's for others)
local mode              -- "trainer" (Forever's Beast Training) or "craft" (the old craft window)

-- What happened the last time Beast Training was used (for /beastcommander train).
local diag = { craftShow = 0 }

-- Beast Training, not another craft window: by the window's skill line, else (no skill line, or one in a
-- wording we don't know) by its list holding pet abilities.
local function IsBeastTraining()
    local line = R(Call(rawget(_G, "GetCraftDisplaySkillLine")))
    diag.line = line
    if type(line) == "string" and (line == "Beast Training" or line == SpellName(BEAST_TRAINING)
            or line == rawget(_G, "BEAST_TRAINING")) then
        return true
    end
    local n = R(Call(rawget(_G, "GetNumCrafts"))) or 0
    diag.crafts = n
    for i = 1, math.min(n, 12) do
        local name = R(Call(rawget(_G, "GetCraftInfo"), i))
        if ToEN(name) then return true end
    end
    return false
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

-------------------------------------------------------------------------------
-- Forever's Beast Training: the class trainer window as a pet trainer. The game gives no rank text there, so
-- a service's rank comes from its spell (the Beast Training spells in the table, or one worked out before and
-- saved), else from its pet level in the table. Which of GetTrainerServiceCost's answers is the training
-- point cost is worked out from the table too.
-------------------------------------------------------------------------------
local TYPES = { available = true, unavailable = true, used = true, header = true }

local function IsPetTrainer()
    local kind = C_Trainer and R(Call(C_Trainer.GetTrainerType))
    local pet = (Enum and Enum.TrainerType and Enum.TrainerType.Pet) or 3
    diag.trainerType = kind
    -- a pet trainer in town: Blizzard's window (it sells to you, for gold)
    if UnitExists("npc") and not UnitIsUnit("npc", "player") and not UnitIsUnit("npc", "pet") then
        diag.npc = true
        return false
    end
    if kind == pet then return true end
    if kind ~= nil then return false end
    local n = R(Call(rawget(_G, "GetNumTrainerServices"))) or 0
    for i = 1, math.min(n, 12) do
        if ToEN(R(Call(rawget(_G, "GetTrainerServiceInfo"), i))) then return true end
    end
    return false
end

local function RankByLevel(en, level)
    local a = byEN[en]
    if not (a and level and level > 0) then return end
    local found
    for rank = 1, #a.r do
        local lv = RankInfo(en, rank).lv
        if lv == level then
            if found then return end   -- two ranks at that level: can't tell
            found = rank
        end
    end
    return found
end

local function ServiceSpellID(i)
    local TI = C_TooltipInfo
    local data = TI and Call(TI.GetTrainerService, i)
    local id = type(data) == "table" and R(data.id)
    return type(id) == "number" and id or nil
end

local function DecodeService(i)
    local r = { Call(rawget(_G, "GetTrainerServiceInfo"), i) }
    local name = R(r[1])
    if type(name) ~= "string" or name == "" then return end
    local s = { i = i, name = name }
    for k = 2, 6 do
        local v = R(r[k])
        if type(v) == "string" then
            if TYPES[v] and not s.kind then s.kind = v
            elseif v:find("[\\/]") and not s.icon then s.icon = v
            elseif #v < 24 and v:match("%d") and not s.rankText then s.rankText = v end
        elseif type(v) == "number" and k >= 3 then
            if v > 200 then s.icon = s.icon or v elseif not s.level then s.level = v end
        end
    end
    if s.kind == "header" then return end
    local lv = R(Call(rawget(_G, "GetTrainerServiceLevelReq"), i))
    if type(lv) == "number" and lv > 0 then s.level = lv end
    s.icon = s.icon or R(Call(rawget(_G, "GetTrainerServiceIcon"), i))
    s.desc = R(Call(rawget(_G, "GetTrainerServiceDescription"), i))
    local c1, c2 = Call(rawget(_G, "GetTrainerServiceCost"), i)
    s.c1, s.c2 = R(c1), R(c2)
    s.c1 = type(s.c1) == "number" and s.c1 or nil
    s.c2 = type(s.c2) == "number" and s.c2 or nil

    local id = ServiceSpellID(i)
    s.id = id
    local hit = id and byTeach[id]
    local saved = id and ns.db.serviceSpells[id]
    if hit then
        s.en, s.rank = hit.a.name, hit.rank
    elseif saved then
        s.en, s.rank = saved[1], saved[2]
    else
        s.en = ToEN(name) or ToEN(name:match("^(.-)%s*%(") )
        s.rank = RankOf(s.rankText) or RankOf(name:match("%((.-)%)")) or (s.en and RankByLevel(s.en, s.level))
        if id and s.en and s.rank then ns.db.serviceSpells[id] = { s.en, s.rank } end
    end
    return s
end

local function ScanTrainer()
    wipe(craft)
    wipe(extra)
    wipe(unranked)
    wipe(lineAbility)
    local rows = {}
    local n = R(Call(rawget(_G, "GetNumTrainerServices"))) or 0
    for i = 1, n do
        local s = DecodeService(i)
        if s then rows[#rows + 1] = s end
    end
    -- which cost answer agrees with the table's training points
    local agree = { 0, 0 }
    for _, s in ipairs(rows) do
        local row = s.en and s.rank and byEN[s.en] and byEN[s.en].r[s.rank]
        local tp = row and row[2]
        if tp and tp > 0 then
            if s.c1 == tp then agree[1] = agree[1] + 1 end
            if s.c2 == tp then agree[2] = agree[2] + 1 end
        end
    end
    local slot = (agree[2] > agree[1] and 2) or (agree[1] > 0 and 1) or nil
    diag.costs = agree[1] .. "/" .. agree[2]
    diag.services = #rows
    local first = rows[1]
    diag.sample = first and ("%s, %s, %s, lv %s, cost %s/%s, spell %s"):format(first.name, tostring(first.kind),
        tostring(first.rankText), tostring(first.level), tostring(first.c1), tostring(first.c2), tostring(first.id))
    for _, s in ipairs(rows) do
        local tp = slot and s["c" .. slot] or nil
        lineAbility[s.i] = s.en or s.name
        if s.en and s.rank then
            craft[s.en] = craft[s.en] or {}
            craft[s.en][s.rank] = { index = s.i, type = s.kind, lv = (s.level and s.level > 0) and s.level or nil,
                tp = tp, desc = s.desc, icon = s.icon }
            SaveRankInfo(s.en, s.rank, s.level, nil, s.desc)   -- (cost: saved in Model, only when it's the full one)
            -- a line you can train is a rank you know; a "used" line is only your pet's
            if s.kind ~= "used" then AddKnown(s.en, s.rank) end
        elseif s.en then
            unranked[s.en] = true
        else
            extra[s.name] = true
            craft[s.name] = craft[s.name] or {}
            craft[s.name][RankOf(s.rankText) or 1] = { index = s.i, type = s.kind, lv = s.level, tp = tp,
                desc = s.desc, icon = s.icon }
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

-- A rank Beast Training offers now ("available": it doesn't check your training points), and its cost.
local function Offered(e, rank)
    local c = e.craft[rank]
    if not (c and c.type == "available") then return false end
    -- the pet has this rank or a higher one already (its spellbook knows before the trainer's list does)
    if rank <= (e.pet or 0) then return false end
    return true, c.tp or RankInfo(e.en, rank).tp
end

-- Whether the pet has the training points for a cost (unknown cost or points: yes).
local function Affordable(tp, free)
    return not tp or tp <= 0 or not free or tp <= free
end

-- What to do next: text, colour, and (when you can teach now) the line's index and its rank. The highest rank
-- Beast Training offers that the pet has the points for (a pet can skip ranks); offered ranks it can't pay for
-- say what they need.
local function Status(e, level, free)
    -- your pet has a rank you don't know yet: you learn it when the pet uses it (that comes first)
    if e.pet > 0 and not Knows(e.en, e.pet) and not e.trainer then
        return "Learning rank " .. e.pet, COLORS.learn
    end
    local best, dearest, dearestTP
    for rank in pairs(e.craft) do
        local offered, tp = Offered(e, rank)
        if offered then
            if Affordable(tp, free) then
                if not best or rank > best then best = rank end
            elseif not dearest or rank > dearest then
                dearest, dearestTP = rank, tp
            end
        end
    end
    if best then
        local _, tp = Offered(e, best)
        return "Can teach " .. best .. (tp and (" · " .. tp .. " TP") or ""), COLORS.teach, e.craft[best].index, best
    end
    if dearest then return "Needs " .. dearestTP .. " TP", COLORS.tp end
    local nextRank = e.pet + 1
    if nextRank > e.maxRank then return "Top rank", COLORS.done end
    local c = e.craft[nextRank]
    local info = RankInfo(e.en, nextRank)
    if c or Knows(e.en, nextRank) then
        local lv = (c and c.lv) or info.lv
        local tp = (c and c.tp) or info.tp
        if lv and level and lv > level then return "Level " .. lv, COLORS.wait end
        if tp and free and tp > free then return "Needs " .. tp .. " TP", COLORS.tp end
        if c and c.type ~= "unavailable" then
            return "Can teach " .. nextRank .. (tp and (" · " .. tp .. " TP") or ""), COLORS.teach, c.index, nextRank
        end
        if c then return "Not yet", COLORS.wait end
        return "You know rank " .. nextRank, COLORS.wait
    end
    if e.trainer then return "Rank " .. nextRank .. ": pet trainer", COLORS.tame end
    return "Tame for rank " .. nextRank, COLORS.tame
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
            e.petHas = book[a.name] ~= nil or e.pet > 0 or unranked[a.name]
            if not e.petHas then
                -- this pet has none of it: the trainer's costs are the full ones (others pay the difference)
                for rank, c in pairs(e.craft) do
                    if c.tp and c.type ~= "used" then SaveRankInfo(a.name, rank, nil, c.tp, nil) end
                end
            end
            if e.pet == 0 and unranked[a.name] then
                -- the pet knows it (a "used" line with no rank we could read): below the lowest rank offered
                local low
                for rank, c in pairs(e.craft) do
                    if c.type ~= "used" and (not low or rank < low) then low = rank end
                end
                if low and low > 1 then e.pet = low - 1; e.petGuess = true end
            end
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
-- The panel, docked beside Blizzard's Beast Training window
-------------------------------------------------------------------------------
local win
local model = {}
local selected, selRank, offset = nil, nil, 0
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
        linkBox:SetSize(W - 24, 54)
        linkBox:SetPoint("BOTTOM", 0, 36)
        linkBox:SetFrameLevel(win:GetFrameLevel() + 20)
        linkBox:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        linkBox:SetBackdropColor(0.05, 0.05, 0.06, 0.98)
        linkBox:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 0.6)
        local hint = Text(linkBox, "GameFontNormalSmall")
        hint:SetPoint("TOPLEFT", 10, -7)
        hint:SetText("Ctrl+C to copy, then paste it in your browser. Esc closes this.")
        local eb = CreateFrame("EditBox", nil, linkBox, "InputBoxTemplate")
        eb:SetSize(W - 54, 20)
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

-- Your pet's model behind the details pane, faded, with a dark veil over it so the text stays readable.
local function BuildModel(d)
    local m = CreateFrame("PlayerModel", nil, win)
    m:SetPoint("TOPLEFT", d, "TOPLEFT", -6, 6)
    m:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", 6, -4)
    m:SetFrameLevel(win.content:GetFrameLevel() - 1)
    m:SetAlpha(0.4)
    m:SetFacing(-0.5)
    win.model = m
    local veil = m:CreateTexture(nil, "OVERLAY")
    veil:SetTexture(WHITE)
    veil:SetAllPoints()
    veil:SetGradient("VERTICAL", CreateColor(0, 0, 0, 0.7), CreateColor(0, 0, 0, 0.15))
end

local function PaintModel()
    local m = win and win.model
    if not m then return end
    if UnitExists("pet") then
        m:Show()
        if m.unitGUID ~= UnitGUID("pet") then
            m.unitGUID = UnitGUID("pet")
            m:SetUnit("pet")
            m:SetFacing(-0.5)
        end
    else
        m:Hide()
        m.unitGUID = nil
    end
end

local function BuildHeader(c)
    win.sub = Text(c, "GameFontHighlightSmall")
    win.sub:SetPoint("TOPLEFT", 66, -30)
    Paint(win.sub, DIM)

    local bar = CreateFrame("Frame", nil, c)
    bar:SetPoint("TOPLEFT", 66, -45)
    bar:SetSize(200, 8)
    bar.bg = Tex(bar, "BACKGROUND", 0.17, 0.16, 0.15, 1)
    bar.bg:SetAllPoints()
    bar.used = Tex(bar, "ARTWORK", 0.79, 0.64, 0.29, 1)
    bar.used:SetPoint("TOPLEFT")
    bar.used:SetPoint("BOTTOMLEFT")
    bar.prev = Tex(bar, "ARTWORK", 0.88, 0.44, 0.35, 1)
    bar.prev:SetPoint("TOPLEFT", bar.used, "TOPRIGHT")
    bar.prev:SetPoint("BOTTOMLEFT", bar.used, "BOTTOMRIGHT")
    win.bar = bar
    win.points = Text(c, "GameFontHighlightSmall")
    win.points:SetPoint("LEFT", bar, "RIGHT", 8, 0)
end

function Training:PaintPoints()
    if not win then return end
    local total, used = TrainingPoints()
    local bar = win.bar
    if not total or total <= 0 then
        bar.used:SetWidth(0.01)
        bar.prev:SetWidth(0.01)
        win.points:SetText(total and "No training points yet: they come as loyalty grows" or "")
        return
    end
    local w = bar:GetWidth()
    local free = total - used
    local prev = math.min(previewTP, free)
    bar.used:SetWidth(math.max(0.01, w * math.min(1, used / total)))
    bar.prev:SetWidth(math.max(0.01, w * prev / total))
    if previewTP > 0 and previewTP <= free then
        win.points:SetText(("%d of %d TP free after"):format(free - previewTP, total))
    else
        win.points:SetText(("%d of %d TP free"):format(free, total))
    end
end

-- Right: every ability this pet can learn, with a dot per rank and what you can do next.
local function BuildList(c)
    local inset = win.Inset or win
    local list = CreateFrame("Frame", nil, c)
    list:SetPoint("TOPRIGHT", inset, "TOPRIGHT", -4, -4)
    list:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -4, 4)
    list:SetWidth(LIST_W)
    win.list = list
    local sep = Tex(c, "ARTWORK", GOLD[1], GOLD[2], GOLD[3], 0.25)
    sep:SetWidth(1)
    sep:SetPoint("TOPRIGHT", list, "TOPLEFT", -5, 0)
    sep:SetPoint("BOTTOMRIGHT", list, "BOTTOMLEFT", -5, 0)

    win.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, list)
        row:SetSize(LIST_W, ROW_H)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
        row.sel = Tex(row, "BACKGROUND", GOLD[1], GOLD[2], GOLD[3], 0.18)
        row.sel:SetAllPoints()
        row:SetHighlightTexture(WHITE)
        row:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.06)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.icon:SetPoint("LEFT", 3, 0)
        row.name = Text(row, "GameFontHighlightSmall")
        row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 1)
        row.status = Text(row, "GameFontHighlightSmall")
        row.status:SetPoint("RIGHT", -3, 0)
        row.status:SetJustifyH("RIGHT")
        row.pips = {}
        for k = 1, 10 do
            local t = Tex(row, "ARTWORK")
            t:SetSize(5, 5)
            t:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 6 + (k - 1) * 7, 0)
            row.pips[k] = t
        end
        row:SetScript("OnClick", function(self) selected = self.en; selRank = nil; Refresh() end)
        win.rows[i] = row
    end
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        offset = math.max(0, offset - delta)
        Refresh()
    end)
end

-- Left: the ability selected (in Blizzard's list, or in ours).
local function BuildDetail(c)
    local d = CreateFrame("Frame", nil, c)
    d:SetPoint("TOPLEFT", win.Inset or win, "TOPLEFT", 10, -8)
    d:SetPoint("BOTTOMRIGHT", win.list, "BOTTOMLEFT", -12, 0)
    win.detail = d
    local dw = W - LIST_W - 46

    d.icon = d:CreateTexture(nil, "ARTWORK")
    d.icon:SetSize(30, 30)
    d.icon:SetPoint("TOPLEFT", 0, 0)
    d.name = Text(d, "GameFontNormal", dw - 40)
    d.name:SetPoint("TOPLEFT", d.icon, "TOPRIGHT", 8, -1)
    d.sub = Text(d, "GameFontHighlightSmall", dw - 40)
    d.sub:SetPoint("TOPLEFT", d.name, "BOTTOMLEFT", 0, -3)
    d.sub:SetWordWrap(false)
    Paint(d.sub, DIM)

    d.desc = Text(d, "GameFontHighlightSmall", dw)
    d.desc:SetPoint("TOPLEFT", 0, -36)
    d.desc:SetHeight(26)
    d.desc:SetJustifyV("TOP")
    d.desc:SetWordWrap(true)

    -- what the rank selected needs (teaching is Blizzard's Train button)
    d.status = Text(d, "GameFontHighlightSmall", dw)
    d.status:SetPoint("TOPLEFT", 0, -66)

    local top = -84
    local cols = { { "Rank", 0 }, { "Pet level", 40 }, { "TP", 100 }, { "", 134 } }
    for _, col in ipairs(cols) do
        local fs = Text(d, "GameFontNormalSmall")
        fs:SetPoint("TOPLEFT", col[2] + 4, top)
        fs:SetText(col[1])
    end
    d.ranks = {}
    for i = 1, RANK_ROWS do
        local row = CreateFrame("Button", nil, d)
        row:SetSize(dw, 14)
        row:SetPoint("TOPLEFT", 0, top - 13 - (i - 1) * 14)
        row.sel = Tex(row, "BACKGROUND", GOLD[1], GOLD[2], GOLD[3], 0.15)
        row.sel:SetAllPoints()
        row:SetHighlightTexture(WHITE)
        row:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.06)
        row.cells = {}
        for k = 1, 4 do
            local fs = Text(row, "GameFontHighlightSmall")
            fs:SetPoint("LEFT", cols[k][2] + 4, 0)
            row.cells[k] = fs
        end
        row:SetScript("OnClick", function(self) selRank = self.rank; Refresh() end)
        row:SetScript("OnEnter", function(self)
            if self.desc then ShowTip(self, self.title, self.desc) end
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        d.ranks[i] = row
    end

    local ttop = top - 13 - RANK_ROWS * 14 - 8
    d.tHead = Text(d, "GameFontNormalSmall", dw - 150)
    d.tHead:SetPoint("TOPLEFT", 0, ttop)
    -- (hover the heading for every beast that teaches the rank)
    d.tHit = CreateFrame("Frame", nil, d)
    d.tHit:SetPoint("TOPLEFT", d.tHead, "TOPLEFT", 0, 2)
    d.tHit:SetSize(dw - 150, 16)
    d.tHit:EnableMouse(true)
    d.tHit:SetScript("OnEnter", function(self)
        if not (self.beasts and #self.beasts > 0) then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.title or "Beasts", 1, 1, 1)
        for i, b in ipairs(self.beasts) do
            if i > 30 then
                GameTooltip:AddLine(("… and %d more (Petopia lists them all)"):format(#self.beasts - 30), 0.6, 0.6, 0.6)
                break
            end
            GameTooltip:AddDoubleLine(b.n .. (b.f and (" |cffa8a294(" .. b.f .. ")|r") or ""),
                ("%s · %s"):format(b.l or "?", b.z or "?"), 1, 1, 1, 0.7, 0.7, 0.7)
        end
        GameTooltip:Show()
    end)
    d.tHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    d.link = Button(d, "Where to tame (Petopia)", 146, function() if d.entry then ShowLink(d.entry) end end)
    d.link:SetHeight(18)
    d.link:SetPoint("TOPRIGHT", 0, ttop + 3)
    d.teachers = {}
    for i = 1, TEACHER_ROWS do
        local row = CreateFrame("Frame", nil, d)
        row:SetSize(dw, 17)
        row:SetPoint("TOPLEFT", 0, ttop - 18 - (i - 1) * 17)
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
end

local function Build()
    -- ButtonFrameTemplate: Blizzard's trainer window frame (title bar, portrait, inset, bottom bar)
    local ok, f = pcall(CreateFrame, "Frame", "BeastCommanderTraining", UIParent, "ButtonFrameTemplate")
    if not ok then f = CreateFrame("Frame", "BeastCommanderTraining", UIParent, "BackdropTemplate") end
    win = f
    win:SetSize(W, H)
    win:SetClampedToScreen(true)
    win:EnableMouse(true)
    if win.CloseButton then
        win.CloseButton:SetScript("OnClick", function() Training:Close() end)
    else
        local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -2, -2)
        close:SetScript("OnClick", function() Training:Close() end)
        win:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        win:SetBackdropColor(0.06, 0.055, 0.045, 0.97)
        win:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 0.45)
    end
    if not win.SetTitle then
        local title = Text(win, "GameFontNormal")
        title:SetPoint("TOP", 0, -6)
        win.SetTitle = function(_, text) title:SetText(text) end
    end
    -- everything on a frame above the inset and the model
    local c = CreateFrame("Frame", nil, win)
    c:SetAllPoints()
    c:SetFrameLevel((win.Inset and win.Inset:GetFrameLevel() or win:GetFrameLevel()) + 3)
    win.content = c
    BuildHeader(c)
    BuildList(c)
    BuildDetail(c)
    BuildModel(win.detail)
    local note = Text(c, "GameFontDisableSmall", W - 24)
    note:SetPoint("BOTTOMLEFT", 12, 8)
    note:SetText("Teach with Blizzard's Train button · rank details and beasts: Petopia Forever (wow-petopia.com/forever)")
    win:Hide()
end

-- Beside Blizzard's window: on its right, or its left when there's no room.
local function Dock(f)
    win:ClearAllPoints()
    win:SetFrameStrata(f:GetFrameStrata())
    local right = f:GetRight()
    local screen = UIParent:GetRight()
    if right and screen and right * f:GetEffectiveScale() / UIParent:GetEffectiveScale() + W + 4 > screen then
        win:SetPoint("TOPRIGHT", f, "TOPLEFT", -2, 0)
        win:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", -2, 0)
    else
        win:SetPoint("TOPLEFT", f, "TOPRIGHT", 2, 0)
        win:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 2, 0)
    end
end

-------------------------------------------------------------------------------
-- Filling it in
-------------------------------------------------------------------------------
local function FillList(level, free)
    local shown = model
    offset = math.max(0, math.min(offset, #shown - ROWS))
    for i, row in ipairs(win.rows) do
        local e = shown[i + offset]
        if e then
            row.en = e.en
            row.icon:SetTexture(e.icon)
            row.name:SetText(e.name)
            local text, color = Status(e, level, free)
            row.status:SetText(text)
            Paint(row.status, color)
            for k, t in ipairs(row.pips) do
                if k > e.maxRank then
                    t:Hide()
                else
                    t:Show()
                    -- green: the pet's rank (a pet keeps only its highest), gold while you're still learning it
                    -- from the pet; blue: other ranks you know; hollow: ranks you don't
                    if k == e.pet and not Knows(e.en, k) and not e.trainer then t:SetVertexColor(1, 0.82, 0, 1)
                    elseif k == e.pet then t:SetVertexColor(0.44, 0.75, 0.29, 1)
                    elseif Knows(e.en, k) then t:SetVertexColor(0.29, 0.64, 0.87, 1)
                    else t:SetVertexColor(0.85, 0.64, 0.22, 0.35) end
                end
            end
            row.sel:SetShown(e.en == selected)
            row:Show()
        else
            row:Hide()
        end
    end
end

-- Beast Training's line numbers for an ability ("15, 34"), as Blizzard's list shows them.
local function LinesOf(en)
    local out = {}
    for i, name in pairs(lineAbility) do
        if name == en then out[#out + 1] = i end
    end
    table.sort(out)
    return out
end

-- A rank's state: label and colour (the rank table and the status line).
local function RankLabel(e, i, level, free)
    local info = RankInfo(e.en, i)
    if i == e.pet then
        if not Knows(e.en, i) and not e.trainer then return "Learning", COLORS.learn end
        return "Pet has it", COLORS.done
    end
    -- below the pet's rank: it doesn't need these; say only whether you know them
    if i < e.pet then return Knows(e.en, i) and "You know it" or "Not learned", COLORS.wait end
    local offered, tp = Offered(e, i)
    if offered then
        if Affordable(tp, free) then return "Can teach", COLORS.teach end
        return "Needs " .. tp .. " TP", COLORS.tp
    end
    if Knows(e.en, i) then
        if info.lv and level and info.lv > level then return "Level " .. info.lv, COLORS.wait end
        if e.craft[i] and e.craft[i].type == "unavailable" then return "Not yet", COLORS.wait end
        return "You know it", COLORS.wait
    end
    if e.trainer then return "Pet trainer", COLORS.tame end
    return "Tame to learn", COLORS.tame
end

local function FillDetail(e, level, free)
    local d = win.detail
    d.entry = e
    previewTP = 0
    if not e then d:Hide(); Training:PaintPoints(); return end
    d:Show()
    local pet = UnitName("pet") or "Your pet"
    d.icon:SetTexture(e.icon)
    d.name:SetText(e.name)
    local sub
    if e.pet > 0 then
        sub = ("%s has rank %d of %d"):format(pet, e.pet, e.maxRank)
    elseif e.petHas then
        sub = pet .. " knows it (rank not shown by the game)"
    else
        sub = pet .. " doesn't know this yet"
    end
    -- where it is in Blizzard's list (outlined there while it's in view)
    local lines = mode == "trainer" and LinesOf(e.en) or {}
    if #lines > 0 then
        sub = sub .. " · Blizzard's list: " .. table.concat(lines, ", ")
    end
    d.sub:SetText(sub)

    if not selRank or selRank > e.maxRank then
        -- the highest rank you can teach now, else the first you don't know, else the next one
        selRank = select(4, Status(e, level, free))
        if not selRank then
            for rank = 1, e.maxRank do
                if not Knows(e.en, rank) then selRank = rank; break end
            end
        end
        selRank = selRank or math.min(e.pet + 1, e.maxRank)
    end

    local info = RankInfo(e.en, selRank)
    local current = e.pet > 0 and RankInfo(e.en, e.pet) or nil
    d.desc:SetText(info.desc or (current and current.desc) or
        "What each rank does shows here once you've learned it.")

    -- the chosen rank: what it needs, and the training points it would leave
    local label, color = RankLabel(e, selRank, level, free)
    local offered, tp = Offered(e, selRank)
    if offered and Affordable(tp, free) then
        previewTP = tp or 0
        d.status:SetText(("Rank %d%s: ready, click Train in Blizzard's window"):format(selRank,
            tp and (" · " .. tp .. " TP") or ""))
    else
        if selRank == e.pet and color == COLORS.learn then
            d.status:SetText(("Rank %d: learning. You learn it when %s uses it."):format(selRank,
                UnitName("pet") or "your pet"))
        else
            d.status:SetText(("Rank %d: %s"):format(selRank, label))
        end
    end
    Paint(d.status, color)
    Training:PaintPoints()

    for i, row in ipairs(d.ranks) do
        if i <= e.maxRank then
            local ri = RankInfo(e.en, i)
            row.rank = i
            row.cells[1]:SetText(i)
            row.cells[2]:SetText(ri.lv or "?")
            local c = e.craft[i]
            local cost = (c and c.type ~= "used" and c.tp) or ri.tp
            row.cells[3]:SetText(cost or "?")
            local l, lc = RankLabel(e, i, level, free)
            row.cells[4]:SetText(l)
            Paint(row.cells[4], lc)
            local dim = ri.lv and level and ri.lv > level
            for k = 1, 3 do Paint(row.cells[k], dim and DIM or { 1, 1, 1 }) end
            row.title = e.name .. " rank " .. i
            row.desc = ri.desc
            row.sel:SetShown(i == selRank)
            row:Show()
        else
            row:Hide()
        end
    end

    -- beasts that teach the chosen rank: the ones you tamed (with where you stood: a map pin), then Petopia's
    -- list, the ones nearest your level first
    local mine = (ns.db.teachers[e.en] or {})[selRank] or {}
    local unrankedBeasts = (ns.db.teachers[e.en] or {})[0] or {}
    for _, row in ipairs(d.teachers) do row:Hide() end
    d.tNote:SetText("")
    d.tHit.beasts = nil
    if e.trainer then
        d.tHead:SetText(("Rank %d: from a pet trainer in a capital city"):format(selRank))
        d.link:Hide()
        return
    end
    d.link:Show()
    local beasts, seenName = {}, {}
    for _, b in ipairs(#mine > 0 and mine or unrankedBeasts) do
        beasts[#beasts + 1] = { n = b.n, l = b.l, z = b.z, m = b.m, x = b.x, y = b.y,
            unknown = #mine == 0 }
        seenName[b.n] = true
    end
    local listed = ns.TamingSources and ns.TamingSources[e.en] and ns.TamingSources[e.en][selRank] or {}
    local me = R(UnitLevel("player")) or 60
    local others = {}
    for _, t in ipairs(listed) do
        if not seenName[t[1]] then
            local lo, hi = t[3]:match("^(%d+)%-?(%d*)$")
            lo = tonumber(lo) or 0
            hi = tonumber(hi) or lo
            -- (beasts above your level can't be tamed yet: they go last)
            local away = (lo > me) and (100 + lo - me) or (me - hi)
            others[#others + 1] = { n = t[1], f = t[2], l = t[3], z = t[4], away = away }
        end
    end
    table.sort(others, function(a, b) return a.away < b.away end)
    for _, b in ipairs(others) do beasts[#beasts + 1] = b end

    if Knows(e.en, selRank) or selRank == e.pet then
        d.tHead:SetText(("Beasts with rank %d (%d)"):format(selRank, #beasts))
    else
        d.tHead:SetText(("Learn rank %d by taming (%d)"):format(selRank, #beasts))
    end
    d.tHit.beasts = beasts
    d.tHit.title = ("%s rank %d: beasts that teach it"):format(e.name, selRank)
    for i, row in ipairs(d.teachers) do
        local b = beasts[i]
        if b then
            row.text:SetText(("%s |cffa8a294level %s · %s%s|r"):format(b.n, b.l or "?", b.z or "?",
                b.unknown and " · rank unknown" or ""))
            row.pin.beast = b
            row.pin:SetShown(b.m and b.x and true or false)
            row:Show()
        end
    end
    d.tNote:ClearAllPoints()
    d.tNote:SetPoint("TOPLEFT", d.tHead, "BOTTOMLEFT", 0, -6 - math.min(#beasts, TEACHER_ROWS) * 17)
    if #beasts > TEACHER_ROWS then
        d.tNote:SetText(("%d more: hover the heading. Tame one and let it use the ability once to learn the rank.")
            :format(#beasts - TEACHER_ROWS))
    elseif #beasts > 0 then
        d.tNote:SetText("Tame one and let it use the ability once; then you know the rank.")
    else
        d.tNote:SetText("No beast known to teach this rank.")
    end
end

Refresh = function()
    if not (win and win:IsShown()) then return end
    model = Model()
    local level = R(UnitLevel("pet"))
    local total, used = TrainingPoints()
    local free = total and (total - used) or nil

    if win.SetPortraitToUnit then
        win:SetPortraitToUnit("pet")
    elseif win.GetPortrait and win:GetPortrait() then
        SetPortraitTexture(win:GetPortrait(), "pet")
    end
    PaintModel()
    win:SetTitle((UnitName("pet") or "Your pet") .. ": Beast Training")
    local fam = R(UnitCreatureFamily("pet"))
    local loyalty = ns.Look and ns.Look.Loyalty and ns.Look.Loyalty()
    win.sub:SetText(("Level %s %s%s"):format(level or "?", fam and fam:lower() or "pet",
        loyalty and (" · " .. loyalty) or ""))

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
-- Following Blizzard's window: open and close with it, show what's selected in it
-------------------------------------------------------------------------------
local function BlizzardFrame()
    return rawget(_G, mode == "trainer" and "ClassTrainerFrame" or "CraftFrame")
end

-- The ability and rank selected in Blizzard's window.
local function FollowSelection()
    if not (win and win:IsShown()) then return end
    local i = R(Call(rawget(_G, mode == "trainer" and "GetTrainerSelectionIndex" or "GetCraftSelectionIndex")))
    if not i or i < 1 then return end
    local en, rank
    if mode == "trainer" then
        local sv = DecodeService(i)
        if sv then en, rank = sv.en, sv.rank end
    else
        for name, ranks in pairs(craft) do
            for r, c in pairs(ranks) do
                if c.index == i then en, rank = name, r end
            end
        end
    end
    if not en then return end
    selected, selRank = en, rank
    Refresh()
end

-- Blizzard's selection function, watched (after it runs; it's untouched).
local followHooked = {}
local function HookSelection()
    for _, fn in ipairs({ "ClassTrainer_SetSelection", "CraftFrame_SetSelection" }) do
        if not followHooked[fn] and type(rawget(_G, fn)) == "function" then
            followHooked[fn] = true
            hooksecurefunc(fn, function() C_Timer.After(0, FollowSelection) end)
        end
    end
end

-------------------------------------------------------------------------------
-- Outlining the selected ability's lines in Blizzard's list: frames of our own laid over its rows, which are
-- only read (Blizzard's window is untouched, so its Train button keeps working). Rows scroll and get reused,
-- so the outlines are placed again ten times a second while the panel is open.
-------------------------------------------------------------------------------
local marks = {}
local marker

local function Mark(n)
    local m = marks[n]
    if not m then
        m = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
        m:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        m:SetBackdropColor(GOLD[1], GOLD[2], GOLD[3], 0.12)
        m:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 0.9)
        m:EnableMouse(false)
        marks[n] = m
    end
    return m
end

local function HideMarks(from)
    for n = from, #marks do marks[n]:Hide() end
end

local function PlaceMarks()
    local f = rawget(_G, "ClassTrainerFrame")
    local box = f and f.ScrollBox
    if mode ~= "trainer" or not (selected and win and win:IsShown() and box and f:IsVisible()) then
        HideMarks(1)
        return
    end
    local view = box.GetView and box:GetView()
    local top, bottom = box:GetTop(), box:GetBottom()
    local n = 0
    if view and view.GetFrameCount and view.frames and top and bottom then
        for k = 1, view:GetFrameCount() do
            local row = view.frames[k]
            local data = row and row:IsShown() and row.GetElementData and row:GetElementData()
            data = type(data) == "table" and (data.data or data) or nil
            local i = data and data.skillIndex
            if i and lineAbility[i] == selected then
                local rt, rb = row:GetTop(), row:GetBottom()
                -- (only rows fully in view: the list clips the others, our outline wouldn't be)
                if rt and rb and rt <= top + 1 and rb >= bottom - 1 then
                    n = n + 1
                    local m = Mark(n)
                    m:SetFrameStrata(box:GetFrameStrata())
                    m:SetFrameLevel(row:GetFrameLevel() + 10)
                    m:ClearAllPoints()
                    m:SetAllPoints(row)
                    m:Show()
                end
            end
        end
    end
    HideMarks(n + 1)
end

local function StartMarks()
    if not marker then
        marker = CreateFrame("Frame")
        marker:SetScript("OnUpdate", function(self, elapsed)
            self.t = (self.t or 0) + elapsed
            if self.t < 0.1 then return end
            self.t = 0
            if not pcall(PlaceMarks) then HideMarks(1) end
        end)
        win:HookScript("OnHide", function()
            marker:Hide()
            HideMarks(1)
        end)
    end
    marker:Show()
end

local hideHooked = {}
local function Open()
    local f = BlizzardFrame()
    if not f then return end
    if not win then Build() end
    HookSelection()
    if not hideHooked[f] then
        hideHooked[f] = true
        f:HookScript("OnHide", function() if win then win:Hide() end end)
    end
    Dock(f)
    win:Show()
    Refresh()
    FollowSelection()
    if mode == "trainer" then StartMarks() end
end

function Training:Close()
    if win then win:Hide() end
end

-- Beast Commander 0.20.8–0.20.11 cut Blizzard's trainer filters to "available" while its own window was open,
-- and a /reload then could leave them that way. Once: if they're still like that, show "unavailable" again.
local function FixFilters()
    if ns.db.trainFiltersFixed then return end
    ns.db.trainFiltersFixed = true
    local get, set = rawget(_G, "GetTrainerServiceTypeFilter"), rawget(_G, "SetTrainerServiceTypeFilter")
    if not (get and set) then return end
    local function On(kind)
        local v = R(Call(get, kind))
        return v == true or (type(v) == "number" and v > 0)
    end
    if On("available") and not On("unavailable") and not On("used") then
        if not pcall(set, "unavailable", true) then pcall(set, "unavailable", 1) end
    end
end

local function OnCraftShow()
    if not IsBeastTraining() then
        diag.result = "not Beast Training"
        if win then win:Hide() end
        return
    end
    diag.result = ns.db.ownTraining == false and "setting off" or "opened"
    mode = "craft"
    ScanKnown()
    ScanCraft()
    if ns.db.ownTraining == false then return end
    Open()
end

local function OnTrainerShow()
    if not IsPetTrainer() then diag.result = "not pet training"; return end
    mode = "trainer"
    ScanKnown()
    FixFilters()
    ScanTrainer()
    if ns.db.ownTraining == false then diag.result = "setting off"; return end
    Open()
    diag.result = "opened"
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

-- One line: the events seen, the craft window's skill line, and which windows are open.
function Training.Diagnose()
    local shown = {}
    for _, name in ipairs({ "CraftFrame", "TradeSkillFrame", "ProfessionsFrame", "ClassTrainerFrame",
        "PetStableFrame", "SpellBookFrame", "PlayerSpellsFrame" }) do
        local f = rawget(_G, name)
        if type(f) == "table" and f.IsShown and f:IsShown() then shown[#shown + 1] = name end
    end
    for _, side in ipairs({ "left", "center", "doublewide", "fullscreen" }) do
        local f = Call(rawget(_G, "GetUIPanel"), side)
        local name = type(f) == "table" and f.GetName and f:GetName()
        if name then shown[#shown + 1] = side .. "=" .. name end
    end
    return ("TRAINER_SHOW %d (type %s%s), CRAFT_SHOW %d, result %s, services %s, TP match %s, first: %s, open: %s, v%s")
        :format(diag.trainerShow or 0, tostring(diag.trainerType), diag.npc and ", npc" or "", diag.craftShow,
        tostring(diag.result), tostring(diag.services), tostring(diag.costs), tostring(diag.sample),
        #shown > 0 and table.concat(shown, " ") or "none", ns.version)
end

-- Read the trainer's list again (while the window is open) and repaint.
function Training.Rescan()
    if not (win and win:IsShown()) then return end
    if mode == "trainer" then
        local ok, err = pcall(ScanTrainer)
        if not ok then ns.ReportError(err) end
    end
    Refresh()
end

-------------------------------------------------------------------------------
-- Start
-------------------------------------------------------------------------------
function Training:Init()
    local function SafeShow()
        local ok, err = pcall(OnCraftShow)
        if not ok then diag.result = "error"; ns.ReportError(err) end
    end
    ns.On("CRAFT_SHOW", function()
        diag.craftShow = diag.craftShow + 1
        C_Timer.After(0, SafeShow)
    end)
    -- Blizzard's craft window itself, in case the event comes before or without it
    local function HookCraftFrame()
        local f = rawget(_G, "CraftFrame")
        if f and not diag.hookedFrame then
            diag.hookedFrame = true
            f:HookScript("OnShow", function()
                if not (win and win:IsShown()) then C_Timer.After(0, SafeShow) end   -- (SafeShow checks it's Beast Training)
            end)
        end
    end
    HookCraftFrame()
    ns.On("ADDON_LOADED", HookCraftFrame)

    -- After casting Beast Training: if our window isn't up, say what the game showed instead (once a session)
    ns.OnUnit("UNIT_SPELLCAST_SUCCEEDED", "player", function(_, _, _, spellID)
        if R(spellID) ~= BEAST_TRAINING then return end
        C_Timer.After(0.8, function()
            if ns.db.ownTraining == false or (win and win:IsShown()) or diag.told then return end
            diag.told = true
            ns.Print("The training panel didn't open. Please send this line to the author: " .. Training.Diagnose())
        end)
    end)
    ns.On("CRAFT_UPDATE", function()
        if mode == "craft" and win and win:IsShown() and IsBeastTraining() then ScanCraft(); Refresh() end
    end)
    ns.On("TRAINER_SHOW", function()
        diag.trainerShow = (diag.trainerShow or 0) + 1
        C_Timer.After(0, function()
            local ok, err = pcall(OnTrainerShow)
            if not ok then diag.result = "error"; ns.ReportError(err) end
        end)
    end)
    ns.On("TRAINER_UPDATE", function()
        if mode == "trainer" and win and win:IsShown() then
            local ok, err = pcall(function() ScanTrainer(); Refresh() end)
            if not ok then ns.ReportError(err) end
        end
    end)
    -- Blizzard's trainer UI loads the first time it opens: watch its selection from then on
    ns.On("ADDON_LOADED", function(_, name)
        if name == "Blizzard_TrainerUI" or name == "Blizzard_CraftUI" then HookSelection() end
    end)
    HookSelection()
    ns.On("TRAINER_CLOSED", function()
        if mode == "trainer" and win then win:Hide() end
    end)
    ns.On("CRAFT_CLOSE", function()
        if mode == "craft" and win then win:Hide() end
    end)
    local function Later() C_Timer.After(0.3, Training.Rescan) end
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
        C_Timer.After(1, function() scanning = nil; ScanKnown(); Training.Rescan() end)
    end)
    C_Timer.After(3, ScanKnown)
    -- training points spent or gained
    ns.On("UNIT_PET_TRAINING_POINTS", Later)

    ns.OnUnit("UNIT_SPELLCAST_CHANNEL_START", "player", function(_, _, _, spellID)
        if R(spellID) == TAME_BEAST then SnapshotTarget() end
    end)

    ns.On("ADDON_ACTION_BLOCKED", function(_, addon, fn)
        if addon == ns.name and not diag.blockTold then
            diag.blockTold = true
            ns.Print("The game blocked " .. tostring(fn) .. ". Please tell the author what you were doing.")
        end
    end)

    ns.debug.train = function()
        ns.Print("Beast Training: " .. Training.Diagnose())
        -- how the window sees Bite: the pet's rank (and where it came from) and each line it read
        for _, e in ipairs(Model()) do
            if e.en == "Bite" then
                local lines = {}
                for rank, c in pairs(e.craft) do lines[#lines + 1] = rank .. "=" .. tostring(c.type) end
                table.sort(lines)
                ns.Print(("  Bite: pet rank %d%s, book %s, unranked %s, lines %s"):format(e.pet,
                    e.petGuess and " (guessed)" or "", tostring(PetBook().Bite), tostring(unranked.Bite),
                    #lines > 0 and table.concat(lines, " ") or "none"))
            end
        end
        if mode == "trainer" then
            local n = R(Call(rawget(_G, "GetNumTrainerServices"))) or 0
            -- every Bite line, and every line we couldn't give a rank, with what the game answered
            ns.Print(("  %d lines"):format(n))
            for i = 1, n do
                local sv = DecodeService(i)
                local raw = { Call(rawget(_G, "GetTrainerServiceInfo"), i) }
                local name = R(raw[1])
                if (sv and (sv.en == "Bite" or not sv.rank)) or ToEN(name) == "Bite" then
                    local parts = {}
                    for k = 2, 6 do parts[#parts + 1] = tostring(R(raw[k])):gsub("|", "/") end
                    ns.Print(("  %d %s: rank %s, lv %s, cost %s, spell %s; game: %s"):format(i, tostring(name),
                        tostring(sv and sv.rank), tostring(sv and sv.level), tostring(sv and sv.c1),
                        tostring(sv and sv.id), table.concat(parts, ", ")))
                end
            end
        end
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
        for en, rank in pairs(book) do
            -- and what the game says you know of it, rank by rank (IsPlayerSpell on its Beast Training spells)
            local yours = {}
            local ab = byEN[en]
            for r, id in ipairs(ab and ab.teach or {}) do
                yours[#yours + 1] = r .. (R(Call(IsPlayerSpell, id)) and "=yes" or "=no")
            end
            ns.Print(("Pet spellbook: %s rank %s; you (game): %s"):format(en, rank > 0 and rank or "?",
                #yours > 0 and table.concat(yours, " ") or "no spells in the table"))
        end
    end
end
