-- The ring: the pet's portrait in the middle (click: Attack, right-click: Follow; Call Pet / Revive Pet
-- when there's no live pet), pet health around it, and one outer ring of segments: four pet abilities across the top, movement
-- (Follow / Move To) on the right, Mend / Revive / Call Pet at the bottom and stance (Assist / Defensive / Passive) on the left.
--
-- Buttons are secure (they cast in combat). Each segment's button is a square in the middle of the
-- segment (frames are rectangles; squares keep neighbours from overlapping), and the art is drawn
-- separately from masks. The stance and movement buttons step through their commands on each click: a
-- secure snippet picks the next command just before the click runs, so it works in combat too.
local _, ns = ...

local Ring = ns.RegisterModule("Ring", {})

-- Geometry in pixels at scale 1: must match tools/make_textures.py.
local SIZE = 208
local ICON_R = 74             -- segment icons (segments run 58 .. 92)
local BIG_ICON_R, BIG_ICON = 79, 32 -- a larger ability slice (58 .. 100, not on autocast): icon radius, size
local MODE_ICON = { [2] = 28, [3] = 26 } -- stance / movement: every mode's icon across the slice (by count)
local PORTRAIT = 84           -- centre disc is r 44
local TICKS = 60              -- health ring pieces (healthring.tga cut by wedges/wedge_<i>.tga)
local EDGE_ALPHA = 0.75       -- segment outlines
local WHITE = "Interface\\Buttons\\WHITE8X8"
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local AUTOCAST = { 0.94, 0.62, 0.15 }

local MOVE_A0, MOVE_SHORT_A0 = 80, 114  -- where the movement slice starts: alone, or after the Dash slice
local SEGMENTS = {
    { key = "growl", a0 = -80, a1 = -40, kind = "ability", n = 1, hit = 30 },
    { key = "claw", a0 = -40, a1 = 0, kind = "ability", n = 2, hit = 30 },
    { key = "bite", a0 = 0, a1 = 40, kind = "ability", n = 3, hit = 30 },
    { key = "dash", a0 = 40, a1 = 80, kind = "ability", n = 4, hit = 30 },
    -- Dash's own slice: shown, with movement narrowed to 114 .. 160, when the pet knows Dash but doesn't have
    -- it among the four abilities on its bar (Ring:LayoutDash). Hidden otherwise.
    { key = "sprint", a0 = 80, a1 = 114, kind = "dash", hit = 28 },
    { key = "move", a0 = 80, a1 = 160, kind = "move", hit = 32 },
    { key = "mend", a0 = 160, a1 = 200, kind = "mend", hit = 32 },
    { key = "stance", a0 = 200, a1 = 280, kind = "stance", hit = 32 },
}

local SPELL = { call = 883, revive = 982, mend = 136, feed = 6991, train = 5149, dismiss = 2641, dash = 23099,
    tame = 1515, trap = 1499 }
local SPELL_EN = { call = "Call Pet", revive = "Revive Pet", mend = "Mend Pet", feed = "Feed Pet",
    train = "Beast Training", dismiss = "Dismiss Pet", dash = "Dash", tame = "Tame Beast", trap = "Freezing Trap" }

local function SpellName(key)
    local n = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(SPELL[key])
    return n or SPELL_EN[key]
end

local function SpellIcon(key)
    return C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(SPELL[key]) or 134400
end

Ring.SPELL, Ring.SpellName, Ring.SpellIcon = SPELL, SpellName, SpellIcon

-- A pet bar texture is often a global's name ("PET_ATTACK_TEXTURE"): resolve it.
local function Icon(tex, fallbackGlobal)
    if type(tex) == "string" and rawget(_G, tex) then return rawget(_G, tex) end
    if tex then return tex end
    return fallbackGlobal and rawget(_G, fallbackGlobal) or 134400
end

local function Polar(angle, r)
    local a = math.rad(angle)
    return r * math.sin(a), r * math.cos(a)
end

-- The commands a cycling button steps through, in order. Filled from the pet bar (Assist on Forever's
-- client, Aggressive on clients without it; Move To, or Stay without it).
local STANCES = {
    { token = "PET_MODE_ASSIST", alt = "PET_MODE_AGGRESSIVE", cmd = "/petassist", altCmd = "/petaggressive",
      label = "Assist", tex = "PET_ASSIST_TEXTURE", altTex = "PET_AGGRESSIVE_TEXTURE", color = { 0.22, 0.54, 0.87 } },
    -- (Forever's pet bar calls it PET_MODE_DEFENSIVEASSIST: seen in /beastcommander pet)
    { token = "PET_MODE_DEFENSIVEASSIST", alt = "PET_MODE_DEFENSIVE", cmd = "/petdefensive", altCmd = "/petdefensive",
      label = "Defensive", tex = "PET_DEFENSIVE_TEXTURE", altTex = "PET_DEFENSIVE_TEXTURE", color = { 0.94, 0.62, 0.15 } },
    { token = "PET_MODE_PASSIVE", cmd = "/petpassive", label = "Passive", tex = "PET_PASSIVE_TEXTURE",
      color = { 0.71, 0.70, 0.66 } },
}
local MOVES = {
    { token = "PET_ACTION_FOLLOW", cmd = "/petfollow", label = "Follow", tex = "PET_FOLLOW_TEXTURE" },
    { token = "PET_ACTION_MOVE_TO", alt = "PET_ACTION_WAIT", cmd = "/petmoveto", altCmd = "/petstay",
      label = "Move to", altLabel = "Stay", tex = "PET_MOVE_TO_TEXTURE", altTex = "PET_WAIT_TEXTURE" },
}

-- Runs in the secure environment before each click of a cycling button: step to the next mode (right-click:
-- the previous one) and point the click at that mode's pet bar slot, as the pet bar's own button would.
-- Without a slot (no pet bar yet) it falls back to the slash command.
local CYCLE_SNIPPET = [[
    local n = self:GetAttribute("pc-count") or 0
    if n == 0 then return false end
    local i = self:GetAttribute("pc-index") or 0
    if button == "RightButton" then
        i = i - 1
        if i < 1 then i = n end
    else
        i = i + 1
        if i > n then i = 1 end
    end
    self:SetAttribute("pc-index", i)
    local slot = self:GetAttribute("pc-slot" .. i)
    if slot then
        self:SetAttribute("type", "pet")
        self:SetAttribute("action", slot)
    else
        self:SetAttribute("type", "macro")
        self:SetAttribute("macrotext", self:GetAttribute("pc-cmd" .. i))
    end
]]

-- The centre button follows the pet with a state driver, so it switches in combat too.
-- "none" also covers a dead pet: on Forever a dead pet leaves the world, so the game says "no pet". With no
-- pet the click runs "pc-none", which Ring:UpdateNoneMacro keeps right: Revive Pet when Beast Commander saw the
-- pet die, Call Pet otherwise, and in combat (when it can't be changed) both, Call Pet first: it fails at
-- once on a dead pet, and Revive Pet goes ahead.
local CENTRE_SNIPPET = [[
    if newstate == "alive" then
        self:SetAttribute("type1", "macro")
        self:SetAttribute("macrotext1", "/petattack")
    elseif newstate == "dead" then
        self:SetAttribute("type1", "spell")
        self:SetAttribute("spell1", self:GetAttribute("pc-revive"))
    else
        self:SetAttribute("type1", "macro")
        self:SetAttribute("macrotext1", self:GetAttribute("pc-none"))
    end
    -- right-click: back to you with a pet out; with none at all (released), Freezing Trap ("pc-none2")
    if newstate == "none" then
        self:SetAttribute("*macrotext2", self:GetAttribute("pc-none2") or "")
    else
        self:SetAttribute("*macrotext2", "/petfollow")
    end
]]

-- The bottom button follows the pet the same way: Mend Pet while it lives, Revive Pet when it's dead,
-- Call Pet when there's none.
local MEND_SNIPPET = [[
    if newstate == "none" then
        self:SetAttribute("type1", "macro")
        self:SetAttribute("macrotext1", self:GetAttribute("pc-none"))
    else
        self:SetAttribute("type1", "spell")
        self:SetAttribute("spell1", self:GetAttribute(newstate == "alive" and "pc-mend" or "pc-revive"))
    end
]]

-- With no pet in the world: Revive Pet if it died, Call Pet if not; "both" (in combat, when it can't be
-- changed if the pet dies) tries Call Pet first, which fails at once on a dead pet, then Revive Pet.
function Ring.NoneMacro(both)
    if Ring:Released() then return "/cast " .. SpellName("tame") end
    local call, revive = "/cast " .. SpellName("call"), "/cast " .. SpellName("revive")
    if both then return call .. "\n" .. revive .. "\n/cast " .. SpellName("tame") end
    return (ns.db and ns.db.petDead) and revive or call
end

-------------------------------------------------------------------------------
-- Building
-------------------------------------------------------------------------------

local function MaskedTexture(art, mask, layer, sub)
    local t = art:CreateTexture(nil, layer, nil, sub)
    t:SetAllPoints(art)
    t:AddMaskTexture(mask)
    return t
end

-- An icon with a soft round edge, so it sinks into the segment instead of sitting on it.
local function SoftIcon(art, size, x, y, maskFile)
    local icon = art:CreateTexture(nil, "OVERLAY")
    icon:SetSize(size, size)
    icon:SetPoint("CENTER", art, "CENTER", x, y)
    local m = art:CreateMaskTexture()
    m:SetTexture(maskFile or (ns.MEDIA .. "iconmask"), "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    m:SetAllPoints(icon)
    icon:AddMaskTexture(m)
    return icon
end

local function Highlight(art, mask)
    local hl = MaskedTexture(art, mask, "ARTWORK", 1)
    hl:SetTexture(WHITE)
    hl:SetBlendMode("ADD")
    hl:SetVertexColor(1, 1, 1, 0.12)
    hl:Hide()
    return hl
end

local function BuildSegment(self, s)
    local art = self.sliceArt
    if s.kind == "dash" then
        -- (its own layer, shown and hidden as a whole)
        s.art = CreateFrame("Frame", nil, self.sliceArt)
        s.art:SetAllPoints(self.sliceArt)
        s.art:Hide()
        art = s.art
    end
    s.mask = art:CreateMaskTexture()
    s.mask:SetTexture(ns.MEDIA .. "seg_" .. s.key, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    s.mask:SetAllPoints(art)
    s.fill = MaskedTexture(art, s.mask, "BACKGROUND")
    s.tint = MaskedTexture(art, s.mask, "BORDER")
    s.tint:SetTexture(WHITE)
    s.hl = Highlight(art, s.mask)
    s.edge = art:CreateTexture(nil, "ARTWORK", nil, 2)
    s.edge:SetAllPoints(art)
    s.edge:SetTexture(ns.MEDIA .. "edge_" .. s.key)
    if s.kind == "ability" or s.kind == "dash" then
        if s.kind == "ability" then
            -- autocast: a soft amber glow along the inside of the outline
            s.glow = art:CreateTexture(nil, "ARTWORK", nil, 3)
            s.glow:SetAllPoints(art)
            s.glow:SetTexture(ns.MEDIA .. "glow_" .. s.key)
            s.glow:SetVertexColor(AUTOCAST[1], AUTOCAST[2], AUTOCAST[3], 0.75)
            s.glow:Hide()
        end
        -- Darkening over the slice (under its outline and icon): one for "not enough focus", painted by
        -- a focus curve so it works in combat; one while the ability is cooling down.
        -- Out of the pet's reach: a red wash, under the darkening.
        s.shadeRange = MaskedTexture(art, s.mask, "BORDER", 5)
        s.shadeRange:SetTexture(WHITE)
        s.shadeRange:SetVertexColor(0, 0, 0, 0)
        s.shadeFocus = MaskedTexture(art, s.mask, "BORDER", 6)
        s.shadeFocus:SetTexture(WHITE)
        s.shadeFocus:SetVertexColor(0, 0, 0, 0)
        s.shadeCd = MaskedTexture(art, s.mask, "BORDER", 7)
        s.shadeCd:SetTexture(WHITE)
        s.shadeCd:SetVertexColor(0, 0, 0, 0.5)
        s.shadeCd:Hide()
    end

    local mid = (s.a0 + s.a1) / 2
    s.mid = mid
    local x, y = Polar(mid, ICON_R)
    s.icon = SoftIcon(art, (s.kind == "ability" or s.kind == "mend") and 28 or (s.kind == "dash" and 24 or 26), x, y)
    if s.kind == "mend" then
        -- At full health there's nothing to mend: the pet's happiness face shows here instead.
        -- (media/mood_<1-3>.tga, with the same soft round fade as the other icons)
        s.mood = SoftIcon(art, 28, x, y)
        s.mood:SetVertexColor(1, 1, 1, 0)
    end

    if s.kind == "ability" or s.kind == "dash" then
        -- Cooldown: the seconds left over a dimmed icon, no sweep (the sweep is the centre's, for the pet's
        -- global cooldown). The Cooldown frame still holds the timing and says when it's done.
        local cd = CreateFrame("Cooldown", nil, art, "CooldownFrameTemplate")
        cd:ClearAllPoints()     -- (the template fills its parent: the whole ring)
        cd:SetSize(28, 28)
        cd:SetPoint("CENTER", art, "CENTER", x, y)
        cd:SetFrameLevel(art:GetFrameLevel() + 1)
        cd:SetDrawSwipe(false)
        cd:SetDrawEdge(false)
        cd:SetDrawBling(false)
        cd:SetHideCountdownNumbers(true)
        ns.Script(cd, "OnCooldownDone", "Ring: OnCooldownDone", function() Ring:EndCooldown(s) end)
        local holder = CreateFrame("Frame", nil, art)
        holder:SetAllPoints(cd)
        holder:SetFrameLevel(art:GetFrameLevel() + 2)
        local text = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        local font = text:GetFont()
        if font then text:SetFont(font, 12, "OUTLINE") end
        text:SetPoint("CENTER", 0, 0)
        s.cd, s.cdText = cd, text
    end

    -- The secure button: a square in the middle of the segment.
    local b = CreateFrame("Button", "BeastCommander" .. s.key:gsub("^%l", string.upper), self.slices,
        s.kind == "mend" and "SecureActionButtonTemplate, SecureHandlerStateTemplate" or "SecureActionButtonTemplate")
    b:SetSize(s.hit, s.hit)
    local bx, by = Polar(mid, ICON_R)
    b:SetPoint("CENTER", self.root, "CENTER", bx, by)
    b:SetFrameLevel(self.root:GetFrameLevel() + 5)
    b:RegisterForClicks("AnyUp")
    b:SetAttribute("useOnKeyDown", false)
    ns.HookScript(b, "OnEnter", "Ring: OnEnter", function() s.hl:Show(); Ring.hover = s; Ring:Tooltip(s, b) end)
    ns.HookScript(b, "OnLeave", "Ring: OnLeave", function() s.hl:Hide(); Ring.hover = nil; GameTooltip:Hide() end)
    s.button = b
    if s.kind == "ability" then
        -- drop a pet ability (dragged from the pet's spellbook or bar) here to put it on this slice
        ns.HookScript(b, "OnReceiveDrag", "Ring: OnReceiveDrag", function() Ring:DropAbility(s) end)
        -- shift-drag a slice onto another to swap the two
        b:RegisterForDrag("LeftButton")
        ns.HookScript(b, "OnDragStart", "Ring: OnDragStart", function() Ring:DragAbility(s) end)
        ns.HookScript(b, "OnDragStop", "Ring: OnDragStop", function() Ring:DragEnded() end)
    end

    if s.kind == "stance" or s.kind == "move" then
        -- The cycling button stays, hidden: it still keeps which mode is current ("pc-index") for the
        -- display. What you click is one icon per mode, laid across the slice (BuildModes).
        b:SetAttribute("type", "macro")
        self.root:WrapScript(b, "OnClick", CYCLE_SNIPPET)
        b:Hide()
        s.icon:Hide()
        self:BuildModes(s)
    elseif s.kind == "dash" then
        b:SetAttribute("*type1", "macro")
        b:SetAttribute("*macrotext1", "/cast " .. SpellName("dash"))
        b:SetAttribute("*type2", "macro")
        b:SetAttribute("*macrotext2", "/cast " .. SpellName("dash"))
        b:Hide()
    elseif s.kind == "mend" then
        b:SetAttribute("pc-mend", SpellName("mend"))
        b:SetAttribute("pc-call", SpellName("call"))
        b:SetAttribute("pc-revive", SpellName("revive"))
        b:SetAttribute("pc-none", Ring.NoneMacro(true))
        -- (right-click opens the fly-out: Feed, Beast Training, Dismiss, Revive. Flyout.lua)
        b:SetAttribute("_onstate-petstate", MEND_SNIPPET)
        RegisterStateDriver(b, "petstate", "[@pet,dead] dead; [nopet] none; alive")
    end
end

-- Stance and movement: every mode's icon across the slice. The current one glows in its colour, the
-- others sit dimmed. Clicking anywhere on the slice still steps through the modes (right-click: back):
-- each icon is a button doing the same step, using the counter kept on the slice's hidden button, so
-- together they cover the whole slice.
local MODE_SNIPPET = [[
    -- movement: right-click is Dash when the pet knows it ("pc-dash", set by SetupActions)
    local dash = self:GetAttribute("pc-dash")
    if button == "RightButton" and dash then
        self:SetAttribute("type", "macro")
        self:SetAttribute("macrotext", dash)
        return
    end
    local seg = owner:GetFrameRef(self:GetAttribute("pc-seg"))
    if not seg then return false end
    local n = seg:GetAttribute("pc-count") or 0
    if n == 0 then return false end
    local i = seg:GetAttribute("pc-index") or 0
    if button == "RightButton" then
        i = i - 1
        if i < 1 then i = n end
    else
        i = i + 1
        if i > n then i = 1 end
    end
    seg:SetAttribute("pc-index", i)
    local slot = seg:GetAttribute("pc-slot" .. i)
    if slot then
        self:SetAttribute("type", "pet")
        self:SetAttribute("action", slot)
    else
        self:SetAttribute("type", "macro")
        self:SetAttribute("macrotext", seg:GetAttribute("pc-cmd" .. i))
    end
]]

-- Lays a mode slice's icons and buttons across a0 .. a1 (out of combat: the buttons are secure).
function Ring:PlaceModes(s, a0, a1)
    local n = #s.modes
    local size = MODE_ICON[n] or 24
    if a1 - a0 < 60 then size = size - 2 end     -- (the narrow movement slice beside Dash)
    -- each button as wide as its share of the arc (capped at the slice's depth), so no gaps to miss
    local share = 2 * ICON_R * math.sin(math.rad((a1 - a0) / n / 2))
    local hit = math.floor(math.min(share, 34))
    for k, m in ipairs(s.modes) do
        local x, y = Polar(a0 + (k - 0.5) * (a1 - a0) / n, ICON_R)
        m.glow:ClearAllPoints()
        -- (no wider than the icon's share of the slice, and clipped to the slice, so it stays inside the frame)
        local g = math.min(size + 18, hit + 8)
        m.glow:SetSize(g, g)
        m.glow:SetPoint("CENTER", self.art, "CENTER", x, y)
        m.icon:ClearAllPoints()
        m.icon:SetSize(size, size)
        m.icon:SetPoint("CENTER", self.art, "CENTER", x, y)
        m.button:ClearAllPoints()
        m.button:SetSize(hit, hit)
        m.button:SetPoint("CENTER", self.root, "CENTER", x, y)
    end
end

function Ring:BuildModes(s)
    local art = self.sliceArt
    local n = s.kind == "stance" and #STANCES or #MOVES
    local size = MODE_ICON[n] or 24
    self.root:SetFrameRef("seg_" .. s.key, s.button)
    s.modes = {}
    for k = 1, n do
        local m = {}
        m.glow = art:CreateTexture(nil, "ARTWORK", nil, 4)
        m.glow:SetTexture(ns.MEDIA .. "iconmask")
        m.glow:SetBlendMode("ADD")
        m.glow:AddMaskTexture(s.mask)       -- (the slice's own shape: follows it when it narrows for Dash)
        m.glow:Hide()
        m.icon = SoftIcon(art, size, 0, 0)
        local b = CreateFrame("Button", ("BeastCommander%sMode%d"):format(s.key:gsub("^%l", string.upper), k),
            self.slices, "SecureActionButtonTemplate")
        b:SetFrameLevel(self.root:GetFrameLevel() + 5)
        b:RegisterForClicks("AnyUp")
        b:SetAttribute("useOnKeyDown", false)
        b:SetAttribute("pc-i", k)
        b:SetAttribute("pc-seg", "seg_" .. s.key)
        b:SetAttribute("type", "macro")
        self.root:WrapScript(b, "OnClick", MODE_SNIPPET)
        ns.HookScript(b, "PostClick", "Ring: PostClick", function() Ring:PaintCycles(); Ring:UpdateTooltip() end)
        ns.HookScript(b, "OnEnter", "Ring: OnEnter", function()
            s.hl:Show(); Ring.hover = s; s.hoverButton = b; Ring:Tooltip(s, b)
        end)
        ns.HookScript(b, "OnLeave", "Ring: OnLeave", function()
            s.hl:Hide(); Ring.hover = nil; s.hoverButton = nil; GameTooltip:Hide()
        end)
        m.button = b
        s.modes[k] = m
    end
    self:PlaceModes(s, s.a0, s.a1)
end

-- Show Dash's own slice (and narrow movement to make room) when the pet knows Dash but doesn't have it on
-- its bar. Out of combat: it moves secure buttons. Returns whether the slice is shown.
function Ring:LayoutDash(show)
    local d, mv = self:Segment("dash"), self:Segment("move")
    if not (d and mv) then return false end
    show = show and true or false
    if d.shown == show then return show end
    d.shown = show
    d.art:SetShown(show)
    d.button:SetShown(show)
    local suffix = show and "_short" or ""
    mv.mask:SetTexture(ns.MEDIA .. "seg_move" .. suffix, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mv.edge:SetTexture(ns.MEDIA .. "edge_move" .. suffix)
    self:PlaceModes(mv, show and MOVE_SHORT_A0 or MOVE_A0, mv.a1)
    if not show then self:EndCooldown(d) end
    return show
end

-- Dash, for the Dash slice's cost and focus darkening (its cost reads from the spell).
function Ring:DashSpell()
    self.dashSpell = self.dashSpell or { name = SpellName("dash"), spellID = SPELL.dash }
    return self.dashSpell
end

-- The pet used Dash: time its cooldown on the Dash slice (a spell not on the pet bar reports none).
function Ring:DashUsed()
    local d = self:Segment("dash")
    if not (d and d.shown) then return end
    local dur = ns.db.learned[SPELL.dash]
    if type(dur) ~= "number" or dur <= 0 then dur = 30 end
    local now = GetTime()
    d.mode, d.dur, d.cdEnd = "plain", nil, now + dur
    pcall(d.cd.SetCooldown, d.cd, now, dur)
    d.icon:SetVertexColor(1, 1, 1, 1)
    d.icon:SetDesaturation(1)
    d.shadeCd:Show()
    self:PaintFocusShade(d)
    self.ticker:Show()
    self:UpdateTooltip()
end

-- Abilities not on autocast (ones you press yourself) can get a larger slice reaching further out, so
-- they stand out from the ones the pet uses on its own. Only textures move: the button stays put, so this
-- can change in combat.
function Ring:SetBig(s, big)
    big = big and true or false
    if s.big == big then return end
    s.big = big
    local suffix = big and "_big" or ""
    s.mask:SetTexture(ns.MEDIA .. "seg_" .. s.key .. suffix, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    s.edge:SetTexture(ns.MEDIA .. "edge_" .. s.key .. suffix)
    local x, y = Polar(s.mid, big and BIG_ICON_R or ICON_R)
    local size = big and BIG_ICON or 28
    s.icon:ClearAllPoints()
    s.icon:SetPoint("CENTER", self.art, "CENTER", x, y)
    s.icon:SetSize(size, size)
    s.cd:ClearAllPoints()
    s.cd:SetPoint("CENTER", self.art, "CENTER", x, y)
    s.cd:SetSize(size, size)
end

local function BuildCentre(self)
    local art = self.art
    local c = { key = "centre" }
    c.mask = art:CreateMaskTexture()
    -- (the fill covers the whole inner area, out to the segments, under the portrait and the health ring)
    c.mask:SetTexture(ns.MEDIA .. "inner", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    c.mask:SetAllPoints(art)
    c.fill = MaskedTexture(art, c.mask, "BACKGROUND")
    c.tint = MaskedTexture(art, c.mask, "BORDER")
    c.tint:SetTexture(WHITE)
    -- The thin ring between the portrait and the health ring: shown when the pet needs attention.
    c.edge = art:CreateTexture(nil, "ARTWORK", nil, 2)
    c.edge:SetAllPoints(art)
    c.edge:SetTexture(ns.MEDIA .. "mood")
    -- The pet's portrait fills the disc; Call Pet / Revive Pet show as a smaller icon instead.
    c.portrait = SoftIcon(art, PORTRAIT, 0, 0, CIRCLE)
    c.portrait:SetDrawLayer("ARTWORK", 0)
    c.icon = SoftIcon(art, 44, 0, 0)
    c.hl = art:CreateTexture(nil, "OVERLAY", nil, 2)
    c.hl:SetSize(PORTRAIT, PORTRAIT)
    c.hl:SetPoint("CENTER")
    c.hl:SetTexture(CIRCLE)
    c.hl:SetBlendMode("ADD")
    c.hl:SetVertexColor(1, 1, 1, 0.12)
    c.hl:Hide()
    -- The pet's global cooldown: a round sweep over the portrait after it uses an ability.
    local gcd = CreateFrame("Cooldown", nil, art, "CooldownFrameTemplate")
    gcd:ClearAllPoints()        -- (the template fills its parent: the whole ring)
    gcd:SetSize(PORTRAIT, PORTRAIT)
    gcd:SetPoint("CENTER", art, "CENTER", 0, 0)
    gcd:SetFrameLevel(art:GetFrameLevel() + 1)
    gcd:SetSwipeTexture(CIRCLE)
    gcd:SetSwipeColor(0, 0, 0, 0.5)
    gcd:SetUseCircularEdge(true)
    gcd:SetDrawEdge(false)
    gcd:SetDrawBling(false)
    gcd:SetHideCountdownNumbers(true)
    c.gcd = gcd

    local b = CreateFrame("Button", "BeastCommanderCentre", self.root,
        "SecureActionButtonTemplate, SecureHandlerStateTemplate")
    b:SetSize(64, 64)
    b:SetPoint("CENTER", self.root, "CENTER")
    b:SetFrameLevel(self.root:GetFrameLevel() + 5)
    b:RegisterForClicks("AnyUp")
    b:SetAttribute("useOnKeyDown", false)
    b:SetAttribute("pc-call", SpellName("call"))
    b:SetAttribute("pc-revive", SpellName("revive"))
    b:SetAttribute("pc-none", Ring.NoneMacro(true))
    -- Right-click calls the pet back to you (Follow). Shift-right-click opens the settings instead: the
    -- click itself does nothing (an empty macro), and the hook below opens the window.
    b:SetAttribute("*type2", "macro")
    b:SetAttribute("*macrotext2", "/petfollow")
    b:SetAttribute("shift-type2", "macro")
    b:SetAttribute("shift-macrotext2", "")
    ns.HookScript(b, "PostClick", "Ring: PostClick", function(_, button)
        if button == "RightButton" and IsShiftKeyDown() then ns.Options:Show(true) end
        if button == "LeftButton" and not UnitExists("pet") then Ring.noneClickAt = GetTime() end
    end)
    b:SetAttribute("_onstate-petstate", CENTRE_SNIPPET)
    RegisterStateDriver(b, "petstate", "[@pet,dead] dead; [nopet] none; alive")
    ns.HookScript(b, "OnEnter", "Ring: OnEnter", function() c.hl:Show(); Ring.hover = c; Ring:Tooltip(c, b) end)
    ns.HookScript(b, "OnLeave", "Ring: OnLeave", function() c.hl:Hide(); Ring.hover = nil; GameTooltip:Hide() end)
    c.button = b
    self.centre = c
end

local function BuildHealth(self)
    local art = self.art
    self.track = art:CreateTexture(nil, "ARTWORK")
    self.track:SetAllPoints(art)
    self.track:SetTexture(ns.MEDIA .. "track")
    self.track:SetVertexColor(0.02, 0.02, 0.03, 0.7)   -- a dark groove in the textured centre
    -- One round, shaded ring cut into 60 pieces by wedge masks (clockwise from the top), each coloured by
    -- its own health curve. Nothing is rotated, so the pieces line up exactly.
    self.ticks, self.focusTicks = {}, {}
    for i = 1, TICKS do
        local m = art:CreateMaskTexture()
        m:SetTexture(ns.MEDIA .. "wedges\\wedge_" .. i, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        m:SetAllPoints(art)
        local t = art:CreateTexture(nil, "ARTWORK", nil, 1)
        t:SetAllPoints(art)
        t:SetTexture(ns.MEDIA .. "healthring")
        t:AddMaskTexture(m)
        self.ticks[i] = t
        -- the pet's focus: a thin orange ring just outside, cut by the same wedges
        local f = art:CreateTexture(nil, "ARTWORK", nil, 1)
        f:SetAllPoints(art)
        f:SetTexture(ns.MEDIA .. "focusring")
        f:AddMaskTexture(m)
        f:SetVertexColor(0, 0, 0, 0)
        self.focusTicks[i] = f
    end
end

-- The overlay that moves the ring: shown in Edit Mode (like Blizzard's own frames) or after
-- /beastcommander unlock. A click without a drag opens the settings.
local function BuildMover(self)
    local m = CreateFrame("Frame", nil, self.root)
    m:SetAllPoints(self.root)
    m:SetFrameLevel(self.root:GetFrameLevel() + 20)
    m:EnableMouse(true)
    m:RegisterForDrag("LeftButton")
    -- the blue outline and wash sit under the slices (so larger slices for abilities you press cover the
    -- outline); the mover itself stays on top to catch the drag
    local look = CreateFrame("Frame", nil, self.root)
    look:SetAllPoints(self.root)
    look:SetFrameLevel(self.root:GetFrameLevel())
    local t = look:CreateTexture(nil, "BACKGROUND", nil, -7)
    t:SetAllPoints()
    t:SetTexture(ns.MEDIA .. "outline")
    t:SetVertexColor(0.25, 0.6, 1, 0.9)
    local fill = look:CreateTexture(nil, "BACKGROUND", nil, -8)
    fill:SetAllPoints()
    fill:SetTexture(ns.MEDIA .. "disc")
    fill:SetVertexColor(0.25, 0.6, 1, 0.14)
    look:Hide()
    ns.Script(m, "OnShow", "Ring: OnShow", function() look:Show() end)
    ns.Script(m, "OnHide", "Ring: OnHide", function() look:Hide() end)
    m.label = m:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    m.label:SetPoint("BOTTOM", m, "TOP", 0, 2)
    ns.Script(m, "OnDragStart", "Ring: OnDragStart", function()
        if InCombatLockdown() then return end
        m.dragged = true
        self.root:StartMoving()
    end)
    ns.Script(m, "OnDragStop", "Ring: OnDragStop", function()
        self.root:StopMovingOrSizing()
        local p, _, rp, x, y = self.root:GetPoint()
        local t4 = ns.db.point
        t4[1], t4[2], t4[3], t4[4] = p, rp, x, y
    end)
    ns.Script(m, "OnMouseUp", "Ring: OnMouseUp", function(_, button)
        if not m.dragged and button == "LeftButton" then ns.Options:Show(true) end
        m.dragged = nil
    end)
    m:Hide()
    self.mover = m
end

function Ring:Init()
    local _, class = UnitClass("player")
    if ns.Readable(class) ~= "HUNTER" then return end

    local root = CreateFrame("Frame", "BeastCommanderFrame", UIParent, "SecureHandlerStateTemplate")
    root:SetSize(SIZE, SIZE)
    root:SetMovable(true)
    root:SetClampedToScreen(true)
    root:SetFrameStrata("MEDIUM")
    self.root = root
    local art = CreateFrame("Frame", nil, root)
    art:SetAllPoints(root)
    art:SetFrameLevel(root:GetFrameLevel() + 1)
    self.art = art
    -- The outer ring (every slice, its art and its buttons) in a layer of its own, hidden with no pet out
    -- by a state driver, so it goes in combat too (Ring:ApplyVisibility).
    local slices = CreateFrame("Frame", nil, root, "SecureHandlerStateTemplate")
    slices:SetAllPoints(root)
    slices:SetFrameLevel(root:GetFrameLevel())
    self.slices = slices
    local sliceArt = CreateFrame("Frame", nil, slices)
    sliceArt:SetAllPoints(root)
    sliceArt:SetFrameLevel(root:GetFrameLevel() + 1)
    self.sliceArt = sliceArt

    BuildHealth(self)
    for _, s in ipairs(SEGMENTS) do BuildSegment(self, s) end
    BuildCentre(self)
    BuildMover(self)
    self:BuildTicker()
    self:ApplyPosition()
    self:ApplyLock()
    self:SetupActions()
    self:Paint()
    self:Refresh()
    self:ApplyVisibility()

    ns.On("PET_BAR_UPDATE", function() Ring:Reread() end)
    -- Released your pet: the portrait turns to taming a new one.
    local function Abandoned()
        Ring.dismissedAt = GetTime()      -- (gone mid-fight because you released it, not dead)
        ns.After(0.3, function() Ring:SetReleased() end)
    end
    if C_PetInfo and C_PetInfo.PetAbandon then hooksecurefunc(C_PetInfo, "PetAbandon", Abandoned) end
    if rawget(_G, "PetAbandon") then hooksecurefunc("PetAbandon", Abandoned) end
    ns.On("PLAYER_TARGET_CHANGED", function()
        if not UnitExists("pet") and Ring:Released() then Ring:Refresh(); Ring:UpdateTooltip() end
    end)
    -- Taming: fill the ring while Tame Beast channels.
    ns.OnUnit("UNIT_SPELLCAST_CHANNEL_START", "player", function(_, _, _, spellID)
        if ns.Readable(spellID) == SPELL.tame then Ring:TameStarted() end
    end)
    ns.OnUnit("UNIT_SPELLCAST_CHANNEL_STOP", "player", function(_, _, _, spellID)
        local id = ns.Readable(spellID)
        if id == nil or id == SPELL.tame then Ring:TameStopped() end
    end)
    -- A newly trained ability can reach the pet bar after these events: read it again a moment later too.
    for _, ev in ipairs({ "SPELLS_CHANGED", "PET_SPELL_POWER_UPDATE", "LEARNED_SPELL_IN_TAB",
        "LEARNED_SPELL_IN_SKILL_LINE" }) do
        ns.On(ev, function() Ring:Reread() end)
    end
    -- Flight paths: hide on take-off, show on landing (the taxi flag can lag the event a moment).
    for _, ev in ipairs({ "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "TAXIMAP_CLOSED" }) do
        ns.On(ev, function()
            Ring:ApplyVisibility()
            ns.After(0.6, function() Ring:ApplyVisibility() end)
        end)
    end
    -- Lone Wolf comes and goes with talents.
    for _, ev in ipairs({ "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED" }) do
        ns.On(ev, function() Ring:ApplyVisibility() end)
    end
    -- (SPELL_UPDATE_COOLDOWN comes with every cast and global cooldown of yours too: batched, see Ring:Queue)
    ns.On("PET_BAR_UPDATE_COOLDOWN", function(ev) Ring:Queue("cooldowns", ev) end)
    ns.On("SPELL_UPDATE_COOLDOWN", function(ev) Ring:Queue("cooldowns", ev) end)
    -- (only for /beastcommander cdlog: does the game tell us when the pet casts?)
    -- A pet cast: the next cooldown reading for that ability says how long its own cooldown is (0: none,
    -- only the pet's global cooldown), kept in BeastCommanderDB.learned for the tooltip.
    ns.OnUnit("UNIT_SPELLCAST_SUCCEEDED", "pet", function(_, _, _, spellID)
        if Ring.cdlog then ns.Print(("cdlog %.1f pet cast spell=%s"):format(GetTime() % 1000, ns.Show(spellID))) end
        local id = ns.Readable(spellID)
        if id then Ring.pendingCast, Ring.pendingAt = id, GetTime() end
        if id and C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id) == SpellName("dash") then
            Ring:DashUsed()
        end
    end)
    ns.On("PET_BAR_UPDATE_USABLE", function() Ring:UpdateUsable() end)
    ns.On("PET_UI_UPDATE", function() Ring:SetupActions(); Ring:Refresh(); Ring:Paint() end)
    ns.On("PLAYER_ENTERING_WORLD", function()
        Ring:WatchDeath(); Ring:SetupActions(); Ring:Refresh(); Ring:Paint(); Ring:UpdateNoneMacro()
        Ring:ApplyVisibility()      -- (logging in mid-flight)
    end)
    -- (secure buttons can still be changed while this event runs, just before combat locks them)
    ns.On("PLAYER_REGEN_DISABLED", function() Ring.mover:Hide(); Ring:UpdateNoneMacro(true) end)
    ns.On("PLAYER_REGEN_ENABLED", function() Ring:WatchDeath(); Ring:ApplyLock(); Ring:UpdateNoneMacro() end)
    -- "Your pet is dead" (Call Pet on a dead pet): that settles it
    ns.On("UI_ERROR_MESSAGE", function(_, _, message)
        message = ns.Readable(message)
        if type(message) == "string" and (message == rawget(_G, "ERR_PET_SPELL_DEAD")
            or message == rawget(_G, "SPELL_FAILED_PET_IS_DEAD") or message:lower():find("pet is dead")) then
            Ring:SetPetDead(true)
        elseif type(message) == "string" and GetTime() - (Ring.noneClickAt or 0) < 2
            and (message == rawget(_G, "SPELL_FAILED_NO_PET") or message:lower():find("do not have a pet")
                or message:lower():find("don't have a pet")) then
            Ring.noneClickAt = nil
            Ring:SetReleased()     -- Call Pet: "You do not have a pet"
        end
    end)
    ns.OnUnit("UNIT_PET", "player", function()
        Ring:WatchDeath(); Ring:SetupActions(); Ring:Refresh(); Ring:Paint()
        Ring:UpdateNoneMacro()      -- (a new pet after taming: the portrait calls it again, not Tame Beast)
    end)
    ns.OnUnit("UNIT_HEALTH", "pet", function() Ring:WatchDeath(); Ring:Queue("health") end)
    ns.OnUnit("UNIT_MAXHEALTH", "pet", function() Ring:Queue("health") end)
    -- Only focus: the pet's happiness is a power too, and it drains all the time (ModPerf: ten repaints a
    -- second with no fight). An unreadable token might be focus, so it repaints.
    -- (each kind goes through its own named part for /modperf, and is counted for /bcmd power)
    local function Noop() end
    local powerSeen, powerSince = {}, GetTime()
    local function FocusChanged(event, _, token)
        token = ns.Readable(token)
        local kind = (event or "?") .. " " .. (token or "(kind hidden)")
        powerSeen[kind] = (powerSeen[kind] or 0) + 1
        if token == "FOCUS" then
            ns.Try("Ring: power event, focus", Ring.Queue, Ring, "focus")
        elseif token == nil then
            ns.Try("Ring: power event, kind hidden", Ring.Queue, Ring, "focus")
        elseif token == "HAPPINESS" then
            ns.Try("Ring: power event, happiness (skipped)", Noop)
        else
            ns.Try("Ring: power event, other kind (skipped)", Noop)
        end
    end
    ns.debug.power = function()
        local secs = math.max(1, GetTime() - powerSince)
        ns.Print(("pet power events in the last %d s (and per second):"):format(secs))
        for kind, n in pairs(powerSeen) do ns.Print(("  %s: %d (%.1f/s)"):format(kind, n, n / secs)) end
        local f = ns.Readable(UnitPower("pet", (Enum and Enum.PowerType and Enum.PowerType.Focus) or 2))
        ns.Print("  focus readable now: " .. (f ~= nil and ("yes, " .. f) or "no (hidden)")
            .. ", in combat: " .. tostring(InCombatLockdown()))
        wipe(powerSeen)
        powerSince = GetTime()
    end
    if not ns.OnUnit("UNIT_POWER_FREQUENT", "pet", FocusChanged) then
        ns.OnUnit("UNIT_POWER_UPDATE", "pet", FocusChanged)
    end
    ns.OnUnit("UNIT_MAXPOWER", "pet", FocusChanged)
    ns.OnUnit("UNIT_HAPPINESS", "pet", function() Ring:LearnFeeding(); Ring:Paint(); Ring:UpdateTooltip() end)
    -- (the event's unit isn't documented as the pet or you: listen for both)
    ns.OnUnit("UNIT_PET_EXPERIENCE", "pet", function() Ring:UpdateTooltip() end)
    ns.OnUnit("UNIT_PET_EXPERIENCE", "player", function() Ring:UpdateTooltip() end)
    -- Your own Feed Pet casts start the feeding clock.
    ns.OnUnit("UNIT_SPELLCAST_SUCCEEDED", "player", function(_, _, _, spellID)
        local id = ns.Readable(spellID)
        if id == SPELL.feed then Ring:Fed() end
        -- revived, or dismissed alive: no longer dead
        if id == SPELL.dismiss then Ring.dismissedAt = GetTime() end
        if id == SPELL.revive or id == SPELL.dismiss then Ring:SetPetDead(false) end
    end)
    ns.OnUnit("UNIT_PORTRAIT_UPDATE", "pet", function() Ring:Refresh() end)
    -- Swapping pets at a stable master: show the new current pet's portrait straight away.
    for _, ev in ipairs({ "PET_STABLE_SHOW", "PET_STABLE_UPDATE", "PET_STABLE_CLOSED" }) do
        ns.On(ev, function() Ring:Refresh() end)
    end
    ns.OnUnit("UNIT_FLAGS", "pet", function() Ring:WatchDeath(); Ring:Refresh() end)
    -- Edit Mode: show the mover while it's open (the same callbacks OpenMap - MiniMap and ForeverCore use).
    if EventRegistry and EventRegistry.RegisterCallback then
        EventRegistry:RegisterCallback("EditMode.Enter", function() Ring.editMode = true; Ring:ApplyLock() end, Ring)
        EventRegistry:RegisterCallback("EditMode.Exit", function()
            Ring.editMode = false
            Ring:ApplyLock()
            ns.Options:Hide()
        end, Ring)
    end
    -- ClassAct and SidePane don't announce setting changes: look again every couple of seconds.
    -- The pet's reach changes as it moves, and no event says so: look five times a second.
    C_Timer.NewTicker(0.2, function() ns.Try("Ring: range check", Ring.UpdateRange, Ring) end)
    C_Timer.NewTicker(2, function()
        ns.Try("Ring: 2-second repaint", Ring.Paint, Ring)
        ns.Try("Ring: hungry sound repeat", Ring.HungryRepeat, Ring)
        Ring:Clock()
        -- keep the feeding time on an open portrait / bottom-button tooltip current
        local h = Ring.hover
        if h and (h.key == "centre" or h.kind == "mend") then ns.Try("Ring: tooltip", Ring.UpdateTooltip, Ring) end
    end)

    if not ns.db.tipShown then
        ns.db.tipShown = true
        ns.Print("ready. Move it in Edit Mode and click it there for settings (or type /beastcommander).")
    end
end

-------------------------------------------------------------------------------
-- Position and lock (secure frames: out of combat only)
-------------------------------------------------------------------------------

function Ring:Segment(kind)
    for _, s in ipairs(SEGMENTS) do if s.kind == kind then return s end end
end

function Ring:ApplyPosition()
    if not self.root then return end
    ns.RunOutOfCombat(function()
        local p = ns.db.point
        self.root:SetScale(ns.db.scale)
        self.root:ClearAllPoints()
        self.root:SetPoint(p[1] or "CENTER", UIParent, p[2] or "CENTER", p[3] or 0, p[4] or 0)
    end, "position")
end

function Ring:ApplyLock()
    if not self.root then return end
    -- Movable in Edit Mode, while Beast Commander's settings window is open, or after /beastcommander unlock.
    local show = self.editMode or self.optionsOpen or not ns.db.locked
    if InCombatLockdown() then
        if show then ns.Print("The ring can be moved when combat ends.") end
        return
    end
    local label = (self.editMode and "Beast Commander")
        or (self.optionsOpen and ns.db.locked and "Beast Commander: drag to move")
        or "Beast Commander: drag, then /beastcommander lock"
    self.mover.label:SetText(label)
    self.mover:SetShown(show)
    self:ApplyVisibility()
end

-- Lone Wolf (a Marksmanship talent: more damage with no pet out). Known by its spell, or by its name in the
-- talent tree when the game uses another ID. Out of combat (talents only change then).
local LONE_WOLF = 415370
function Ring:LoneWolf()
    if IsPlayerSpell then
        local ok, known = pcall(IsPlayerSpell, LONE_WOLF)
        if ok and ns.Readable(known) then return true end
    end
    if GetNumTalentTabs and GetNumTalents and GetTalentInfo then
        local want = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(LONE_WOLF)) or "Lone Wolf"
        for tab = 1, GetNumTalentTabs() or 0 do
            for i = 1, GetNumTalents(tab) or 0 do
                local ok, name, _, _, _, rank = pcall(GetTalentInfo, tab, i)
                if ok and ns.Readable(name) == want and (tonumber(ns.Readable(rank)) or 0) > 0 then return true end
            end
        end
    end
    return false
end

-- What shows with no pet out: the portrait alone (Call Pet / Revive Pet), or nothing at all when you have
-- Lone Wolf and haven't asked for the ring with it. While the ring is being moved (Edit Mode, the
-- settings window, unlocked) all of it shows. State drivers, so it follows the pet in combat too.
function Ring:ApplyVisibility()
    if not self.slices then return end
    ns.RunOutOfCombat(function()
        local moving = self.editMode or self.optionsOpen or not ns.db.locked
        self.loneWolf = self:LoneWolf()
        local hideAll = self.loneWolf and not ns.db.loneWolfShow and not moving
        -- on a flight path the pet is put away until you land: nothing to show
        local flying = UnitOnTaxi and ns.Readable(UnitOnTaxi("player")) and not moving
        if flying then
            RegisterStateDriver(self.root, "visibility", "hide")
        else
            RegisterStateDriver(self.root, "visibility",
                "[petbattle][vehicleui][overridebar] hide; " .. (hideAll and "[nopet] hide; show" or "show"))
        end
        if moving then
            UnregisterStateDriver(self.slices, "visibility")
            self.slices:Show()
        else
            RegisterStateDriver(self.slices, "visibility", "[nopet] hide; show")
        end
    end, "visibility")
end

-------------------------------------------------------------------------------
-- Pet bar -> button actions (out of combat)
-------------------------------------------------------------------------------

-- name, texture, isToken, isActive, autoCastAllowed, autoCastEnabled, spellID for each pet bar slot.
local function ReadPetBar()
    local slots = {}
    if not GetPetActionInfo then return slots end
    for i = 1, (NUM_PET_ACTION_SLOTS or 10) do
        local name, texture, isToken, isActive, autoAllowed, autoOn, spellID = GetPetActionInfo(i)
        if name then
            slots[#slots + 1] = {
                slot = i, name = ns.Readable(name), texture = texture, isToken = ns.Readable(isToken),
                isActive = ns.Readable(isActive), autoAllowed = ns.Readable(autoAllowed),
                autoOn = ns.Readable(autoOn), spellID = ns.Readable(spellID),
            }
        end
    end
    return slots
end
Ring.ReadPetBar = ReadPetBar

-- Fills self.stances / self.moves / self.abilities from the pet bar: what each cycling button steps
-- through, and which one is active now.
function Ring:ReadState()
    local slots = ReadPetBar()
    local byToken = {}
    local abilities = {}
    local dashName = SpellName("dash")
    self.dashBar = nil
    for _, s in ipairs(slots) do
        if s.isToken and s.name then
            byToken[s.name] = s
        elseif s.name == dashName then
            self.dashBar = s                 -- (Dash has a slice of its own)
        elseif s.name and #abilities < 4 then
            abilities[#abilities + 1] = s
        end
    end
    -- A pet can know more than its bar holds: fill the slices from its spellbook (active abilities only).
    if #abilities < 4 then
        for _, b in ipairs(self:PetBookAbilities()) do
            if #abilities >= 4 then break end
            local dup = b.name == dashName
            for _, a in ipairs(abilities) do if a.name == b.name then dup = true end end
            if not dup then abilities[#abilities + 1] = b end
        end
    end
    local function list(defs)
        local out, active = {}, nil
        for _, d in ipairs(defs) do
            local s, cmd, label, tex = byToken[d.token], d.cmd, d.label, d.tex
            if not s and d.alt and byToken[d.alt] then
                s, cmd, label, tex = byToken[d.alt], d.altCmd, d.altLabel or label, d.altTex
            end
            out[#out + 1] = { cmd = cmd, label = label, icon = Icon(s and s.texture, tex), color = d.color,
                slot = s and s.slot }
            if s and s.isActive then active = #out end
        end
        return out, active
    end
    self.stances, self.stanceActive = list(STANCES)
    self.moves, self.moveActive = list(MOVES)
    -- In combat a spell ID can come back secret: keep the one read before for the same slot and name.
    for _, a in ipairs(abilities) do
        if not a.spellID then
            for _, old in ipairs(self.abilities or {}) do
                if old.slot == a.slot and old.name == a.name then a.spellID = old.spellID end
            end
        end
    end
    self.abilities = abilities
end

-- The pet's active (not passive) abilities from its spellbook, in spellbook order: { name, texture, spellID,
-- autoAllowed, autoOn } with no pet bar slot (they're cast by name).
-- Names of real pet abilities (Bite, Prowl ...), English and the client's own: the pet's spellbook also holds
-- its commands (Attack, Follow, Assist, Defensive, Passive ...), which belong on the stance and move slices.
local abilityNames
local function IsPetAbility(name)
    if not abilityNames then
        if not ns.PetAbilities then return false end
        abilityNames = {}
        for _, a in ipairs(ns.PetAbilities or {}) do
            abilityNames[a.name] = true
            local id = a.teach and a.teach[1]
            local loc = id and C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)
            if type(loc) == "string" then abilityNames[loc] = true end
        end
    end
    return abilityNames[name] == true
end

function Ring:PetBookAbilities()
    local out = {}
    local book = C_SpellBook
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
    if not (book and book.HasPetSpells and bank) then return out end
    local okc, count = pcall(book.HasPetSpells)
    local n = okc and ns.Readable(count) or 0
    for i = 1, (type(n) == "number" and n or 0) do
        local name, icon, id, passive
        if book.GetSpellBookItemInfo then
            local ok, info = pcall(book.GetSpellBookItemInfo, i, bank)
            if ok and type(info) == "table" then
                name, icon, id, passive = ns.Readable(info.name), info.iconID, ns.Readable(info.spellID or info.actionID),
                    ns.Readable(info.isPassive)
            end
        end
        if not name and book.GetSpellBookItemName then
            local ok, nm = pcall(book.GetSpellBookItemName, i, bank)
            name = ok and ns.Readable(nm) or nil
        end
        if passive == nil and book.IsSpellBookItemPassive then
            local ok, pv = pcall(book.IsSpellBookItemPassive, i, bank)
            passive = ok and ns.Readable(pv) or nil
        end
        if type(name) == "string" and passive ~= true and IsPetAbility(name) then
            local a = { name = name, texture = icon, spellID = id, offBar = true }
            if id and C_Spell and C_Spell.GetSpellAutoCast then
                local ok, allowed, on = pcall(C_Spell.GetSpellAutoCast, id)
                if ok then a.autoAllowed, a.autoOn = ns.Readable(allowed), ns.Readable(on) end
            end
            if not a.texture and id and C_Spell and C_Spell.GetSpellTexture then
                a.texture = C_Spell.GetSpellTexture(id)
            end
            out[#out + 1] = a
        end
    end
    return out
end

-- A pet ability was dropped on an ability slice: put it on the pet's bar in the slot that slice shows (an
-- ability from the spellbook shows in no slot: then Dash's slot, which has its own slice, or a free one).
-- The game only lets the pet's bar change out of combat.
function Ring:DropAbility(s)
    if not (GetCursorInfo and PickupPetAction) or GetCursorInfo() ~= "petaction" then return end
    if InCombatLockdown() then
        ns.Print("You can't change your pet's abilities in combat.")
        return
    end
    local a = self.abilities and self.abilities[s.n]
    local slot = a and a.slot
    if not slot then
        local used = {}
        for _, x in ipairs(ReadPetBar()) do used[x.slot] = x end
        for i = 4, 7 do
            if not used[i] then slot = i break end
        end
        slot = slot or (self.dashBar and self.dashBar.slot)
    end
    if not slot then
        ns.Print("No free place on your pet's bar for that ability.")
        return
    end
    PickupPetAction(slot)       -- (puts the dragged ability in the slot; the one it replaces comes to the cursor)
    -- shift-dragged from another slice: the one it replaced goes to that slice's place (a swap)
    local from = self.dragFrom
    self.dragFrom = nil
    if from and from ~= slot and GetCursorInfo() == "petaction" then PickupPetAction(from) end
    if GetCursorInfo() == "petaction" then ClearCursor() end
    self:Reread()
end

-- Shift-drag started on an ability slice: lift its ability off the pet's bar (out of combat).
function Ring:DragAbility(s)
    if not IsShiftKeyDown() or InCombatLockdown() or not PickupPetAction then return end
    local a = self.abilities and self.abilities[s.n]
    if not (a and a.slot) then return end
    self.dragFrom = a.slot
    PickupPetAction(a.slot)
end

-- The drag ended. Dropped somewhere other than a slice: put the ability back where it was.
function Ring:DragEnded()
    ns.After(0, function()
        local from = Ring.dragFrom
        Ring.dragFrom = nil
        if from and not InCombatLockdown() and GetCursorInfo() == "petaction" then
            local used = false
            for _, x in ipairs(ReadPetBar()) do if x.slot == from then used = true end end
            if not used then PickupPetAction(from) end
            if GetCursorInfo() == "petaction" then ClearCursor() end
            Ring:Reread()
        end
    end)
end

-- Does the pet know Dash? Its pet bar first, then its spellbook (a pet can know more than the four
-- abilities on its bar). Out of combat; the answer is kept for the tooltips.
function Ring:PetKnowsDash()
    if not UnitExists("pet") then return false end
    if self.dashBar then return true end
    local name = SpellName("dash")
    for _, a in ipairs(self.abilities or {}) do
        if a.name == name then return true end
    end
    local book = C_SpellBook
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
    if book and book.HasPetSpells and book.GetSpellBookItemName and bank then
        local n = ns.Readable(book.HasPetSpells()) or 0
        for i = 1, n do
            local ok, spell = pcall(book.GetSpellBookItemName, i, bank)
            if ok and ns.Readable(spell) == name then return true end
        end
    end
    return false
end

-- Dash's pet bar slot, if it's on the bar (for its cooldown in the tooltip).
function Ring:DashOnBar()
    return self.dashBar
end

-- The pet bar may have changed: read it now, and again shortly after (it can settle a moment later,
-- as after training a new ability).
function Ring:Reread()
    self:SetupActions()
    self:Refresh()
    if self.rereadPending then return end
    self.rereadPending = true
    ns.After(0.5, function()
        Ring.rereadPending = nil
        Ring:SetupActions()
        Ring:Refresh()
    end, "Ring: reading the pet bar again")
end

function Ring:SetupActions()
    if not self.root then return end
    Ring.ForgetCosts()      -- (a new pet or rank can cost differently)
    self:ReadState()
    ns.RunOutOfCombat(function()
        -- Dash: its own slice, or right-click on the movement slice when it's on the pet's bar
        self.knowsDash = self:PetKnowsDash()
        local dash = self.knowsDash and ("/cast " .. SpellName("dash")) or nil
        -- Dash has its own slice whenever the pet knows it (its cooldown shows there), on the bar or not; the
        -- four ability slices are for its other abilities (Ring:ReadState).
        local own = self:LayoutDash(self.knowsDash)
        for _, s in ipairs(SEGMENTS) do
            if s.kind == "move" then
                for _, m in ipairs(s.modes or {}) do m.button:SetAttribute("pc-dash", (not own) and dash or nil) end
            end
        end
        for _, s in ipairs(SEGMENTS) do
            local b = s.button
            if s.kind == "stance" or s.kind == "move" then
                local list = s.kind == "stance" and self.stances or self.moves
                local active = s.kind == "stance" and self.stanceActive or self.moveActive
                b:SetAttribute("pc-count", #list)
                for i, e in ipairs(list) do
                    b:SetAttribute("pc-cmd" .. i, e.cmd)
                    b:SetAttribute("pc-slot" .. i, e.slot)
                end
                -- Start from what the pet is doing now, so the next click goes to the next one.
                if active then b:SetAttribute("pc-index", active) end
                if not b:GetAttribute("pc-index") then b:SetAttribute("pc-index", 1) end
            elseif s.kind == "ability" then
                local a = self.abilities[s.n]
                -- on the pet bar: its slot; otherwise (from the spellbook) by name
                b:SetAttribute("*type1", a and (a.slot and "pet" or "macro") or nil)
                b:SetAttribute("*action1", a and a.slot or nil)
                b:SetAttribute("*macrotext1", (a and not a.slot) and ("/cast " .. a.name) or nil)
                local toggle = a and a.autoAllowed and a.name
                b:SetAttribute("*type2", toggle and "macro" or nil)
                b:SetAttribute("*macrotext2", toggle and ("/petautocasttoggle " .. a.name) or nil)
            end
        end
    end, "actions")
end

-------------------------------------------------------------------------------
-- Display
-------------------------------------------------------------------------------

function Ring:PetState()
    if not UnitExists("pet") then return ns.db.petDead and "dead" or "none" end
    if ns.Readable(UnitIsDead("pet")) then return "dead" end
    return "alive"
end

-- A dead pet leaves the world (the game then says "no pet"), so Beast Commander notes the death while it can
-- see it, and keeps the note (through reloads) until the pet is back alive, revived, called or dismissed.
function Ring:SetPetDead(dead)
    dead = dead and true or false
    if (ns.db.petDead or false) == dead then return end
    if not dead then self.revivedAt = GetTime() end
    ns.db.petDead = dead
    self:UpdateNoneMacro()
    self:Refresh()
    self:UpdateTooltip()
end

function Ring:WatchDeath()
    if not UnitExists("pet") then
        -- It was here and has gone: in combat, and not dismissed just now, that's a death (pets don't
        -- otherwise vanish mid-fight).
        if self.hadPet and InCombatLockdown() and GetTime() - (self.dismissedAt or 0) > 3 then
            self:SetPetDead(true)
        end
        self.hadPet = false
        return
    end
    self.hadPet = true
    local dead = ns.Readable(UnitIsDead("pet"))
    if dead == true then
        self:SetPetDead(true)
    elseif dead == false then
        self:SetPetDead(false)
    end
end

-- Puts the right "no pet" click on the portrait and the bottom button (out of combat only; going into
-- combat they get the try-both macro, since a death mid-fight can't be reflected until it ends).
function Ring:UpdateNoneMacro(both)
    ns.RunOutOfCombat(function()
        local text = Ring.NoneMacro(both)
        local mend = self:Segment("mend")
        for _, b in ipairs({ self.centre and self.centre.button, mend and mend.button }) do
            b:SetAttribute("pc-none", text)
            if b:GetAttribute("state-petstate") == "none" then
                b:SetAttribute("type1", "macro")
                b:SetAttribute("macrotext1", text)
            end
        end
        local cb = self.centre and self.centre.button
        if cb then
            local trap = (both or self:Released()) and ("/cast " .. SpellName("trap")) or ""
            cb:SetAttribute("pc-none2", trap)
            if cb:GetAttribute("state-petstate") == "none" then cb:SetAttribute("*macrotext2", trap) end
        end
    end, "nonemacro")
end

-- Which entry a cycling button shows: the pet bar's active one, else the button's own counter.
local function Shown(b, active)
    return active or b:GetAttribute("pc-index") or 1
end

function Ring:PaintCycles()
    if not self.root then return end
    -- Right after a click the counter is newer than the pet bar (it updates a moment later).
    for _, s in ipairs(SEGMENTS) do
        if s.kind == "stance" or s.kind == "move" then
            local list = s.kind == "stance" and self.stances or self.moves
            local i = s.button:GetAttribute("pc-index") or 1
            if list and list[i] then self:PaintCycle(s, list, i) end
        end
    end
end

function Ring:PaintCycle(s, list, i)
    local e = list[i]
    if not e then return end
    local alive = self:PetState() == "alive"
    local pr, pg, pb = self.petR or 1, self.petG or 1, self.petB or 1
    for k, m in ipairs(s.modes or {}) do
        local me = list[k]
        m.icon:SetTexture(me and me.icon or nil)
        if k == i and alive then
            local c = me and me.color
            if c then m.glow:SetVertexColor(c[1], c[2], c[3], 0.9) else m.glow:SetVertexColor(pr, pg, pb, 0.9) end
            m.glow:Show()
            m.icon:SetDesaturation(0)
            m.icon:SetAlpha(1)
        else
            m.glow:Hide()
            m.icon:SetDesaturation(0.75)
            m.icon:SetAlpha(alive and 0.5 or 0.3)
        end
    end
    if e.color and s.kind == "stance" then s.edge:SetVertexColor(e.color[1], e.color[2], e.color[3], EDGE_ALPHA) end
end

local function CharKey()
    return (UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "?")
end

-- No pet at all: released (abandoned), or never tamed. Then the portrait is for taming a new one. Known
-- from the stable's current-pet slot when it can say, from releasing the pet, or from Call Pet failing
-- with "you do not have a pet"; kept per character. A pet in the world, or one in the stable's current
-- slot, clears it.
function Ring:Released()
    ns.db.released = ns.db.released or {}
    local key = CharKey()
    if UnitExists("pet") or ns.db.petDead then
        ns.db.released[key] = nil
        return false
    end
    if C_StableInfo and C_StableInfo.GetStablePetInfo then
        local ok, info = pcall(C_StableInfo.GetStablePetInfo, 1)
        local atStable = C_StableInfo.IsAtStableMaster and ns.Readable(C_StableInfo.IsAtStableMaster())
        -- (only at a stable master: elsewhere its current slot can still hold the pet you just released)
        if ok and atStable and type(info) == "table" then
            ns.db.released[key] = nil
        elseif ok and atStable and info == nil then
            ns.db.released[key] = true
        end
    end
    return ns.db.released[key] and true or false
end

function Ring:SetReleased()
    ns.db.released = ns.db.released or {}
    ns.db.released[CharKey()] = true
    ns.db.petDead = false
    ns.db.portraits = ns.db.portraits or {}
    ns.db.portraits[CharKey()] = nil
    self.portraitDrawn = nil
    self:UpdateNoneMacro()
    self:Refresh()
    self:UpdateTooltip()
end

-- Your target as a pet to tame: its name, family and level, and ok (you can tame it) or why not.
function Ring:TameTarget()
    if not UnitExists("target") then return nil end
    local t = { name = ns.Readable(UnitName("target")), family = ns.Readable(UnitCreatureFamily("target")),
        level = ns.Readable(UnitLevel("target")) }
    local mine = ns.Readable(UnitLevel("player")) or 0
    if not t.family or ns.Readable(UnitPlayerControlled("target")) or ns.Readable(UnitIsDead("target")) then
        t.why = "Not a beast you can tame"
    elseif type(t.level) == "number" and (t.level < 0 or t.level > mine) then
        t.why = "Too high a level for you"
    else
        t.ok = true
    end
    return t
end

-- Taming: the ring around the portrait fills as Tame Beast channels.
local TAME_COLOR = { 0.95, 0.75, 0.2 }
function Ring:TameStarted()
    local dur = 20
    local _, _, _, startMs, endMs = UnitChannelInfo("player")
    startMs, endMs = ns.Readable(startMs), ns.Readable(endMs)
    if type(startMs) == "number" and type(endMs) == "number" and endMs > startMs then dur = (endMs - startMs) / 1000 end
    self.taming = { start = GetTime(), dur = dur }
    if not self.tameDriver then
        self.tameDriver = CreateFrame("Frame", nil, self.art)
        ns.Script(self.tameDriver, "OnUpdate", "Ring: taming fill", function() Ring:PaintTaming() end)
    end
    self.tameDriver:Show()
    self:PaintTaming()
end

function Ring:TameStopped()
    if not self.taming then return end
    self.taming = nil
    if self.tameDriver then self.tameDriver:Hide() end
    self:Queue("health")
end

function Ring:PaintTaming()
    local t = self.taming
    if not t then return end
    if self.healthRing then self.healthRing.lit = nil end      -- (the taming fill draws on the health pieces)
    local frac = (GetTime() - t.start) / t.dur
    if frac >= 1.05 then self:TameStopped() return end
    for i, tick in ipairs(self.ticks) do
        tick:SetVertexColor(TAME_COLOR[1], TAME_COLOR[2], TAME_COLOR[3], (i - 0.5) / TICKS <= frac and 1 or 0.12)
    end
end

-- Your current pet's portrait while it isn't out, drawn from its model: the stable's current-pet slot (1 on
-- Forever) knows it even while it's dismissed, and right after you swap pets at a stable master. Kept per
-- character for when the stable can't say. Returns whether it drew one.
function Ring:StablePortrait(tex)
    local key = CharKey()
    ns.db.portraits = ns.db.portraits or {}
    local id
    if C_StableInfo and C_StableInfo.GetStablePetInfo then
        local ok, info = pcall(C_StableInfo.GetStablePetInfo, 1)
        if ok and type(info) == "table" then
            id = ns.Readable(info.displayID)
        elseif ok and C_StableInfo.IsAtStableMaster and ns.Readable(C_StableInfo.IsAtStableMaster()) then
            ns.db.portraits[key] = nil      -- at the stable with no current pet: none to show
            return false
        end
    end
    if type(id) == "number" and id > 0 then ns.db.portraits[key] = id else id = ns.db.portraits[key] end
    if type(id) ~= "number" or not SetPortraitTextureFromCreatureDisplayID then return false end
    return (pcall(SetPortraitTextureFromCreatureDisplayID, tex, id))
end

function Ring:Refresh()
    if not self.root then return end
    local state = self:PetState()
    local alive = state == "alive"
    for _, s in ipairs(SEGMENTS) do
        if s.kind == "ability" then
            local a = self.abilities and self.abilities[s.n]
            s.icon:SetTexture(a and Icon(a.texture) or nil)
            s.icon:SetShown(a ~= nil)
            s.glow:SetShown(a and a.autoOn and true or false)
            -- (in combat the autocast flag can come back unreadable: keep the slice as it was)
            if not (a and a.autoOn == nil and a.autoAllowed == nil) then
                self:SetBig(s, ns.db.bigManual and a ~= nil and not a.autoOn)
            end
        elseif s.kind == "stance" then
            self:PaintCycle(s, self.stances, Shown(s.button, self.stanceActive))
        elseif s.kind == "move" then
            self:PaintCycle(s, self.moves, Shown(s.button, self.moveActive))
        elseif s.kind == "dash" then
            s.icon:SetTexture(SpellIcon("dash"))
        elseif s.kind == "mend" then
            s.icon:SetTexture(SpellIcon((alive and "mend") or (state == "dead" and "revive") or "call"))
            if not alive then s.icon:SetVertexColor(1, 1, 1, 1) end
        end
        -- (the bottom button is Call / Revive Pet when there's no live pet, so it stays lit)
        local lit = alive or s.kind == "mend"
        s.icon:SetDesaturation((lit and not s.mode) and 0.15 or 1)
        s.icon:SetAlpha(lit and 0.92 or 0.35)
    end
    self:UpdateCooldowns()
    local c = self.centre
    if not UnitExists("pet") and self:Released() then
        -- No pet at all: the portrait tames one. Your target's portrait when it's a beast you can tame,
        -- else the Tame Beast icon.
        local t = self:TameTarget()
        if t and t.ok then
            SetPortraitTexture(c.portrait, "target")
            c.portrait:SetDesaturation(0)
            c.portrait:SetVertexColor(1, 1, 1, 1)
            c.portrait:Show()
            c.icon:Hide()
        else
            c.portrait:Hide()
            c.icon:SetTexture(SpellIcon("tame"))
            c.icon:SetAlpha(1)
            c.icon:Show()
        end
    elseif not UnitExists("pet") then
        -- No pet in the world: your current pet's portrait (from the stable, which knows it while it's
        -- dismissed or after a swap; else the last one drawn), dimmed: click to call it. Revive Pet over it
        -- when it died; the Call Pet icon alone when there's no portrait to show.
        local dead = state == "dead"
        local shown = self:StablePortrait(c.portrait) or self.portraitDrawn
        c.portrait:SetShown(shown and true or false)
        if shown then
            c.portrait:SetDesaturation(dead and 1 or 0.4)
            if dead then c.portrait:SetVertexColor(1, 0.55, 0.55, 0.8) else c.portrait:SetVertexColor(0.7, 0.7, 0.7, 0.9) end
        end
        -- (the faded portrait already says "call me": only a dead pet gets Revive Pet over it)
        c.icon:SetTexture(SpellIcon(dead and "revive" or "call"))
        c.icon:SetAlpha(shown and 0.7 or 1)
        c.icon:SetShown(dead or not shown)
    else
        SetPortraitTexture(c.portrait, "pet")
        self.portraitDrawn = true
        c.portrait:Show()
        c.portrait:SetDesaturation(alive and 0 or 1)
        c.portrait:SetVertexColor(1, alive and 1 or 0.55, alive and 1 or 0.55, alive and 1 or 0.8)
        c.icon:SetTexture(SpellIcon("revive"))
        c.icon:SetAlpha(0.7)
        c.icon:SetShown(not alive)
    end
    self:Queue("ring")
    -- The pet bar changed (stance, autocast, pet called or died): redraw an open tooltip to match.
    self:UpdateTooltip()
end

-------------------------------------------------------------------------------
-- Ability cooldowns
-------------------------------------------------------------------------------

-- seconds left -> seconds + 0.499, so "%.0f" shows 10, 9 ... 1 (no maths on a value that may be secret)
local ceilCurve
local function CeilCurve()
    if ceilCurve == nil then
        ceilCurve = false
        if C_CurveUtil and C_CurveUtil.CreateCurve then
            local ok, c = pcall(function()
                local curve = C_CurveUtil.CreateCurve()
                if Enum.LuaCurveType then curve:SetType(Enum.LuaCurveType.Linear) end
                curve:AddPoint(0, 0.499)
                curve:AddPoint(3600, 3600.499)
                return curve
            end)
            if ok then ceilCurve = c end
        end
    end
    return ceilCurve or nil
end

-- Curves for a countdown the game evaluates (the remaining time may be secret in combat):
-- the text fades out at zero, the icon dims while there's time left.
local fadeCurve, dimCurve
local function ColorCurve(points)
    if not (C_CurveUtil and C_CurveUtil.CreateColorCurve and CreateColor) then return nil end
    local ok, c = pcall(function()
        local curve = C_CurveUtil.CreateColorCurve()
        if Enum.LuaCurveType then curve:SetType(Enum.LuaCurveType.Step) end
        for _, pnt in ipairs(points) do curve:AddPoint(pnt[1], CreateColor(pnt[2], pnt[3], pnt[4], pnt[5])) end
        return curve
    end)
    return ok and c or nil
end

-- One ability's cooldown, from the pet bar's own numbers when they're readable, else from the game's
-- duration object for the pet's spell. Returns
--   "plain", start, duration   a real cooldown with readable times
--   "gcd", start, duration     only the pet's global cooldown
--   "dur", durationObject      a cooldown the game times (may be secret: shown through curves)
--   "ready"
local function ReadCooldown(a)
    if GetPetActionCooldown then
        local ok, start, duration = pcall(GetPetActionCooldown, a.slot)
        local rs, rd = ok and ns.Readable(start), ok and ns.Readable(duration)
        if rs and rd then
            if rs > 0 and rd > 1.5 then return "plain", rs, rd end
            if rs > 0 and rd > 0 then return "gcd", rs, rd end
            return "ready"
        end
    end
    if a.spellID and C_Spell and C_Spell.GetSpellCooldownDuration then
        local ok, d = pcall(C_Spell.GetSpellCooldownDuration, a.spellID)
        if ok and d then
            if not d:HasSecretValues() and d:IsZero() then return "ready" end
            return "dur", d
        end
    end
    return "ready"
end
Ring.ReadCooldown = ReadCooldown

function Ring:EndCooldown(s)
    if s.ending then return end            -- (Clear() can fire OnCooldownDone, which comes back here)
    s.ending = true
    s.mode, s.dur, s.cdEnd = nil, nil, nil
    s.cd:Clear()
    s.cdText:SetText("")
    s.cdText:SetVertexColor(1, 1, 1, 1)
    s.shadeCd:Hide()
    s.icon:SetDesaturation(self:PetState() == "alive" and 0.15 or 1)
    self:PaintUsable(s)
    s.ending = nil
end

function Ring:UpdateCooldowns(event)
    if not self.root then return end
    if self.cdlog then self:LogCooldowns(event) end
    if fadeCurve == nil then
        fadeCurve = ColorCurve({ { 0, 1, 1, 1, 0 }, { 0.05, 1, 1, 1, 1 } }) or false
        dimCurve = ColorCurve({ { 0, 1, 1, 1, 1 }, { 0.05, 0.45, 0.45, 0.45, 1 } }) or false
    end
    local any, gcdStart, gcdDur = false, nil, nil
    local alive = self:PetState() == "alive"
    for _, s in ipairs(SEGMENTS) do
        if s.kind == "ability" then
            local a = self.abilities and self.abilities[s.n]
            local kind, x1, x2 = "ready", nil, nil
            if a and alive then kind, x1, x2 = ReadCooldown(a) end
            if kind == "plain" then
                pcall(s.cd.SetCooldown, s.cd, x1, x2)
                s.mode, s.dur, s.cdEnd = "plain", nil, x1 + x2
                s.icon:SetVertexColor(1, 1, 1, 1)
                s.icon:SetDesaturation(1)
            elseif kind == "dur" then
                pcall(s.cd.SetCooldownFromDurationObject, s.cd, x1)
                s.mode, s.dur, s.cdEnd = "dur", x1, nil
            elseif s.mode then
                self:EndCooldown(s)
            end
            if kind == "gcd" then gcdStart, gcdDur = x1, x2 end
            if s.mode then any = true end
            s.shadeCd:SetShown(s.mode ~= nil)
            if a and self.pendingCast and a.spellID == self.pendingCast then
                ns.db.learned[a.spellID] = kind == "plain" and math.floor(x2 + 0.5) or 0
                self.pendingCast = nil
            end
        end
    end
    if gcdStart then pcall(self.centre.gcd.SetCooldown, self.centre.gcd, gcdStart, gcdDur) end
    if self.pendingCast and GetTime() - (self.pendingAt or 0) > 1 then self.pendingCast = nil end
    local d = self:Segment("dash")
    if d and d.mode then any = true end
    self.ticker:SetShown(any)
    self:UpdateUsable()
    self:UpdateTooltip()
end

-- Not enough focus (or otherwise unusable now): the icon turns blue-grey, as Blizzard's buttons do when
-- out of power. A cooling ability keeps its dimmed look instead.
local function Usable(a)
    if not (a and GetPetActionSlotUsable) then return true end
    local ok, usable = pcall(GetPetActionSlotUsable, a.slot)
    if not ok then return true end
    usable = ns.Readable(usable)
    if usable == nil then return true end
    return usable and true or false
end

function Ring:PaintUsable(s)
    local a = self.abilities and self.abilities[s.n]
    s.unusable = self:PetState() == "alive" and a ~= nil and not Usable(a)
    if s.mode then return end
    if s.unusable then s.icon:SetVertexColor(0.45, 0.5, 1, 1) else s.icon:SetVertexColor(1, 1, 1, 1) end
    self:PaintFocusShade(s)
end

function Ring:UpdateUsable()
    if not self.root then return end
    for _, s in ipairs(SEGMENTS) do
        if s.kind == "ability" then self:PaintUsable(s) end
    end
end

-- /beastcommander cdlog: print each ability's raw cooldown reading whenever it changes, with the event
-- that asked. One short fight with this on shows which reading the game gives in and out of combat.
function Ring:LogCooldowns(event)
    self.cdlast = self.cdlast or {}
    for i, a in ipairs(self.abilities or {}) do
        local st, du, en = "n/a", "n/a", "n/a"
        if GetPetActionCooldown then
            local ok, x, y, z = pcall(GetPetActionCooldown, a.slot)
            if ok then st, du, en = x, y, z else st = "error" end
        end
        local function plain(v)
            if ns.IsSecret(v) then return "secret" end
            if type(v) == "number" then return ("%.1f"):format(v) end
            return tostring(v)
        end
        local line = ("%s petbar start=%s dur=%s on=%s -> %s"):format(tostring(a.name), plain(st), plain(du),
            plain(en), (ReadCooldown(a)))
        if self.cdlast[i] ~= line then
            self.cdlast[i] = line
            ns.Print(("cdlog %.1f %s %s%s"):format(GetTime() % 1000, event or "?", line,
                InCombatLockdown() and " (combat)" or ""))
        end
    end
end

local function Countdown(s)
    if s.mode == "dur" then
        local d = s.dur
        if not d:HasSecretValues() and d:GetRemainingDuration(1) <= 0 then Ring:EndCooldown(s) return end
        local curve = CeilCurve()
        local v = curve and d:EvaluateRemainingDuration(curve, 1) or d:GetRemainingDuration(1)
        s.cdText:SetText(string.format("%.0f", v))
        if fadeCurve then s.cdText:SetVertexColor(d:EvaluateRemainingDuration(fadeCurve, 1):GetRGBA()) end
        if dimCurve then s.icon:SetVertexColor(d:EvaluateRemainingDuration(dimCurve, 1):GetRGBA()) end
    elseif s.mode == "plain" then
        local left = s.cdEnd - GetTime()
        if left <= 0 then Ring:EndCooldown(s) else s.cdText:SetText(string.format("%d", math.ceil(left))) end
    end
end

-- (a method, not a local: Init above calls it)
function Ring:BuildTicker()
    local t = CreateFrame("Frame", nil, self.art)
    local wait = 0
    ns.Script(t, "OnUpdate", "Ring: cooldown countdown", function(_, elapsed)
        wait = wait - elapsed
        if wait > 0 then return end
        wait = 0.1
        for _, s in ipairs(SEGMENTS) do
            if s.mode then
                local ok, err = pcall(Countdown, s)
                if not ok then ns.ReportError(err) Ring:EndCooldown(s) end
            end
        end
        local h = Ring.hover
        if h and (h.kind == "ability" or h.kind == "dash") and h.mode then Ring:UpdateTooltip() end
    end)
    t:Hide()
    self.ticker = t
end

-- Health colours: one curve per tick. Below the tick's share of health it's clear; above it, the
-- ClassAct health colour for the pet's health now. The game evaluates it, so it works in combat
-- while health itself is secret.
local function Lerp(a, b, t)
    return a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t
end

local function HealthAt(h, x)
    if x >= 0.5 then return Lerp(h.half, h.full, (x - 0.5) / 0.5) end
    return Lerp(h.low, h.half, x / 0.5)
end

-- What an ability costs: the amount and the power's name (Focus).
-- An ability's focus cost, remembered (the game hands back a new table each time it's asked, and the
-- shading asks on every focus change). Forgotten whenever the pet's abilities are read again
-- (Ring:SetupActions), so a new rank's cost comes through. A "no cost" answer is only kept out of combat,
-- where the numbers can't be hidden.
local costCache = {}
local ReadCost
local function Cost(spellID)
    if not spellID then return nil end
    local c = costCache[spellID]
    if c == nil then
        local n, label = ReadCost(spellID)
        if n then c = { n, label } elseif not InCombatLockdown() then c = false end
        if c ~= nil then costCache[spellID] = c end
        return n, label
    end
    if c then return c[1], c[2] end
end
function Ring.ForgetCosts() wipe(costCache) end
ReadCost = function(spellID)
    if not (spellID and C_Spell and C_Spell.GetSpellPowerCost) then return nil end
    local ok, costs = pcall(C_Spell.GetSpellPowerCost, spellID)
    if not ok or type(costs) ~= "table" then return nil end
    for _, c in ipairs(costs) do
        local n = ns.Readable(c.minCost) or ns.Readable(c.cost)
        if n and n > 0 then
            local token = ns.Readable(c.name)
            local label = token and (rawget(_G, token) or (token:sub(1, 1) .. token:sub(2):lower())) or "Focus"
            return n, label
        end
    end
end

local FOCUS = (Enum and Enum.PowerType and Enum.PowerType.Focus) or 2

-------------------------------------------------------------------------------
-- Range. C_Spell.IsSpellInRange with a pet ability measures from the pet (tested in game: you stood
-- still, the pet ran in, it turned true). Checked against the pet's target, or your enemy target when
-- the pet has none (pet abilities go at that). In combat the answer may be secret: the colour is then
-- set straight from it with SetVertexColorFromBoolean, which accepts secret values.
-------------------------------------------------------------------------------
local RANGE_CLEAR, RANGE_OUT

local function RangeUnit()
    if UnitExists("pettarget") then return "pettarget" end
    if UnitExists("target") and UnitCanAttack("player", "target") then return "target" end
end

-- true / false / nil (nothing to check against), or a secret boolean in combat.
function Ring:InRange(a, unit)
    unit = unit or RangeUnit()
    if not (unit and a and a.spellID and C_Spell and C_Spell.IsSpellInRange) then return nil end
    local ok, v = pcall(C_Spell.IsSpellInRange, a.spellID, unit)
    if ok then return v end
end

function Ring:UpdateRange()
    if not self.root then return end
    if not RANGE_CLEAR and CreateColor then
        RANGE_CLEAR, RANGE_OUT = CreateColor(0, 0, 0, 0), CreateColor(0.85, 0.1, 0.08, 0.42)
    end
    -- Nothing to check (ring hidden, no live pet, nothing to attack): clear the shading once, then rest.
    local unit
    if self.root:IsVisible() and self:PetState() == "alive" then unit = RangeUnit() end
    if not unit then
        if self.rangeShaded ~= false then
            for _, s in ipairs(SEGMENTS) do
                if s.shadeRange then s.shadeRange:SetVertexColor(0, 0, 0, 0) end
            end
            self.rangeShaded = false
        end
        return
    end
    self.rangeShaded = true
    for _, s in ipairs(SEGMENTS) do
        if s.shadeRange then
            local a = self.abilities and self.abilities[s.n]
            local v = self:InRange(a, unit)
            if ns.IsSecret(v) then
                if s.shadeRange.SetVertexColorFromBoolean and RANGE_CLEAR then
                    s.shadeRange:SetVertexColorFromBoolean(v, RANGE_CLEAR, RANGE_OUT)
                else
                    s.shadeRange:SetVertexColor(0, 0, 0, 0)
                end
            elseif v == false then
                s.shadeRange:SetVertexColor(0.85, 0.1, 0.08, 0.42)
            else
                s.shadeRange:SetVertexColor(0, 0, 0, 0)
            end
        end
    end
end

-------------------------------------------------------------------------------
-- Batched repaints. Health, focus and cooldown events can come many times a second in a fight, and each
-- repaint asks the game for 60 tick colours (the values are secret in combat, so it can't be skipped when
-- nothing changed). The first event paints at once; more within QUEUE_GAP wait and are painted together.
-------------------------------------------------------------------------------
local QUEUE_GAP = 0.1
local queued, queueWaiting = {}, false
function Ring:Flush()
    self.flushedAt = GetTime()
    local cd, health, focus = queued.cooldowns, queued.health, queued.focus
    queued.cooldowns, queued.health, queued.focus = nil, nil, nil
    if cd then ns.Try("Ring: cooldowns", self.UpdateCooldowns, self, cd ~= true and cd or nil) end
    if health then ns.Try("Ring: health ring", self.PaintHealth, self) end
    if focus then ns.Try("Ring: focus ring", self.PaintFocus, self) end
end
-- what: "health", "focus", "ring" (both) or "cooldowns" (event: the cooldown event, for /bcmd cdlog)
function Ring:Queue(what, event)
    if what == "cooldowns" and self.cdlog then self:UpdateCooldowns(event) return end
    if what == "ring" then
        queued.health, queued.focus = true, true
    else
        queued[what] = event or true
    end
    if queueWaiting then return end
    local wait = (self.flushedAt or 0) + QUEUE_GAP - GetTime()
    if wait <= 0 then self:Flush() return end
    queueWaiting = true
    ns.After(wait, function()
        queueWaiting = false
        Ring:Flush()
    end, "Ring: batched repaint")
end

function Ring.FocusColor()
    local c = PowerBarColor and PowerBarColor.FOCUS
    if c and c.r then return c.r, c.g, c.b end
    return 1, 0.5, 0.25
end

-- The focus ring. UnitPowerPercent evaluates the curve itself, so this works in combat too.
-- How many of the 60 pieces a share lights: piece i is lit when (i - 0.5) / TICKS <= frac.
local function LitCount(frac)
    return math.max(0, math.min(TICKS, math.floor(frac * TICKS + 0.5)))
end

-- Plain numbers: pieces 1..lit in r, g, b, the rest clear; only the pieces that change are touched. The last
-- drawing is kept in ring.lit / ring.r, g, b (lit nil: unknown, paint them all).
local function PaintLit(pieces, ring, lit, r, g, b)
    local from, to = 1, TICKS
    if ring.lit and ring.r == r and ring.g == g and ring.b == b then
        if ring.lit == lit then return end
        from, to = math.min(ring.lit, lit) + 1, math.max(ring.lit, lit)
    end
    for i = from, to do
        pieces[i]:SetVertexColor(r, g, b, i <= lit and 1 or 0)
    end
    ring.lit, ring.r, ring.g, ring.b = lit, r, g, b
end

-- Hidden numbers (the pet's focus always, its health in combat): each piece's alpha comes from its own step
-- curve (0 below the piece's share, 1 from it). Number curves give back numbers, so nothing is left for the
-- garbage collector; colour curves gave back a new colour object per piece (ModPerf: 41 of 43 MB garbage).
-- SetVertexColor takes the hidden numbers as they are.
function Ring:PaintFocusPieces()
    local fr, fg, fb = Ring.FocusColor()
    local curves = self.alphaCurves
    for i, t in ipairs(self.focusTicks) do
        local ok, a = pcall(UnitPowerPercent, "pet", FOCUS, false, curves[i])
        if ok then t:SetVertexColor(fr, fg, fb, a) else t:SetVertexColor(0, 0, 0, 0) end
    end
end

function Ring:PaintFocusShades()
    for _, s in ipairs(SEGMENTS) do
        if s.kind == "ability" or s.kind == "dash" then self:PaintFocusShade(s) end
    end
end

function Ring:PaintFocus()
    if not self.focusTicks then return end
    ns.Try("Ring: focus shading on slices", self.PaintFocusShades, self)
    self.focusRing = self.focusRing or {}
    if self:PetState() ~= "alive" then
        PaintLit(self.focusTicks, self.focusRing, 0, 0, 0, 0)
        return
    end
    -- Plain numbers if the game gives them: only the pieces that changed are repainted.
    local p, max = ns.Readable(UnitPower("pet", FOCUS)), ns.Readable(UnitPowerMax("pet", FOCUS))
    if type(p) == "number" and type(max) == "number" and max > 0 then
        local r, g, b = Ring.FocusColor()
        PaintLit(self.focusTicks, self.focusRing, LitCount(p / max), r, g, b)
        return
    end
    -- Hidden (on Forever the pet's focus is hidden even out of combat): 60 number lookups.
    self.focusRing.lit = nil
    if self.alphaCurves and UnitPowerPercent then
        ns.Try("Ring: focus ring in combat (60 lookups)", self.PaintFocusPieces, self)
    end
end

-- An ability's "not enough focus" darkening: a step at its cost as a share of the pet's maximum focus.
-- Built per ability and rebuilt when the cost or maximum changes. Number curves (see PaintFocusPieces): the
-- shade's alpha, and the icon's brightness.
function Ring:FocusShadeCurves(s, a)
    local cost = a and a.spellID and Cost(a.spellID)
    local max = ns.Readable(UnitPowerMax("pet", FOCUS))
    if type(max) == "number" and max > 0 then self.focusMax = max end
    max = self.focusMax or 100
    local thr = cost and cost / max
    if thr == s.focusThr then return end
    s.focusThr = thr
    s.focusShadeCurve, s.focusIconCurve = nil, nil
    if not (thr and C_CurveUtil and C_CurveUtil.CreateCurve) then return end
    local function Step(below, above)
        local c = C_CurveUtil.CreateCurve()
        if Enum.LuaCurveType then c:SetType(Enum.LuaCurveType.Step) end
        c:AddPoint(0, below)
        c:AddPoint(math.min(thr, 1), above)
        return c
    end
    s.focusShadeCurve = Step(0.5, 0)        -- shade alpha
    s.focusIconCurve = Step(0.45, 1)        -- icon brightness
end

function Ring:PaintFocusShade(s)
    if not s.shadeFocus then return end
    local a
    if s.kind == "dash" then
        if s.shown then a = self:DashSpell() end
    else
        a = self.abilities and self.abilities[s.n]
    end
    if not a or s.mode or self:PetState() ~= "alive" then
        s.shadeFocus:SetVertexColor(0, 0, 0, 0)
        return
    end
    -- Plain numbers when the game gives them; curves when focus is hidden.
    local p = ns.Readable(UnitPower("pet", FOCUS))
    if type(p) == "number" then
        local cost = Cost(a.spellID)
        local short = cost and p < cost
        s.shadeFocus:SetVertexColor(0, 0, 0, short and 0.5 or 0)
        if not s.unusable then
            if short then s.icon:SetVertexColor(0.45, 0.45, 0.45, 1) else s.icon:SetVertexColor(1, 1, 1, 1) end
        end
        return
    end
    self:FocusShadeCurves(s, a)
    if s.focusShadeCurve and UnitPowerPercent then
        local ok, v = pcall(UnitPowerPercent, "pet", FOCUS, false, s.focusShadeCurve)
        if ok then s.shadeFocus:SetVertexColor(0, 0, 0, v) end
        if not s.unusable then
            ok, v = pcall(UnitPowerPercent, "pet", FOCUS, false, s.focusIconCurve)
            if ok then s.icon:SetVertexColor(v, v, v, 1) end
        end
    end
end

function Ring:BuildCurves(h)
    if not (C_CurveUtil and C_CurveUtil.CreateColorCurve and C_CurveUtil.CreateCurve and CreateColor) then return end
    -- Every piece of both rings: alpha 0 below its share, 1 from it (a number curve each, shared by both rings).
    local alpha = {}
    for i = 1, TICKS do
        local c = C_CurveUtil.CreateCurve()
        if Enum.LuaCurveType then c:SetType(Enum.LuaCurveType.Step) end
        c:AddPoint(0, 0)
        c:AddPoint((i - 0.5) / TICKS, 1)
        alpha[i] = c
    end
    self.alphaCurves = alpha
    -- The health colour now, for all the lit pieces (one lookup): low -> half -> full, as HealthAt.
    local hc = C_CurveUtil.CreateColorCurve()
    if Enum.LuaCurveType then hc:SetType(Enum.LuaCurveType.Linear) end
    for _, x in ipairs({ 0, 0.5, 1 }) do
        local r, g, b = HealthAt(h, x)
        hc:AddPoint(x, CreateColor(r, g, b, 1))
    end
    self.healthColorCurve = hc
    -- The bottom button: Mend Pet dims at full health; or, when the game reports happiness, Mend Pet
    -- gives way to the happiness face at full health.
    local function Step(below, full)
        local c = C_CurveUtil.CreateColorCurve()
        if Enum.LuaCurveType then c:SetType(Enum.LuaCurveType.Step) end
        c:AddPoint(0, CreateColor(below[1], below[2], below[3], below[4]))
        c:AddPoint(0.995, CreateColor(full[1], full[2], full[3], full[4]))
        return c
    end
    self.mendCurve = Step({ 1, 1, 1, 0.92 }, { 0.55, 0.55, 0.55, 0.4 })
    self.mendGiveWay = Step({ 1, 1, 1, 0.92 }, { 1, 1, 1, 0 })
    self.moodCurve = Step({ 1, 1, 1, 0 }, { 1, 1, 1, 1 })
end

-- Hidden health: one colour lookup for the colour now, then each piece's alpha from its number curve.
function Ring:PaintHealthPieces()
    local ok, color = pcall(UnitHealthPercent, "pet", true, self.healthColorCurve)
    if not (ok and color and color.GetRGB) then return end
    local r, g, b = color:GetRGB()
    local curves = self.alphaCurves
    for i, t in ipairs(self.ticks) do
        local okA, a = pcall(UnitHealthPercent, "pet", true, curves[i])
        if okA then t:SetVertexColor(r, g, b, a) else t:SetVertexColor(0, 0, 0, 0) end
    end
end

function Ring:PaintHealth()
    if not self.root then return end
    local alive = self:PetState() == "alive"
    local mend
    for _, s in ipairs(SEGMENTS) do if s.kind == "mend" then mend = s end end
    if not alive then
        if self.healthRing then self.healthRing.lit = nil end      -- (drawn here, not by PaintLit)
        if self.taming then
            self:PaintTaming()
        else
            for _, t in ipairs(self.ticks) do t:SetVertexColor(0, 0, 0, 0) end
        end
        if mend then mend.mood:SetVertexColor(1, 1, 1, 0) end
        return
    end
    local moodShown = mend and mend.moodKnown
    self.healthRing = self.healthRing or {}
    -- Plain numbers whenever the game gives them: only the pieces that changed are repainted.
    local hp, hpMax = ns.Readable(UnitHealth("pet")), ns.Readable(UnitHealthMax("pet"))
    if type(hp) == "number" and type(hpMax) == "number" and hpMax > 0 then
        local frac = hp / hpMax
        local r, g, b = HealthAt(ns.Look.HealthColors(), frac)
        PaintLit(self.ticks, self.healthRing, LitCount(frac), r, g, b)
        if mend then
            local full = frac >= 0.995
            mend.icon:SetVertexColor(1, 1, 1, (full and moodShown) and 0 or (full and 0.4 or 0.92))
            mend.mood:SetVertexColor(1, 1, 1, (full and moodShown) and 1 or 0)
        end
        return
    end
    self.healthRing.lit = nil
    if self.alphaCurves and self.healthColorCurve and UnitHealthPercent then
        ns.Try("Ring: health ring hidden (60 lookups)", self.PaintHealthPieces, self)
        if mend then
            local ok, color = pcall(UnitHealthPercent, "pet", true, moodShown and self.mendGiveWay or self.mendCurve)
            if ok and color and color.GetRGBA then mend.icon:SetVertexColor(color:GetRGBA()) end
            if moodShown then
                ok, color = pcall(UnitHealthPercent, "pet", true, self.moodCurve)
                if ok and color and color.GetRGBA then mend.mood:SetVertexColor(color:GetRGBA()) end
            else
                mend.mood:SetVertexColor(1, 1, 1, 0)
            end
        end
    end
end

-- The bottom button's happiness face: Blizzard's classic faces, or the Feed Pet icon if this client
-- doesn't have them.
function Ring:PaintMood(mend, mood)
    local Look = ns.Look
    local known = mood and Look.MoodIcon(mood) and true or false
    if self.lastMood == nil then self.lastMood = mood end     -- (LearnFeeding watches for Happy -> Content)
    if known and mood ~= mend.moodShownFor then
        mend.mood:SetTexture(Look.MoodIcon(mood))
        mend.moodShownFor = mood
    end
    if known ~= mend.moodKnown then
        mend.moodKnown = known
        self:PaintHealth()
    end
end

-- Colours and fill from ClassAct and SidePane. The fill is one copy of the texture laid across the whole
-- ring and cut out by each segment's mask, so the pattern runs on from one segment to the next.
function Ring:Paint()
    if not self.root then return end
    local Look = ns.Look
    local r, g, b = Look.PetColor()
    self.petR, self.petG, self.petB = r, g, b

    local h = Look.HealthColors()
    local sig = ("%.3f%.3f%.3f%.3f%.3f%.3f%.3f%.3f%.3f"):format(h.full.r, h.full.g, h.full.b,
        h.half.r, h.half.g, h.half.b, h.low.r, h.low.g, h.low.b)
    if sig ~= self.healthSig then
        self.healthSig = sig
        self:BuildCurves(h)
        self:PaintHealth()
    end

    Look.PaintThemes()
    self:PaintLearning()

    local bg = Look.Background()
    local key = bg.file and tostring(bg.file) or "colour"
    local alpha, mult, lift = Look.Shade()
    local parts = { self.centre }
    for _, s in ipairs(SEGMENTS) do parts[#parts + 1] = s end
    for _, s in ipairs(parts) do
        if key ~= self.bgKey then
            if bg.file then
                s.fill:SetTexture(bg.file)
                s.fill:SetTexCoord(0, 1, 0, 1)
            else
                local c = bg.color
                s.fill:SetColorTexture(c[1] or 0, c[2] or 0, c[3] or 0, 0.9)
            end
        end
        -- brightness: darker by shading the fill, lighter by adding white over it; opacity on both
        s.fill:SetVertexColor(mult, mult, mult, alpha)
        s.tint:SetBlendMode("ADD")
        s.tint:SetVertexColor(1, 1, 1, lift * alpha)
        s.tint:SetShown(lift > 0)
        if s.kind ~= "stance" and s ~= self.centre then s.edge:SetVertexColor(r, g, b, EDGE_ALPHA) end
    end
    self.bgKey = key

    -- Happiness on the thin ring round the portrait, only when the pet needs attention: not happy, or
    -- losing loyalty. A happy pet (or one the game says nothing about) shows no ring.
    local mood, _, rate = Look.Happiness()
    local mc = mood and Look.MOOD[mood]
    local attention = mc and (mood < 3 or (type(rate) == "number" and rate < 0))
    if attention then self.centre.edge:SetVertexColor(mc.r, mc.g, mc.b, 1) end
    self.centre.edge:SetShown(attention and true or false)
    for _, s in ipairs(SEGMENTS) do if s.kind == "mend" then self:PaintMood(s, mood) end end
    self:PaintCycles()
end

-------------------------------------------------------------------------------
-- Tooltips
-------------------------------------------------------------------------------

local function Hint(left, right)
    GameTooltip:AddDoubleLine(left, right, 0.67, 0.83, 0.45, 0.9, 0.9, 0.9)
end

-- An ability's cost, its cooldown (learned from the pet's casts) and what it's doing now.
-------------------------------------------------------------------------------
-- Learning badges: a small book on the slice of an ability whose rank your pet knows and you don't yet (you
-- learn it when your pet uses it); a green check for a few seconds once you've learned it. Abilities not on
-- the ring badge the portrait. ns.Learning.map comes from Training.lua: [local name] = { en, rank, label }.
-------------------------------------------------------------------------------
local BOOK = "Interface\\Icons\\INV_Misc_Book_09"
local CHECK = "Interface\\RaidFrame\\ReadyCheck-Ready"

local function Badge(icon, size, dx, dy)
    local t = icon:GetParent():CreateTexture(nil, "OVERLAY", nil, 7)
    t:SetSize(size, size)
    t:SetPoint("CENTER", icon, "TOPRIGHT", dx, dy)
    t:Hide()
    return t
end

function Ring:SliceAbilityName(s)
    if s.kind == "ability" then
        local a = self.abilities and self.abilities[s.n]
        return a and a.name
    elseif s.kind == "dash" then
        return SpellName("dash")
    end
end

function Ring:PaintLearning()
    if not self.root then return end
    local map = ns.Learning and ns.Learning.map or {}
    local now, onRing = GetTime(), {}
    for _, s in ipairs(SEGMENTS) do
        if (s.kind == "ability" or s.kind == "dash") and s.icon then
            s.badge = s.badge or Badge(s.icon, 14, -3, -3)
            local name = self:SliceAbilityName(s)
            local L = name and map[name]
            s.learning = L
            if L then onRing[name] = true end
            if s.flashUntil and now < s.flashUntil then
                s.badge:SetTexture(CHECK); s.badge:Show()
            elseif L then
                s.badge:SetTexture(BOOK); s.badge:Show()
            else
                s.badge:Hide()
            end
        end
    end
    local extra = {}
    for name, L in pairs(map) do if not onRing[name] then extra[#extra + 1] = L end end
    self.learningExtra = extra
    local c = self.centre
    if c and c.portrait then
        c.badge = c.badge or Badge(c.portrait, 18, -12, -12)
        c.badge:SetTexture(BOOK)
        c.badge:SetShown(#extra > 0)
    end
end

-- Just learned these (local names): their slices show a green check for a few seconds.
function Ring:FlashLearned(names)
    local until_ = GetTime() + 4
    for _, s in ipairs(SEGMENTS) do
        local name = (s.kind == "ability" or s.kind == "dash") and self:SliceAbilityName(s)
        if name and names[name] then s.flashUntil = until_ end
    end
    self:PaintLearning()
    ns.After(4.1, function() Ring:PaintLearning() end)
end

-- /bcmd learntest: show the book on your first ability's slice for a few seconds, then the green check.
ns.debug.learntest = function()
    local name
    for _, s in ipairs(SEGMENTS) do
        if s.kind == "ability" then name = Ring:SliceAbilityName(s) end
        if name then break end
    end
    if not name then ns.Print("No ability on the ring to show it on.") return end
    ns.Learning = ns.Learning or { map = {} }
    local real = ns.Learning.map
    ns.Learning.map = { [name] = { label = name .. " (preview)" } }
    Ring:PaintLearning()
    ns.Print(("Preview: the book on %s for 6 seconds (hover it for the tooltip), then the learned check."):format(name))
    ns.After(6, function()
        ns.Learning.map = real or {}
        Ring:FlashLearned({ [name] = true })
        if ns.Learning.Refresh then ns.Learning.Refresh() end
    end)
end

function Ring:AbilityLines(s, a)
    local cost, power = Cost(a.spellID)
    local learned = a.spellID and ns.db.learned[a.spellID]
    GameTooltip:AddLine(" ")
    if cost then GameTooltip:AddDoubleLine("Cost", ("%d %s"):format(cost, power), 0.7, 0.7, 0.7, 1, 1, 1) end
    if learned == 0 then
        GameTooltip:AddDoubleLine("Cooldown", cost and ("none: use it while " .. power .. " lasts") or "none",
            0.7, 0.7, 0.7, 1, 1, 1)
    elseif learned then
        GameTooltip:AddDoubleLine("Cooldown", learned .. " sec", 0.7, 0.7, 0.7, 1, 1, 1)
    else
        GameTooltip:AddDoubleLine("Cooldown", "shown after the pet first uses it", 0.7, 0.7, 0.7, 0.6, 0.6, 0.6)
    end
    local state, r, g, b
    if self:PetState() ~= "alive" then
        state, r, g, b = "No pet", 0.6, 0.6, 0.6
    elseif s.mode == "plain" and s.cdEnd then
        state, r, g, b = ("Ready in %d sec"):format(math.max(1, math.ceil(s.cdEnd - GetTime()))), 1, 0.82, 0
    elseif s.mode then
        state, r, g, b = "Cooling down", 1, 0.82, 0
    elseif s.unusable then
        state, r, g, b = cost and ("Not enough " .. power) or "Can't be used now", 0.5, 0.6, 1
    else
        state, r, g, b = "Ready", 0.4, 1, 0.4
    end
    GameTooltip:AddDoubleLine("Now", state, 0.7, 0.7, 0.7, r, g, b)
    -- Range from the pet to its target (or yours). Left out when there's nothing to check, or in combat if
    -- the game keeps the answer secret (the red wash on the slice still shows it).
    if self:PetState() == "alive" then
        local v = self:InRange(a)
        if not ns.IsSecret(v) and v ~= nil then
            if v then
                GameTooltip:AddDoubleLine("Range", "in reach", 0.7, 0.7, 0.7, 0.4, 1, 0.4)
            else
                GameTooltip:AddDoubleLine("Range", "pet too far from the target", 0.7, 0.7, 0.7, 1, 0.35, 0.3)
            end
        end
    end
    GameTooltip:AddDoubleLine("Autocast", a.autoOn and "on (the pet uses it by itself)" or "off",
        0.7, 0.7, 0.7, a.autoOn and 0.94 or 0.6, a.autoOn and 0.62 or 0.6, a.autoOn and 0.15 or 0.6)
end

-- Redraw the tooltip of the button under the mouse, if it's still showing.
function Ring:UpdateTooltip()
    local s = self.hover
    local b = s and (s.hoverButton or s.button)
    if b and GameTooltip:IsOwned(b) then self:Tooltip(s, b) end
end

-------------------------------------------------------------------------------
-- Feeding. The game only says Happy / Content / Unhappy, and Forever's decay rate isn't published, so
-- Beast Commander learns it: the time from your last Feed Pet to the pet dropping from Happy to Content.
-- The clock only runs while you're logged in.
-------------------------------------------------------------------------------

function Ring:Clock()
    local now = GetTime()
    ns.db.clock = (ns.db.clock or 0) + math.max(0, now - (self.clockAt or now))
    self.clockAt = now
    return ns.db.clock
end

function Ring:PetKey()
    local name = ns.Readable(UnitName("pet"))
    if type(name) == "string" and name ~= "" then self.petKey = name end
    return self.petKey
end

function Ring:Fed()
    local key = self:PetKey()
    if key then ns.db.fed[key] = self:Clock() end
    self:UpdateTooltip()
end

-- The pet's family -> its hungry sound, media/sounds/hungry_<name>.ogg (tools/make_sounds.py); a list plays one
-- at random. Families without one stay quiet.
local HUNGRY = {
    Bat = "bat", Bear = "bear", Boar = "boar", Cat = "cat", Crab = "crab", Crocolisk = "crocolisk",
    Fox = "fox", Gorilla = "gorilla", Hyena = "hyena", Raptor = "raptor", Scorpid = "scorpid", Spider = "spider",
    Tallstrider = "tallstrider", Wolf = "wolf",
    ["Bird of Prey"] = { "owl", "hawk" }, ["Carrion Bird"] = "carrion_bird",
    Turtle = "serpent", ["Wind Serpent"] = "serpent",
}

local function RepeatSeconds()
    local n = tonumber(ns.db.hungryRepeat)
    if not n then return 60 end
    return math.max(0, math.floor(n))
end

-- Play the pet's hungry sound ("force" for the settings' Test button: plays whatever the setting, cuts off a test
-- still playing, and doesn't hold back the next real one). Returns whether the family has one, and whether the
-- game played it.
function Ring:HungrySound(force)
    if not force and ns.db.hungrySound == false then return false end
    local fam = ns.Readable(UnitCreatureFamily("pet"))
    local name = type(fam) == "string" and HUNGRY[fam]
    if type(name) == "table" then name = name[math.random(#name)] end
    if not name then return false end
    local file = ns.MEDIA .. "sounds\\hungry_" .. name .. ".ogg"
    if force then
        if self.testSound then StopSound(self.testSound) end
        local played, handle = PlaySoundFile(file, "Master")
        self.testSound = played and handle or nil
        return true, played and true or false
    end
    local now = GetTime()
    local gap = RepeatSeconds()
    gap = gap > 0 and math.min(gap, 60) or 60
    if self.lastHungry and now - self.lastHungry < gap then return false end
    self.lastHungry = now
    return true, PlaySoundFile(file, "Master") and true or false
end

-- While the pet isn't happy, the sound again every few seconds (the setting), out of combat only. The clock
-- starts when it first looks unhappy, so a login with a content pet stays quiet until the time has passed.
function Ring:HungryRepeat()
    local every = RepeatSeconds()
    if every <= 0 or ns.db.hungrySound == false or self:PetState() ~= "alive" then
        self.hungrySince = nil
        return
    end
    local mood = ns.Look.Happiness()
    if not mood or mood >= 3 then self.hungrySince = nil return end
    local now = GetTime()
    self.hungrySince = self.hungrySince or now
    if InCombatLockdown() then return end
    local last = math.max(self.lastHungry or 0, self.hungrySince)
    if now - last >= every then self:HungrySound() end
end

function Ring:LearnFeeding()
    local mood = ns.Look.Happiness()
    local key = self:PetKey()
    -- happiness dropped for the same living pet: it's getting hungry (dying costs happiness too, so a drop
    -- while it's dead, or just as it comes back, isn't hunger)
    local alive = self:PetState() == "alive" and not (self.revivedAt and GetTime() - self.revivedAt < 10)
    if alive and mood and self.lastMood and mood < self.lastMood and key and key == self.lastMoodKey then
        self:HungrySound()
    end
    self.lastMoodKey = key
    local fed = key and ns.db.fed[key]
    if self.lastMood == 3 and mood == 2 and fed then
        local took = self:Clock() - fed
        if took > 120 then
            ns.db.happyFor = ns.db.happyFor and math.floor((ns.db.happyFor + took) / 2) or math.floor(took)
        end
    end
    self.lastMood = mood
end

local function Duration(sec)
    sec = math.max(0, math.floor(sec))
    if sec < 60 then return "under a minute" end
    local m = math.floor(sec / 60)
    if m < 60 then return m .. " min" end
    return ("%d hr %d min"):format(math.floor(m / 60), m % 60)
end

-- Happiness (with its face), then when the pet was fed and when it's next due.
function Ring:FeedLines(withMood)
    local Look = ns.Look
    local h, dmg = Look.Happiness()
    if not h then return end
    local c = Look.MOOD[h]
    if withMood then
        local face = ("|T%s:16:16|t "):format(Look.MoodIcon(h))
        local text = Look.MOOD_NAME[h]
        if type(dmg) == "number" then text = ("%s: %d%% damage"):format(text, dmg) end
        GameTooltip:AddLine(face .. text, c.r, c.g, c.b)
    end
    local key = self:PetKey()
    local fed = key and ns.db.fed[key]
    local now = self:Clock()
    if fed then GameTooltip:AddLine("Fed " .. Duration(now - fed) .. " ago", 0.8, 0.8, 0.8) end
    if h < 3 then
        GameTooltip:AddLine("Feed now", c.r, c.g, c.b)
    elseif fed and ns.db.happyFor then
        local left = fed + ns.db.happyFor - now
        if left > 60 then
            GameTooltip:AddLine("Next feed in about " .. Duration(left), 0.6, 0.85, 0.6)
        else
            GameTooltip:AddLine("Next feed: due soon", 0.94, 0.78, 0.22)
        end
    elseif fed then
        GameTooltip:AddLine("Next feed: learning. Shown after your pet first drops to Content after a feed.",
            0.6, 0.6, 0.6, true)
    else
        GameTooltip:AddLine("Feed your pet once to start the feeding timer.", 0.6, 0.6, 0.6, true)
    end
end

-- Level, family, happiness, loyalty and diet, under the pet's name on the portrait's tooltip.
-- The pet's progress to its next level: "Experience  1,234 / 5,000 (25%)". A pet can't pass your level:
-- then a note says so.
local function Num(n)
    return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n)
end

function Ring:ExperienceLine(level)
    -- (the same call SidePane's pet XP line on the experience bar uses, which works on Forever)
    local fn = rawget(_G, "GetPetExperience") or (C_PetInfo and C_PetInfo.GetPetExperience)
    if type(fn) ~= "function" then return end
    local ok, cur, nxt = pcall(fn)
    if not ok then return end
    cur, nxt = ns.Readable(cur), ns.Readable(nxt)
    if type(cur) ~= "number" or type(nxt) ~= "number" or nxt <= 0 then return end
    local pct = math.floor(cur / nxt * 100)
    GameTooltip:AddDoubleLine("Experience", ("%s / %s (%d%%)"):format(Num(cur), Num(nxt), pct),
        0.7, 0.7, 0.7, 0.55, 0.75, 1)
    local mine = ns.Readable(UnitLevel("player"))
    if type(level) == "number" and type(mine) == "number" and level >= mine then
        GameTooltip:AddLine("Can't pass your level: it levels when you do.", 0.6, 0.6, 0.6, true)
    end
end

function Ring:PetLines()
    local Look = ns.Look
    local level = ns.Readable(UnitLevel("pet"))
    local family = ns.Readable(UnitCreatureFamily("pet"))
    if level or family then
        local text = (type(level) == "number" and level > 0) and ("Level " .. level) or ""
        if type(family) == "string" then text = (text ~= "" and text .. " " or "") .. family end
        if text ~= "" then GameTooltip:AddLine(text, 1, 1, 1) end
    end
    self:ExperienceLine(level)
    local h, _, rate = Look.Happiness()
    if h then
        self:FeedLines(true)
        if type(rate) == "number" and rate ~= 0 then
            if rate > 0 then
                GameTooltip:AddLine("Gaining loyalty", 0.6, 0.85, 0.6)
            else
                GameTooltip:AddLine("Losing loyalty: feed your pet", 0.95, 0.45, 0.4)
            end
        end
    end
    local loyalty = Look.Loyalty()
    if loyalty then GameTooltip:AddLine(loyalty, 0.8, 0.8, 0.8) end
    local diet = Look.Diet()
    if diet then GameTooltip:AddLine("Diet: " .. diet, 0.8, 0.8, 0.8, true) end
    if ns.Auras and ns.Auras.BuffLines then ns.Auras:BuffLines() end
end

-- " (ready)" / " (12 sec)" for Dash when it's on the pet bar (its cooldown reads there); "" otherwise.
function Ring:DashState()
    local a = self:DashOnBar()
    if not (a and GetPetActionCooldown) then return "" end
    local ok, start, dur = pcall(GetPetActionCooldown, a.slot)
    start, dur = ok and ns.Readable(start), ok and ns.Readable(dur)
    if type(start) ~= "number" or type(dur) ~= "number" then return "" end
    local left = start + dur - GetTime()
    if dur > 1.6 and left > 0 then return (" (%d sec)"):format(math.ceil(left)) end
    return " (ready)"
end

function Ring:Tooltip(s, b)
    -- The game's default tooltip spot (bottom right, or wherever Edit Mode / a tooltip addon puts it), so
    -- the tooltip never covers the ring in combat.
    if GameTooltip_SetDefaultAnchor then
        GameTooltip_SetDefaultAnchor(GameTooltip, b)
    else
        GameTooltip:SetOwner(b, "ANCHOR_NONE")
        GameTooltip:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -(CONTAINER_OFFSET_X or 13), CONTAINER_OFFSET_Y or 64)
    end
    if s.key == "centre" and self:PetState() == "none" and self:Released() then
        GameTooltip:SetText(SpellName("tame"))
        GameTooltip:AddLine("You have no pet. Target a beast to tame a new one.", 0.8, 0.8, 0.8, true)
        local t = self:TameTarget()
        if t then
            GameTooltip:AddLine(" ")
            GameTooltip:AddDoubleLine(t.name or "Target", ("%s%s"):format(t.family or "",
                type(t.level) == "number" and t.level > 0 and ("  level " .. t.level) or ""), 1, 1, 1, 0.8, 0.8, 0.8)
            if t.ok then
                GameTooltip:AddLine("You can tame it", 0.4, 1, 0.4)
            else
                GameTooltip:AddLine(t.why, 1, 0.4, 0.4)
            end
        end
        Hint("Click", SpellName("tame"))
        Hint("Right-click", SpellName("trap"))
        Hint("Shift-right-click", "Beast Commander settings")
    elseif s.key == "centre" then
        local state = self:PetState()
        local name = ns.Readable(UnitName("pet"))
        GameTooltip:SetText(state == "none" and SpellName("call") or (name or "Your pet"))
        if state ~= "none" then self:PetLines() end
        if state == "alive" then
            Hint("Click", "Attack")
            Hint("Right-click", "Come back to me")
        elseif state == "dead" then
            Hint("Click", SpellName("revive"))
        else
            Hint("Click", ns.db.petDead and SpellName("revive") or SpellName("call"))
            -- (in combat the clicks can't change, so they cover taming too)
            if InCombatLockdown() then Hint("Right-click", SpellName("trap")) end
        end
        Hint("Shift-right-click", "Beast Commander settings")
    elseif s.kind == "ability" then
        local a = self.abilities and self.abilities[s.n]
        if not a then
            GameTooltip:SetText("Empty")
            Hint("Drag a pet ability here", "from the pet spellbook")
            GameTooltip:Show()
            return
        end
        if a.slot then
            GameTooltip:SetPetAction(a.slot)
        elseif not (a.spellID and pcall(GameTooltip.SetSpellByID, GameTooltip, a.spellID)) then
            GameTooltip:SetText(a.name)
        end
        if a.offBar then GameTooltip:AddLine("Not on your pet's bar: its cooldown doesn't show here.", 0.6, 0.6, 0.6, true) end
        self:AbilityLines(s, a)
        Hint("Click", "Use")
        if a.autoAllowed then Hint("Right-click", "Autocast " .. (a.autoOn and "off" or "on")) end
        if a.slot then Hint("Shift-drag", "swap with another slice") end
        Hint("Drag a pet ability here", "swap it in (from the pet spellbook)")
    elseif s.kind == "stance" or s.kind == "move" then
        local list = s.kind == "stance" and self.stances or self.moves
        local i = s.button:GetAttribute("pc-index") or 1
        local n = #list
        if n == 0 then GameTooltip:Hide() return end
        GameTooltip:SetText((s.kind == "stance" and "Stance: " or "Movement: ") .. list[i].label)
        -- The rotation, in click order (as the icons sit), the current mode marked.
        for k, e in ipairs(list) do
            local c = e.color or { 0.9, 0.9, 0.9 }
            if k == i then
                GameTooltip:AddLine(("%d. %s  (now)"):format(k, e.label), c[1], c[2], c[3])
            else
                GameTooltip:AddLine(("%d. %s"):format(k, e.label), 0.6, 0.6, 0.6)
            end
        end
        Hint("Click", list[i % n + 1].label)
        local slice = self:Segment("dash")
        if s.kind == "move" and self.knowsDash and not (slice and slice.shown) then
            Hint("Right-click", SpellName("dash") .. self:DashState())
        elseif n > 2 then
            Hint("Right-click", list[(i - 2) % n + 1].label)
        end
    elseif s.kind == "dash" then
        GameTooltip:SetSpellByID(SPELL.dash)
        local cost, power = Cost(SPELL.dash)
        GameTooltip:AddLine(" ")
        if cost then GameTooltip:AddDoubleLine("Cost", ("%d %s"):format(cost, power), 0.7, 0.7, 0.7, 1, 1, 1) end
        local now, r, g, bl
        if self:PetState() ~= "alive" then
            now, r, g, bl = "No pet", 0.6, 0.6, 0.6
        elseif s.mode == "plain" and s.cdEnd then
            now, r, g, bl = ("Ready in %d sec"):format(math.max(1, math.ceil(s.cdEnd - GetTime()))), 1, 0.82, 0
        else
            now, r, g, bl = "Ready", 0.4, 1, 0.4
        end
        GameTooltip:AddDoubleLine("Now", now, 0.7, 0.7, 0.7, r, g, bl)
        Hint("Click", SpellName("dash"))
        GameTooltip:AddLine("Not on your pet's bar, so it has its own slice here; its cooldown is timed from "
            .. "when the pet uses it.", 0.6, 0.6, 0.6, true)
    elseif s.kind == "mend" then
        local state = self:PetState()
        local key = (state == "alive" and "mend") or (state == "dead" and "revive") or "call"
        GameTooltip:SetText(SpellName(key))
        if state == "alive" then self:FeedLines(true) end
        Hint("Click", SpellName(key))
        Hint("Right-click", "Feed, train, dismiss, revive")
        GameTooltip:AddLine(state == "alive"
            and "At full health this shows your pet's happiness. Revive Pet when it's dead, Call Pet when "
                .. "you have none."
            or "Mend Pet once your pet is up.", 0.6, 0.6, 0.6, true)
    end
    -- learning from the pet
    if s.learning then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(("Learning %s: use it until you learn it."):format(s.learning.label), 1, 0.82, 0, true)
    elseif s.key == "centre" and self.learningExtra and #self.learningExtra > 0 then
        GameTooltip:AddLine(" ")
        for _, L in ipairs(self.learningExtra) do
            GameTooltip:AddLine(("Learning %s (not on the ring): have your pet use it."):format(L.label), 1, 0.82, 0, true)
        end
    end
    GameTooltip:Show()
end

-------------------------------------------------------------------------------
-- /beastcommander pet | look
-------------------------------------------------------------------------------

ns.debug.pet = function()
    if not Ring.root then ns.Print("not running (hunters only).") return end
    ns.Print("pet:", Ring:PetState(), "in combat:", ns.Show(InCombatLockdown()))
    for _, s in ipairs(ReadPetBar()) do
        ns.Print(("  slot %d %s token=%s active=%s auto=%s/%s"):format(s.slot, ns.Show(s.name), ns.Show(s.isToken),
            ns.Show(s.isActive), ns.Show(s.autoAllowed), ns.Show(s.autoOn)))
    end
    for _, s in ipairs(SEGMENTS) do
        if s.kind == "stance" or s.kind == "move" then
            local b = s.button
            local i, n = b:GetAttribute("pc-index") or 0, b:GetAttribute("pc-count") or 1
            ns.Print(("  %s index=%s of %s, next click: %s"):format(s.key, ns.Show(i), ns.Show(n),
                ns.Show(b:GetAttribute("pc-cmd" .. (i % n + 1)))))
        end
    end
    local ok, v = pcall(UnitHealthPercent or function() return "n/a" end, "pet", true)
    ns.Print("  health percent:", ok and ns.Show(v) or ("error " .. tostring(v)), "curves:", Ring.alphaCurves and "yes" or "no")
    ns.Print("  happiness:", ns.Show(ns.Look.Happiness()))
    -- Cooldown readings for each ability (paste this while something is cooling down, in and out of combat).
    for i, a in ipairs(Ring.abilities or {}) do
        local pst, pdur = "n/a", "n/a"
        if GetPetActionCooldown then
            local ok, st, du = pcall(GetPetActionCooldown, a.slot)
            if ok then pst, pdur = st, du end
        end
        local dtxt = "none"
        if a.spellID and C_Spell and C_Spell.GetSpellCooldownDuration then
            local ok, d = pcall(C_Spell.GetSpellCooldownDuration, a.spellID)
            if ok and d then
                local secret = d:HasSecretValues()
                dtxt = secret and "secret" or ("zero=" .. tostring(d:IsZero()) .. " left=" .. tostring(d:GetRemainingDuration(1)))
            end
        end
        local kind = Ring.ReadCooldown(a)
        ns.Print(("  ability %d %s spell=%s petbar=%s/%s duration=%s -> %s"):format(i, ns.Show(a.name),
            ns.Show(a.spellID), ns.Show(pst), ns.Show(pdur), dtxt, kind))
    end
end

ns.debug.cdlog = function()
    Ring.cdlog = not Ring.cdlog
    Ring.cdlast = nil
    ns.Print("cooldown log " .. (Ring.cdlog and "on: fight for a bit, then /beastcommander cdlog again" or "off"))
    if Ring.cdlog then Ring:UpdateCooldowns("start") end
end

-- /beastcommander range: is there any way to tell whether the pet is in range of its target? Prints every
-- reading the game might give for each ability, whenever one changes, so you can watch it while moving
-- the pet towards and away from an enemy:
--   petrange  IsPetActionInRange(slot), if this client has it (undocumented)
--   usable    GetPetActionSlotUsable(slot)
--   bar[N]    IsActionInRange on your own action bar slot N holding this ability (place one there to test)
--   pet       C_Spell.IsSpellInRange(spell, pet's target or yours): measured from the pet (what the
--             ring's red "out of reach" wash uses)
local function RangeReadings()
    local lines = {}
    local function Try(fn, ...)
        if not fn then return "none" end
        local ok, v = pcall(fn, ...)
        if not ok then return "error" end
        return ns.Show(v)
    end
    local bar = {}
    if GetActionInfo then
        for slot = 1, 180 do
            local ok, kind, id = pcall(GetActionInfo, slot)
            if ok and kind and id then bar[#bar + 1] = { slot = slot, kind = ns.Readable(kind), id = ns.Readable(id) } end
        end
    end
    for _, a in ipairs(Ring.abilities or {}) do
        local parts = {
            "petrange=" .. Try(rawget(_G, "IsPetActionInRange"), a.slot),
            "usable=" .. Try(GetPetActionSlotUsable, a.slot),
        }
        for _, b in ipairs(bar) do
            if a.spellID and b.id == a.spellID then
                parts[#parts + 1] = ("bar[%d %s]=%s/%s"):format(b.slot, tostring(b.kind),
                    Try(IsActionInRange, b.slot), Try(IsActionInRange, b.slot, "pettarget"))
            end
        end
        if a.spellID and C_Spell and C_Spell.IsSpellInRange then
            parts[#parts + 1] = "pet=" .. Try(C_Spell.IsSpellInRange, a.spellID, RangeUnit() or "pettarget")
        end
        lines[#lines + 1] = tostring(a.name) .. ": " .. table.concat(parts, "  ")
    end
    return lines
end

ns.debug.range = function()
    if Ring.rangeTicker then
        Ring.rangeTicker:Cancel()
        Ring.rangeTicker = nil
        ns.Print("range test off.")
        return
    end
    ns.Print("range test on. Send your pet at an enemy, then move the pet (Move To) close and far while"
        .. " you stand still. Lines print when a reading changes. /beastcommander range again to stop.")
    ns.Print("pet has a target: " .. ns.Show(UnitExists("pettarget")) .. ", in combat: " .. ns.Show(InCombatLockdown()))
    local last = {}
    local function Tick()
        local ok, lines = pcall(RangeReadings)
        if not ok then ns.Print("range test error: " .. tostring(lines)) return end
        for i, line in ipairs(lines) do
            if line ~= last[i] then ns.Print(("range %.1f %s"):format(GetTime() % 1000, line)) end
            last[i] = line
        end
    end
    Tick()
    Ring.rangeTicker = C_Timer.NewTicker(0.5, Tick)
end

ns.debug.look = function()
    local r, g, b, src = ns.Look.PetColor()
    ns.Print(("pet colour %.2f %.2f %.2f from %s"):format(r, g, b, src))
    local _, fromClassAct = ns.Look.HealthColors()
    ns.Print("health colours from:", fromClassAct and "ClassAct" or "built in")
    local bg = ns.Look.Background()
    ns.Print("background setting:", ns.db.background, "->", bg.file and tostring(bg.file) or "plain colour",
        "SidePane api:", rawget(_G, "SidePane_GetBackground") and "yes" or "no")
    ns.Print("Blizzard pet bar:", ns.Options.PetBarShown() and "shown" or "hidden")
end
