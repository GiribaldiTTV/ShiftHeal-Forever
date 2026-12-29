-- Synthetic Lua 5.1 checks. No secure buttons, spells or player data.
local id = os.getenv("ADDON_ID") or "ShiftHeal"
local root = os.getenv("SHIFT_SOURCE") or ("src/" .. id)
local host = assert(loadfile("tools/preview_frames.lua"))(1280, 800)
local ns = {}
for _, file in ipairs({"Core", "Auras", "Signals", "Vitals"}) do
    assert(loadfile(root .. "/" .. file .. ".lua"))(id, ns)
end

local cfg = ns.Defaults()
assert(cfg.showIncoming and cfg.showDispel and cfg.showThreat == false)
-- This suite isolates the raid edge from the separately tested icon filters.
cfg.buffMode, cfg.debuffMode = "off", "off"
local unit = "party3"
local heal, aura, faction, threat = "UNIT_HEAL_PREDICTION", "UNIT_AURA", "UNIT_FACTION", "UNIT_THREAT_SITUATION_UPDATE"
local row = {button=CreateFrame("Button"), unit=unit, fallback="Party 3"}
local methods, reject = getmetatable(UIParent), {}
function methods:EnableMouse(value) self.mouse = value end
function methods:UnregisterAllEvents() self.events = {} end
function methods:RegisterUnitEvent(event, token)
    assert(not host.combat and self == row.health and token == unit and not self.events[event])
    if reject[event] == "throw" then error("optional event unavailable") end
    if reject[event] then return false end
    self.events[event] = token
end

local violations, forwarded, failNative = 0, 0, false
local function forbidden()
    violations = violations + 1
    error("opaque data was inspected")
end
local function opaque()
    return setmetatable({}, {__index=forbidden, __tostring=forbidden, __lt=forbidden,
        __le=forbidden, __div=forbidden, __mul=forbidden, __eq=forbidden})
end
local secret, denied, unavailable, publicAura = opaque(), opaque(), opaque(), opaque()
function issecretvalue(value)
    if rawequal(value, unavailable) then error("access check failed") end
    return rawequal(value, secret)
end
function canaccessvalue(value) return not rawequal(value, denied) end

local maximum, amount, friendly, result, level = 1000, 250, true, publicAura, 2
local dead, online, reads, inject = false, true, {}, false
function UnitHealthMax() return maximum end
function UnitHealth() return 400 end
function UnitIsConnected() return online end
function UnitIsDeadOrGhost() return dead end
function UnitName() return "Sample" end
function UnitGetTotalAbsorbs() return 125 end
local function check(token, event)
    assert(token == unit)
    reads[event] = (reads[event] or 0) + 1
    if inject then error("query unavailable") end
end
local function configure(options)
    host.combat = false
    if options then row.button:SetSize(options.width, options.height) end
    ns.Vitals.Configure(row, options)
    ns.Vitals.Refresh(row)
    host.combat = true
end
local function send(event)
    assert(row.health.events[event] == unit, event)
    reads = {}
    row.health:fire("OnEvent", event, secret, secret)
end

ns.Vitals.Create(row)
local s = row.signals
local function shown(expected, left, right)
    assert(s.heals.value == expected and s.debuff.fill[4] == left and s.threat.fill[4] == right)
end
-- Simulate the native display sink. No addon arithmetic on its input.
local set = s.heals.SetValue
function s.heals:SetValue(value)
    if rawequal(value, secret) then
        forwarded = forwarded + 1
        if failNative then error("native display unavailable") end
        self.value = "native"
    else
        assert(type(value) == "number")
        set(self, value)
    end
end
configure(cfg)
shown(0, 0, 0)
assert(not row.health.events[heal] and not row.health.events[aura] and not row.health.events[threat])
function UnitGetIncomingHeals(token) check(token, heal); return amount end
function UnitIsFriend(player, token) assert(player == "player" and token == unit); return friendly end
function UnitThreatSituation(token) check(token, threat); return level end
C_UnitAuras = {}
function C_UnitAuras.GetAuraDataByIndex(token, index, filter)
    assert(index == 1 and filter == "HARMFUL|RAID")
    check(token, aura)
    return result
end

configure(cfg)
shown(250, 1, 0)
assert(s.heals.max == 1000 and row.absorb.value == .125 and s.heals.mouse == false)
assert(not reads[threat] and not row.health.events[threat])
cfg.showThreat = true
local count = #host.objects
for _, showPower in ipairs({true, false}) do
    cfg.showPower, cfg.textSize = showPower, 18
    for _, width in ipairs(ns.limits.width) do
        for _, height in ipairs(ns.limits.height) do
            cfg.width, cfg.height = width, height
            configure(cfg)
            shown(250, 1, 1)
            assert(s.debuff:GetRight() < row.marker:GetLeft() and s.threat:GetLeft() > row.status:GetRight())
            assert(s.heals:GetTop() <= row.name:GetBottom() and s.heals:GetBottom() == row.health:GetBottom())
            assert(s.heals:GetWidth() == row.health:GetWidth() and s.heals:GetHeight() == 2)
            assert(not showPower or s.heals:GetBottom() > row.power:GetTop())
            assert(s.debuff:GetTop() < row.absorb:GetBottom() and s.threat:GetBottom() > s.heals:GetTop())
        end
    end
end

-- Unit events update one signal. A bare health tick does not rescan auras.
send("UNIT_HEALTH")
assert(not next(reads))
maximum = 500
send("UNIT_MAXHEALTH")
assert(s.heals.max == 500 and reads[heal] == 1 and not reads[aura] and not reads[threat])
amount = 900
send(heal)
shown(500, 1, 1)
assert(reads[heal] == 1 and not reads[aura] and not reads[threat])
friendly = false
send(faction)
shown(500, 0, 1)
assert(not next(reads))
friendly = true
send(aura)
shown(500, 1, 1)
assert(reads[aura] == 1 and not reads[heal] and not reads[threat])
for _, n in ipairs({3, 2, 1, 0, -1, 4, 2.5, "3"}) do
    level = n
    send(threat)
    shown(500, 1, (n == 2 or n == 3) and 1 or 0)
    assert(reads[threat] == 1 and not reads[heal] and not reads[aura])
end

-- Opaque or invalid inputs must not leave a previous occupant's marks.
for _, bad in ipairs({secret, denied, unavailable, false, "?", -1, 0, math.huge, 0/0}) do
    maximum, result, level = bad, bad, bad
    ns.Vitals.Refresh(row)
    shown(0, 0, 0)
    maximum, amount, friendly, result = 1000, bad, bad, publicAura
    ns.Vitals.Refresh(row)
    shown(rawequal(bad, secret) and "native" or 0, 0, 0)
end
assert(forwarded == 1)
amount, failNative = secret, true
send(heal)
shown(0, 0, 0)
assert(forwarded == 2)
amount, result, level, friendly = nil, nil, nil, true
ns.Vitals.Refresh(row)
shown(0, 0, 0)
amount, result, level = 100, publicAura, 3
ns.Vitals.Refresh(row)
shown(100, 1, 1)
inject = true
ns.Vitals.Refresh(row)
shown(0, 0, 0)
inject = false
ns.Vitals.Refresh(row)
shown(100, 1, 1)
dead = true
send("UNIT_HEALTH")
shown(0, 0, 0)
assert(not next(reads))
dead, online = false, false
send("UNIT_CONNECTION")
shown(0, 0, 0)
online = true
send("UNIT_CONNECTION")
shown(100, 1, 1)
row.button:Hide()
amount, result, level = nil, nil, nil
send(aura)
assert(not next(reads))
row.button:Show()
shown(0, 0, 0)

amount, result, level = 250, publicAura, 2
for _, event in ipairs({heal, aura, faction, threat}) do
    for _, kind in ipairs({true, "throw"}) do
        reject = {[event]=kind}
        configure(cfg)
        shown(event == heal and 0 or 250, (event == aura or event == faction) and 0 or 1,
              event == threat and 0 or 1)
        assert(row.health.value == .4 and not row.health.events[event])
    end
end
reject, reads = {}, {}
cfg.showIncoming, cfg.showDispel, cfg.showThreat = false, false, false
configure(cfg)
shown(0, 0, 0)
assert(not next(reads) and not row.health.events[heal] and not row.health.events[aura]
    and not row.health.events[faction] and not row.health.events[threat])
local defaults = ns.Defaults()
defaults.buffMode, defaults.debuffMode = "off", "off"
configure(defaults)
shown(250, 1, 0)
configure(nil)
shown(0, 0, 0)
assert(not next(row.health.events) and violations == 0 and #host.objects == count)
for _, obj in ipairs(host.objects) do assert(not obj.scripts.OnUpdate and not obj.scripts.OnClick) end
print("Signals passed: incoming, raid debuffs, threat, edge placement, event isolation and restricted data")
