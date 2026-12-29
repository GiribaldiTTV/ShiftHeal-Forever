-- Read-only aura displays. All regions are anchored out of combat and live on
-- the health bar. Updating a mark cannot intercept or change a mouse action.
local _, ns = ...
local A = {}
ns.Auras = A

local buffs = {mine="HELPFUL|PLAYER", all="HELPFUL"}
local debuffs = {raid="HARMFUL|RAID", all="HARMFUL"}
local limit = 24

function A.Enabled(cfg)
    return cfg and (buffs[cfg.buffMode] or debuffs[cfg.debuffMode]) ~= nil
end

-- Measure from the health area only. Leave the power, absorb and incoming
-- strips alone, and reserve a central space for a single shortcut.
function A.Layout(cfg)
    local font = math.min(cfg.textSize, math.floor(cfg.width / 9), cfg.height - 6)
    if not A.Enabled(cfg) then return 0, 0, 0, font end
    local count = cfg.width >= 132 and 3 or 2
    local room = cfg.height - (cfg.showPower and 6 or 2) - 6
    local across = math.floor((cfg.width - 52 - 4 * (count-1)) / (count*2))
    local size = math.min(20, across, math.max(8, math.floor(room * .45)),
        math.max(8, room - math.ceil(font * 1.2)))
    return count, size, (size + 2) / 2, math.min(font, math.floor((room-size) / 1.2))
end

local function mark(texture, color, active)
    texture:SetColorTexture(color[1], color[2], color[3], active and 1 or 0)
end

local function icons(health, harmful)
    local slots = {}
    for i = 1, 3 do
        local icon = health:CreateTexture(nil, "OVERLAY")
        icon:SetTexCoord(.08, .92, .08, .92)
        local slot = {icon=icon, strip=health:CreateTexture(nil, "OVERLAY"),
            color=harmful and ns.colors.danger or ns.colors.accent}
        mark(slot.strip, slot.color, false)
        if harmful then
            slot.tip = health:CreateTexture(nil, "OVERLAY")
            mark(slot.tip, ns.colors.gold, false)
        end
        slots[i] = slot
    end
    return slots
end

function A.Create(row)
    local health = row.health
    local hint = health:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    hint:SetPoint("BOTTOM", health, "BOTTOM", 0, 2)
    hint:SetJustifyH("CENTER")
    hint:SetWordWrap(false)
    hint:SetTextColor(unpack(ns.colors.gold))
    hint:SetText("")
    row.auras = {buffs=icons(health, false), debuffs=icons(health, true), hint=hint,
        picks={{}, {}, {}}, keys={}}
end

local function draw(slot, id, hinted)
    if slot.id ~= id then
        if slot.icon:SetTexture(id) == false then
            slot.icon:SetTexture(nil)
            id = nil
        end
        slot.id = id
        mark(slot.strip, slot.color, id)
    end
    if slot.tip then
        hinted = id and hinted or false
        if hinted ~= slot.hinted then
            slot.hinted = hinted
            mark(slot.tip, ns.colors.gold, hinted)
        end
    end
    return id and hinted
end

local function erase(slots)
    for i = 1, 3 do draw(slots[i]) end
end

function A.Clear(row)
    local a = row.auras
    erase(a.buffs)
    erase(a.debuffs)
    a.hint:SetText("")
end

local function place(slot, health, point, x, size)
    slot.icon:SetPoint(point, health, point, x, 3)
    slot.icon:SetSize(size, size)
    slot.strip:SetPoint(point, health, point, x, 2)
    slot.strip:SetSize(size, 1)
    if slot.tip then
        slot.tip:SetPoint(point, health, point, x, 3+size)
        slot.tip:SetSize(size, 1)
    end
end

function A.Configure(row, cfg, active)
    local a = row.auras
    a.count = 0
    if not active or not A.Enabled(cfg) then return 0 end
    local count, size, shift, font = A.Layout(cfg)
    a.count = count
    for i = 1, count do
        local x = 5 + (i-1) * (size + 2)
        place(a.buffs[i], row.health, "BOTTOMLEFT", x, size)
        place(a.debuffs[i], row.health, "BOTTOMRIGHT", -x, size)
    end
    local path = GameFontNormal:GetFont()
    a.hint:SetFont(path, math.min(12, math.floor((size+2) / 1.2)), "OUTLINE")
    a.hint:SetSize(38, size+2)
    return shift, font
end

local function readable(value)
    if issecretvalue and issecretvalue(value) then return false end
    return not canaccessvalue or canaccessvalue(value)
end

local function identifier(value)
    return readable(value) and type(value) == "number" and value > 0
        and value < math.huge and value % 1 == 0
end

-- The client's RAID filter for harmful auras applies to the active player.
-- A different spell of the same dispel type is never evidence for this one.
local function eligible(unit, aura)
    local check, id = C_UnitAuras.IsAuraFilteredOutByInstanceID, aura.auraInstanceID
    if not check or not identifier(id) then return false end
    local ok, filtered = pcall(check, unit, id, debuffs.raid)
    return ok and readable(filtered) and filtered == false
end

-- Keep the first few results in stable order. Only public file IDs and
-- positions in this scan enter the scratch space, never the aura objects.
local function insert(picks, count, index, icon, rank)
    if rank >= picks[count].rank then return end
    local i = count
    while i > 1 and rank < picks[i-1].rank do
        local to, from = picks[i], picks[i-1]
        to.index, to.icon, to.rank = from.index, from.icon, from.rank
        i = i-1
    end
    local pick = picks[i]
    pick.index, pick.icon, pick.rank = index, icon, rank
end

local function keep(picks, count, index, icon, protect)
    if not index then return end
    for i = 1, count do
        if picks[i].index == index then return end
    end
    -- Preserve the most urgent icon. On a two-icon bar the shortcut takes
    -- precedence over an additional watched spell if all three differ.
    local last = picks[count]
    if protect and last.index == protect then
        if count == 2 then return end
        picks[count-1].index, picks[count-1].icon = last.index, last.icon
    end
    last.index, last.icon = index, icon
end

local function scan(row, filter, watch, harmful)
    local cfg, a = row.cfg, row.auras
    local picks, count = a.picks, a.count
    for i = 1, count do
        local pick = picks[i]
        pick.index, pick.icon, pick.rank = nil, nil, math.huge
    end
    local watched, watchedIcon, candidate, candidateIcon, shortcut
    local best = math.huge
    local hasAura = false
    local cleanse = ns.Cleanse
    if harmful then
        -- A class may not have a key for a given type. Do not walk the
        -- entire assignment list for each repeated debuff of that type.
        for i = 1, 5 do a.keys[i] = nil end
    end
    for index = 1, limit do
        local aura = C_UnitAuras.GetAuraDataByIndex(row.unit, index, filter)
        if not readable(aura) or type(aura) ~= "table" then break end
        hasAura = true
        local icon = aura.icon
        if identifier(icon) then
            if watch > 0 and not watched then
                local spell = aura.spellId
                if identifier(spell) and spell == watch then
                    watched, watchedIcon = index, icon
                end
            end
            local rank = watched == index and 0 or 1
            if harmful then
                local kind = aura.dispelName
                if not readable(kind) or type(kind) ~= "string" or kind == "" then kind = nil end
                rank = cleanse and cleanse.Priority(cfg, kind) or 1
                if kind and cleanse and rank < best then
                    local key = a.keys[rank]
                    if key == nil then
                        key = cleanse.Hint(cfg, kind) or false
                        a.keys[rank] = key
                    end
                    if key and (filter == debuffs.raid or eligible(row.unit, aura)) then
                        best, candidate, candidateIcon, shortcut = rank, index, icon, key
                    end
                end
            end
            insert(picks, count, index, icon, rank)
            if not harmful and picks[count].index and (watch == 0 or watched) then break end
        end
    end
    local slots = harmful and a.debuffs or a.buffs
    if harmful then
        keep(picks, count, candidate, candidateIcon)
        keep(picks, count, watched, watchedIcon, candidate)
    end
    local hinted = false
    for i = 1, count do
        local pick = picks[i]
        if draw(slots[i], pick.icon, candidate and pick.index == candidate) then hinted = true end
        pick.index, pick.icon = nil, nil
    end
    if harmful then a.hint:SetText(hinted and shortcut or "") end
    return hasAura
end

-- Each side fails independently. A restricted or failed query cannot leave
-- the previous occupant's icon or shortcut on a reused unit token.
function A.Refresh(row)
    local a, cfg = row.auras, row.cfg
    if a.count == 0 then return end
    local helpful, harmful = buffs[cfg.buffMode], debuffs[cfg.debuffMode]
    if helpful and not pcall(scan, row, helpful, cfg.buffWatch or 0, false) then
        erase(a.buffs)
    end
    if harmful then
        local ok, present = pcall(scan, row, harmful, cfg.debuffWatch or 0, true)
        if not ok then
            erase(a.debuffs)
            a.hint:SetText("")
        end
        if harmful == debuffs.raid then return ok and present end
    end
end
