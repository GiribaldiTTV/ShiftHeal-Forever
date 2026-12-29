-- Run with stock Lua 5.1 from the project root. The simulator never casts.
local ns = {}
local addonID = os.getenv("ADDON_ID") or "ShiftHeal"
local sourceRoot = os.getenv("SHIFT_SOURCE") or ("src/" .. addonID)
for _, name in ipairs({"Core", "Auras", "Signals", "Vitals", "Units"}) do
    assert(loadfile(sourceRoot .. "/" .. name .. ".lua"))(addonID, ns)
end

local locked, mode, failKey, rejectDrivers, rejectOptional = false, "solo"
local rejectOnce
local frames, buttons, watchers, drivers, data = {}, {}, {}, {}, {}
local reads, violations, injected = 0, 0, 0
local secret, inaccessible, native = {}, {}, {}
local function forbidden()
    violations = violations + 1
    error("invalid protected operation")
end
setmetatable(secret, {__tostring=forbidden, __lt=forbidden, __le=forbidden, __div=forbidden})
function issecretvalue(value) return rawequal(value, secret) or rawequal(value, native) end
function canaccessvalue(value) return not rawequal(value, inaccessible) end
function InCombatLockdown() return locked end

local function occupant(name)
    return {name=name, hp=650, max=1000, mp=125, maxmp=500, absorb=100,
            connected=true, dead=false, near=true, checked=true}
end
data.player = occupant("Player")
local function read(unit)
    reads = reads + 1
    return assert(data[unit], "read from an absent unit " .. unit)
end
function UnitName(unit) return read(unit).name end
function UnitHealth(unit) return read(unit).hp end
function UnitHealthMax(unit) return read(unit).max end
function UnitPower(unit) return read(unit).mp end
function UnitPowerMax(unit) return read(unit).maxmp end
function UnitGetTotalAbsorbs(unit) return read(unit).absorb end
function UnitIsDeadOrGhost(unit) return read(unit).dead end
function UnitIsConnected(unit) return read(unit).connected end
function UnitInRange(unit)
    local entry = read(unit)
    if entry.error then error("range temporarily unavailable") end
    return entry.near, entry.checked
end
function UnitHealthPercent(unit) return read(unit).nativeHealth end
function UnitPowerPercent(unit) return read(unit).nativePower end

local function count(map)
    local n = 0
    for _ in pairs(map) do n = n + 1 end
    return n
end

local Frame = {}
Frame.__index = Frame
local function guard(frame)
    if locked or frame == UIParent then forbidden() end
end
local function notify(frame, event)
    if frame.scripts[event] then frame.scripts[event](frame) end
    for _, child in ipairs(frame.children) do
        if child.shown then notify(child, event) end
    end
end
local function visibility(frame, shown)
    local old = frame:IsVisible()
    frame.shown = shown
    if frame:IsVisible() ~= old then notify(frame, shown and "OnShow" or "OnHide") end
end
function Frame:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
function Frame:SetShown(visible) guard(self); visibility(self, visible) end
function Frame:Show() self:SetShown(true) end
function Frame:Hide() self:SetShown(false) end
function Frame:GetWidth() return self.width end
function Frame:GetHeight() return self.height end
function Frame:EnableMouse(enable) guard(self); self.mouse = enable end
function Frame:SetHeight(h) guard(self); self.height = h end
function Frame:SetSize(w,h) guard(self); self.width, self.height = w,h end
function Frame:SetScale(scale) guard(self); self.scale = scale end
function Frame:ClearAllPoints() guard(self); self.point = nil end
function Frame:SetPoint(...) guard(self); self.point = {...} end
function Frame:SetScript(event, callback)
    guard(self)
    assert(event ~= "OnClick" and event ~= "OnUpdate")
    self.scripts[event] = callback
end
function Frame:RegisterEvent(event)
    guard(self)
    if rejectOnce == event then rejectOnce=nil; return false end
    self.events[event] = true
end
function Frame:RegisterUnitEvent(event, unit)
    if rejectOnce == event then rejectOnce=nil; return false end
    guard(self)
    if rejectOptional and event == "UNIT_IN_RANGE_UPDATE" then error("signal unavailable") end
    if rejectOptional and event == "UNIT_ABSORB_AMOUNT_CHANGED" then return false end
    self.events[event] = unit
end
function Frame:UnregisterAllEvents() guard(self); self.events = {} end
function Frame:GetAttribute(key) return self.attributes[key] end
function Frame:SetAttribute(key, value)
    guard(self)
    if key == failKey then
        injected = injected + 1
        failKey = nil
        error("simulated attribute failure")
    end
    if key == "unit" then
        assert(not buttons[value] and self.template == "SecureActionButtonTemplate")
        buttons[value] = self
    end
    self.attributes[key] = value
end
function Frame:RegisterForClicks(...)
    guard(self)
    self.clicks = {}
    for _, mouse in ipairs({...}) do self.clicks[mouse] = true end
end
function Frame:SetStatusBarTexture(texture) guard(self); assert(texture ~= "") end
function Frame:SetStatusBarColor(...) self.color = {...} end
function Frame:SetMinMaxValues(low, high) guard(self); assert(low == 0 and high == 1) end
function Frame:SetValue(value)
    if value == nil then error("missing display value") end
    if not rawequal(value, native) then
        assert(type(value) == "number" and value >= 0 and value <= 1)
    end
    self.value = value
end
function Frame:CreateTexture() return setmetatable({}, Frame) end
function Frame:CreateFontString()
    local label = setmetatable({}, Frame)
    self.labels[#self.labels + 1] = label
    return label
end
function Frame:SetText(text) assert(type(text) == "string"); self.text = text end
function Frame:SetFont(font, size) guard(self); self.size = size end
for _, name in ipairs({"SetColorTexture", "SetWordWrap", "SetJustifyH", "SetTexCoord", "SetTexture",
                       "SetTextColor", "SetShadowColor", "SetShadowOffset"}) do
    Frame[name] = function() end
end
GameFontNormal = {GetFont=function() return "default" end}
UIParent = setmetatable({width=1280, height=800, shown=true, children={}}, Frame)
function CreateFrame(kind, name, parent, template)
    assert(name == nil and parent)
    if locked then forbidden() end
    local frame = setmetatable({kind=kind, parent=parent, template=template, shown=true,
        children={}, labels={}, scripts={}, events={}, attributes={}}, Frame)
    frames[#frames + 1] = frame
    parent.children[#parent.children + 1] = frame
    return frame
end

-- Only these helpers stand in for native visibility changes during combat.
local function selectGroup(frame, condition)
    local selected = condition:match("%[group:" .. mode .. "%] (%a+)") or condition:match("(%a+)$")
    assert(selected == "show" or selected == "hide")
    visibility(frame, selected == "show")
end
function RegisterStateDriver(frame, key, condition)
    guard(frame)
    assert(key == "visibility" and not drivers[frame])
    if rejectDrivers then
        injected = injected + 1
        error("visibility driver registration failed")
    end
    drivers[frame] = condition
    selectGroup(frame, condition)
end
function UnregisterStateDriver(frame, key) guard(frame); drivers[frame] = nil end
function RegisterUnitWatch(button)
    guard(button)
    assert(not watchers[button] and button.attributes.unit)
    watchers[button] = true
    visibility(button, data[button.attributes.unit] ~= nil)
end
function UnregisterUnitWatch(button) guard(button); watchers[button] = nil end
local function send(event, unit, ...)
    for _, frame in ipairs(frames) do
        local selected = frame.events[event]
        if selected and (selected == true or selected == unit) then
            frame.scripts.OnEvent(frame, event, unit, ...)
        end
    end
end
local function regroup(group)
    mode = group
    for frame, condition in pairs(drivers) do selectGroup(frame, condition) end
    for button in pairs(watchers) do visibility(button, data[button.attributes.unit] ~= nil) end
    send("GROUP_ROSTER_UPDATE")
end
local function visible()
    local n = 0
    for _, button in pairs(buttons) do if button:IsVisible() then n = n + 1 end end
    return n
end

-- Decode configured assist actions without executing a spell or game code.
local function resolve(button, prefix, n, disposition)
    local attrs = button.attributes
    assert(attrs.type == nil and attrs["type" .. n] == nil and attrs[prefix .. "type" .. n] == nil)
    assert(not attrs["*type*"] and not attrs["*type" .. n] and not attrs["*helpbutton" .. n])
    assert(not attrs[prefix .. "type*"] and not attrs[prefix .. "helpbutton*"])
    assert(not attrs["*helpbutton*"] and not attrs.helpbutton and not attrs["useparent*"])
    assert(not attrs["harmbutton" .. n] and not attrs[prefix .. "harmbutton" .. n])
    if disposition ~= "assist" then return nil end
    local alias = attrs[prefix .. "helpbutton" .. n]
    if not alias or alias == "" then return nil end
    assert(attrs[prefix .. "type-" .. alias] == "spell")
    return attrs[prefix .. "spell-" .. alias]
end

local cfg = ns.Defaults()
assert(not ns.Units.Active())
assert(ns.Units.Apply(cfg) and #frames == 0 and not ns.Units.Active())
cfg.enabled = true
assert(#ns.gestures == 20)
for index, gesture in ipairs(ns.gestures) do cfg.bindings[gesture.key] = 5000 + index end
locked = true
assert(not ns.Units.Apply(cfg) and #frames == 0)
assert(not ns.Units.Active())
locked = false
assert(ns.Units.Apply(cfg))
assert(ns.Units.Active() == true)
assert(count(buttons) == 45 and count(watchers) == 45 and count(drivers) == 2 and visible() == 1)
local created = #frames
for unit, button in pairs(buttons) do
    assert(button.attributes.unit == unit and button.attributes.useOnKeyDown == false)
    assert(count(button.clicks) == 5 and button.clicks.Button4Up and button.clicks.Button5Up)
    assert(button.clicks.LeftButtonUp and button.clicks.RightButtonUp and button.clicks.MiddleButtonUp)
    for key, value in pairs(button.attributes) do
        assert(not key:find("macro") and value ~= "target" and value ~= "togglemenu")
    end
    for _, prefix in ipairs({"", "shift-", "ctrl-", "alt-", "ctrl-shift-", "alt-ctrl-", "alt-shift-", "alt-ctrl-shift-"}) do
        for n = 1, 6 do
            if n < 6 and not cfg.bindings[prefix .. n] then
                assert(button.attributes[prefix .. "helpbutton" .. n] == "")
            end
            assert(resolve(button, prefix, n, "assist") == cfg.bindings[prefix .. n])
            assert(not resolve(button, prefix, n, "hostile") and not resolve(button, prefix, n, "neutral"))
        end
    end
end
assert(buttons.player:IsVisible())
local party = buttons.party1
local health, power = party.children[1], party.children[2]
local absorb = health.children[1]
local status, marker, name = unpack(health.labels)
assert(health.mouse == false and power.mouse == false and absorb.mouse == false)
locked = true
data.party1 = occupant("First")
data.party1.near = false
regroup("party")
assert(visible() == 2 and party:IsVisible() and party.point[5] == -48)
assert(name.text == "First" and marker.text == "Far" and health.color[4] < 1)
assert(status.text == "65%" and health.value == 0.65 and power.value == 0.25 and absorb.value == 0.1)
data.party1 = occupant("Second")
local entry = data.party1
entry.near, entry.checked = false, false
send("GROUP_ROSTER_UPDATE")
assert(name.text == "Second" and marker.text == "?" and health.color[4] == 1)
entry.near, entry.checked = true, true
send("UNIT_IN_RANGE_UPDATE", "party1", secret)
assert(marker.text == "" and health.color[4] == 1)
entry.near = nil
send("UNIT_IN_RANGE_UPDATE", "party1", false)
assert(marker.text == "?" and health.color[4] == 1)
entry.near, entry.checked = false, secret
send("UNIT_IN_RANGE_UPDATE", "party1")
assert(marker.text == "?" and health.color[4] == 1)
entry.checked, entry.error = true, true
send("UNIT_IN_RANGE_UPDATE", "party1")
assert(marker.text == "?")
entry.error = false
entry.name, entry.near, entry.hp, entry.max = secret, secret, secret, inaccessible
entry.mp, entry.absorb, entry.nativeHealth, entry.nativePower = inaccessible, secret, native, native
send("UNIT_NAME_UPDATE", "party1")
assert(name.text == "Party 1" and status.text == "—" and marker.text == "?")
assert(rawequal(health.value, native) and rawequal(power.value, native) and absorb.value == 0)
entry.nativeHealth, entry.nativePower = nil, nil
send("UNIT_PHASE", "party1")
assert(health.value == 0 and power.value == 0)
entry.connected = false
send("UNIT_CONNECTION", "party1")
assert(status.text == "Offline" and marker.text == "" and health.value == 0)
entry.connected, entry.dead = true, true
send("UNIT_FLAGS", "party1")
assert(status.text == "Dead")
data.party1 = nil
regroup("party")
assert(not party:IsVisible())
data.party1 = occupant("Third")
entry = data.party1
regroup("party")
assert(name.text == "Third" and status.text == "65%" and marker.text == "")
entry.hp, entry.mp, entry.absorb = 1200, 1000, 2000
send("UNIT_HEALTH", "party1")
send("UNIT_POWER_UPDATE", "party1")
assert(health.value == 1 and power.value == 1 and absorb.value == 1 and status.text == "100%")
entry.max, entry.maxmp = 0, 0
send("UNIT_MAXHEALTH", "party1")
send("UNIT_MAXPOWER", "party1")
assert(health.value == 0 and power.value == 0 and absorb.value == 0 and status.text == "—")
entry.max, entry.maxmp, entry.hp = 1000, 500, 600

for i = 1, 40 do data["raid" .. i] = occupant("Raider " .. i) end
regroup("raid")
assert(visible() == 40 and not party:IsVisible() and not buttons.player:IsVisible())
local last = buttons.raid40
assert(last.point[4] == 4*168 and last.point[5] == -7*48)
assert(resolve(last, "alt-", 5, "assist") == cfg.bindings["alt-5"])
data.raid40 = nil
regroup("raid")
assert(visible() == 39 and not last:IsVisible())
assert(not ns.Units.Apply(ns.Defaults()) and visible() == 39)
assert(#frames == created and violations == 0)
locked = false

local changed = ns.Copy(cfg)
changed.x, changed.y = 4096, 4096
changed.width, changed.height, changed.columns = 245, 70, 2
changed.bindings = {["ctrl-5"]=9001}
changed.healthText, changed.showRange, changed.showPower = "missing", false, false
assert(ns.Units.Apply(changed))
local grid = last.parent
assert(grid.scale < 1 and (grid.point[4]+grid.width)*grid.scale <= 1280.01)
assert((-grid.point[5]+grid.height)*grid.scale <= 800.01)
assert(last.point[4] == 249 and last.point[5] == -19*74)
for _, b in pairs(buttons) do
    assert(not resolve(b, "", 1, "assist") and resolve(b, "ctrl-", 5, "assist") == 9001)
    assert(not b.attributes["spell-aid1"] and not b.attributes["type-aid1"])
end
entry.near = false
regroup("party")
assert(status.text == "-400" and marker.text == "" and not power:IsVisible())
assert(not health.events.UNIT_POWER_UPDATE and not health.events.UNIT_IN_RANGE_UPDATE)
entry.hp = entry.max
send("UNIT_HEALTH", "party1")
assert(status.text == "")
changed.showParty, changed.showRaid = false, false
assert(ns.Units.Apply(changed) and count(watchers) == 1 and visible() == 0)
assert(ns.Units.Active())
regroup("raid")
assert(visible() == 0)
regroup("solo")
assert(visible() == 1 and buttons.player:IsVisible())
changed.showParty, changed.showSolo = true, false
changed.healthText, changed.textSize = "none", 18
assert(ns.Units.Apply(changed) and count(watchers) == 5 and visible() == 0)
regroup("party")
assert(visible() == 2 and status.text == "" and name.size == 18)

-- Caller edits and malformed assignments cannot mutate the applied snapshot.
changed.bindings["ctrl-5"] = 0
assert(not ns.Units.Apply(changed) and resolve(party, "ctrl-", 5, "assist") == 9001)
failKey = "ctrl-spell-aid5"
local ok, message = ns.Units.Apply(cfg)
assert(not ok and message and injected == 1 and visible() == 2)
assert(ns.Units.Active())
assert(resolve(party, "ctrl-", 5, "assist") == 9001 and not resolve(party, "", 1, "assist"))
assert(count(watchers) == 5 and count(drivers) == 1)
-- Rejected mandatory events would leave stale health, power or identities.
for _, event in ipairs({"UNIT_HEALTH","UNIT_POWER_UPDATE","GROUP_ROSTER_UPDATE"}) do
    rejectOnce = event
    assert(not ns.Units.Apply(cfg) and not rejectOnce, event)
    assert(ns.Units.Active() and resolve(party, "ctrl-", 5, "assist") == 9001)
end

-- If both installation and rollback fail, no half-bound frame may remain.
rejectDrivers = true
ok, message = ns.Units.Apply(cfg)
assert(not ok and message and injected == 3)
assert(not ns.Units.Active())
assert(visible() == 0 and count(watchers) == 0 and count(drivers) == 0)
assert(not resolve(party, "ctrl-", 5, "assist"))
rejectDrivers, rejectOptional = false, true
entry.absorb = 100
assert(ns.Units.Apply(cfg))
assert(visible() == 2 and status.text == "100%" and marker.text == "?")
assert(health.color[4] == 1 and absorb.value == 0)
rejectOptional = false
assert(ns.Units.Apply(cfg))
assert(marker.text == "Far" and absorb.value == 0.1)
local compact = ns.Copy(cfg)
compact.width, compact.textSize = 110, 18
assert(ns.Units.Apply(compact) and name.size == 12 and status.size == 12)
assert(compact.textSize == 18 and cfg.width == 164)
assert(ns.Units.Apply(ns.Defaults()))
assert(not ns.Units.Active())
assert(visible() == 0 and count(watchers) == 0 and count(drivers) == 0)
assert(not resolve(party, "", 1, "assist"))
reads = 0
send("UNIT_HEALTH", "player")
send("GROUP_ROSTER_UPDATE")
ns.Units.Refresh()
assert(reads == 0 and #frames == created and violations == 0)
print("Unit engine passed: 45 secure slots, 20 gestures, combat roster changes, restricted data, visibility, rollback")
