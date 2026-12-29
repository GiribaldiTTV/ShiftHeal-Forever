-- Original character settings and edit model. No game state is read at file load.
local addonName, ns = ...
ns.id = addonName
ns.title = "ShiftHeal Forever"
ns.command = "/shiftheal"
ns.database = addonName .. "CharacterDB"

ns.colors = {
    base = {0.064, 0.079, 0.122}, panel = {0.098, 0.120, 0.170},
    line = {0.186, 0.220, 0.280}, well = {0.045, 0.059, 0.093},
    ink = {0.966, 0.976, 1.000}, sub = {0.725, 0.775, 0.864},
    accent = {0.400, 0.917, 0.765}, gold = {1.000, 0.766, 0.419},
    danger = {1.000, 0.590, 0.558}, power = {0.408, 0.747, 1.000},
    iris = {0.787, 0.734, 1.000}, muted = {0.139, 0.163, 0.225},
    active = {0.099, 0.238, 0.234}, darkInk = {0.033, 0.114, 0.104},
}
ns.palettes = {
    jade = {0.060, 0.368, 0.319}, sky = {0.112, 0.308, 0.537},
    iris = {0.313, 0.245, 0.504}, amber = {0.482, 0.259, 0.109},
}
local gestures, keys = {}, {}
for _, mod in ipairs({"", "shift-", "ctrl-", "alt-"}) do
    local prefix = ({[""]="", ["shift-"]="Shift + ", ["ctrl-"]="Ctrl + ", ["alt-"]="Alt + "})[mod]
    for button, mouse in ipairs({"Left click", "Right click", "Middle click", "Mouse 4", "Mouse 5"}) do
        local key = mod .. button
        local row = {key = key, label = prefix .. mouse, button = mouse, modifier = mod}
        gestures[#gestures+1], keys[key] = row, row
    end
end
ns.gestures, ns.keys = gestures, keys

ns.limits = {
    width={110,245}, height={32,70}, gap={0,12}, columns={2,8},
    x={0,4096}, y={0,4096}, textSize={10,18},
}
local choices = {palette=ns.palettes, healthText={percent=true, missing=true, none=true}}
choices.buffMode={mine=true,all=true,off=true}
choices.debuffMode={raid=true,all=true,off=true}
choices.cleanseA,choices.cleanseB=keys,keys
ns.defaultPriority="MCDPO"
local optional={showIncoming=true,showDispel=true,showThreat=true,buffMode=true,debuffMode=true,
    buffWatch=true,debuffWatch=true,dispelOrder=true,cleanseA=true,cleanseB=true,showHints=true}

local function validOrder(value)
    if type(value)~="string" or #value~=5 then return false end
    for code in ns.defaultPriority:gmatch(".") do
        if not value:find(code,1,true) then return false end
    end
    return true
end

function ns.Defaults()
    return {
        schema=1, enabled=false, showSolo=true, showParty=true, showRaid=true,
        width=164, height=44, gap=4, columns=5, x=60, y=170, textSize=13,
        showPower=true, showRange=true, showIncoming=true, showDispel=true, showThreat=false,
        buffMode="mine",debuffMode="all",buffWatch=0,debuffWatch=0,
        dispelOrder=ns.defaultPriority,cleanseA="ctrl-1",cleanseB="ctrl-2",showHints=true,
        healthText="percent", palette="jade", bindings={},
    }
end

-- Only settings are copied. The spell catalogue, user interface and game objects
-- are deliberately kept outside the saved data.
function ns.Copy(value)
    local out = {}
    for key, entry in pairs(value) do
        if type(entry) == "table" then
            local inner = {}
            for subkey, subvalue in pairs(entry) do inner[subkey] = subvalue end
            out[key] = inner
        else
            out[key] = entry
        end
    end
    return out
end

local function integer(value, lo, hi)
    return type(value) == "number" and value >= lo and value <= hi and value == math.floor(value)
end

function ns.Validate(raw)
    if type(raw) ~= "table" or raw.schema ~= 1 then
        return nil, "This character's settings need a different version."
    end
    local clean = ns.Defaults()
    for key, fallback in pairs(clean) do
        local value = raw[key]
        if value==nil and optional[key] then
            value=fallback
        end
        if key=="dispelOrder" then
            if not validOrder(value) then return nil,"Choose each dispel type once." end
        elseif key=="buffWatch" or key=="debuffWatch" then
            if not integer(value,0,2147483647) then return nil,"Enter a valid aura spell ID." end
        elseif ns.limits[key] then
            local bounds = ns.limits[key]
            if not integer(value, bounds[1], bounds[2]) then return nil, "Check the " .. key .. " value." end
        elseif choices[key] then
            if type(value) ~= "string" or not choices[key][value] then return nil, "Choose a valid " .. key .. "." end
        elseif type(value) ~= type(fallback) then
            return nil, "A setting could not be read. Check " .. key .. "."
        end
        if key ~= "bindings" then clean[key] = value end
    end
    if clean.cleanseA==clean.cleanseB then return nil,"Choose a different second cleanse click." end
    for key, id in pairs(raw.bindings) do
        if not keys[key] or not integer(id, 1, 2147483647) then
            return nil, "A click assignment could not be read."
        end
        clean.bindings[key] = id
    end
    return clean
end

function ns.Differences(before, after)
    local fields, clicks = 0, 0
    for key, value in pairs(before) do
        if key ~= "bindings" and key ~= "schema" and value ~= after[key] then fields = fields + 1 end
    end
    for _, gesture in ipairs(gestures) do
        if before.bindings[gesture.key] ~= after.bindings[gesture.key] then clicks = clicks + 1 end
    end
    return fields + clicks, clicks
end

-- A learned spell can be lost between sessions or on a specialization change.
-- Keep the saved ID intact while withholding it from the live button.
function ns.Effective(settings)
    local copy, missing = ns.Copy(settings), {}
    local count = 0
    for _, gesture in ipairs(gestures) do
        local id = copy.bindings[gesture.key]
        if id then
            local known = ns.Catalog.Get(id)
            if known and known.id == id then
                count = count + 1
            else
                copy.bindings[gesture.key] = nil
                missing[#missing+1] = gesture.label
            end
        end
    end
    if count == 0 then copy.enabled = false end
    if not (copy.showSolo or copy.showParty or copy.showRaid) then copy.enabled = false end
    return copy, missing, count
end

function ns.CheckDraft(draft)
    local checked, reason = ns.Validate(draft)
    if not checked then return nil, reason end
    local _, missing, count = ns.Effective(checked)
    if checked.enabled then
        if #missing > 0 then return nil, missing[1] .. " needs an available spell." end
        if count == 0 then return nil, "Choose at least one spell before enabling your bars." end
        if not (checked.showSolo or checked.showParty or checked.showRaid) then
            return nil, "Select at least one group size in Bars."
        end
    end
    return checked
end

function ns.InCombat()
    return InCombatLockdown and InCombatLockdown() or false
end

-- Register click input by physical mouse and one supported modifier only.
-- Multi-modifier input is intentionally inert in practice and on live bars.
function ns.Gesture(mouse, shift, ctrl, alt)
    local number = ({LeftButton="1", RightButton="2", MiddleButton="3", Button4="4", Button5="5"})[mouse]
    if not number or (shift and ctrl) or (shift and alt) or (ctrl and alt) then return nil end
    local prefix = shift and "shift-" or ctrl and "ctrl-" or alt and "alt-" or ""
    return prefix .. number
end
