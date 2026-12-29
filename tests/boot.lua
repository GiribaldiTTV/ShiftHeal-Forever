-- Run from the project root under Lua 5.1. SHIFT_SOURCE may point directly
-- to ShiftHeal/ extracted from the package. All book and unit data is simulated.
local root = os.getenv("SHIFT_SOURCE") or "src/ShiftHeal"
local id, db = "ShiftHeal", "ShiftHealCharacterDB"
local first, second, other = 1800000101, 1800000102, 1800000103
local files, meta = {}, {}
for line in io.lines(root .. "/" .. id .. ".toc") do
    line = line:match("^%s*(.-)%s*$")
    if line:sub(1, 2) == "##" then
        local key, value = line:match("^##%s*(%w+):%s*(.*)$")
        assert(key and not meta[key], "invalid TOC header " .. line)
        meta[key] = value
    elseif line ~= "" and line:sub(1, 1) ~= "#" then
        assert(line:match("^%w+%.lua$"), "unexpected TOC member " .. line)
        files[#files + 1] = line
    end
end
assert(meta.Title == "ShiftHeal Forever" and meta.Interface == "16001")
assert(meta.SavedVariablesPerCharacter == db and not meta.SavedVariables)
assert(files[1] == "Core.lua" and files[#files] == "Main.lua")

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function visibleUnit(group, unit)
    if group == "raid" then return unit:match("^raid%d+$") ~= nil end
    return unit == "player" or (group == "party" and unit:match("^party%d+$") ~= nil)
end

local function contains(s, text)
    assert(s and s:find(text, 1, true), tostring(s) .. " does not contain " .. text)
end

-- Simulate the saved-variable boundary independently of the product's
-- copying code. Reject frame references, callbacks and recursive values.
local function persisted(value, seen)
    if type(value) ~= "table" then
        assert(type(value) == "string" or type(value) == "number" or type(value) == "boolean")
        return value
    end
    seen = seen or {}
    assert(not seen[value] and not getmetatable(value))
    seen[value] = true
    local copy = {}
    for key,item in pairs(value) do
        assert(type(key) == "string" or type(key) == "number")
        copy[key] = persisted(item, seen)
    end
    seen[value] = nil
    return copy
end

-- Each login gets its own globals, frame methods, catalogue and module state.
-- The only data crossing a reload is an explicit copy of the saved settings.
local function client(opts)
    opts = opts or {}
    local env, ns = {}, {}
    for name in ("assert error ipairs pairs next type tostring tonumber unpack pcall select "
        .. "setmetatable math string table"):gmatch("%S+") do env[name] = _G[name] end
    env._G = env
    local host = setfenv(assert(loadfile("tools/preview_frames.lua")), env)(1280, 800)
    local h = { env=env, ns=ns, host=host, messages={}, timers={}, buttons={}, watches={}, drivers={},
        group="solo", auras={},
        books=0, writes=0, violations=0, rejected=0, categories=0, learned={[first]=true, [second]=true} }
    local function protected()
        if host.combat then
            h.violations = h.violations + 1
            error("attempted protected write in combat")
        end
        h.writes = h.writes + 1
    end
    local methods, create = getmetatable(env.UIParent), env.CreateFrame
    function env.CreateFrame(kind, name, parent, template)
        assert(not name, "expected anonymous frames")
        if template then
            assert(template == "SecureActionButtonTemplate" or template == "SecureHandlerStateTemplate")
            protected()
        end
        -- The preview host intentionally has no protected API. Supply our
        -- own secure attributes below, using only its plain frame geometry.
        local frame = create(kind, nil, parent)
        frame.template, frame.events, frame.attrs = template, {}, {}
        if template then
            frame.protected = true
            assert(parent and parent ~= env.UIParent)
            parent.protected = true
        end
        return frame
    end
    for _, method in ipairs({"Show","Hide","SetPoint","ClearAllPoints","SetSize","SetScale"}) do
        local original = methods[method]
        methods[method] = function(self, ...)
            if self.protected then protected() end
            return original(self, ...)
        end
    end
    function methods:RegisterEvent(event) self.events[event] = true end
    function methods:RegisterUnitEvent(event, unit) self.events[event] = unit end
    function methods:UnregisterAllEvents() self.events = {} end
    function methods:RegisterForClicks(...)
        if self.template then protected() end
        self.mouseEvents = {}
        for _,event in ipairs({...}) do self.mouseEvents[event] = true end
    end
    function methods:GetAttribute(key) return self.attrs[key] end
    function methods:SetAttribute(key, value)
        protected()
        assert(self.template == "SecureActionButtonTemplate")
        if key == "unit" then
            assert(not h.buttons[value])
            h.buttons[value] = self
        elseif self.attrs.unit == "raid17" and key == h.rejectKey then
            h.rejectKey, h.rejected = nil, h.rejected + 1
            error("injected mid-grid write failure")
        end
        self.attrs[key] = value
    end
    local function selectGroup(frame, condition)
        local mode = condition:match("%[group:" .. h.group .. "%] (%a+)") or condition:match("(%a+)$")
        assert(mode == "show" or mode == "hide")
        frame:SetShown(mode == "show")
    end
    function env.RegisterStateDriver(frame, key, condition)
        protected()
        assert(key == "visibility" and not h.drivers[frame])
        if h.rejectDrivers then
            h.rejected = h.rejected + 1
            error("injected visibility failure")
        end
        h.drivers[frame] = condition
        selectGroup(frame, condition)
    end
    function env.UnregisterStateDriver(frame, key)
        protected()
        assert(key == "visibility")
        h.drivers[frame] = nil
    end
    function env.RegisterUnitWatch(button)
        protected()
        assert(not h.watches[button] and button.attrs.unit)
        h.watches[button] = true
        button:SetShown(visibleUnit(h.group, button.attrs.unit))
    end
    function env.UnregisterUnitWatch(button)
        protected()
        h.watches[button] = nil
    end
    function h:regroup(group)
        assert(not host.combat)
        self.group = group
        for frame,condition in pairs(self.drivers) do selectGroup(frame, condition) end
        for button in pairs(self.watches) do button:SetShown(visibleUnit(group, button.attrs.unit)) end
        self:send("GROUP_ROSTER_UPDATE")
    end
    function env.UnitName() return "Synthetic" end
    function env.UnitHealth() return h.health or 75 end
    function env.UnitHealthMax() return 100 end
    function env.UnitPower() return 50 end
    function env.UnitPowerMax() return 100 end
    function env.UnitIsConnected() return true end
    function env.UnitIsDeadOrGhost() return false end

    -- Two ranks of one invented helpful spell, plus a harmful one. Priest
    -- fixtures add the real IDs the addon recognizes, with synthetic data.
    local book = {
        {first, "Sample glow", "Rank 1", 1800000210, second},
        {second, "Sample glow", "Rank 2", 1800000210},
        {other, "Sample glow", "Rank 3", 1800000210},
    }
    if opts.priest then
        book[4] = {527, "Dispel Magic", "Rank 1", 1800000310, 988}
        book[5] = {988, "Dispel Magic", "Rank 2", 1800000310}
        book[6] = {528, "Cure Disease", nil, 1800000311}
        book[7] = {552, "Abolish Disease", nil, 1800000312}
        for _,spell in ipairs(opts.priest) do h.learned[spell] = true end
        function env.UnitClass() return "Priest", "PRIEST", 5 end
        function env.UnitIsFriend() return true end
        env.C_UnitAuras = {}
        function env.C_UnitAuras.GetAuraDataByIndex(unit, index, filter)
            local list = h.auras[unit] or {}
            if filter == "HARMFUL" then return list[index] end
            if filter == "HARMFUL|RAID" then
                for _,aura in ipairs(list) do
                    if not aura.filtered then
                        if index == 1 then return aura end
                        index = index - 1
                    end
                end
            end
        end
        function env.C_UnitAuras.IsAuraFilteredOutByInstanceID(unit, instance, filter)
            assert(filter == "HARMFUL|RAID")
            for _,aura in ipairs(h.auras[unit] or {}) do
                if aura.auraInstanceID == instance then
                    if aura.filtered == "unknown" then return nil end
                    return aura.filtered == true
                end
            end
            return true
        end
    end
    env.Enum = {SpellBookSpellBank={Player=0}, SpellBookItemType={Spell=1}}
    env.C_SpellBook = {
        GetNumSpellBookSkillLines=function()
            h.books = h.books + 1
            return h.cold and 0 or 1
        end,
        GetSpellBookSkillLineInfo=function()
            return {itemIndexOffset=0, numSpellBookItems=#book}
        end,
        GetSpellBookItemInfo=function(slot, bank)
            assert(bank == 0)
            local row = assert(book[slot])
            return {itemType=1, spellID=row[1], name=row[2], subName=row[3],
                isPassive=false, isOffSpec=false, skillLineIndex=1, iconID=row[4]}
        end,
        IsSpellBookItemLowRank=function(slot, bank)
            assert(bank == 0)
            local row = book[slot]
            return h.learned[row[1]] == true and h.learned[row[5]] == true
        end,
        IsSpellKnown=function(spell, bank)
            assert(bank == 0)
            return spell == other or h.learned[spell] == true
        end,
        IsSpellBookItemHelpful=function(slot) return slot ~= 3 end,
        GetSpellBookItemTradeSkillLink=function() return nil end,
    }
    function env.GetBuildInfo() return "test", "test", "test", opts.interface or 16001 end
    function env.IsLoggedIn() return opts.loggedIn or false end
    function env.print(msg) h.messages[#h.messages + 1] = msg end
    env.C_Timer = { After=function(delay, fn)
        assert(delay > 0)
        h.timers[#h.timers + 1] = fn
    end }
    env.Settings = {
        RegisterCanvasLayoutCategory=function(panel, title)
            assert(title == meta.Title)
            return {panel=panel}
        end,
        RegisterAddOnCategory=function(category)
            h.categories, h.landing = h.categories + 1, category.panel
        end,
    }
    if opts.minimal then env.Settings, env.C_Timer = nil, nil end
    local neighbor = function() error("neighbor handler was invoked") end
    env.SlashCmdList = {NEIGHBOR=neighbor}
    env.SLASH_NEIGHBOR1 = "/neighbor"
    if opts.collision then env.SLASH_NEIGHBOR2 = "/ShiftHeal" end
    env.UISpecialFrames[1] = "NeighborWindow"
    if opts.windowCollision then env.ShiftHealSetupWindow = neighbor end
    local initial = {}
    for k,v in pairs(env) do initial[k] = v end
    function h:check()
        assert(self.violations == 0 and self.categories <= 1)
        assert(env.SlashCmdList.NEIGHBOR == neighbor and env.UISpecialFrames[1] == "NeighborWindow")
        for k,v in pairs(initial) do assert(env[k] == v, "replaced global " .. k) end
        for k in pairs(env) do
            assert(initial[k] or k == db or k == "SLASH_SHIFTHEAL1" or k == "ShiftHealSetupWindow",
                "leaked global " .. k)
        end
        assert(count(env.SlashCmdList) == (opts.collision and 1 or 2))
    end
    function h:send(event, firstArg, ...)
        -- Snapshot length so frames created by this event don't receive it twice.
        for i = 1, #host.objects do
            local frame = host.objects[i]
            local wanted = frame.events and frame.events[event]
            if wanted and (wanted == true or wanted == firstArg) then frame:fire("OnEvent", event, firstArg, ...) end
        end
    end
    function h:tick()
        assert(#self.timers == 1, "expected exactly one pending rescan")
        table.remove(self.timers, 1)()
    end
    function h:command(text)
        assert(env.SLASH_SHIFTHEAL1 == "/shiftheal")
        env.SlashCmdList.SHIFTHEAL(text)
        return ns.Settings.window
    end
    function h:login(saved)
        env[db] = saved
        self:send("ADDON_LOADED", id)
        if not opts.loggedIn then self:send("PLAYER_LOGIN") end
    end
    for _, file in ipairs(files) do
        setfenv(assert(loadfile(root .. "/" .. file)), env)(id, ns)
    end
    assert(ns.id == id and ns.title == meta.Title and ns.database == db)
    assert(not ns.current and not env.SLASH_SHIFTHEAL1 and not env[db])
    assert(h.books == 0 and h.categories == 0 and h.writes == 0)
    return h
end

local function actions(h, expected)
    local active = next(expected) ~= nil
    assert(h.ns.Units.Active() == active and count(h.buttons) == 45)
    assert(count(h.watches) == (active and 45 or 0) and count(h.drivers) == (active and 2 or 0))
    for unit, button in pairs(h.buttons) do
        local a = button.attrs
        assert(button:IsVisible() == (active and visibleUnit(h.group, unit)))
        assert(a.unit == unit and not a.type and not a.type1 and not a.macrotext)
        assert(button.mouseEvents.Button4Up and button.mouseEvents.Button5Up and not a.useOnKeyDown)
        local function binding(prefix, n, spell)
            local alias = "aid" .. n
            assert(a[prefix .. "spell-" .. alias] == spell, "wrong action on " .. unit)
            assert(a[prefix .. "helpbutton" .. n] == (spell and alias or ""))
            assert(a[prefix .. "type-" .. alias] == (spell and "spell" or nil))
        end
        for _,prefix in ipairs({"", "ctrl-", "shift-", "alt-"}) do
            for n=1,5 do binding(prefix, n, expected[prefix .. n]) end
        end
    end
end

local function plan(h, left, fourth, fifth)
    actions(h, {["1"]=left, ["ctrl-4"]=fourth, ["shift-5"]=fifth})
end

local function status(h, live, spells, assigned, missing, storage)
    local s = h:command("  StaTUS  ")
    assert(s:IsVisible() and s.page == "status")
    local values = s.pages.status.values
    local expected = {live, spells, assigned .. " of 20", missing, h.ns.runtime.interface, storage or "This character"}
    for i, value in ipairs(expected) do
        assert(values[i]:GetText() == tostring(value), "unexpected status field " .. i .. ": " .. values[i]:GetText())
    end
    if live == "Off" and s.draft.enabled and h.ns.current.enabled then
        contains(s.live.label:GetText(), "Paused")
    end
    return s
end

local function review(s)
    s.review:Click()
    assert(s.prompt:IsVisible() and s.prompt.accept.label:GetText() == "Apply")
    s.prompt.accept:Click()
end

local function fresh()
    local h = client()
    local ns, env = h.ns, h.env
    h:send("ADDON_LOADED", "Neighbor")
    h:send("SPELLS_CHANGED")
    assert(not ns.current and not env.SLASH_SHIFTHEAL1 and h.books == 0)
    h:send("ADDON_LOADED", id)
    assert(ns.current and not ns.runtime.ready and not ns.Commit(ns.current))
    assert(h.books == 0 and not env[db] and not ns.Units.Active())
    h.cold = true
    h:send("PLAYER_LOGIN")
    h:send("ADDON_LOADED", id)
    assert(h.categories == 1 and h.books == 1 and ns.runtime.category.panel == h.landing)
    local s = h:command("")
    assert(s:IsVisible() and s.page == "clicks" and not s.pages.clicks.spells[1]:IsShown())
    h:command("practice").pages.practice.rows[2]:Click()
    contains(s.pages.practice.outcome:GetText(), "Sample mend")
    assert(not env[db] and h.writes == 0)
    h.cold = false
    h:send("PLAYER_ENTERING_WORLD")
    h:send("SPELLS_CHANGED")
    h:send("LEARNED_SPELL_IN_SKILL_LINE")
    assert(h.books == 1)
    h:tick()
    assert(h.books == 2 and #ns.Catalog.List() == 2 and not ns.Catalog.Get(other))
    h:send("PLAYER_SPECIALIZATION_CHANGED", "party1")
    assert(#h.timers == 0)
    status(h, "Off", 2, 0, 0)
    assert(h:command("bars") == s and s.page == "bars")
    local clicks = h:command("clicks").pages.clicks
    assert(clicks.spells[1].id == first and clicks.spells[2].id == second)
    clicks.spells[1]:Click()
    h.host.ctrl = true
    clicks.capture:Click("Button4")
    clicks.spells[1]:Click()
    h.host.ctrl = false
    h.host.shift = true
    clicks.capture:Click("Button5")
    clicks.spells[2]:Click()
    h:command("practice").pages.practice.rows[2]:Click("Button5")
    contains(s.pages.practice.outcome:GetText(), "Sample glow (Rank 2)")
    h.host.shift = false
    s.live:Click()
    s.review:Click()
    assert(s.prompt:IsVisible() and not ns.current.enabled and not env[db] and h.writes == 0)
    s.prompt.accept:Click()
    local saved = assert(env[db])
    assert(saved.enabled and saved.bindings["1"] == first and saved.bindings["ctrl-4"] == first)
    assert(saved.bindings["shift-5"] == second)
    assert(saved ~= ns.current and saved.bindings ~= ns.current.bindings and s.draft.bindings ~= saved.bindings)
    assert(ns.Differences(ns.current, saved) == 0)
    plan(h, first, first, second)
    status(h, "On", 2, 3, 0)
    assert(#env.UISpecialFrames == 2 and env[env.UISpecialFrames[2]] == s)
    h:command("nonsense")
    contains(h.messages[#h.messages], "/shiftheal")
    h:check()
    return persisted(saved)
end

local function reloadAndCombat(saved)
    local h = client({loggedIn=true})
    local env, ns = h.env, h.ns
    h:login(saved) -- already logged in, no future PLAYER_LOGIN event
    assert(ns.runtime.ready and ns.current ~= saved and ns.current.bindings ~= saved.bindings)
    plan(h, first, first, second)
    local s = status(h, "On", 2, 3, 0)
    h:command("bars").pages.bars.controls.width.more:Click()
    s.review:Click()
    assert(s.prompt:IsVisible() and s.draft.width == saved.width + 1)
    h:send("PLAYER_SPECIALIZATION_CHANGED", "player")
    local writes, books = h.writes, h.books
    h.host.combat = true
    h:send("PLAYER_REGEN_DISABLED")
    assert(not s:IsShown() and not s.prompt:IsShown() and s.draft.width == saved.width + 1)
    local health
    for _,child in ipairs(h.buttons.player.children) do
        if child.events and child.events.UNIT_HEALTH == "player" then health = child end
    end
    assert(health and health:GetValue() == .75)
    h.health = 38
    h:send("UNIT_HEALTH", "player")
    assert(health:GetValue() == .38)
    h.learned[first] = false
    h:tick() -- a pre-combat timer must re-check lockdown at execution time
    h:send("SPELLS_CHANGED")
    h:send("UI_SCALE_CHANGED")
    h:send("DISPLAY_SIZE_CHANGED")
    h:command("status")
    contains(h.messages[#h.messages], "In combat")
    h:command("refresh")
    h:command("clicks")
    assert(not s:IsShown() and not ns.Commit(s.draft))
    assert(ns.runtime.pending and #h.timers == 0 and h.books == books and h.writes == writes)
    assert(env[db] == saved and ns.current.width == saved.width)
    plan(h, first, first, second)
    h.host.combat = false
    h:send("PLAYER_REGEN_ENABLED")
    h:send("SPELLS_CHANGED")
    h:tick()
    assert(not ns.runtime.pending and h.books == books + 1)
    plan(h, nil, nil, second)
    status(h, "On", 1, 3, 2)
    assert(s.draft.width == saved.width + 1 and env[db] == saved and ns.Differences(saved, ns.current) == 0)
    assert(not ns.Commit(s.draft) and env[db] == saved)
    h.learned[second] = false
    h:send("SPELLS_CHANGED")
    h:tick()
    plan(h)
    status(h, "Off", 0, 3, 3)
    h.learned[first], h.learned[second] = true, true
    s.pages.status.rescan:Click()
    plan(h, first, first, second)
    status(h, "On", 2, 3, 0)
    assert(env[db] == saved and ns.current.width == saved.width)
    review(s)
    assert(env[db] ~= saved and env[db].width == saved.width + 1)
    assert(h.buttons.player:GetWidth() == env[db].width and h.buttons.raid40:GetWidth() == env[db].width)
    h:check()
end

local function rollback(saved)
    local h = client()
    local ns, env = h.ns, h.env
    h:login(saved)
    local s = h:command("clicks")
    s.pages.clicks.spells[2]:Click()
    s.prompt.accept:Click() -- replace in draft
    assert(s.draft.bindings["1"] == second)
    h.rejectKey = "spell-aid1"
    review(s)
    assert(h.rejected == 1 and ns.runtime.issue and env[db] == saved)
    assert(ns.Differences(saved, ns.current) == 0 and s.draft.bindings["1"] == second)
    plan(h, first, first, second)
    -- Reject both the new visibility driver and the rollback. Nothing
    -- partially bound should survive, and refresh must use the saved plan.
    h.rejectDrivers = true
    review(s)
    assert(h.rejected == 3 and ns.runtime.issue and env[db] == saved)
    plan(h)
    status(h, "Off", 2, 3, 0)
    h.rejectDrivers = false
    h:command("refresh")
    assert(not ns.runtime.issue)
    plan(h, first, first, second)
    -- The book can change between Review and Apply, without an event yet.
    s.review:Click()
    assert(s.prompt:IsVisible())
    h.learned[second] = false
    s.prompt.accept:Click()
    assert(env[db] == saved and ns.Differences(ns.current, saved) == 0)
    plan(h, first, first, nil)
    status(h, "On", 1, 3, 1)
    h.learned[second] = true
    h:command("refresh")
    review(s)
    plan(h, second, first, second)
    assert(env[db] ~= saved and env[db].bindings["1"] == second and saved.bindings["1"] == first)
    h:check()
end

local function lostRankDuringRollback(saved)
    local h = client()
    h:login(saved)
    h.learned[first], h.rejectKey = false, "spell-aid1"
    h:send("SPELLS_CHANGED")
    h:tick()
    assert(h.rejected == 1 and h.ns.runtime.issue)
    assert(not h.ns.Catalog.Get(first) and h.env[db] == saved)
    assert(not h.ns.Units.Active(), "an obsolete rank was restored after spell loss")
    plan(h)
    status(h, "Off", 1, 3, 2)
    h:command("refresh")
    plan(h, nil, nil, second)
    assert(not h.ns.runtime.issue and h.env[db] == saved)
    h:check()
end

local function registration()
    local h = client({collision=true, windowCollision=true})
    h:send("PLAYER_LOGIN")
    assert(h.categories == 0 and h.books == 0)
    h:send("ADDON_LOADED", id)
    assert(h.categories == 1 and h.books == 1)
    assert(not h.env.SlashCmdList.SHIFTHEAL and not h.env.SLASH_SHIFTHEAL1)
    contains(h.messages[#h.messages], "in use")
    local buttons = {}
    for _,child in ipairs(h.landing.children) do
        if child.kind == "Button" then buttons[child.label:GetText()] = child end
    end
    buttons["Open setup"]:Click()
    local s = h.ns.Settings.window
    assert(s:IsVisible() and s.page == "clicks")
    s.close:Click()
    buttons["Try practice"]:Click()
    assert(s:IsVisible() and s.page == "practice" and #h.env.UISpecialFrames == 1)
    assert(not h.env[db] and h.writes == 0)
    h:check()
end

local function lockedLogin(saved)
    local h = client()
    h.host.combat = true
    h:login(saved)
    h:send("PLAYER_ENTERING_WORLD")
    assert(not h.ns.runtime.ready and h.writes == 0 and h.books == 0 and h.categories == 0)
    h.host.combat = false
    h:send("PLAYER_REGEN_ENABLED")
    assert(h.ns.runtime.ready and h.books == 1 and h.categories == 1)
    plan(h, first, first, second)
    h:check()
end

local function minimalClient(saved)
    local h = client({minimal=true})
    h:login(saved)
    assert(h.categories == 0 and not h.ns.runtime.category)
    plan(h, first, first, second)
    h.learned[second] = false
    h:send("SPELLS_CHANGED")
    assert(h.books == 2 and #h.timers == 0)
    plan(h, first, first, nil)
    status(h, "On", 1, 3, 1)
    h:check()
end

local function coldReload(saved)
    local h = client()
    h.cold = true
    h:login(saved)
    assert(h.writes == 0 and not h.ns.Units.Active() and h.env[db] == saved)
    status(h, "Off", 0, 3, 3)
    h.cold = false
    h:send("SPELLS_CHANGED")
    h:tick()
    plan(h, first, first, second)
    assert(saved == h.env[db] and h.ns.Differences(h.ns.current, saved) == 0)
    local writes = h.writes
    h:send("PLAYER_ENTERING_WORLD")
    h:send("SPELLS_CHANGED")
    h:tick()
    assert(h.writes == writes, "unchanged plan was needlessly reinstalled")
    h:check()
end

local function rejectedFirstApply(saved)
    local h = client()
    h:login()
    h.rejectKey = "spell-aid1"
    assert(not h.ns.Commit(saved))
    assert(h.rejected == 1 and h.ns.runtime.issue and not h.env[db])
    assert(not h.ns.current.enabled and not next(h.ns.current.bindings))
    plan(h)
    assert(h.ns.Commit(saved))
    assert(h.env[db] ~= saved and h.env[db].bindings ~= saved.bindings)
    plan(h, first, first, second)
    h:check()
end

local function readOnly(saved, interface)
    local h = client({interface=interface})
    h:login(saved)
    assert(h.ns.runtime.storageError and not h.ns.Units.Active())
    local s = status(h, "Off", 2, interface and 3 or 0, 0, "Read only")
    s.live:Click()
    assert(not s.review:IsEnabled() and not h.ns.Commit(h.ns.Defaults()))
    h:command("refresh")
    assert(h.env[db] == saved and h.writes == 0 and not h.ns.Units.Active())
    h:check()
end

-- Launch with two real saved assignments to rank 1. Only after boot does
-- the synthetic book learn rank 2, without any direct call to rank helpers.
local function lowerRank(seed)
    local h, saved = client(), persisted(seed)
    saved.bindings = {["ctrl-4"]=first, ["shift-5"]=first}
    h.learned[second] = false
    h:login(saved)
    assert(h.ns.Catalog.Get(first).lowRank == false and not h.ns.Catalog.Get(second))
    assert(not h.ns.Ranks.window or not h.ns.Ranks.window:IsVisible())
    plan(h, nil, first, first)
    return h, saved
end

local function offer(seed, inCombat)
    local h, saved = lowerRank(seed)
    local writes, books = h.writes, h.books
    if inCombat then
        h.host.combat = true
        h:send("PLAYER_REGEN_DISABLED")
    end
    h.learned[second] = true
    h:send("LEARNED_SPELL_IN_SKILL_LINE", second, 1, false)
    if inCombat then
        assert(h.books == books and h.writes == writes and #h.timers == 0)
        assert(not h.ns.Ranks.window or not h.ns.Ranks.window:IsVisible())
        h.host.combat = false
        h:send("PLAYER_REGEN_ENABLED")
    end
    h:tick()
    assert(h.ns.Catalog.Get(first).lowRank == true and h.ns.Catalog.Get(second).lowRank == false)
    assert(h.env[db] == saved and h.ns.Differences(h.ns.current, saved) == 0 and h.writes == writes)
    plan(h, nil, first, first)
    local w = assert(h.ns.Ranks.window, "no prompt for the new rank")
    assert(w:IsVisible() and w.upgrade:IsVisible() and w.later:IsVisible())
    assert(not w.upgrade.template and not w.later.template)
    return h, w, saved
end

local function upgrades(seed)
    local h, w, saved = offer(seed)
    w.upgrade:Click()
    assert(not w:IsVisible() and h.env[db] ~= saved)
    local new = h.env[db]
    assert(count(new.bindings) == 2 and new.bindings["ctrl-4"] == second and new.bindings["shift-5"] == second)
    assert(h.ns.Differences(new, h.ns.current) == 0 and h.ns.Differences(new, saved) == 2)
    plan(h, nil, second, second)
    h:check()

    local again = client()
    again:login(persisted(new))
    plan(again, nil, second, second)
    again:check()

    h, w, saved = offer(seed, true)
    w.later:Click()
    assert(not w:IsVisible() and h.env[db] == saved)
    plan(h, nil, first, first)
    h:command("ranks")
    assert(w:IsVisible())
    h.host.combat = true
    local writes = h.writes
    w.upgrade:Click() -- lockdown can begin just before its notification
    assert(h.writes == writes and h.env[db] == saved)
    h:send("PLAYER_REGEN_DISABLED")
    assert(not w:IsShown() and h.env[db] == saved)
    h.host.combat = false
    h:send("PLAYER_REGEN_ENABLED")
    h:tick()
    assert(h.env[db] == saved)
    plan(h, nil, first, first)
    h:check()

    -- The higher rank is lost after the prompt, before any spellbook event.
    h, w, saved = offer(seed)
    h.learned[second] = false
    w.upgrade:Click()
    assert(h.env[db] == saved and not h.ns.Catalog.Get(second))
    plan(h, nil, first, first)
    h:check()

    -- Applying a new setup must invalidate a stale offer. It must never
    -- re-create a removed binding, even if the player had left a prompt open.
    h, w, saved = offer(seed)
    local revised = persisted(saved)
    revised.bindings["ctrl-4"] = nil
    assert(h.ns.Commit(revised))
    assert(not w:IsVisible() and not h.env[db].bindings["ctrl-4"])
    plan(h, nil, nil, first)
    h:check()

    -- A failed second side-button write must restore both original ranks.
    h, w, saved = offer(seed)
    h.rejectKey = "shift-spell-aid5"
    w.upgrade:Click()
    assert(h.rejected == 1 and h.env[db] == saved and h.ns.Differences(h.ns.current, saved) == 0)
    plan(h, nil, first, first)
    h:check()
end

local function replacementRanks(seed)
    -- Some books remove a previous rank when a new one is learned. A new
    -- name match alone, a guild event, or another learned ID is insufficient.
    for _,kind in ipairs({"no event", "guild", "other spell", "exact spell"}) do
        local h, saved = lowerRank(seed)
        h.learned[first], h.learned[second] = false, true
        if kind == "no event" then
            h:send("SPELLS_CHANGED")
        else
            h:send("LEARNED_SPELL_IN_SKILL_LINE", kind == "other spell" and other or second, 1, kind == "guild")
        end
        h:tick()
        assert(h.env[db] == saved and not h.ns.Catalog.Get(first))
        plan(h)
        local w = h.ns.Ranks.window
        if kind == "exact spell" then
            assert(w and w:IsVisible())
            w.upgrade:Click()
            assert(h.env[db].bindings["ctrl-4"] == second and h.env[db].bindings["shift-5"] == second)
            plan(h, nil, second, second)
        else
            assert(not w or not w:IsVisible(), "unexpected replacement after " .. kind)
        end
        h:check()
    end
end

local function manualRankChecks(seed)
    for _,route in ipairs({"command", "status"}) do
        local h, saved = lowerRank(seed)
        local s = status(h, "On", 1, 2, 0)
        h.learned[first] = false -- no spellbook event has fired yet
        if route == "command" then h:command("ranks") else s.pages.status.ranks:Click() end
        assert(not h.ns.Catalog.Get(first) and h.env[db] == saved)
        assert(not h.ns.Units.Active(), route .. " kept a button bound to a lost rank")
        plan(h)
        assert(s.pages.status.values[4]:GetText() == "2", route .. " left the status page stale")
        h:check()
    end
end

local priestBook = {527, 988, 528, 552}
local cleanseActions = {["ctrl-1"]=988, ["ctrl-2"]=552}

local function page(h, name)
    local s = h:command("  " .. name:upper() .. "  ")
    assert(s and s:IsVisible() and s.page == name, "slash command didn't open " .. name)
    for key,panel in pairs(s.pages) do
        assert(panel:IsVisible() == (key == name), "incorrect focus on " .. key)
    end
    return s, s.pages[name]
end

local function stageCleanse(s, replacing)
    local prior = persisted(s.draft)
    s.pages.cleanse.setup:Click()
    if replacing then assert(s.prompt:IsVisible(), "unconfirmed replacement") end
    if s.prompt:IsVisible() then
        assert(s.draft.bindings["ctrl-1"] == prior.bindings["ctrl-1"])
        assert(s.draft.bindings["ctrl-2"] == prior.bindings["ctrl-2"])
        s.prompt.accept:Click()
    end
end

local function visibleHint(button)
    for _,bar in ipairs(button.children) do
        if bar.events and bar.events.UNIT_AURA == button.attrs.unit then
            for _,label in ipairs(bar.children) do
                if label.kind == "FontString" and label:GetPoint() == "BOTTOM" then
                    assert(label:IsVisible())
                    return label:GetText()
                end
            end
        end
    end
    error("missing aura hint on " .. button.attrs.unit)
end

local function aura(kind, number, filtered)
    return {dispelName=kind, auraInstanceID=number, icon=1800000400+number,
        spellId=1800000500+number, filtered=filtered}
end

local function updateAuras(h, unit, expected, ...)
    h.auras[unit] = {...}
    h:send("UNIT_AURA", unit)
    local actual = visibleHint(h.buttons[unit])
    assert(actual == expected, unit .. " showed '" .. actual .. "' instead of '" .. expected .. "'")
end

-- Simulate every watched slot being populated in turn. Differentiate a
-- visual priority change from a protected binding change during lockdown.
local function combatCues(h, priority)
    local seen = {}
    for _,group in ipairs({"party","raid"}) do
        h:regroup(group)
        local writes, saved = h.writes, h.env[db]
        h.host.combat = true
        h:send("PLAYER_REGEN_DISABLED")
        for unit,button in pairs(h.buttons) do
            if button:IsVisible() then
                local magic, disease = aura("Magic", 1), aura("Disease", 2)
                updateAuras(h, unit, "C+L", magic)
                updateAuras(h, unit, "C+R", disease)
                updateAuras(h, unit, priority, disease, magic)
                updateAuras(h, unit, "", aura("Magic", 3, true))
                updateAuras(h, unit, "C+R", aura("Magic", 3, true), disease)
                updateAuras(h, unit, "", aura("Disease", 4, "unknown"))
                updateAuras(h, unit, "")
                local odd = (tonumber(unit:match("%d+$")) or 0) % 2 == 1
                seen[unit] = odd and "C+R" or "C+L"
                updateAuras(h, unit, seen[unit], odd and disease or magic)
            end
        end
        for unit,button in pairs(h.buttons) do
            if button:IsVisible() then assert(visibleHint(button) == seen[unit]) end
        end
        actions(h, cleanseActions)
        assert(h.writes == writes and h.env[db] == saved)
        h.host.combat = false
        h:send("PLAYER_REGEN_ENABLED")
    end
    assert(count(seen) == 45)
    h:regroup("solo")
end

local function cleanseSetup()
    local h = client({priest=priestBook})
    h:login()
    local s, panel = page(h, "cleanse")
    assert(s.draft.dispelOrder == "MCDPO" and s.draft.debuffMode == "all")
    assert(s.draft.cleanseA == "ctrl-1" and s.draft.cleanseB == "ctrl-2")
    for _,spell in ipairs(priestBook) do assert(h.ns.Catalog.Get(spell)) end
    local _, auras = page(h, "auras")
    auras.debuff.edit:EnterText("1234")
    assert(page(h, "cleanse") == s and not auras.debuff.edit:HasFocus())
    assert(s.draft.debuffWatch == 0 and #h.env.UISpecialFrames == 2)
    stageCleanse(s)
    assert(s.draft.bindings["ctrl-1"] == 988 and s.draft.bindings["ctrl-2"] == 552)
    if not s.draft.enabled then s.live:Click() end
    s.review:Click()
    assert(s.prompt:IsVisible() and not next(h.ns.current.bindings))
    assert(not h.env[db] and h.writes == 0)
    s.prompt.accept:Click()
    local saved = assert(h.env[db])
    assert(saved.bindings["ctrl-1"] == 988 and saved.bindings["ctrl-2"] == 552)
    actions(h, cleanseActions)
    panel.priority[3].up:Click()
    assert(s.draft.dispelOrder == "MDCPO" and saved.dispelOrder == "MCDPO")
    panel.restore:Click()
    assert(s.draft.dispelOrder == "MCDPO")
    panel.priority[3].up:Click()
    panel.priority[2].up:Click()
    assert(s.draft.dispelOrder == "DMCPO")
    s.review:Click()
    assert(s.prompt:IsVisible())
    combatCues(h, "C+L") -- only the previous, approved priority applies
    assert(not s:IsVisible() and not s.prompt:IsShown() and h.env[db] == saved)
    page(h, "cleanse")
    assert(s.draft.dispelOrder == "DMCPO" and h.ns.current.dispelOrder == "MCDPO")
    review(s)
    assert(h.env[db].dispelOrder == "DMCPO" and h.ns.Differences(saved, h.env[db]) == 1)
    combatCues(h, "C+R")
    h:check()

    local reloaded = client({priest=priestBook})
    reloaded:login(persisted(h.env[db]))
    actions(reloaded, cleanseActions)
    assert(reloaded.ns.current.dispelOrder == "DMCPO")
    reloaded.learned[988] = false
    reloaded:send("SPELLS_CHANGED")
    reloaded:tick()
    actions(reloaded, {["ctrl-2"]=552})
    assert(reloaded.env[db].bindings["ctrl-1"] == 988 and reloaded.ns.Catalog.Get(527))
    updateAuras(reloaded, "player", "", aura("Magic", 1))
    updateAuras(reloaded, "player", "C+R", aura("Disease", 2))
    reloaded:check()
end

local function cleanseConflicts(seed)
    local h, old = client({priest=priestBook}), persisted(seed)
    old.bindings = {["ctrl-1"]=second, ["ctrl-2"]=second, ["shift-5"]=second}
    old.dispelOrder, old.cleanseA, old.cleanseB = nil, nil, nil
    h:login(old)
    local s, panel = page(h, "cleanse")
    assert(h.ns.current.dispelOrder == "MCDPO" and not old.dispelOrder)
    local writes = h.writes
    panel.setup:Click()
    assert(s.prompt:IsVisible() and h.ns.Differences(h.ns.current, s.draft) == 0)
    s.prompt.cancel:Click()
    assert(h.ns.Differences(h.ns.current, s.draft) == 0)
    stageCleanse(s, true)
    assert(s.draft.bindings["ctrl-1"] == 988 and s.draft.bindings["ctrl-2"] == 552)
    assert(h.env[db] == old and old.bindings["ctrl-1"] == second and h.writes == writes)
    actions(h, old.bindings)
    review(s)
    actions(h, {["ctrl-1"]=988, ["ctrl-2"]=552, ["shift-5"]=second})

    -- Move the first card onto an occupied side button through the actual
    -- capture control. Confirming the draft alone cannot rebind any unit.
    local prior = h.env[db]
    panel.cards[1]:Click()
    local editor = panel.editor
    assert(editor:IsVisible())
    h.host.shift = true
    editor.capture:Click("Button5")
    h.host.shift = false
    editor.save:Click()
    assert(s.prompt:IsVisible() and s.draft.bindings["shift-5"] == second)
    s.prompt.accept:Click()
    assert(s.draft.cleanseA == "shift-5" and not s.draft.bindings["ctrl-1"])
    assert(s.draft.bindings["shift-5"] == 988 and h.env[db] == prior)
    actions(h, {["ctrl-1"]=988, ["ctrl-2"]=552, ["shift-5"]=second})
    review(s)
    actions(h, {["shift-5"]=988, ["ctrl-2"]=552})
    assert(h.env[db].cleanseA == "shift-5" and not h.env[db].bindings["ctrl-1"])
    updateAuras(h, "player", "S+5", aura("Magic", 1))
    updateAuras(h, "player", "C+R", aura("Disease", 2))
    h:check()

    h = client({priest={}})
    h:login()
    s, panel = page(h, "cleanse")
    if panel.setup:IsEnabled() then panel.setup:Click() end
    assert(not next(s.draft.bindings) and not h.env[db] and h.writes == 0)
    h:check()

    h = client({priest={527,528}})
    h:login()
    s = page(h, "cleanse")
    stageCleanse(s)
    assert(s.draft.bindings["ctrl-1"] == 527 and s.draft.bindings["ctrl-2"] == 528)
    if not s.draft.enabled then s.live:Click() end
    s.review:Click()
    h.learned[527], h.learned[988] = false, true
    s.prompt.accept:Click()
    assert(not h.env[db] and h.writes == 0 and not h.ns.Units.Active())
    assert(not h.ns.Catalog.Get(527) and h.ns.Catalog.Get(988))
    assert(s.draft.bindings["ctrl-1"] == 527, "review switched ranks without permission")
    h:check()
end

local saved = fresh()
reloadAndCombat(persisted(saved))
rollback(persisted(saved))
registration()
lockedLogin(persisted(saved))
minimalClient(persisted(saved))
coldReload(persisted(saved))
rejectedFirstApply(persisted(saved))
readOnly("corrupt")
readOnly({schema=2, enabled=true})
local malformed = persisted(saved)
malformed.bindings = {["1"]=first, ["ctrl-6"]=second}
readOnly(malformed)
readOnly(persisted(saved), 16002)
lostRankDuringRollback(persisted(saved))
upgrades(saved)
replacementRanks(saved)
manualRankChecks(saved)
cleanseSetup()
cleanseConflicts(saved)
print("Boot passed: TOC, login, commands, settings, side clicks, combat, spell loss, rollback, reload, ranks and cleanse")
