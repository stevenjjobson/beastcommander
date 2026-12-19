-- Beast Commander core (from the wow-forever-addon template): secret-value helpers, saved settings,
-- shared events with per-handler pcall, modules started at login, work deferred until combat ends,
-- and the slash command.
local ADDON, ns = ...

ns.name = ADDON
ns.version = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version")) or "dev"
ns.COLOR = "|cffaad372"
ns.MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\media\\"

function ns.Print(...)
    print(ns.COLOR .. "Beast Commander|r:", ...)
end

-------------------------------------------------------------------------------
-- Secret values: in combat many returns are secret. Display them, never compare them.
-------------------------------------------------------------------------------
local issecret = _G.issecretvalue or function() return false end
ns.IsSecret = issecret

function ns.Readable(v)
    if issecret(v) then return nil end
    return v
end

function ns.Show(v)
    if issecret(v) then return "|cffff9000secret|r" end
    return "|cffffff00" .. tostring(v) .. "|r"
end

-------------------------------------------------------------------------------
-- Saved settings
-------------------------------------------------------------------------------
ns.defaults = {
    locked = true,
    point = { "CENTER", "CENTER", 0, -220 },
    scale = 1,
    background = "match",  -- "match" (SidePane's background now), a SidePane texture key, or "plain"
    bgOpacity = 100,       -- percent: how solid the background is (ring and Bestiary)
    bgBrightness = 100,    -- percent: darker below 100, lighter above
    hidePetBar = false,    -- move Blizzard's pet bar under a hidden frame (Options.ApplyBlizzard)
    hidePetFrame = false,  -- the same for Blizzard's pet frame (the small portrait under the player's)
    bigManual = true,      -- abilities not on autocast get a larger slice (Ring:SetBig)
    hungrySound = true,    -- a sound when the pet's happiness drops (Ring:HungrySound)
    trainStats = true,     -- the pet stats column in the Beast Training panel
    hungryRepeat = 60,     -- ... and again every this many seconds while it isn't happy (0: only when it drops)
    loneWolfShow = false,  -- with the Lone Wolf talent, show the ring even with no pet out (Ring:ApplyVisibility)
    fed = {},              -- when each pet (by name) was last fed: time() seconds
    food = {},             -- the food picked for each pet (by name): an item ID; none = Auto (Flyout.lua)
    petDead = false,       -- the pet died and hasn't been revived: it has left the world (Ring:SetPetDead)
    happyFor = nil,        -- learned: seconds a pet stays Happy after a feed
    released = {},         -- characters with no pet at all (released it): the portrait tames a new one
    portraits = {},        -- each character's current pet model, for its portrait while it isn't out
    learned = {},          -- pet ability cooldowns seen in play, by spell ID (0 = none of its own)
    debuffBar = 45,        -- where the pet debuff bar sits on the ring: degrees clockwise from the top, or "off" (Auras.lua)
    debuffsCollapsed = false, -- the debuff bar folded to a count
    ownTraining = true,    -- Beast Commander's panel beside Blizzard's Beast Training window (Training.lua)
    known = {},            -- each character's pet ability ranks: [character][ability] = { [rank] = true }
    rankInfo = {},         -- what Beast Training showed for each rank: [ability][rank] = { lv, tp, desc }
    serviceSpells = {},    -- Beast Training lines' spells worked out from level: [spellID] = { ability, rank }
    teachers = {},         -- beasts tamed, by the ranks they knew: [ability][rank] = { { n, l, z, m, x, y }, ... }
}

local function CopyDefaults(src, dst)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            CopyDefaults(v, dst[k])
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
    return dst
end

-------------------------------------------------------------------------------
-- Errors: printed to chat once each, then passed on to the game's handler.
-------------------------------------------------------------------------------
local reported = {}
ns.errors = {}
function ns.ReportError(err)
    err = tostring(err)
    if not reported[err] then
        reported[err] = true
        table.insert(ns.errors, err)
        ns.Print("|cffff5050error:|r " .. err)
    end
    geterrorhandler()(err)
end

-------------------------------------------------------------------------------
-- Named parts. Everything Beast Commander runs from the game (events, timers, frame scripts) goes through
-- ns.Try under a fixed name. With ModPerf (the dev addon, /modperf) installed, its time shows by that name;
-- without it, it's a plain pcall. Errors are reported either way. While /bcmd mem is counting, each part's
-- memory allocation is counted too (its own, not its inner parts'): the Lua heap grows only from the code
-- running, so the heap size before and after a part is what it allocated (less, when the collector ran in
-- between: then 0). Off, it costs nothing.
-------------------------------------------------------------------------------
local perf = rawget(_G, "ModPerf")
local perfCall = type(perf) == "table" and type(perf.Call) == "function" and perf.Call or nil
local heapKB = collectgarbage
local counting, allocBy, allocSince = false, {}, 0   -- [part] = KB allocated while counting
local depth, inner = 0, {}                      -- inner[depth]: KB allocated by parts inside the current one
function ns.Try(where, fn, ...)
    if not counting then
        local ok, a, b, c
        if perfCall then ok, a, b, c = perfCall("BeastCommander", where, fn, ...) else ok, a, b, c = pcall(fn, ...) end
        if not ok then ns.ReportError(a) end
        return ok, a, b, c
    end
    depth = depth + 1
    inner[depth] = 0
    local before = heapKB("count")
    local ok, a, b, c
    if perfCall then ok, a, b, c = perfCall("BeastCommander", where, fn, ...) else ok, a, b, c = pcall(fn, ...) end
    local used = heapKB("count") - before
    if used < 0 then used = 0 end
    local own = used - inner[depth]
    depth = depth - 1
    if depth > 0 then inner[depth] = inner[depth] + used end
    if where and own > 0 then allocBy[where] = (allocBy[where] or 0) + own end
    if not ok then ns.ReportError(a) end
    return ok, a, b, c
end

-- Start counting allocations, or stop and return the biggest: { { part, KB }, ... }, seconds counted.
function ns.CountAllocations(on)
    if on then
        wipe(allocBy)
        counting, allocSince, depth = true, GetTime(), 0
        return
    end
    counting = false
    local list = {}
    for part, kb in pairs(allocBy) do list[#list + 1] = { part, kb } end
    table.sort(list, function(x, y) return x[2] > y[2] end)
    return list, GetTime() - allocSince
end
function ns.CountingAllocations() return counting end

-- A frame script set under a name (see ns.Try). Without ModPerf it's set as it is (so frame scripts are only
-- in /bcmd mem's count with ModPerf installed).
function ns.Script(frame, script, where, fn)
    if not perfCall or type(fn) ~= "function" then return frame:SetScript(script, fn) end
    return frame:SetScript(script, function(...) ns.Try(where, fn, ...) end)
end

-- A script hooked under a name (frame:HookScript, see ns.Try).
function ns.HookScript(frame, script, where, fn)
    if not perfCall or type(fn) ~= "function" then return frame:HookScript(script, fn) end
    return frame:HookScript(script, function(...) ns.Try(where, fn, ...) end)
end

-- An event handler's part name: the file that registered it, and the event ("Ring: UNIT_HEALTH"). Worked out
-- once, when it's registered, so it's a fixed string.
local function PartName(event)
    local file
    local stack = type(debugstack) == "function" and debugstack(3, 1, 0)
    if type(stack) == "string" then file = stack:match("([%w_]+)%.lua") end
    return (file or "BeastCommander") .. ": " .. event
end

-- C_Timer.After under a name (see ns.Try); by default the file it's called from ("Ring: a timer").
function ns.After(delay, fn, where)
    if not where then where = PartName("a timer") end
    C_Timer.After(delay, function() ns.Try(where, fn) end)
end

-------------------------------------------------------------------------------
-- Events: many handlers per event, each run on its own (ns.Try).
-------------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local handlers = {}

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then return end
    for i = 1, #list do
        local h = list[i]
        ns.Try(h.where, h.fn, event, ...)
    end
end)

-- where (optional): the part's name; by default the file and the event
function ns.On(event, fn, where)
    if not handlers[event] then
        if not pcall(eventFrame.RegisterEvent, eventFrame, event) then return false end
        handlers[event] = {}
    end
    table.insert(handlers[event], { fn = fn, where = where or PartName(event) })
    return true
end

function ns.OnUnit(event, unit, fn, where)
    local f = CreateFrame("Frame")
    if not pcall(f.RegisterUnitEvent, f, event, unit) then return false end
    where = where or PartName(event .. " (" .. unit .. ")")
    f:SetScript("OnEvent", function(_, ...) ns.Try(where, fn, ...) end)
    return true
end

-------------------------------------------------------------------------------
-- Out of combat: secure buttons can only be changed outside combat. Work asked for in combat
-- waits until it ends; a key replaces earlier work with the same key.
-------------------------------------------------------------------------------
local queue, order = {}, {}
function ns.RunOutOfCombat(fn, key)
    if not InCombatLockdown() then
        local ok, err = pcall(fn)
        if not ok then ns.ReportError(err) end
        return
    end
    key = key or fn
    if not queue[key] then table.insert(order, key) end
    queue[key] = fn
end

ns.On("PLAYER_REGEN_ENABLED", function()
    local list = order
    order = {}
    for _, key in ipairs(list) do
        local fn = queue[key]
        queue[key] = nil
        if fn then
            local ok, err = pcall(fn)
            if not ok then ns.ReportError(err) end
        end
    end
end)

-------------------------------------------------------------------------------
-- Modules: Init at login, each in pcall.
-------------------------------------------------------------------------------
ns.modules = {}

function ns.RegisterModule(name, mod)
    mod.name = name
    ns[name] = mod
    table.insert(ns.modules, mod)
    return mod
end

ns.On("ADDON_LOADED", function(_, name)
    if name ~= ADDON then return end
    _G.BeastCommanderDB = _G.BeastCommanderDB or {}
    local saved = _G.BeastCommanderDB
    if saved.fill ~= nil then
        -- 0.1.0's fill setting: SidePane or flat; its 20% tint shaded the texture, so it starts clear.
        saved.background = saved.fill == "flat" and "plain" or "match"
        saved.fill, saved.tint = nil, nil
    end
    ns.db = CopyDefaults(ns.defaults, saved)
    -- 0.23.1 and before saved each pet's own training cost as a rank's cost; drop those once (the table and
    -- the trainer have the real ones)
    if not saved.rankCostsFixed then
        for _, ranks in pairs(ns.db.rankInfo or {}) do
            for _, info in pairs(ranks) do info.tp = nil end
        end
        saved.rankCostsFixed = true
    end
end)

ns.On("PLAYER_LOGIN", function()
    for _, mod in ipairs(ns.modules) do
        if mod.Init then
            local ok, err = pcall(mod.Init, mod)
            if not ok then ns.ReportError(mod.name .. " failed to start: " .. tostring(err)) end
        end
    end
end)

-------------------------------------------------------------------------------
-- Slash command: /beastcommander (or /bcmd)
-------------------------------------------------------------------------------
ns.debug = {}

local function Help()
    ns.Print("/beastcommander               - settings (also: click the ring in Edit Mode)")
    ns.Print("/beastcommander lock | unlock | reset")
    ns.Print("/beastcommander bestiary      - the Bestiary: tameable beasts and rares by family")
    ns.Print("/beastcommander learning      - show what you're learning from your pet (learntest: a preview)")
    ns.Print("/beastcommander petstats      - your pet's stats as the game reports them")
    ns.Print("/beastcommander opacity <20-100>    - background opacity (now " .. ns.db.bgOpacity .. "%)")
    ns.Print("/beastcommander brightness <40-160> - background brightness (now " .. ns.db.bgBrightness .. "%)")
    ns.Print("/beastcommander scale <0.6-1.6> - ring size (now " .. ns.db.scale .. ")")
    ns.Print("/beastcommander pet | look     - what the game reports, for bug reports")
    ns.Print("/beastcommander cdlog         - log ability cooldown readings as they change (again to stop)")
    ns.Print("/beastcommander range         - test whether the game tells pet-to-target range (again to stop)")
    ns.Print("/beastcommander mem           - memory before and after clearing garbage; counts what allocates, again to show it")
    ns.Print("/beastcommander power         - which pet power events came since last asked, and whether focus is readable")
    if #ns.errors > 0 then ns.Print("Errors this session: " .. #ns.errors .. " (first: " .. ns.errors[1] .. ")") end
end

-- How much of Beast Commander's memory is garbage waiting to be collected (the addon list and ModPerf count
-- it too). A full collection makes the game hitch for a moment, so not in combat.
ns.debug.mem = function()
    local update, get = rawget(_G, "UpdateAddOnMemoryUsage"), rawget(_G, "GetAddOnMemoryUsage")
    if not (update and get) then ns.Print("The game doesn't report addon memory.") return end
    if InCombatLockdown() then ns.Print("Try again out of combat.") return end
    update()
    local before = get("BeastCommander")
    collectgarbage("collect")
    update()
    local after = get("BeastCommander")
    ns.Print(("memory: %.1f MB, %.1f MB after clearing garbage (all addons' garbage was cleared)."):format(
        (before or 0) / 1024, (after or 0) / 1024))
    -- what made the garbage: the first time, start counting each part's allocations; the next, show them
    if not ns.CountingAllocations() then
        ns.CountAllocations(true)
        ns.Print("Counting what each part allocates now. Play a while (a fight helps), then /bcmd mem again.")
        return
    end
    local list, secs = ns.CountAllocations(false)
    local total = 0
    for _, e in ipairs(list) do total = total + e[2] end
    ns.Print(("allocated in the last %d s: %.1f MB (%.0f KB/s) by its named parts; the biggest:"):format(
        secs, total / 1024, total / math.max(1, secs)))
    for i = 1, math.min(8, #list) do
        ns.Print(("  %-40s %8.0f KB  (%.1f KB/s)"):format(list[i][1], list[i][2], list[i][2] / math.max(1, secs)))
    end
    if #list == 0 then ns.Print("  nothing") end
    ns.Print("Counting stopped (/bcmd mem starts it again).")
end

_G.SLASH_BEASTCOMMANDER1 = "/beastcommander"
_G.SLASH_BEASTCOMMANDER2 = "/bcmd"
SlashCmdList.BEASTCOMMANDER = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    local cmd, arg = msg:match("^(%S*)%s*(.-)$")
    local Ring = ns.Ring
    if cmd == "lock" or cmd == "unlock" then
        ns.db.locked = (cmd == "lock")
        Ring:ApplyLock()
    elseif cmd == "reset" then
        for i = 1, 4 do ns.db.point[i] = ns.defaults.point[i] end
        ns.db.scale = ns.defaults.scale
        Ring:ApplyPosition()
        ns.Print("Position and size reset.")
    elseif cmd == "" or cmd == "options" or cmd == "config" then
        ns.Options:Toggle()
    elseif cmd == "help" then
        Help()
    elseif cmd == "beasts" or cmd == "browser" or cmd == "bestiary" then
        if ns.Browser then ns.Browser:Toggle() end
    elseif cmd == "opacity" and tonumber(arg) then
        ns.db.bgOpacity = math.max(20, math.min(100, math.floor(tonumber(arg) + 0.5)))
        Ring:Paint()
        ns.Print("Background opacity: " .. ns.db.bgOpacity .. "%")
    elseif cmd == "brightness" and tonumber(arg) then
        ns.db.bgBrightness = math.max(40, math.min(160, math.floor(tonumber(arg) + 0.5)))
        Ring:Paint()
        ns.Print("Background brightness: " .. ns.db.bgBrightness .. "%")
    elseif cmd == "scale" and tonumber(arg) then
        ns.db.scale = math.max(0.6, math.min(1.6, tonumber(arg)))
        Ring:ApplyPosition()
        ns.Print("Scale: " .. ns.db.scale)
    elseif ns.debug[cmd] then
        ns.debug[cmd]()
    else
        Help()
    end
end

_G.BeastCommander_OnAddonCompartmentClick = function()
    SlashCmdList.BEASTCOMMANDER("")
end
