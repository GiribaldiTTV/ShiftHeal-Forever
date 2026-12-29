-- Run with stock Lua 5.1. All unit, aura and keyboard data below are synthetic.
local id = os.getenv("ADDON_ID") or "ShiftHeal"
local root = os.getenv("SHIFT_SOURCE") or ("src/" .. id)
local host = assert(loadfile("tools/preview_frames.lua"))(1280, 800)
local ns = {}
for _,file in ipairs({"Core", "Cleanse", "Auras", "Signals", "Vitals"}) do
    assert(loadfile(root .. "/" .. file .. ".lua"))(id, ns)
end

local unit, cfg = "party3", ns.Defaults()
local row = {button=CreateFrame("Button"), unit=unit, fallback="Party 3"}
local methods = getmetatable(UIParent)
local reject, writes, violations = nil, 0, 0
local function forbidden()
    violations = violations + 1
    error("Inspected protected data or changed combat layout")
end
for _,key in ipairs({"SetSize", "SetPoint", "ClearAllPoints", "SetFont", "EnableMouse"}) do
    local original = methods[key]
    methods[key] = function(self, ...)
        if host.combat then forbidden() end
        return original(self, ...)
    end
end
function methods:UnregisterAllEvents()
    if host.combat then forbidden() end
    self.events = {}
end
function methods:RegisterUnitEvent(event, token)
    if host.combat then forbidden() end
    assert(self == row.health and unit == token and not self.events[event])
    if reject == event then return false end
    self.events[event] = token
end
local shared = {__index=forbidden, __tostring=forbidden, __lt=forbidden,
    __le=forbidden, __eq=forbidden, __mod=forbidden, __add=forbidden}
local secret, denied, failed = setmetatable({}, shared), setmetatable({}, shared), setmetatable({}, shared)
function issecretvalue(value)
    if rawequal(value, failed) then error("access failed") end
    return rawequal(value, secret)
end
function canaccessvalue(value) return not rawequal(value, denied) end
local texture = methods.SetTexture
function methods:SetTexture(file)
    if file ~= nil and type(file) ~= "number" then forbidden() end
    writes = writes+1
    if file == 100001 then return false end
    if file == 100002 then error("texture error") end
    return texture(self, file)
end
local friendly, connected, dead = true, true, false
function UnitIsConnected() return connected end
function UnitIsDeadOrGhost() return dead end
function UnitIsFriend(player, token)
    assert(player == "player" and token == unit)
    return friendly
end
function UnitHealth() return 450 end
function UnitHealthMax() return 500 end
function UnitName() return "Mira" end

local mine, all, bad, raid = "HELPFUL|PLAYER", "HELPFUL", "HARMFUL", "HARMFUL|RAID"
local book, filtered, reads, checks, fail = {}, {}, {}, {}, nil
local api = {}
function api.GetAuraDataByIndex(token, index, filter)
    if token ~= unit or index < 1 or index > 24 then forbidden() end
    reads[filter] = (reads[filter] or 0) + 1
    if fail == filter then error("aura read unavailable") end
    return book[filter] and book[filter][index]
end
function api.IsAuraFilteredOutByInstanceID(token, instance, filter)
    if token ~= unit or filter ~= raid or type(instance) ~= "number" then forbidden() end
    checks[instance] = (checks[instance] or 0) + 1
    if fail == instance then error("filter unavailable") end
    return filtered[instance]
end
local function aura(n, kind)
    return {icon=n, spellId=5000+n, auraInstanceID=6000+n, dispelName=kind}
end
local function setup(settings)
    host.combat = false
    if settings then row.button:SetSize(settings.width, settings.height) end
    reads, checks = {}, {}
    ns.Vitals.Configure(row, settings)
    ns.Vitals.Refresh(row)
    host.combat = true
end
local function send(event)
    reads, checks = {}, {}
    event = event or "UNIT_AURA"
    assert(row.health.events[event] == unit)
    row.health:fire("OnEvent", event, secret, denied)
end
local function icons(slots, ...)
    for i=1,3 do
        local expected = select(i, ...)
        local slot = slots[i]
        assert(slot.icon.texture == expected, "icon "..i.." expected "..tostring(expected)
            .." got "..tostring(slot.icon.texture))
        assert(slot.strip.fill[4] == (expected and 1 or 0))
    end
end

ns.Vitals.Create(row)
local count = #host.objects
local a = row.auras
local function hint(text, index)
    assert(a.hint:GetText() == text, "shortcut expected "..text.." got "..a.hint:GetText())
    for i=1,3 do assert(a.debuffs[i].tip.fill[4] == (i == index and 1 or 0)) end
end
local function empty()
    icons(a.buffs)
    icons(a.debuffs)
    hint("")
end
assert(cfg.buffMode == "mine" and cfg.debuffMode == "all" and cfg.dispelOrder == "MCDPO")
cfg.bindings = {["ctrl-1"]=988, ["ctrl-2"]=552, ["shift-4"]=2782, ["alt-5"]=2893}
setup(cfg)
assert(a.count == 0 and not row.health.events.UNIT_AURA)
empty()
C_UnitAuras = api
book[mine] = {aura(8), aura(9), aura(10), aura(11)}
book[all] = {aura(7), aura(8), aura(9), aura(10)}
book[bad] = {aura(1, "Poison"), aura(2, "Curse"), aura(3, "Disease"),
    aura(4, "Magic"), aura(5, "Magic"), aura(6)}
book[raid] = {book[bad][2]}
filtered[6004], filtered[6005], filtered[6002] = true, true, false
setup(cfg)
icons(a.buffs, 8, 9, 10)
icons(a.debuffs, 4, 5, 2)
hint("S+4", 3)
assert(reads[mine] == 3 and not reads[all] and reads[bad] == 7 and reads[raid] == 1)
assert(row.signals.debuff.fill[4] == 1)

-- The second of two Magic auras passes the player's filter. A different
-- instance, even one with the very same spell and icon, must not light up.
book[bad][5].spellId, book[bad][5].icon = book[bad][4].spellId, 4
filtered[6005] = false
send()
icons(a.debuffs, 4, 4, 2)
hint("C+L", 2)
assert(checks[6004] == 1 and checks[6005] == 1)
local before = writes
send()
assert(writes == before)
send("UNIT_HEALTH")
assert(not next(reads) and not next(checks))
book[bad][5] = aura(5, "Magic")
filtered[6005] = true

-- A custom order, all buffs and two watch IDs. The highest, the exact
-- eligible instance and the watched spell all fit on a regular-width row.
cfg.dispelOrder, cfg.buffMode = "MDPCO", "all"
cfg.buffWatch, cfg.debuffWatch = 5010, 5006
setup(cfg)
icons(a.buffs, 10, 7, 8)
icons(a.debuffs, 4, 2, 6)
hint("S+4", 2)
cfg.width = 110
setup(cfg)
icons(a.buffs, 10, 7)
icons(a.debuffs, 4, 2)
hint("S+4", 2)
cfg.showHints = false
setup(cfg)
icons(a.debuffs, 4, 6)
hint("")
assert(not next(checks))
cfg.width, cfg.buffWatch, cfg.debuffWatch, cfg.showHints = 164, 0, 0, true
cfg.debuffMode, cfg.showDispel, cfg.buffMode = "raid", false, "off"
setup(cfg)
icons(a.buffs)
icons(a.debuffs, 2)
hint("S+4", 1)
assert(reads[raid] == 2 and not reads[bad] and not next(checks) and row.signals.debuff.fill[4] == 0)
cfg.showDispel = true
setup(cfg)
assert(row.signals.debuff.fill[4] == 1 and reads[raid] == 2)

-- Every permutation of the four known types and the Other group. The
-- first actionable entry in user order wins, even when Other is first.
local codes = {M=1,C=2,D=3,P=4,O=5}
local labels = {M="C+L",C="S+4",D="C+R",P="A+5"}
book[raid] = {aura(1,"Magic"), aura(2,"Curse"), aura(3,"Disease"), aura(4,"Poison"), aura(5)}
local orders = 0
local function permute(order, rest)
    if #rest == 0 then
        orders = orders+1
        cfg.dispelOrder = order
        setup(cfg)
        local one,two,three = order:sub(1,1), order:sub(2,2), order:sub(3,3)
        icons(a.debuffs, codes[one], codes[two], codes[three])
        hint(labels[one] or labels[two], one == "O" and 2 or 1)
        return
    end
    for i=1,#rest do
        permute(order .. rest:sub(i,i), rest:sub(1,i-1) .. rest:sub(i+1))
    end
end
permute("", ns.defaultPriority)
assert(orders == 120)

-- Do not leak an old hint through an unreadable instance, a failed check,
-- a missing API, an unbound type, or the same token changing occupants.
cfg.debuffMode, cfg.buffMode, cfg.dispelOrder = "all", "mine", ns.defaultPriority
book[bad], book[mine], book[raid] = {aura(4,"Magic")}, {aura(9)}, {}
filtered[6004] = false
setup(cfg)
hint("C+L", 1)
for _,restricted in ipairs({secret, denied, failed}) do
    filtered[6004] = restricted
    send()
    hint("")
    filtered[6004] = false
    book[bad][1].auraInstanceID = restricted
    send()
    hint("")
    assert(not next(checks))
    book[bad][1] = aura(4,"Magic")
    book[bad][1].dispelName = restricted
    send()
    hint("")
    assert(not next(checks))
    book[bad][1] = aura(4,"Magic")
    book[bad][1].icon = restricted
    send()
    icons(a.debuffs)
    hint("")
    book[bad][1], book[mine][1] = restricted, restricted
    send()
    empty()
    book[bad][1], book[mine][1] = aura(4,"Magic"), aura(9)
    send()
    hint("C+L", 1)
    friendly = restricted
    send("UNIT_FACTION")
    empty()
    assert(not next(reads))
    friendly = true
end
fail = 6004
send()
hint("")
fail = nil
local check = api.IsAuraFilteredOutByInstanceID
api.IsAuraFilteredOutByInstanceID = nil
send()
hint("")
api.IsAuraFilteredOutByInstanceID = check
cfg.bindings["ctrl-1"] = nil
setup(cfg)
hint("")
assert(not next(checks))
cfg.bindings["ctrl-1"] = 988
setup(cfg)
hint("C+L", 1)
for _,invalid in ipairs({false,"?",-1,0,1.5,math.huge,0/0,100001,100002}) do
    book[bad][1].icon = invalid
    send()
    icons(a.debuffs)
    icons(a.buffs, 9)
    hint("")
end
book[bad][1] = aura(4,"Magic")
send()
hint("C+L", 1)
fail = bad
send()
hint("")
icons(a.buffs, 9)
icons(a.debuffs)
fail = mine
send()
icons(a.buffs)
hint("C+L", 1)
fail = nil
friendly = false
send("UNIT_FACTION")
empty()
assert(not next(reads))
friendly = true
send("UNIT_FACTION")
hint("C+L", 1)
dead = true
send("UNIT_HEALTH")
empty()
assert(not next(reads))
connected, dead = false, false
send("UNIT_CONNECTION")
empty()
connected = true
send("UNIT_CONNECTION")
hint("C+L", 1)
row.button:Hide()
empty()
send()
assert(not next(reads))
book[bad], book[mine] = {}, {}
row.button:Show()
empty()

-- A busy slot still has a fixed work bound. A watch on the boundary
-- participates, but a spell beyond it cannot leak into the selection.
for i=1,25 do
    book[bad][i] = aura(i, i >= 24 and "Magic" or "Poison")
    book[mine][i] = aura(i)
end
cfg.buffWatch, cfg.debuffWatch = 5024, 5025
filtered[6024] = false
setup(cfg)
assert(reads[mine] == 24 and reads[bad] == 24 and not checks[6025])
icons(a.debuffs, 24, 1, 2)
icons(a.buffs, 24, 1, 2)
hint("C+L", 1)
book[bad][24].spellId, book[mine][24].spellId = secret, denied
send()
icons(a.buffs, 1, 2, 3)
icons(a.debuffs, 24, 1, 2)

-- Exhaust the supported integer dimensions separately from the more
-- expensive mock frame cases. Account for a 1.2 line height on each row.
local combinations = 0
for power=0,1 do
    cfg.showPower = power == 1
    for width=ns.limits.width[1],ns.limits.width[2] do
        for height=ns.limits.height[1],ns.limits.height[2] do
            for size=ns.limits.textSize[1],ns.limits.textSize[2] do
                cfg.width, cfg.height, cfg.textSize = width, height, size
                local slots, side, shift, font = ns.Auras.Layout(cfg)
                local health = height - (cfg.showPower and 6 or 2)
                local room = width-2 - 2*(5 + slots*side + (slots-1)*2)
                assert(room >= 40 and side >= 8 and side <= 20 and font >= 10 and font <= size)
                assert(health/2 - shift - .6*font >= 2 - .0001)
                assert(health/2 - shift + .6*font <= health-side-4 + .0001)
                combinations = combinations + 1
            end
        end
    end
end
assert(combinations == 95472)

-- Real widget geometry in the simulator at both extremes and transitions.
for _,power in ipairs({true,false}) do
    for _,height in ipairs({32,33,44,56,70}) do
        for _,width in ipairs({110,125,131,132,164,245}) do
            for _,size in ipairs({10,13,18}) do
                cfg.width, cfg.height, cfg.textSize, cfg.showPower = width, height, size, power
                setup(cfg)
                local slots, side, shift, font = ns.Auras.Layout(cfg)
                assert(slots == (width >= 132 and 3 or 2))
                assert(a.count == slots and side >= 8 and font >= 10)
                assert(a.hint:GetTop() <= row.name:GetBottom())
                for i=1,slots do
                    local left, right = a.buffs[i], a.debuffs[i]
                    assert(left.icon:GetLeft() > row.signals.debuff:GetRight())
                    assert(right.icon:GetRight() < row.signals.threat:GetLeft())
                    assert(left.icon:GetRight() < a.hint:GetLeft())
                    assert(right.icon:GetLeft() > a.hint:GetRight())
                    assert(left.icon:GetTop() <= row.name:GetBottom())
                    assert(right.tip:GetTop() <= row.status:GetBottom())
                    assert(left.strip:GetBottom() >= row.signals.heals:GetTop())
                    if i > 1 then
                        assert(left.icon:GetLeft() > a.buffs[i-1].icon:GetRight())
                        assert(right.icon:GetRight() < a.debuffs[i-1].icon:GetLeft())
                    end
                end
            end
        end
    end
end
for _,event in ipairs({"UNIT_AURA","UNIT_FACTION"}) do
    reject = event
    setup(cfg)
    assert(not next(reads))
    empty()
end
reject = nil
cfg.buffMode, cfg.debuffMode, cfg.showDispel = "off", "off", false
setup(cfg)
assert(not next(reads) and not row.health.events.UNIT_AURA and a.count == 0)
empty()
setup(nil)
assert(violations == 0 and not next(row.health.events) and #host.objects == count)
for _,obj in ipairs(host.objects) do assert(not obj.scripts.OnUpdate and not obj.scripts.OnClick) end
print("Auras passed: 120 priorities, 95472 sizes, 180 mock layouts, exact eligible hints, watch IDs, restrictions, reuse and scan budgets")
