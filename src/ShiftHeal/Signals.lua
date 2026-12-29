local _, ns = ...
local Signals = {}
ns.Signals = Signals

-- These queries run inside protected calls. A failed check clears the mark
-- just like an unavailable result, without consulting any event payload.
local function readable(value)
    if issecretvalue and issecretvalue(value) then return false end
    return not canaccessvalue or canaccessvalue(value)
end

local function positive(value)
    return type(value) == "number" and value > 0 and value < math.huge
end

local function incoming(bar, unit)
    local maximum = UnitHealthMax(unit)
    if not readable(maximum) or not positive(maximum) then return end
    local amount = UnitGetIncomingHeals(unit)
    -- The native status bar accepts opaque heal amounts directly. Never
    -- compare, retain, format or calculate with one in addon code.
    if not (issecretvalue and issecretvalue(amount)) then
        if canaccessvalue and not canaccessvalue(amount) then return end
        if not positive(amount) then return end
    end
    bar:SetMinMaxValues(0, maximum)
    bar:SetValue(amount)
end

local function isFriendly(unit)
    local friendly = UnitIsFriend("player", unit)
    return readable(friendly) and friendly == true
end

local function raidDebuff(unit)
    -- A client-filtered mark does not promise a successful cast.
    local aura = C_UnitAuras.GetAuraDataByIndex(unit, 1, "HARMFUL|RAID")
    return readable(aura) and type(aura) == "table"
end

local function highThreat(unit)
    local level = UnitThreatSituation(unit)
    return readable(level) and (level == 2 or level == 3)
end

local function edge(health, side)
    local mark = health:CreateTexture(nil, "OVERLAY")
    mark:SetSize(3, 14)
    mark:SetPoint(side, health, side, 0, 0)
    return mark
end

local function paint(mark, color, ok, active)
    mark:SetColorTexture(color[1], color[2], color[3], ok and active and 1 or 0)
end

function Signals.Clear(row)
    local s = row.signals
    s.heals:SetValue(0)
    paint(s.debuff, ns.colors.iris)
    paint(s.threat, ns.colors.danger)
    ns.Auras.Clear(row)
end

function Signals.Create(row)
    local health = row.health
    local bar = CreateFrame("StatusBar", nil, health)
    bar:EnableMouse(false)
    bar:SetPoint("BOTTOMLEFT")
    bar:SetPoint("BOTTOMRIGHT")
    bar:SetHeight(2)
    bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    bar:SetStatusBarColor(unpack(ns.colors.accent))
    bar:SetMinMaxValues(0, 1)
    row.signals = {heals=bar, debuff=edge(health, "LEFT"), threat=edge(health, "RIGHT")}
    ns.Auras.Create(row)
    Signals.Clear(row)
end

local function subscribe(row, event)
    local ok, registered = pcall(row.health.RegisterUnitEvent, row.health, event, row.unit)
    return ok and registered ~= false
end

-- Vitals unregisters this slot's events before every configuration change.
function Signals.Configure(row, cfg)
    local s = row.signals
    Signals.Clear(row)
    s.healEvents = cfg and cfg.showIncoming and UnitGetIncomingHeals and UnitHealthMax
        and subscribe(row, "UNIT_HEAL_PREDICTION")
    s.auraEvents = cfg and (cfg.showDispel or ns.Auras.Enabled(cfg)) and UnitIsFriend and C_UnitAuras
        and C_UnitAuras.GetAuraDataByIndex and subscribe(row, "UNIT_AURA")
        and subscribe(row, "UNIT_FACTION")
    s.threatEvents = cfg and cfg.showThreat and UnitThreatSituation
        and subscribe(row, "UNIT_THREAT_SITUATION_UPDATE")
    return ns.Auras.Configure(row, cfg, s.auraEvents)
end

function Signals.Refresh(row, event)
    local s = row.signals
    if row.unavailable then
        Signals.Clear(row)
        return
    end
    if s.healEvents and (not event or event == "UNIT_HEAL_PREDICTION" or event == "UNIT_MAXHEALTH") then
        s.heals:SetValue(0)
        pcall(incoming, s.heals, row.unit)
    end
    if s.auraEvents and (not event or event == "UNIT_AURA" or event == "UNIT_FACTION") then
        local ok, friendly = pcall(isFriendly, row.unit)
        if not ok or not friendly then
            ns.Auras.Clear(row)
            paint(s.debuff, ns.colors.iris)
        else
            local raid = ns.Auras.Refresh(row)
            if row.cfg.showDispel then
                if raid == nil then
                    paint(s.debuff, ns.colors.iris, pcall(raidDebuff, row.unit))
                else
                    paint(s.debuff, ns.colors.iris, true, raid)
                end
            end
        end
    end
    if s.threatEvents and (not event or event == "UNIT_THREAT_SITUATION_UPDATE") then
        paint(s.threat, ns.colors.danger, pcall(highThreat, row.unit))
    end
end
