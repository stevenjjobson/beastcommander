-- Beast Commander's training panel, docked beside Blizzard's Beast Training window (the fly-out's Beast
-- Training button, or the spell itself). Blizzard's window does the teaching: on Forever only Blizzard's own
-- code may teach a trainer line, and an addon can't scroll or resize its list without the teach being blocked
-- (see the wow-forever-addon skill's notes). The panel follows what's selected in Blizzard's list and shows,
-- over your pet's model: what the ability does, every rank with its pet level, cost and state (your pet has
-- it, you can teach it, you still need it), the training points it would leave, and the beasts seen knowing a
-- rank (recorded when you tame them) with a map pin. On Forever, Beast Training is the class trainer window as
-- a pet trainer (C_Trainer.GetTrainerType() == Pet, no trainer NPC); the old craft window (CRAFT_SHOW) is
-- handled too. Untick "Show Beast Commander's training panel" in the settings to leave Blizzard's alone.
local ADDON, ns = ...

local Training = {}
ns.RegisterModule("Training", Training)

local BEAST_TRAINING = 5149
local TAME_BEAST = 1515
local WHITE = "Interface\\Buttons\\WHITE8x8"
local QUESTION = 134400
local PETOPIA_URL = "https://www.wow-petopia.com/forever/"

local W, H = 800, 424                -- (by default the height follows Blizzard's window; drag the corner to resize)
local MAX_W, MIN_H, MAX_H = 1400, 380, 1000
local LIST_W = 260
local ROW_H = 24
local ROWS = 36  -- (rows made; as many show as fit the list's inset: 14 at the default height)
local RANK_TOP = -50                  -- where the rank table starts in the details pane
local TAB_H = 22                     -- the Known / Unknown / Both tabs over the list
local RANK_ROWS = 10
local TEACHER_ROWS = 36  -- (rows made; as many show as fit under the rank table)
local TEACHER_H = 17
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
    if e.cannot then
        -- the families that can learn it: "Bat", "Bear, Cat +5"
        local fam = e.a and e.a.fam
        if type(fam) ~= "table" or #fam == 0 then return "Other families", COLORS.wait end
        -- up to four in full (the list wraps them onto two lines), else three and how many more
        local shown = #fam <= 4 and #fam or 3
        local text = table.concat(fam, ", ", 1, shown)
        if #fam > shown then text = text .. " +" .. (#fam - shown) end
        return text, COLORS.wait
    end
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
        do
            local e = Entry(a.name)
            e.cannot = family and not (craft[a.name] or book[a.name] or FamilyHas(a, family)) or false
            e.family = family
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
    -- what this pet can learn first (its family's, then the trainer's), then the rest; each in the table's order
    local order = {}
    for i, a in ipairs(ns.PetAbilities) do order[a.name] = i end
    table.sort(list, function(x, y)
        if (x.cannot and 1 or 0) ~= (y.cannot and 1 or 0) then return not x.cannot end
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
    ns.Script(b, "OnClick", "Training: OnClick", onClick)
    return b
end

local Refresh

local function ShowTip(owner, title, line)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(title, 1, 1, 1)
    if line and line ~= "" then GameTooltip:AddLine(line, nil, nil, nil, true) end
    GameTooltip:Show()
end

-- A position's x and y: the game gives a vector with GetXY, or (as the map pin's) a plain { x, y } table.
local function XY(v)
    if type(v) ~= "table" then return end
    if type(v.GetXY) == "function" then return v:GetXY() end
    return v.x, v.y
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
    return true
end

-- Whether the map pin is on this spot now.
local function IsPinned(b)
    if not (b and b.m and b.x and C_Map and C_Map.HasUserWaypoint and C_Map.GetUserWaypoint) then return false end
    if not Call(C_Map.HasUserWaypoint) then return false end
    local point = Call(C_Map.GetUserWaypoint)
    if not (point and point.uiMapID == b.m and point.position) then return false end
    local x, y = XY(point.position)
    return math.abs(x - b.x) < 0.002 and math.abs(y - b.y) < 0.002
end

-- The world map, open at a map.
local function OpenMapAt(mapID)
    if InCombatLockdown() then
        ns.Print("The map pin is set; the map opens out of combat.")
        return
    end
    local wm = WorldMapFrame
    if not wm then
        if C_Map and C_Map.OpenWorldMap then pcall(C_Map.OpenWorldMap, mapID) end
        return
    end
    if not wm:IsShown() then
        local maximized = wm.IsMaximized and wm:IsMaximized()
        if maximized then
            -- full screen: the usual way (it covers Beast Training anyway)
            if ToggleWorldMap then pcall(ToggleWorldMap) else pcall(ShowUIPanel, wm) end
        else
            -- the small map: shown as itself, not as a window the game lines up with others, so Beast Training
            -- (and this panel) stay open beside it
            wm:Show()
        end
    end
    -- the map picks your zone as it opens: switch to the pin's a moment later
    local function show()
        if wm:IsShown() and wm.SetMapID then pcall(wm.SetMapID, wm, mapID) end
    end
    show()
    ns.After(0, show, "Training: showing the panel")
    ns.After(0.1, show, "Training: showing the panel")
end

-- A row's buttons: "Map" pins the spot and opens the map there (green once its spot is the pinned one: then it
-- just opens the map); "Unpin" shows beside it while it's pinned.
local function PaintPin(btn)
    local pinned = IsPinned(btn.beast)
    local fs = btn:GetFontString()
    if fs then
        if pinned then fs:SetTextColor(0.45, 0.85, 0.35) else fs:SetTextColor(1, 0.82, 0) end
    end
    if btn.unpin then btn.unpin:SetShown(pinned and btn:IsShown()) end
end

-- Where zones are, for ordering beasts by how far away they are: each zone's centre in world coordinates, by
-- its name (Petopia's names: "Wailing Caverns (Dungeon)" is the map "Wailing Caverns"). Built once.
local zoneAt
local function WorldPos(mapID, x, y)
    if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return end
    local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x or 0.5, y or 0.5))
    if ok and cont and pos then
        local px, py = XY(pos)
        if R(px) and R(py) then return { c = cont, x = px, y = py } end
    end
end
local function ZonePlaces()
    if zoneAt then return zoneAt end
    zoneAt = {}
    if not (C_Map and C_Map.GetMapChildrenInfo and C_Map.GetBestMapForUnit) then return zoneAt end
    -- the top of the map tree (the cosmic map), from where you are
    local top = C_Map.GetBestMapForUnit("player")
    local info = top and C_Map.GetMapInfo(top)
    while info and info.parentMapID and info.parentMapID > 0 do
        top = info.parentMapID
        info = C_Map.GetMapInfo(top)
    end
    local ok, all = pcall(C_Map.GetMapChildrenInfo, top or 946, nil, true)
    if not (ok and all) then return zoneAt end
    for _, m in ipairs(all) do
        if m.name and not zoneAt[m.name] then
            local at = WorldPos(m.mapID)
            if not at and m.parentMapID then at = WorldPos(m.parentMapID) end   -- (a dungeon: its zone)
            if at then
                at.map = m.mapID
                zoneAt[m.name] = at
            end
        end
    end
    return zoneAt
end

-- Pet trainers, from QuestieDB when it's installed (its public interface for other addons; nothing is copied
-- into Beast Commander). The ids are the pet trainers Questie lists for Forever, the last three Forever's own.
local PET_TRAINERS = { 543, 2878, 2879, 3306, 3545, 3620, 3622, 3624, 3688, 3698, 4320, 10086, 10088, 10089, 10090,
    3702, 254411, 258930 }
local questie, trainers
local function QuestieNpc()
    if questie == nil then
        questie = false
        local get = rawget(_G, "GetLibQuestieDB")
        if type(get) == "function" then
            local ok, lib = pcall(get, 6, ADDON)
            if ok and type(lib) == "table" and lib.Npc then questie = lib.Npc end
        end
    end
    return questie or nil
end

-- The pet trainers who serve your faction: { n, f (faction), l (level), z (zone), m, x, y }. nil without QuestieDB.
local function PetTrainers()
    local npc = QuestieNpc()
    if not npc then return nil end
    if trainers then return trainers end
    trainers = {}
    local mine = (UnitFactionGroup("player") or ""):sub(1, 1)       -- "A" or "H"
    local places = ZonePlaces()
    local function field(name, id)
        local fn = npc[name]
        if type(fn) ~= "function" then return end
        local ok, v = pcall(fn, id)
        if ok then return v end
    end
    for _, id in ipairs(PET_TRAINERS) do
        local name = field("name", id)
        local friendly = field("friendlyToFaction", id)
        if name and (not friendly or mine == "" or tostring(friendly):find(mine, 1, true)) then
            local lv = field("minLevel", id)
            local faction = (friendly == "A" and "Alliance") or (friendly == "H" and "Horde") or "Both"
            for area, spots in pairs(field("spawns", id) or {}) do
                local info = C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
                local zone = type(info) == "table" and info.name or info
                local spot = type(spots) == "table" and spots[1]
                local at = type(zone) == "string" and places[zone]
                local t = { n = name, f = faction, l = lv and tostring(lv) or "", z = zone or "?" }
                if at and spot and spot[1] and spot[2] then
                    t.m, t.x, t.y = at.map, spot[1] / 100, spot[2] / 100
                end
                trainers[#trainers + 1] = t
            end
        end
    end
    return trainers
end

-- Petopia gives a beast's zone, not where it stands; QuestieDB knows its spawns, found by name. QuestieDB's name index
-- is built once, a batch at a time (BuildNameIndexAsync), the first time the panel needs it; until it's ready the
-- rows have no Map button, and the panel refreshes when it is.
local nameIndex                      -- nil: not started; "building"; true: ready; false: unavailable
local spotCache = {}
local function StartNameIndex()
    if nameIndex ~= nil then return end
    local npc = QuestieNpc()
    if not (npc and type(npc.IdsByName) == "function" and type(npc.spawns) == "function") then
        nameIndex = false
        return
    end
    if type(npc.BuildNameIndexAsync) ~= "function" then nameIndex = true return end
    nameIndex = "building"
    -- (smaller batches: 250 names took up to 23 ms in one frame)
    local co = coroutine.create(function() npc.BuildNameIndexAsync(100) end)
    local f = CreateFrame("Frame")
    -- (QuestieDB's own code, run from here: the profiler counts it as Beast Commander's)
    ns.Script(f, "OnUpdate", "Training: QuestieDB name index", function(self)
        local ok = coroutine.resume(co)
        if ok and coroutine.status(co) ~= "dead" then return end
        ns.Script(self, "OnUpdate", "Training: OnUpdate", nil)
        nameIndex = ok and true or false
        if nameIndex and Refresh then Refresh() end
        if nameIndex and ns.Browser and ns.Browser.Refresh then ns.Browser:Refresh() end
    end)
end

local function CleanZone(z)
    return (z:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s*%(%a+%)$", ""))
end

-- Dungeon and raid entrances by name ({ m, x, y } on the zone map outside), from the game's own map data.
local entrances
local function DungeonEntrance(name)
    if not entrances then
        entrances = {}
        local get = C_EncounterJournal and C_EncounterJournal.GetDungeonEntrancesForMap
        if type(get) == "function" then
            for _, at in pairs(ZonePlaces()) do
                local ok, list = pcall(get, at.map)
                for _, e in ipairs(ok and type(list) == "table" and list or {}) do
                    local x, y = XY(e.position)
                    if type(e.name) == "string" and x and not entrances[e.name] then
                        entrances[e.name] = { m = at.map, x = x, y = y }
                    end
                end
            end
        end
    end
    return entrances[name]
end

-- A zone list for the grid: "Blackrock Spire (Dungeon)" shows as the map's dungeon icon and the name.
local ZONE_ICONS = { Dungeon = "|A:Dungeon:13:13|a ", Raid = "|A:Raid:13:13|a " }
local function ZoneLabel(zones)
    if not zones then return "?" end
    local parts = {}
    for z in zones:gmatch("[^;]+") do
        local kind = z:match("%((%a+)%)%s*$")
        parts[#parts + 1] = (ZONE_ICONS[kind] or "") .. CleanZone(z)
    end
    return #parts > 0 and table.concat(parts, ", ") or zones
end

-- QuestieDB matches names exactly, and Petopia's capitals can differ from the game's (Rak'Shiri / Rak'shiri).
local function NameVariants(name)
    local out, seen = {}, {}
    local function add(n) if not seen[n] then seen[n] = true; out[#out + 1] = n end end
    add(name)
    add((name:gsub("([%-'])(%a)", function(p, c) return p .. c:lower() end)))
    add((name:gsub("([%-'])(%a)", function(p, c) return p .. c:upper() end)))
    add((name:gsub("(%a)(%a*)", function(a, b) return a:upper() .. b:lower() end)))
    return out
end

-- The beasts known to teach a rank: Petopia's list, then the finds Beast Commander's players reported (TamingExtra),
-- as { n, f, l, z, x, y (0-100, finds only), find = true }.
local function RankSources(en, rank)
    local out, seen = {}, {}
    local function add(list, find)
        for _, t in ipairs(list or {}) do
            local key = type(t[1]) == "string" and t[1]:lower()
            if key and not seen[key] then
                seen[key] = true
                out[#out + 1] = { n = t[1], f = t[2], l = t[3], z = t[4], x = t[5], y = t[6], find = find }
            end
        end
    end
    add(ns.TamingSources and ns.TamingSources[en] and ns.TamingSources[en][rank], false)
    add(ns.TamingExtra and ns.TamingExtra[en] and ns.TamingExtra[en][rank], true)
    return out
end

-- Where a beast Petopia lists can be found: { m, x, y } for one of its spawns in a zone Petopia names, or nil.
-- Beasts inside a dungeon or raid get its entrance.
local function BeastSpot(name, zones)
    local key = name .. "|" .. (zones or "")
    if spotCache[key] ~= nil then return spotCache[key] or nil end
    for z in (zones or ""):gmatch("[^;]+") do
        if z:find("%((Dungeon)%)") or z:find("%((Raid)%)") then
            local at = DungeonEntrance(CleanZone(z))
            if at then spotCache[key] = at return at end
        end
    end
    if nameIndex ~= true then StartNameIndex() return nil end
    local npc = QuestieNpc()
    local want, any = {}, false
    for z in (zones or ""):gmatch("[^;]+") do want[CleanZone(z)] = true; any = true end
    local places = ZonePlaces()
    local ids
    for _, n in ipairs(NameVariants(name)) do
        local ok, got = pcall(npc.IdsByName, n)
        if ok and type(got) == "table" and #got > 0 then ids = got break end
    end
    local found
    for _, id in ipairs(ids or {}) do
        local ok2, spawns = pcall(npc.spawns, id)
        for area, spots in pairs(ok2 and type(spawns) == "table" and spawns or {}) do
            local info = C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
            local zone = type(info) == "table" and info.name or info
            local at = type(zone) == "string" and places[zone]
            local spot = type(spots) == "table" and spots[1]
            -- (a name can belong to other creatures elsewhere: only a zone Petopia names counts, when it names one)
            if at and spot and tonumber(spot[1]) and spot[1] >= 0 and (want[zone] or not any) then
                found = { m = at.map, x = spot[1] / 100, y = spot[2] / 100 }
                break
            end
        end
        if found then break end
    end
    spotCache[key] = found or false
    return found
end

-- A beast's creature id and whether it's rare, from QuestieDB: { id, rare } or nil (not ready / not known).
-- Prefers the creature in a zone Petopia names (Dungeon / Raid entries: any of that name).
local npcCache = {}
local function BeastNpc(name, zones)
    local key = name .. "|" .. (zones or "")
    if npcCache[key] ~= nil then return npcCache[key] or nil end
    if nameIndex ~= true then StartNameIndex() return nil end
    local npc = QuestieNpc()
    local want = {}
    for z in (zones or ""):gmatch("[^;]+") do want[CleanZone(z)] = true end
    local ids
    for _, n in ipairs(NameVariants(name)) do
        local ok, got = pcall(npc.IdsByName, n)
        if ok and type(got) == "table" and #got > 0 then ids = got break end
    end
    local best, first
    for _, id in ipairs(ids or {}) do
        first = first or id
        local ok, spawns = pcall(npc.spawns, id)
        for area in pairs(ok and type(spawns) == "table" and spawns or {}) do
            local info = C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
            local zone = type(info) == "table" and info.name or info
            if want[zone] then best = id break end
        end
        if best then break end
    end
    local id = best or first
    local found = false
    if id then
        local ok, rank = pcall(npc.rank, id)
        rank = ok and tonumber(rank) or 0
        found = { id = id, rare = rank == 2 or rank == 4, elite = rank == 1 or rank == 2 }  -- (Classic ranks)
    end
    npcCache[key] = found
    return found or nil
end

-- How far a beast is from you (world units; another continent counts as very far, an unknown place furthest).
local FAR, UNKNOWN = 1e6, 2e6
local function Distance(me, b)
    local best
    local function try(at)
        if not (me and at) then return end
        local d = (at.c == me.c) and math.sqrt((at.x - me.x) ^ 2 + (at.y - me.y) ^ 2) or FAR
        if not best or d < best then best = d end
    end
    if b.m and b.x then try(WorldPos(b.m, b.x, b.y)) end
    local places = ZonePlaces()
    for zone in (b.z or ""):gmatch("[^;]+") do
        zone = zone:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s*%(%a+%)$", "")
        try(places[zone])
    end
    return best or UNKNOWN
end
local function MyPlace()
    local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    if not map then return end
    local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
    local x, y
    if pos then x, y = XY(pos) end
    return WorldPos(map, R(x), R(y))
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
    -- the pet: its name, then level, family and loyalty
    win.petName = Text(c, "GameFontNormal")
    win.petName:SetPoint("TOPLEFT", 66, -28)
    win.sub = Text(c, "GameFontHighlightSmall")
    win.sub:SetPoint("LEFT", win.petName, "RIGHT", 8, 0)
    Paint(win.sub, DIM)

    -- training points: a bar with the numbers on it; what teaching the selected rank would use shows in blue
    local label = Text(c, "GameFontNormalSmall")
    label:SetPoint("TOPLEFT", 66, -46)
    label:SetText("Training points")
    local bar = CreateFrame("Frame", nil, c, "BackdropTemplate")
    bar:SetPoint("LEFT", label, "RIGHT", 8, 0)
    bar:SetSize(210, 14)
    bar:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    bar:SetBackdropColor(0.08, 0.08, 0.08, 0.9)
    ns.Look.Accent(bar, 0.5)
    bar.used = ns.Look.Accent(Tex(bar, "ARTWORK"), 1, 0.7)
    bar.used:SetPoint("TOPLEFT", 1, -1)
    bar.used:SetPoint("BOTTOMLEFT", 1, 1)
    bar.prev = Tex(bar, "ARTWORK", COLORS.teach[1], COLORS.teach[2], COLORS.teach[3], 0.85)
    bar.prev:SetPoint("TOPLEFT", bar.used, "TOPRIGHT")
    bar.prev:SetPoint("BOTTOMLEFT", bar.used, "BOTTOMRIGHT")
    bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.text:SetPoint("CENTER", 0, 0)
    local font = bar.text:GetFont()
    if font then bar.text:SetFont(font, 10, "OUTLINE") end
    win.bar = bar
    win.points = Text(c, "GameFontHighlightSmall")
    win.points:SetPoint("LEFT", bar, "RIGHT", 8, 0)
    win.points:SetWordWrap(false)      -- (kept to the space before the ability list: Training.Layout)
end

function Training:PaintPoints()
    if not win then return end
    -- the text beside the bar stops before the ability list's inset
    local d = win.detail
    local left = win.listBox and win.listBox:GetLeft()
    if d and d.statsToggle and d.statsToggle:IsShown() then left = d.statsToggle.label:GetLeft() end
    local right = win.bar:GetRight()
    local room = (left and right) and (left - right - 14) or 200
    win.points:SetWidth(math.max(1, room))
    local subLeft = win.sub:GetLeft()
    if left and subLeft then win.sub:SetWidth(math.max(20, left - subLeft - 8)); win.sub:SetWordWrap(false) end
    local total, used = TrainingPoints()
    local bar = win.bar
    if not total or total <= 0 then
        bar.used:SetWidth(0.01)
        bar.prev:SetWidth(0.01)
        bar.text:SetText(total and "none yet" or "")
        win.points:SetText(total and "Earned as loyalty grows" or "")
        Paint(win.points, DIM)
        return
    end
    local w = bar:GetWidth() - 2
    local free = math.max(0, total - used)
    local prev = math.min(previewTP, free)
    bar.used:SetWidth(math.max(0.01, w * math.min(1, used / total)))
    bar.prev:SetWidth(math.max(0.01, w * prev / total))
    bar.text:SetText(("%d free · %d used · %d total"):format(free, used, total))
    if previewTP > 0 and previewTP <= free and room < 110 then
        -- no room beside the bar: the bar itself says it
        bar.text:SetText(("Rank %d: %d TP, %d left"):format(selRank or 0, previewTP, free - previewTP))
        win.points:SetText("")
    elseif previewTP > 0 and previewTP <= free then
        win.points:SetText(("Rank %d: %d TP, %d left"):format(selRank or 0, previewTP, free - previewTP))
        Paint(win.points, COLORS.teach)
    else
        win.points:SetText("")
    end
end

-- Right: every ability this pet can learn, with a dot per rank and what you can do next.
local function BuildList(c)
    -- The list sits in an inset of its own (Blizzard's inset frame), from just under the title bar to the bottom
    -- bar, on the frame's right; the frame's own inset (the details) ends beside it. Their edges match the
    -- frame's: 6 from the right, 26 from the bottom (ButtonFrameTemplate's inset).
    local okBox, box = pcall(CreateFrame, "Frame", nil, c, "InsetFrameTemplate")
    if not okBox then
        box = CreateFrame("Frame", nil, c)
        Tex(box, "BACKGROUND", 0, 0, 0, 0.35):SetAllPoints()
    end
    if box.Bg then box.Bg:SetAlpha(0.55) end
    box:SetPoint("TOPRIGHT", win, "TOPRIGHT", -6, -24)
    box:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -6, 26)
    box:SetWidth(LIST_W + 12)
    win.listBox = box
    if win.Inset then
        local topLeft
        for i = 1, win.Inset:GetNumPoints() do
            local pt = { win.Inset:GetPoint(i) }
            if pt[1] == "TOPLEFT" then topLeft = pt end
        end
        win.Inset:ClearAllPoints()
        if topLeft then win.Inset:SetPoint(unpack(topLeft)) else win.Inset:SetPoint("TOPLEFT", 4, -60) end
        win.Inset:SetPoint("BOTTOMRIGHT", box, "BOTTOMLEFT", -4, 0)
    end
    local list = CreateFrame("Frame", nil, box)
    list:SetPoint("TOPLEFT", 6, -6)
    list:SetPoint("BOTTOMRIGHT", -6, 6)
    win.list = list

    -- which abilities: ones you know (a rank of), ones you don't, or both
    win.tabs = {}
    local tabW = math.floor((LIST_W - 8) / 3)
    for i, t in ipairs({ { "known", "Known" }, { "unknown", "Unknown" }, { "both", "Both" } }) do
        local b = Button(list, t[2], tabW, function()
            ns.db.trainFilter = t[1]
            offset = 0
            Refresh()
        end)
        b:SetHeight(18)
        b:SetPoint("TOPLEFT", (i - 1) * (tabW + 4), 0)
        b.key = t[1]
        win.tabs[i] = b
    end

    win.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, list)
        row:SetSize(LIST_W, ROW_H)
        row:SetPoint("TOPLEFT", 0, -TAB_H - (i - 1) * ROW_H)
        row.sel = ns.Look.Accent(Tex(row, "BACKGROUND"), 0.22)
        row.sel:SetAllPoints()
        row:SetHighlightTexture(WHITE)
        row:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.06)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.icon:SetPoint("LEFT", 3, 0)
        row.name = Text(row, "GameFontHighlightSmall")
        row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 1)
        row.status = Text(row, "GameFontHighlightSmall", 128)
        row.status:SetPoint("RIGHT", -3, 0)
        row.status:SetJustifyH("RIGHT")
        row.status:SetJustifyV("MIDDLE")
        row.status:SetHeight(ROW_H)
        row.status:SetWordWrap(true)            -- (a long list of families takes two lines)
        row.status:SetMaxLines(2)
        row.pips = {}
        for k = 1, 10 do
            local t = Tex(row, "ARTWORK")
            t:SetSize(5, 5)
            t:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 6 + (k - 1) * 7, 0)
            row.pips[k] = t
        end
        ns.Script(row, "OnClick", "Training: OnClick", function(self) selected = self.en; selRank = nil; Refresh() end)
        win.rows[i] = row
    end
    list:EnableMouseWheel(true)
    ns.Script(list, "OnMouseWheel", "Training: OnMouseWheel", function(_, delta)
        offset = math.max(0, offset - delta)
        Refresh()
    end)
end

-- Left: the ability selected (in Blizzard's list, or in ours).
-------------------------------------------------------------------------------
-- Pet stats: a column on the right of the details pane, beside the rank table: health, armor, stamina and
-- resistances, what training adds to each (grey), and what the selected rank would add (green). Shown when
-- the details pane is wide enough (STATS_MIN); the beast grid always starts below it.
-------------------------------------------------------------------------------
local STATS_W, STATS_MIN, STAT_H = 132, 440, 13
-- Stamina: Forever reports 0 for all five of a pet's stats at every index (/bcmd petstats, 0.27.2), so the row
-- shows only what training adds, with no total. If a later client does report it, the total comes back.
local function PetStamina()
    local v = R(select(2, Call(UnitStat, "pet", rawget(_G, "LE_UNIT_STAT_STAMINA") or 3)))
    if v == 0 then return nil end
    return v
end
-- Resistances: the third value is the effective one (Blizzard's pane shows it; the second is "real").
local function PetResistance(school)
    return R(select(3, Call(UnitResistance, "pet", school)))
end
local STATS = {
    { "Health", function() return R(Call(UnitHealthMax, "pet")) end },
    { "Armor", function() return R(select(2, Call(UnitArmor, "pet"))) end, "Natural Armor" },
    { "Stamina", PetStamina, "Great Stamina" },
    { "head", "Resistance" },
    { "Fire", function() return PetResistance(2) end, "Fire Resistance" },
    { "Nature", function() return PetResistance(3) end, "Nature Resistance" },
    { "Frost", function() return PetResistance(4) end, "Frost Resistance" },
    { "Shadow", function() return PetResistance(5) end, "Shadow Resistance" },
    { "Arcane", function() return PetResistance(6) end, "Arcane Resistance" },
}
local STATS_H = #STATS * STAT_H
-- The column starts at the top of the details pane, just under the top bar, and runs down beside the
-- ability's name and the rank table. Its "Pet stats" toggle sits in the top bar, centred in it and against
-- the right. Offsets are from the details pane's top, which sits 68 below the window's top (the top bar runs
-- from 21 to 60 below it).
local STATS_TOGGLE_Y, STATS_TOP = 27, 0
local STATS_BOTTOM = STATS_TOP - STATS_H

local function StatsOn() return ns.db.trainStats ~= false end

-- What a rank of a stat ability adds ("Stamina increased by 10." -> 10).
local function RankAmount(en, rank)
    if not rank or rank < 1 then return 0 end
    local info = RankInfo(en, rank)
    local desc = type(info.desc) == "string" and info.desc or ""
    return tonumber(desc:match("by (%d+)") or desc:match("(%d+)")) or 0
end

-- Your pet's rank of a trainer ability: its spellbook, else what Beast Training showed as used.
local function PetRankOf(en, book)
    local rank = book[en] or 0
    for r, c in pairs(craft[en] or {}) do
        if c.type == "used" and r > rank then rank = r end
    end
    return rank
end

local function BuildStats(d)
    -- the toggle: a check box and "Pet stats", in the top bar; it stays when the column is hidden
    local t = CreateFrame("CheckButton", nil, d, "UICheckButtonTemplate")
    t:SetSize(20, 20)
    t:SetPoint("RIGHT", d, "TOPRIGHT", 3, STATS_TOGGLE_Y)
    t.label = Text(d, "GameFontNormalSmall")
    t.label:SetPoint("RIGHT", t, "LEFT", 0, 1)
    t.label:SetText("Pet stats")
    t:SetChecked(StatsOn())
    ns.Script(t, "OnClick", "Training: OnClick", function(self)
        ns.db.trainStats = self:GetChecked() and true or false
        if Training.Relayout then Training.Relayout() end
        Refresh()
    end)
    ns.Script(t, "OnEnter", "Training: OnEnter", function(self)
        ShowTip(self, "Pet stats", "Show or hide your pet's health, armor, stamina and resistances beside the "
            .. "rank table.")
    end)
    ns.Script(t, "OnLeave", "Training: OnLeave", function() GameTooltip:Hide() end)
    d.statsToggle = t

    local f = CreateFrame("Frame", nil, d)
    f:SetSize(STATS_W, STATS_H)
    f:SetPoint("TOPRIGHT", 0, STATS_TOP)
    f.bg = Tex(f, "BACKGROUND", 1, 1, 1, 0.04)
    f.bg:SetPoint("TOPLEFT", -6, 2)
    f.bg:SetPoint("BOTTOMRIGHT", 2, -3)
    f.rows = {}
    for i, st in ipairs(STATS) do
        local y = -(i - 1) * STAT_H
        local label = Text(f, st[1] == "head" and "GameFontNormalSmall" or "GameFontHighlightSmall")
        label:SetPoint("TOPLEFT", 0, y)
        if st[1] == "head" then
            label:SetText(st[2])
        else
            label:SetText(st[1])
            Paint(label, DIM)
            f.labels = f.labels or {}
            f.labels[i] = label
            local value = Text(f, "GameFontHighlightSmall")
            value:SetPoint("TOPRIGHT", 0, y)
            value:SetJustifyH("RIGHT")
            f.rows[i] = value
        end
    end
    f:EnableMouse(true)
    ns.Script(f, "OnEnter", "Training: OnEnter", function(self)
        ShowTip(self, "Pet stats", "Your pet's stats now. Grey: what its training adds. Green: what the rank "
            .. "selected on the left would add.")
    end)
    ns.Script(f, "OnLeave", "Training: OnLeave", function() GameTooltip:Hide() end)
    d.stats = f
end

local function PaintStats(d)
    local f = d and d.stats
    if not (f and f:IsShown()) then return end
    local book = PetBook()
    local e = d.entry
    for i, st in ipairs(STATS) do
        local fs = f.rows[i]
        if fs then
            local v = st[2]()
            -- the label carries the extras (trained, and the selected rank's gain); the value is the total
            local label = st[1]
            local en = st[3]
            if en then
                local have = PetRankOf(en, book)
                local trained = RankAmount(en, have)
                if trained > 0 then label = label .. (" |cff8a8a8a+%d|r"):format(trained) end
                if e and e.en == en and selRank and selRank > have then
                    local gain = RankAmount(en, selRank) - trained
                    if gain > 0 then label = label .. (" |cff50ff50+%d|r"):format(gain) end
                end
            end
            f.labels[i]:SetText(label)
            -- (no total when the game doesn't report one: stamina, for pets on Forever)
            fs:SetText(type(v) == "number" and tostring(math.floor(v + 0.5)) or "")
        end
    end
end

local function BuildDetail(c)
    local d = CreateFrame("Frame", nil, c)
    d:SetPoint("TOPLEFT", win.Inset or win, "TOPLEFT", 10, -8)
    d:SetPoint("BOTTOMRIGHT", win.Inset or win.listBox, win.Inset and "BOTTOMRIGHT" or "BOTTOMLEFT", -8, 6)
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
    d.desc:SetPoint("TOPLEFT", d.name, "BOTTOMLEFT", 0, -3)
    d.desc:SetWidth(dw - 40)
    d.desc:SetHeight(26)
    d.desc:SetJustifyV("TOP")
    d.desc:SetWordWrap(true)

    -- what the rank selected needs (teaching is Blizzard's Train button)
    d.status = Text(d, "GameFontHighlightSmall", dw)
    d.status:SetPoint("TOPLEFT", 0, -50)
    d.status:Hide()      -- (the rank table and the training points bar say the same)

    local top = RANK_TOP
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
        row.sel = ns.Look.Accent(Tex(row, "BACKGROUND"), 0.2)
        row.sel:SetAllPoints()
        row:SetHighlightTexture(WHITE)
        row:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.06)
        row.cells = {}
        for k = 1, 4 do
            local fs = Text(row, "GameFontHighlightSmall")
            fs:SetPoint("LEFT", cols[k][2] + 4, 0)
            row.cells[k] = fs
        end
        ns.Script(row, "OnClick", "Training: OnClick", function(self) selRank = self.rank; Refresh() end)
        ns.Script(row, "OnEnter", "Training: OnEnter", function(self)
            if self.desc then ShowTip(self, self.title, self.desc) end
        end)
        ns.Script(row, "OnLeave", "Training: OnLeave", function() GameTooltip:Hide() end)
        d.ranks[i] = row
    end

    local ttop = top - 13 - RANK_ROWS * 14 - 8
    d.tHead = Text(d, "GameFontNormalSmall", dw)
    d.tHead:SetPoint("TOPLEFT", 0, ttop)

    -- the beasts that teach the rank, as a grid; click a column heading to sort by it
    local zoneW = dw - 286 - 102          -- (room for the Map and Unpin buttons)
    d.tCols = {
        { key = "n", title = "Beast", x = 0, w = 150 },
        { key = "f", title = "Family", x = 154, w = 78 },
        { key = "l", title = "Level", x = 234, w = 50 },
        { key = "near", title = "Zone (nearest first)", x = 286, w = zoneW },
    }
    d.tHeader = CreateFrame("Frame", nil, d)
    d.tHeader:SetSize(dw, 16)
    d.tHeader:SetPoint("TOPLEFT", d.tHead, "BOTTOMLEFT", 0, -4)
    Tex(d.tHeader, "BACKGROUND", 1, 1, 1, 0.07):SetAllPoints()
    for _, col in ipairs(d.tCols) do
        local h = CreateFrame("Button", nil, d.tHeader)
        h:SetSize(col.w, 16)
        h:SetPoint("LEFT", col.x, 0)
        h.text = Text(h, "GameFontNormalSmall")
        h.text:SetPoint("LEFT", 3, 0)
        h.text:SetText(col.title)
        ns.Script(h, "OnClick", "Training: OnClick", function() d.tSort = col.key; d.tOffset = 0; Refresh() end)
        col.head = h
    end
    d.tArea = CreateFrame("Frame", nil, d)
    d.tArea:SetPoint("TOPLEFT", d.tHeader, "BOTTOMLEFT", 0, -1)
    d.tArea:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", 0, 16)
    d.tArea:SetClipsChildren(true)
    d.tArea:EnableMouseWheel(true)
    ns.Script(d.tArea, "OnMouseWheel", "Training: OnMouseWheel", function(_, delta)
        d.tOffset = math.max(0, math.min((d.tOffset or 0) - delta * 2, d.tMax or 0))
        Refresh()
    end)
    d.teachers = {}
    for i = 1, TEACHER_ROWS do
        local row = CreateFrame("Frame", nil, d.tArea)
        row:SetSize(dw, TEACHER_H)
        row:EnableMouse(true)
        ns.Script(row, "OnEnter", "Training: OnEnter", function(self)
            if self.beast and not self.beast.trainer and ns.BeastModel then ns.BeastModel:Show(self, self.beast) end
        end)
        ns.Script(row, "OnLeave", "Training: OnLeave", function() if ns.BeastModel then ns.BeastModel:Hide() end end)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * TEACHER_H)
        row.band = Tex(row, "BACKGROUND", 1, 1, 1, (i % 2 == 0) and 0.04 or 0)
        row.band:SetAllPoints()
        row.cells = {}
        for k, col in ipairs(d.tCols) do
            local fs = Text(row, "GameFontHighlightSmall", col.w - 4)
            fs:SetPoint("LEFT", col.x + 3, 0)
            fs:SetWordWrap(false)
            row.cells[k] = fs
        end
        row.pin = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.pin:SetSize(46, 16)
        row.pin:SetPoint("RIGHT")
        row.pin:SetText("Map")
        ns.Script(row.pin, "OnClick", "Training: OnClick", function(self)
            local b = self.beast
            if not b then return end
            if IsPinned(b) or Pin(b) then OpenMapAt(b.m) end
            Refresh()
        end)
        ns.Script(row.pin, "OnEnter", "Training: OnEnter", function(self)
            if not self.beast then return end
            if IsPinned(self.beast) then
                ShowTip(self, "Map", "This spot is pinned: open the map there.")
            else
                ShowTip(self, "Map", "Pin this spot and open the map there.")
            end
        end)
        row.pin.unpin = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.pin.unpin:SetSize(50, 16)
        row.pin.unpin:SetPoint("RIGHT", row.pin, "LEFT", -2, 0)
        row.pin.unpin:SetText("Unpin")
        ns.Script(row.pin.unpin, "OnClick", "Training: OnClick", function()
            if C_Map.ClearUserWaypoint then Call(C_Map.ClearUserWaypoint) end
            Refresh()
        end)
        row.pin.unpin:Hide()
        ns.Script(row.pin, "OnLeave", "Training: OnLeave", function() GameTooltip:Hide() end)
        d.teachers[i] = row
    end
    d.tNote = Text(d, "GameFontHighlightSmall", dw)
    d.tNote:SetPoint("BOTTOMLEFT", 0, 0)
    d.wide = { d.name, d.sub, d.desc, d.status, d.tHead, d.tHeader, d.tNote }
    BuildStats(d)
    d.tNote:SetWordWrap(false)
    Paint(d.tNote, DIM)
end

-------------------------------------------------------------------------------
-- Taming finds: beasts you tamed that knew a rank Petopia doesn't list them for. The game can't send anything
-- over the internet, so the panel offers them as text to copy and paste where the author collects them.
-------------------------------------------------------------------------------
local REPORT_WHERE = "the Beast Commander Discord, #feature-requests (link on the CurseForge page)"

-- { { n, f, l, z, at, ranks = { "Prowl 3", ... } }, ... }, newest tame data first; empty on non-English clients
-- (Petopia's names are English, so every beast would look new there).
local function Finds()
    local out, byName = {}, {}
    if not (GetLocale and GetLocale():find("^en")) then return out end
    for en, ranks in pairs(ns.db.teachers or {}) do
        local a = byEN[en]
        if not (a and a.trainer) then
            for rank, list in pairs(ranks) do
                local known = {}
                for _, t in ipairs(RankSources(en, rank)) do
                    known[t.n:lower()] = true              -- (capitals differ: Rak'Shiri / Rak'shiri)
                end
                for _, b in ipairs(list) do
                    if type(b.n) == "string" and not known[b.n:lower()] then
                        local f = byName[b.n]
                        if not f then
                            f = { n = b.n, f = b.f, l = b.l, z = b.z, ranks = {} }
                            if b.x and b.y then f.at = ("%.1f, %.1f"):format(b.x * 100, b.y * 100) end
                            byName[b.n] = f
                            out[#out + 1] = f
                        end
                        f.ranks[#f.ranks + 1] = ("%s %d"):format(en, rank)
                    end
                end
            end
        end
    end
    table.sort(out, function(x, y) return x.n < y.n end)
    for _, f in ipairs(out) do table.sort(f.ranks) end
    return out
end

local function FindsReport(finds)
    local lines = { ("Beast Commander taming finds (v%s): beast | family | level | zone, where | ranks it knew")
        :format(ns.version or "?") }
    for _, f in ipairs(finds) do
        lines[#lines + 1] = ("%s | %s | %s | %s%s | %s"):format(f.n, f.f or "?", tostring(f.l or "?"), f.z or "?",
            f.at and (" " .. f.at) or "", table.concat(f.ranks, ", "))
    end
    return table.concat(lines, "\n")
end

local function ShowFinds()
    local finds = Finds()
    if not win.findsBox then
        local box = CreateFrame("Frame", nil, win, "BackdropTemplate")
        box:SetSize(560, 220)
        box:SetPoint("CENTER")
        box:SetFrameLevel(win:GetFrameLevel() + 30)
        box:EnableMouse(true)
        box:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        box:SetBackdropColor(0.05, 0.05, 0.06, 0.98)
        ns.Look.Accent(box, 0.6)
        local title = Text(box, "GameFontNormal")
        title:SetPoint("TOPLEFT", 12, -10)
        title:SetText("Taming finds Petopia doesn't list")
        local hint = Text(box, "GameFontHighlightSmall", 536)
        hint:SetPoint("TOPLEFT", 12, -30)
        hint:SetText("Thank you! Ctrl+C to copy, then paste it on " .. REPORT_WHERE
            .. ". Finds that check out are added for everyone in the next version. Esc closes this.")
        local close = CreateFrame("Button", nil, box, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", 2, 2)
        local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 12, -62)
        scroll:SetPoint("BOTTOMRIGHT", -30, 10)
        local eb = CreateFrame("EditBox", nil, scroll)
        eb:SetMultiLine(true)
        eb:SetFontObject("GameFontHighlightSmall")
        eb:SetWidth(510)
        eb:SetAutoFocus(false)
        ns.Script(eb, "OnEscapePressed", "Training: OnEscapePressed", function() box:Hide() end)
        ns.Script(eb, "OnTextChanged", "Training: OnTextChanged", function(self, user)
            if user then self:SetText(box.text or ""); self:HighlightText() end
        end)
        scroll:SetScrollChild(eb)
        box.eb = eb
        win.findsBox = box
    end
    local box = win.findsBox
    box.text = FindsReport(finds)
    box:Show()
    box.eb:SetText(box.text)
    box.eb:SetFocus()
    box.eb:HighlightText()
end

-- The "Report finds (N)" button in the bottom bar: shown only when there's something to report.
function Training.PaintFinds()
    if not (win and win.findsBtn) then return end
    local n = #Finds()
    win.findsBtn:SetShown(n > 0)
    win.findsBtn:SetText(("Report finds (%d)"):format(n))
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
        ns.Script(win.CloseButton, "OnClick", "Training: OnClick", function() Training:Close() end)
    else
        local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -2, -2)
        ns.Script(close, "OnClick", "Training: OnClick", function() Training:Close() end)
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
    if win.Inset and win.Inset.Bg then win.Inset.Bg:SetAlpha(0.55) end
    BuildHeader(c)
    BuildList(c)
    BuildDetail(c)
    ns.Look.Themed(win, { win.Inset or win.detail, win.listBox })
    BuildModel(win.detail)
    -- the bottom bar: thanks to Petopia, and its link (click: a box to copy it from; the game can't open web pages)
    local finds = Button(c, "Report finds", 130, function() ShowFinds() end)
    finds:SetHeight(18)
    -- the bottom bar's middle: 14 up from the frame's bottom edge (its inset ends at 26)
    finds:SetPoint("LEFT", c, "BOTTOMLEFT", 24, 14)    -- (room for the resize grip when docked on the left)
    ns.Script(finds, "OnEnter", "Training: OnEnter", function(self)
        ShowTip(self, "Taming finds", "Beasts you tamed knew ranks that Petopia doesn't list for them. "
            .. "Click to copy a short report, to paste on " .. REPORT_WHERE .. ".")
    end)
    ns.Script(finds, "OnLeave", "Training: OnLeave", function() GameTooltip:Hide() end)
    finds:Hide()
    win.findsBtn = finds
    local browse = Button(c, "Bestiary", 112, function() if ns.Browser then ns.Browser:Toggle() end end)
    browse:SetHeight(18)
    browse:SetPoint("RIGHT", c, "BOTTOMRIGHT", -24, 14)  -- (room for the resize grip)
    ns.Script(browse, "OnEnter", "Training: OnEnter", function(self)
        ShowTip(self, "Bestiary", "Tameable beasts and rares by family and level: a 3D model, where they are, and the ranks they teach.")
    end)
    ns.Script(browse, "OnLeave", "Training: OnLeave", function() GameTooltip:Hide() end)
    -- the thanks, laid out as in the Bestiary: grey words, the site's name as a blue link, centred in the bar
    local holder = CreateFrame("Frame", nil, c)
    holder:SetHeight(14)
    holder:SetPoint("CENTER", c, "BOTTOM", 0, 14)
    local pre = Text(c, "GameFontDisableSmall")
    pre:SetText("Thanks to")
    pre:SetPoint("LEFT", holder, "LEFT", 0, 0)
    local credit = CreateFrame("Button", nil, c)
    local link = Text(credit, "GameFontNormalSmall")
    link:SetPoint("LEFT")
    link:SetText("|cff8fc3ffPetopia Forever|r")
    credit:SetSize(link:GetStringWidth() + 2, 14)
    credit:SetPoint("LEFT", pre, "RIGHT", 4, 0)
    local post = Text(c, "GameFontDisableSmall")
    post:SetText("for the abilities and taming data.")
    post:SetPoint("LEFT", credit, "RIGHT", 4, 0)
    holder:SetWidth(pre:GetStringWidth() + credit:GetWidth() + post:GetStringWidth() + 8)
    ns.Script(credit, "OnEnter", "Training: OnEnter", function(self) ShowTip(self, "Petopia Forever", PETOPIA_URL .. "\nClick to copy the link.") end)
    ns.Script(credit, "OnLeave", "Training: OnLeave", function() GameTooltip:Hide() end)
    ns.Script(credit, "OnClick", "Training: OnClick", function()
        if not win.linkBox then
            local box = CreateFrame("Frame", nil, win, "BackdropTemplate")
            box:SetSize(360, 54)
            box:SetPoint("BOTTOM", 0, 26)
            box:SetFrameLevel(win:GetFrameLevel() + 20)
            box:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
            box:SetBackdropColor(0.05, 0.05, 0.06, 0.98)
            ns.Look.Accent(box, 0.6)
            local hint = Text(box, "GameFontNormalSmall")
            hint:SetPoint("TOPLEFT", 10, -7)
            hint:SetText("Ctrl+C to copy, then paste it in your browser. Esc closes this.")
            local eb = CreateFrame("EditBox", nil, box, "InputBoxTemplate")
            eb:SetSize(330, 20)
            eb:SetPoint("BOTTOMLEFT", 16, 8)
            eb:SetAutoFocus(false)
            ns.Script(eb, "OnEscapePressed", "Training: OnEscapePressed", function() box:Hide() end)
            ns.Script(eb, "OnTextChanged", "Training: OnTextChanged", function(self, user)
                if user then self:SetText(PETOPIA_URL); self:HighlightText() end
            end)
            local close = CreateFrame("Button", nil, box, "UIPanelCloseButton")
            close:SetSize(22, 22)
            close:SetPoint("TOPRIGHT", 1, 1)
            box.eb = eb
            win.linkBox = box
        end
        win.linkBox:Show()
        win.linkBox.eb:SetText(PETOPIA_URL)
        win.linkBox.eb:SetFocus()
        win.linkBox.eb:HighlightText()
    end)
    win:Hide()
end

-- The details pane takes any width past the default; the ability list keeps its own.
local function LayoutWidth()
    local d = win.detail
    if not d then return end
    local dw = math.floor((win:GetWidth() or W) - LIST_W - 46)
    local extra = math.max(0, dw - (W - LIST_W - 46))
    for _, w in ipairs(d.wide) do w:SetWidth(dw) end
    d.name:SetWidth(dw - 40); d.sub:SetWidth(dw - 40); d.desc:SetWidth(dw - 40)
    -- the stats column, beside the rank table, when there's room
    local room = UnitExists("pet") and dw >= STATS_MIN
    d.statsToggle:SetShown(room)
    d.statsToggle.label:SetShown(room)
    d.statsToggle:SetChecked(StatsOn())
    d.stats:SetShown(room and StatsOn())
    local rowW = d.stats:IsShown() and (dw - STATS_W - 12) or dw
    -- the column also runs beside the ability's name and description
    d.name:SetWidth(rowW - 40); d.sub:SetWidth(rowW - 40); d.desc:SetWidth(rowW - 40)
    for _, row in ipairs(d.ranks) do
        row:SetWidth(rowW)
        row.cells[4]:SetWidth(rowW - 142)
        row.cells[4]:SetWordWrap(false)
    end
    -- the ability list: as many rows as fit its inset (less the tabs and padding)
    win.visRows = math.max(5, math.min(ROWS, math.floor(((win:GetHeight() or H) - 24 - 26 - TAB_H - 8) / ROW_H)))
    -- the beast grid: Beast and Zone share the extra width
    local beastW = 150 + math.floor(extra * 0.35)
    local cols = d.tCols
    cols[1].w = beastW
    cols[2].x = beastW + 4
    cols[3].x = cols[2].x + 80
    cols[4].x = cols[3].x + 52
    cols[4].w = dw - cols[4].x - 102
    for _, col in ipairs(cols) do
        col.head:SetWidth(col.w)
        col.head:ClearAllPoints()
        col.head:SetPoint("LEFT", col.x, 0)
    end
    for _, row in ipairs(d.teachers) do
        row:SetWidth(dw)
        for k, col in ipairs(cols) do
            local fs = row.cells[k]
            fs:SetWidth(col.w - 4)
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", col.x + 3, 0)
        end
    end
    Training:PaintPoints()
end

Training.Relayout = function() LayoutWidth() end

local function BuildGrip()
    local grip = CreateFrame("Button", nil, win)
    grip:SetSize(16, 16)
    grip:SetFrameLevel(win:GetFrameLevel() + 20)
    grip.tex = grip:CreateTexture(nil, "OVERLAY")
    grip.tex:SetAllPoints()
    grip.tex:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    local hl = grip:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPoint("BOTTOMRIGHT", -4, 4)
    -- drag the outer corner: wider, and taller or shorter (the panel stays docked by its top to Blizzard's
    -- window); double-click it to go back to the default size, matching Blizzard's window
    ns.Script(grip, "OnMouseDown", "Training: OnMouseDown", function(self)
        local scale = win:GetEffectiveScale()
        local x0, y0 = GetCursorPosition()
        self.startX, self.startY = x0 / scale, y0 / scale
        self.startW, self.startH = win:GetWidth(), win:GetHeight()
        ns.Script(self, "OnUpdate", "Training: resize", function()
            local x, y = GetCursorPosition()
            x, y = x / scale, y / scale
            local dx = win.leftSide and (self.startX - x) or (x - self.startX)
            local w = math.floor(math.max(W, math.min(MAX_W, self.startW + dx)))
            local h = math.floor(math.max(MIN_H, math.min(MAX_H, self.startH + (self.startY - y))))
            if w ~= math.floor(win:GetWidth() + 0.5) or h ~= math.floor(win:GetHeight() + 0.5) then
                win:SetSize(w, h)
                LayoutWidth()
                Refresh()
            end
        end)
    end)
    ns.Script(grip, "OnMouseUp", "Training: OnMouseUp", function(self)
        ns.Script(self, "OnUpdate", "Training: OnUpdate", nil)
        ns.db.trainWidth = math.floor(win:GetWidth() + 0.5)
        ns.db.trainHeight = math.floor(win:GetHeight() + 0.5)
    end)
    ns.Script(grip, "OnDoubleClick", "Training: OnDoubleClick", function()
        ns.db.trainWidth, ns.db.trainHeight = nil, nil
        win:SetWidth(W)
        if win.dockedTo then win:SetHeight(win.dockedTo:GetHeight() or H) end
        LayoutWidth()
        Refresh()
    end)
    ns.Script(grip, "OnEnter", "Training: OnEnter", function(self)
        ShowTip(self, "Resize", "Drag to resize. Double-click to go back to the default size.")
    end)
    ns.Script(grip, "OnLeave", "Training: OnLeave", function() GameTooltip:Hide() end)
    win.grip = grip
end

-- Beside Blizzard's window: on its right, or its left when there's no room.
local function Dock(f)
    win:ClearAllPoints()
    win:SetFrameStrata(f:GetFrameStrata())
    local right = f:GetRight()
    local screen = UIParent:GetRight()
    local width = win:GetWidth() or W
    win.leftSide = right and screen and right * f:GetEffectiveScale() / UIParent:GetEffectiveScale() + width + 4 > screen
    if win.leftSide then
        win:SetPoint("TOPRIGHT", f, "TOPLEFT", -2, 0)
    else
        win:SetPoint("TOPLEFT", f, "TOPRIGHT", 2, 0)
    end
    win.dockedTo = f
    local saved = tonumber(ns.db.trainHeight)
    win:SetHeight(saved and math.max(MIN_H, math.min(MAX_H, saved)) or f:GetHeight() or H)
    if win.grip then
        win.grip:ClearAllPoints()
        if win.leftSide then
            win.grip:SetPoint("BOTTOMLEFT", 4, 4)
            win.grip.tex:SetTexCoord(1, 0, 0, 1)
        else
            win.grip:SetPoint("BOTTOMRIGHT", -4, 4)
            win.grip.tex:SetTexCoord(0, 1, 0, 1)
        end
    end
end

-------------------------------------------------------------------------------
-- Filling it in
-------------------------------------------------------------------------------
-- An ability counts as known when you know a rank of it, or your pet has it.
local function KnownAbility(e)
    return e.youMax > 0 or e.petHas or e.pet > 0
end

local function FillList(level, free)
    local filter = ns.db.trainFilter or "both"
    for _, b in ipairs(win.tabs) do
        if b.key == filter then b:LockHighlight() else b:UnlockHighlight() end
    end
    local shown = {}
    for _, e in ipairs(model) do
        local known = KnownAbility(e) and true or false
        if filter == "both" or (filter == "known") == known then shown[#shown + 1] = e end
    end
    local fit = win.visRows or 14
    offset = math.max(0, math.min(offset, #shown - fit))
    for i, row in ipairs(win.rows) do
        local e = i <= fit and shown[i + offset]
        if e then
            row.en = e.en
            row.icon:SetTexture(e.icon)
            row.name:SetText(e.name)
            Paint(row.name, e.cannot and DIM or { 1, 1, 1 })
            row.icon:SetDesaturated(e.cannot and true or false)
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
    if e.cannot then
        local fam = e.a and e.a.fam
        sub = ("Not for your %s · learned by %s"):format((e.family or "pet"):lower(),
            type(fam) == "table" and table.concat(fam, ", ") or "every family")
    elseif e.pet > 0 then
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
    d.sub:SetText("")
    d.sub:Hide()       -- (the line under the name is what the ability does)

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

    -- beasts that teach the chosen rank: the ones you tamed (with where you stood: a map pin) and Petopia's
    -- list, nearest you first. The heading sits just under the rank table; the list scrolls with the wheel.
    local shownRanks = math.min(e.maxRank or RANK_ROWS, RANK_ROWS)
    d.tHead:ClearAllPoints()
    local below = RANK_TOP - 13 - shownRanks * 14 - 8
    if d.stats:IsShown() then below = math.min(below, STATS_BOTTOM - 10) end
    d.tHead:SetPoint("TOPLEFT", 0, below)
    PaintStats(d)
    local mine = (ns.db.teachers[e.en] or {})[selRank] or {}
    local unrankedBeasts = (ns.db.teachers[e.en] or {})[0] or {}
    for _, row in ipairs(d.teachers) do row:Hide() end
    d.tNote:SetText("")
    if d.tKey ~= e.en .. selRank then d.tOffset, d.tKey = 0, e.en .. selRank end
    local me = R(UnitLevel("player")) or 60
    local here = MyPlace()
    local beasts, seenName = {}, {}
    d.tCols[1].head.text:SetText(e.trainer and "Pet trainer" or "Beast")
    d.tCols[2].head.text:SetText(e.trainer and "Serves" or "Family")
    if e.trainer then
        local list = PetTrainers()
        if not list then
            d.tHead:SetText(("Rank %d: from a pet trainer in a capital city"):format(selRank))
            d.tNote:SetText("Install QuestieDB to see where the pet trainers are, with map pins.")
            d.tHeader:Hide()
            return
        end
        for _, t in ipairs(list) do
            beasts[#beasts + 1] = { n = t.n, f = t.f, l = t.l, z = t.z, m = t.m, x = t.x, y = t.y, trainer = true }
        end
    end
    d.tHeader:Show()
    for _, b in ipairs(e.trainer and {} or (#mine > 0 and mine or unrankedBeasts)) do
        beasts[#beasts + 1] = { n = b.n, l = b.l, z = b.z, m = b.m, x = b.x, y = b.y, unknown = #mine == 0 }
        seenName[b.n] = true
    end
    local listed = (not e.trainer) and RankSources(e.en, selRank) or {}
    for _, t in ipairs(listed) do
        if not seenName[t.n] then
            -- a find comes with where it was tamed; otherwise one of its spawns, from QuestieDB
            local place = t.x and ZonePlaces()[CleanZone(t.z or "")]
            local at = place and { m = place.map, x = t.x / 100, y = t.y / 100 } or BeastSpot(t.n, t.z)
            beasts[#beasts + 1] = { n = t.n, f = t.f, l = t.l, z = t.z, m = at and at.m, x = at and at.x,
                y = at and at.y, find = t.find }
        end
    end
    for _, b in ipairs(beasts) do
        local lo, hi = tostring(b.l or ""):match("^(%d+)%-?(%d*)$")
        lo = tonumber(lo) or 0
        b.lo = lo
        b.high = not b.trainer and lo > me               -- (above your level: can't be tamed yet)
        b.gap = b.high and (lo - me) or math.max(0, me - (tonumber(hi) or lo))
        b.dist = Distance(here, b)
    end
    local by = d.tSort or "near"
    table.sort(beasts, function(a, b)
        if by == "n" and a.n ~= b.n then return a.n < b.n end
        if by == "f" and (a.f or "~") ~= (b.f or "~") then return (a.f or "~") < (b.f or "~") end
        if by == "l" and a.lo ~= b.lo then return a.lo < b.lo end
        if a.dist ~= b.dist then return a.dist < b.dist end
        if a.gap ~= b.gap then return a.gap < b.gap end
        return a.n < b.n
    end)
    for _, col in ipairs(d.tCols) do Paint(col.head.text, col.key == by and GOLD or DIM) end

    if e.trainer then
        d.tHead:SetText(("Rank %d: from a pet trainer (%d), data from QuestieDB"):format(selRank, #beasts))
    elseif Knows(e.en, selRank) or selRank == e.pet then
        d.tHead:SetText(("Beasts with rank %d (%d)"):format(selRank, #beasts))
    else
        d.tHead:SetText(("Learn rank %d by taming (%d)"):format(selRank, #beasts))
    end
    local fit = math.max(1, math.min(TEACHER_ROWS, math.floor((d.tArea:GetHeight() or 0) / TEACHER_H)))
    d.tMax = math.max(0, #beasts - fit)
    d.tOffset = math.min(d.tOffset or 0, d.tMax)
    for i = 1, fit do
        local row, b = d.teachers[i], beasts[i + d.tOffset]
        if b then
            row.cells[1]:SetText(b.n .. (b.unknown and " |cffa8a294(rank ?)|r" or "")
                .. (b.find and " |cff8fc3ff*|r" or ""))
            row.cells[2]:SetText(b.f or "–")
            row.cells[3]:SetText(b.l or "?")
            Paint(row.cells[3], b.high and { 1, 0.38, 0.38 } or { 1, 1, 1 })
            row.cells[4]:SetText(ZoneLabel(b.z))
            Paint(row.cells[2], DIM)
            Paint(row.cells[4], DIM)
            row.pin.beast = b
            row.beast = b
            row.pin:SetShown(b.m and b.x and true or false)
            PaintPin(row.pin)
            row:Show()
        end
    end
    local how = e.trainer and "Buy the rank from one, then teach it here."
        or "Tame one and let it use the ability once; then you know the rank."
    for _, b in ipairs(beasts) do
        if b.find then how = how .. " |cff8fc3ff*|r reported by players." break end
    end
    if #beasts > fit then
        d.tNote:SetText(("%d–%d of %d, scroll for more. %s"):format(d.tOffset + 1,
            math.min(#beasts, d.tOffset + fit), #beasts, how))
    elseif #beasts > 0 then
        d.tNote:SetText(how)
    else
        d.tNote:SetText(e.trainer and "No pet trainer found for this rank."
            or "Petopia doesn't know a beast that teaches this rank yet (often new Forever ranks).")
    end
end

Refresh = function()
    if not (win and win:IsShown()) then return end
    local ok, m = ns.Try("Training: refresh, the abilities (Model)", Model)
    model = ok and m or model or {}
    ns.Try("Training: refresh, finds button", Training.PaintFinds)
    local level = R(UnitLevel("pet"))
    local total, used = TrainingPoints()
    local free = total and (total - used) or nil

    -- Beast Commander's logo in the portrait circle
    local logo = ns.MEDIA .. "logo"
    if not (win.SetPortraitToAsset and pcall(win.SetPortraitToAsset, win, logo)) then
        local tex = win.GetPortrait and win:GetPortrait()
        if tex then
            if SetPortraitToTexture then pcall(SetPortraitToTexture, tex, logo) else tex:SetTexture(logo) end
        end
    end
    ns.Try("Training: refresh, pet model", PaintModel)
    win:SetTitle("Beast Commander")
    local fam = R(UnitCreatureFamily("pet"))
    local loyalty = ns.Look and ns.Look.Loyalty and ns.Look.Loyalty()
    win.petName:SetText(UnitName("pet") or "No pet")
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
    ns.Try("Training: refresh, ability list", FillList, level, free)
    ns.Try("Training: refresh, details and beasts", FillDetail, found, level, free)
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
            hooksecurefunc(fn, function() ns.After(0, FollowSelection, "Training: following the selection") end)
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
        ns.Look.Accent(m, 0.12, 1, true)
        ns.Look.Accent(m, 0.9)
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
        ns.Script(marker, "OnUpdate", "Training: row marks", function(self, elapsed)
            self.t = (self.t or 0) + elapsed
            if self.t < 0.1 then return end
            self.t = 0
            if not pcall(PlaceMarks) then HideMarks(1) end
        end)
        ns.HookScript(win, "OnHide", "Training: OnHide", function()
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
    if not win.grip then
        BuildGrip()
        local saved = tonumber(ns.db.trainWidth)
        if saved then win:SetWidth(math.max(W, math.min(MAX_W, saved))) end
    end
    LayoutWidth()
    HookSelection()
    if not hideHooked[f] then
        hideHooked[f] = true
        ns.HookScript(f, "OnHide", "Training: OnHide", function() if win then win:Hide() end end)
    end
    Dock(f)
    LayoutWidth()          -- (again: the height is set by Dock)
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
-------------------------------------------------------------------------------
-- Learning: while your pet knows a rank you haven't learned yet (you learn it when your pet uses it), the
-- ring badges that ability's slice (Ring:PaintLearning, from ns.Learning.map); chat says when you've learned
-- it. /bcmd learning opens a small box listing them.
-------------------------------------------------------------------------------
local Learn = { pet = nil, wanted = {} }

-- The ranks your pet has that you don't know: { { en, rank }, ... } (not trainer abilities).
local function Learning()
    local out = {}
    for en, rank in pairs(PetBook()) do
        local a = byEN[en]
        if rank and rank > 0 and a and not a.trainer and not Knows(en, rank) then out[#out + 1] = { en, rank } end
    end
    table.sort(out, function(x, y) return x[1] < y[1] end)
    return out
end

local function LearnBox()
    if Learn.box then return Learn.box end
    local f = CreateFrame("Frame", "BeastCommanderLearning", UIParent, "BackdropTemplate")
    f:SetSize(250, 60)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    ns.Script(f, "OnDragStart", "Training: OnDragStart", f.StartMoving)
    ns.Script(f, "OnDragStop", "Training: OnDragStop", function(self)
        self:StopMovingOrSizing()
        local pt, _, rp, x, y = self:GetPoint()
        ns.db.learnPos = { pt, rp, x, y }
    end)
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    f:SetBackdropColor(0.05, 0.05, 0.06, 0.88)
    ns.Look.Accent(f, 0.7)
    local pos = ns.db.learnPos
    if type(pos) == "table" and pos[1] then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else f:SetPoint("TOP", UIParent, "TOP", 0, -150) end
    f.title = Text(f, "GameFontNormal")
    f.title:SetPoint("TOPLEFT", 10, -8)
    f.title:SetPoint("RIGHT", -24, 0)
    f.title:SetWordWrap(false)
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", 1, 1)
    ns.Script(close, "OnClick", "Training: OnClick", function() f:Hide() end)
    f.rows = {}
    f.hint = Text(f, "GameFontDisableSmall", 230)
    ns.Script(f, "OnEnter", "Training: OnEnter", function(self)
        ShowTip(self, "Learning from your pet", "You learn a rank your pet knows when your pet uses it: cast it, "
            .. "or leave autocast on and fight. The ring marks those slices with a book. Drag this box to move it.")
    end)
    ns.Script(f, "OnLeave", "Training: OnLeave", function() GameTooltip:Hide() end)
    f:Hide()
    Learn.box = f
    return f
end

local function ShowLearn(title, list, hint, color)
    local f = LearnBox()
    f.title:SetText(title)
    Paint(f.title, color or GOLD)
    local y = -28
    for i, item in ipairs(list) do
        local row = f.rows[i]
        if not row then
            row = CreateFrame("Frame", nil, f)
            row:SetSize(230, 18)
            row.icon = row:CreateTexture(nil, "ARTWORK")
            row.icon:SetSize(16, 16)
            row.icon:SetPoint("LEFT")
            row.text = Text(row, "GameFontHighlightSmall", 210)
            row.text:SetPoint("LEFT", 20, 0)
            f.rows[i] = row
        end
        local a = byEN[item[1]]
        row.icon:SetTexture(a and a.teach and SpellIcon(a.teach[item[2]] or a.teach[1]) or QUESTION)
        row.text:SetText(("%s %d%s"):format(a and LocalName(a) or item[1], item[2], item[3] or ""))
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 10, y)
        row:Show()
        y = y - 18
    end
    for i = #list + 1, #f.rows do f.rows[i]:Hide() end
    f.hint:ClearAllPoints()
    f.hint:SetPoint("TOPLEFT", 10, y - 4)
    f.hint:SetText(hint)
    f:SetHeight(-y + 10 + (f.hint:GetStringHeight() or 12))
    f:Show()
end

ns.Learning = { map = {} }

function Learn.Update(showBox)
    local name = R(UnitName("pet"))
    if not (type(name) == "string" and name ~= "" and UnitExists("pet")) then
        ns.Learning.map = {}
        if ns.Ring and ns.Ring.PaintLearning then ns.Ring:PaintLearning() end
        if Learn.box then Learn.box:Hide() end
        return
    end
    if name ~= Learn.pet then Learn.pet, Learn.wanted = name, {} end
    local list = Learning()
    local map = {}
    for _, item in ipairs(list) do
        local a = byEN[item[1]]
        local label = ("%s %d"):format(a and LocalName(a) or item[1], item[2])
        map[a and LocalName(a) or item[1]] = { en = item[1], rank = item[2], label = label }
        Learn.wanted[item[1] .. " " .. item[2]] = item
    end
    ns.Learning.map = map
    -- just learned: the ranks this pet was teaching that you know now
    local learned, names, labels = {}, {}, {}
    for key, item in pairs(Learn.wanted) do
        if Knows(item[1], item[2]) then
            local a = byEN[item[1]]
            local lname = a and LocalName(a) or item[1]
            learned[#learned + 1] = { item[1], item[2], "  |cff73d95alearned|r" }
            names[lname] = true
            labels[#labels + 1] = ("%s %d"):format(lname, item[2])
            Learn.wanted[key] = nil
        end
    end
    if #labels > 0 then
        table.sort(labels)
        local more = #list > 0 and "" or " You can switch back to your usual pet."
        ns.Print(("You've learned %s from %s.%s"):format(table.concat(labels, ", "), name, more))
        if ns.Ring and ns.Ring.FlashLearned then ns.Ring:FlashLearned(names) end
    end
    if ns.Ring and ns.Ring.PaintLearning then ns.Ring:PaintLearning() end
    -- the box: only when asked for (/bcmd learning), and kept current while it's open
    if showBox or (Learn.box and Learn.box:IsShown()) then
        if #list > 0 then
            ShowLearn(("Learning from %s"):format(name), list, "Have your pet use these until you learn them.")
        elseif #learned > 0 then
            ShowLearn(("Learned from %s"):format(name), learned, "All done: you can switch back to your usual pet.",
                { 0.45, 0.85, 0.35 })
        elseif showBox then
            if Learn.box then Learn.box:Hide() end
            ns.Print(("%s isn't teaching you anything right now."):format(name))
        end
    end
end

-- /bcmd petstats: what the game reports for your pet's stats, and the trained ranks it sees.
ns.debug.petstats = function()
    if not UnitExists("pet") then ns.Print("No pet out.") return end
    local function show(...) local t = {} for i = 1, select("#", ...) do t[i] = ns.Show((select(i, ...))) end return table.concat(t, ", ") end
    ns.Print("Health max: " .. show(Call(UnitHealthMax, "pet")))
    ns.Print("Armor (base, effective, armor, +, -): " .. show(Call(UnitArmor, "pet")))
    -- every stat index, with the name the game gives it, to see which one is stamina here
    ns.Print("LE_UNIT_STAT_STAMINA = " .. tostring(rawget(_G, "LE_UNIT_STAT_STAMINA")))
    for i = 1, 5 do
        ns.Print(("Stat %d %s (base, total, +, -): %s"):format(i, tostring(rawget(_G, "SPELL_STAT" .. i .. "_NAME")),
            show(Call(UnitStat, "pet", i))))
    end
    for school, name in pairs({ [2] = "Fire", [3] = "Nature", [4] = "Frost", [5] = "Shadow", [6] = "Arcane" }) do
        ns.Print(name .. " resistance (base, real, effective, bonus): " .. show(Call(UnitResistance, "pet", school)))
    end
    local book = PetBook()
    for _, st in ipairs(STATS) do
        if st[3] then
            local have = PetRankOf(st[3], book)
            ns.Print(("%s: rank %d (book %s), adds %d"):format(st[3], have, tostring(book[st[3]]), RankAmount(st[3], have)))
        end
    end
end

ns.debug.learning = function()
    Learn.Update(true)
end
ns.Learning.Refresh = function() Learn.Update() end

function Training:Init()
    local function SafeShow()
        local ok, err = pcall(OnCraftShow)
        if not ok then diag.result = "error"; ns.ReportError(err) end
    end
    ns.On("CRAFT_SHOW", function()
        diag.craftShow = diag.craftShow + 1
        ns.After(0, SafeShow, "Training: opening the panel")
    end)
    -- Blizzard's craft window itself, in case the event comes before or without it
    local function HookCraftFrame()
        local f = rawget(_G, "CraftFrame")
        if f and not diag.hookedFrame then
            diag.hookedFrame = true
            ns.HookScript(f, "OnShow", "Training: OnShow", function()
                if not (win and win:IsShown()) then ns.After(0, SafeShow, "Training: opening the panel") end   -- (SafeShow checks it's Beast Training)
            end)
        end
    end
    HookCraftFrame()
    ns.On("ADDON_LOADED", HookCraftFrame)

    -- After casting Beast Training: if our window isn't up, say what the game showed instead (once a session)
    ns.OnUnit("UNIT_SPELLCAST_SUCCEEDED", "player", function(_, _, _, spellID)
        if R(spellID) ~= BEAST_TRAINING then return end
        ns.After(0.8, function()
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
        ns.After(0, function()
            local ok, err = pcall(OnTrainerShow)
            if not ok then diag.result = "error"; ns.ReportError(err) end
        end, "Training: opening the panel")
    end)
    -- the map pin moved (here or elsewhere): the Map buttons say whether their spot is the pinned one
    ns.On("USER_WAYPOINT_UPDATED", function() if win and win:IsShown() then Refresh() end end)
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
    -- (one rescan for a burst of events: the pet bar can update many times a second in a fight)
    local rescanPending
    local function Later()
        if rescanPending then return end
        rescanPending = true
        ns.After(0.3, function() rescanPending = nil; Training.Rescan() end, "Training: rescan")
    end
    ns.OnUnit("UNIT_PET", "player", function()
        ns.After(1.5, RecordTame, "Training: recording a tame")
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
        ns.After(1, function() scanning = nil; ScanKnown(); Training.Rescan(); Learn.Update() end,
            "Training: reading your known ranks")
    end)
    ns.After(3, function() ScanKnown(); Learn.Update() end, "Training: reading your known ranks")
    ns.OnUnit("UNIT_PET", "player", function() ns.After(1, function() Learn.Update() end, "Training: learning check") end)
    -- training points spent or gained
    ns.On("UNIT_PET_TRAINING_POINTS", Later)
    -- the stats column follows the pet's stats while the panel is open
    local function Stats() if win and win:IsShown() then PaintStats(win.detail) end end
    ns.OnUnit("UNIT_STATS", "pet", Stats)
    ns.OnUnit("UNIT_RESISTANCES", "pet", Stats)
    ns.OnUnit("UNIT_MAXHEALTH", "pet", Stats)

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

-------------------------------------------------------------------------------
-- For the Beast Browser (Browser.lua) and the model tooltip
-------------------------------------------------------------------------------
ns.TrainingAPI = {
    byEN = byEN, LocalName = LocalName, SpellIcon = SpellIcon, Knows = Knows, FamilyHas = FamilyHas,
    RankSources = RankSources, BeastSpot = BeastSpot, BeastNpc = BeastNpc, StartNameIndex = StartNameIndex,
    NameIndexReady = function() return nameIndex == true end, HasQuestie = function() return QuestieNpc() ~= nil end,
    Pin = Pin, IsPinned = IsPinned, OpenMapAt = OpenMapAt, Distance = Distance, MyPlace = MyPlace,
    ZoneLabel = ZoneLabel, ZonePlaces = ZonePlaces, CleanZone = CleanZone, PetFamilyEN = PetFamilyEN,
    ShowTip = ShowTip, Call = Call,
}
