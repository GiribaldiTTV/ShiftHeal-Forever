local _, ns = ...
local Vitals = {}
ns.Vitals = Vitals

-- A restricted result may not even be compared with nil. Check access before
-- arithmetic, formatting, truth tests or using a result to decide visibility.
local function readable(value)
    if issecretvalue then
        local ok, secret = pcall(issecretvalue, value)
        if not ok or secret then return false end
    end
    if canaccessvalue then
        local ok, allowed = pcall(canaccessvalue, value)
        if not ok or not allowed then return false end
    end
    return true
end

local function read(api, unit)
    if not api then return nil end
    local ok, value = pcall(api, unit)
    if ok and readable(value) then return value end
    return nil
end

local function nonnegative(value)
    return type(value) == "number" and value >= 0 and value < math.huge
end

-- Never borrow a previous occupant's range, even if the most recent event
-- supplied a value. Events tell us when to ask the client about this slot.
local function range(row)
    if row.unit == "player" then return true end
    if not row.rangeEvents or not UnitInRange then return nil end
    local ok, near, checked = pcall(UnitInRange, row.unit)
    if ok and readable(checked) and checked == true and readable(near)
       and type(near) == "boolean" then
        return near
    end
    return nil
end

local function numberText(n)
    if n >= 1000000 then return string.format("%.1fm", n / 1000000) end
    if n >= 1000 then return string.format("%.1fk", n / 1000) end
    return tostring(math.floor(n))
end

local function healthText(mode, current, maximum)
    if mode == "none" then return "" end
    if mode == "missing" then
        if current >= maximum then return "" end
        return "-" .. numberText(maximum - current)
    end
    return math.floor(100 * math.min(current / maximum, 1) + 0.5) .. "%"
end

local function createBar(parent, color)
    local bar = CreateFrame("StatusBar", nil, parent)
    bar:EnableMouse(false)
    bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    bar:SetStatusBarColor(unpack(color))
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    return bar
end

local function label(bar, align)
    local text = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    text:SetWordWrap(false)
    text:SetJustifyH(align)
    text:SetTextColor(unpack(ns.colors.ink))
    text:SetShadowColor(0, 0, 0, 1)
    text:SetShadowOffset(1, -1)
    return text
end

local function fill(parent, layer, color, inset)
    local tex = parent:CreateTexture(nil, layer)
    tex:SetPoint("TOPLEFT", parent, "TOPLEFT", inset, -inset)
    tex:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -inset, inset)
    tex:SetColorTexture(unpack(color))
end

local function drawRange(row)
    local near = true
    if row.cfg.showRange and not row.unavailable then near = range(row) end
    local color = ns.palettes[row.cfg.palette]
    row.health:SetStatusBarColor(color[1], color[2], color[3], near == false and 0.42 or 1)
    row.marker:SetText(near == false and "Far" or near == nil and "?" or "")
    row.marker:SetTextColor(unpack(near == false and ns.colors.gold or ns.colors.ink))
end

-- Native percentage APIs may produce an opaque value that a native status
-- bar can display. Pass it straight through. Never retain or inspect it.
local function nativeFill(bar, api, unit, usePredicted)
    bar:SetValue(0)
    if not api then return end
    local ok, value = pcall(api, unit, usePredicted)
    if ok then pcall(bar.SetValue, bar, value) end
end

local function drawPower(row)
    if not row.cfg.showPower then return end
    if row.unavailable then
        row.power:SetValue(0)
        return
    end
    local current = read(UnitPower, row.unit)
    local maximum = read(UnitPowerMax, row.unit)
    if nonnegative(current) and nonnegative(maximum) and maximum > 0 then
        row.power:SetValue(math.min(current / maximum, 1))
    else
        nativeFill(row.power, UnitPowerPercent, row.unit, nil)
    end
end

local function drawHealth(row)
    if row.unavailable then
        row.health:SetValue(0)
        row.absorb:SetValue(0)
        row.status:SetText(row.unavailable)
        row.status:SetTextColor(unpack(row.unavailable == "Offline" and ns.colors.sub or ns.colors.gold))
        return
    end
    local unit, mode = row.unit, row.cfg.healthText
    local current = read(UnitHealth, unit)
    local maximum = read(UnitHealthMax, unit)
    local validMax = nonnegative(maximum) and maximum > 0
    if nonnegative(current) and validMax then
        row.health:SetValue(math.min(current / maximum, 1))
        row.status:SetText(healthText(mode, current, maximum))
    else
        nativeFill(row.health, UnitHealthPercent, unit, true)
        row.status:SetText(mode == "none" and "" or "—")
    end
    row.status:SetTextColor(unpack(ns.colors.ink))
    local absorb = row.absorbEvents and read(UnitGetTotalAbsorbs, unit)
    row.absorb:SetValue(validMax and nonnegative(absorb) and math.min(absorb / maximum, 1) or 0)
end

function Vitals.Refresh(row, event)
    if not row.cfg or not row.health:IsVisible() then return end
    if event=="UNIT_AURA" or event=="UNIT_HEAL_PREDICTION" or event=="UNIT_FACTION"
        or event=="UNIT_THREAT_SITUATION_UPDATE" then
        ns.Signals.Refresh(row,event)
        return
    end
    if event == "UNIT_IN_RANGE_UPDATE" then
        drawRange(row)
        return
    end
    if event == "UNIT_POWER_UPDATE" or event == "UNIT_MAXPOWER" or event == "UNIT_DISPLAYPOWER" then
        drawPower(row)
        return
    end
    if event == "UNIT_ABSORB_AMOUNT_CHANGED" then
        drawHealth(row)
        return
    end

    local unit = row.unit
    local disconnected = read(UnitIsConnected, unit) == false
    local dead = read(UnitIsDeadOrGhost, unit) == true
    local status = disconnected and "Offline" or dead and "Dead" or nil
    local healthOnly = event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH"
    local changed = not healthOnly or status ~= row.unavailable
    if changed then
        row.unavailable = status
        local name = read(UnitName, unit)
        row.name:SetText(type(name) == "string" and name ~= "" and name or row.fallback)
        row.name:SetTextColor(unpack(disconnected and ns.colors.sub or ns.colors.ink))
        drawRange(row)
        drawPower(row)
    end
    drawHealth(row)
    if changed then ns.Signals.Refresh(row)
    elseif event=="UNIT_MAXHEALTH" then ns.Signals.Refresh(row,event) end
end

local events = {
    "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_NAME_UPDATE", "UNIT_CONNECTION",
    "UNIT_FLAGS", "UNIT_PHASE",
}

-- An optional signal that cannot be subscribed to should never leave a
-- stale "Far" badge or stale shield on a working health bar.
local function subscribe(bar, event, unit)
    local ok, registered = pcall(bar.RegisterUnitEvent, bar, event, unit)
    return ok and registered ~= false
end

function Vitals.Create(row)
    local button, colors = row.button, ns.colors
    fill(button, "BACKGROUND", colors.line, 0)
    fill(button, "BORDER", colors.well, 1)
    local health = createBar(button, colors.accent)
    row.health = health
    row.power = createBar(button, colors.power)
    row.power:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 1, 1)
    row.power:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)
    row.power:SetHeight(3)
    row.absorb = createBar(health, colors.gold)
    row.absorb:SetPoint("TOPLEFT")
    row.absorb:SetPoint("TOPRIGHT")
    row.absorb:SetHeight(2)

    row.status = label(health, "RIGHT")
    row.marker = label(health, "LEFT")
    row.name = label(health, "LEFT")
    row.name:SetPoint("LEFT", row.marker, "RIGHT", 3, 0)
    row.name:SetPoint("RIGHT", row.status, "LEFT", -4, 0)
    ns.Signals.Create(row)

    -- The visual child receives only this slot's events. No need to index a
    -- lookup table with a potentially restricted token from an event payload.
    health:SetScript("OnShow", function() Vitals.Refresh(row) end)
    health:SetScript("OnHide", function() ns.Signals.Clear(row) end)
    health:SetScript("OnEvent", function(_, event) Vitals.Refresh(row, event) end)
end

function Vitals.Configure(row, cfg)
    local bar = row.health
    bar:UnregisterAllEvents()
    row.cfg = cfg
    row.unavailable = nil
    row.rangeEvents, row.absorbEvents = false, false
    local shift, adjustedSize = ns.Signals.Configure(row,cfg)
    if not cfg then return end
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", row.button, "TOPLEFT", 1, -1)
    bar:SetPoint("BOTTOMRIGHT", row.button, "BOTTOMRIGHT", -1, cfg.showPower and 5 or 1)
    row.power:SetShown(cfg.showPower)
    local font = GameFontNormal:GetFont()
    local size = adjustedSize or math.min(cfg.textSize, math.floor(cfg.width / 9), cfg.height - 6)
    row.status:SetPoint("RIGHT", bar, "RIGHT", -6, shift)
    row.marker:SetPoint("LEFT", bar, "LEFT", 4, shift)
    row.name:SetFont(font, size, "OUTLINE")
    row.status:SetFont(font, size, "OUTLINE")
    row.marker:SetFont(font, math.min(12, size), "OUTLINE")

    for _, event in ipairs(events) do assert(subscribe(bar, event, row.unit), event) end
    if UnitGetTotalAbsorbs then
        row.absorbEvents = subscribe(bar, "UNIT_ABSORB_AMOUNT_CHANGED", row.unit)
    end
    if cfg.showRange and row.unit ~= "player" and UnitInRange then
        row.rangeEvents = subscribe(bar, "UNIT_IN_RANGE_UPDATE", row.unit)
    end
    if cfg.showPower then
        for _, event in ipairs({"UNIT_POWER_UPDATE","UNIT_MAXPOWER","UNIT_DISPLAYPOWER"}) do
            assert(subscribe(bar, event, row.unit), event)
        end
    end
end
