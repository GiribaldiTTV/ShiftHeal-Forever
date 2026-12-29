local _, ns = ...
local Catalog = {}
ns.Catalog = Catalog

local waiting = "Your spellbook isn't ready yet."
local unavailable = "I couldn't check which helpful spells you know."
local entries, byID, reason = {}, {}, waiting

-- Call this before comparing, indexing, sorting or formatting an API value.
-- Each slot is read in a protected call. An unreadable slot stays unbound.
local function public(value)
    if (issecretvalue and issecretvalue(value)) or (canaccessvalue and not canaccessvalue(value)) then
        error("Unavailable spell data", 0)
    end
    return value
end

local function whole(value, minimum)
    return type(value) == "number" and value >= minimum and value % 1 == 0
end

local function flag(value)
    value = public(value)
    if value == true or value == 1 then return true end
    if value == false or value == 0 then return false end
    error("Unknown spell flag", 0)
end

local function excluded(guild, offSpec)
    guild, offSpec = public(guild), public(offSpec)
    return (guild ~= nil and flag(guild)) or (offSpec ~= nil and offSpec ~= 0)
end

local function record(id, name, rank, icon)
    name, rank, icon = public(name), public(rank), public(icon)
    if type(name) ~= "string" or not name:find("%S") or name:find("[|%c]") then
        error("Missing spell name", 0)
    end
    if rank ~= nil then
        if type(rank) ~= "string" or rank:find("[|%c]") then error("Invalid rank", 0) end
        if not rank:find("%S") then rank = nil end
    end
    return {
        id = id, name = name, rank = rank, icon = whole(icon, 1) and icon or nil,
        label = rank and (name .. " (" .. rank .. ")") or name,
    }
end

local function known(id, book, bank)
    if book and book.IsSpellKnown then return flag(book.IsSpellKnown(id, bank)) end
    if IsPlayerSpell then return flag(IsPlayerSpell(id)) end
    if IsSpellKnown then return flag(IsSpellKnown(id, false)) end
    error("Missing learned spell check", 0)
end

-- Fall back only for missing capabilities, never for a failed or protected query.
local function eligible(id, slot, bank, book, info)
    if not whole(id, 1) or not known(id, book, bank) then return false end
    local passive, checkPassive, checkHelpful
    if book then
        passive = public(info.isPassive)
        checkPassive, checkHelpful = book.IsSpellBookItemPassive, book.IsSpellBookItemHelpful
    else
        checkPassive, checkHelpful = IsPassiveSpell, IsHelpfulSpell
    end
    if passive == nil then
        if checkPassive then
            passive = checkPassive(slot, bank)
        elseif C_Spell and C_Spell.IsSpellPassive then
            passive = C_Spell.IsSpellPassive(id)
        end
    end
    if flag(passive) then return false end
    local helpful
    if checkHelpful then
        helpful = checkHelpful(slot, bank)
    elseif C_Spell and C_Spell.IsSpellHelpful then
        helpful = C_Spell.IsSpellHelpful(id)
    end
    if not flag(helpful) then return false end
    if C_Spell and C_Spell.IsSpellDisabled and flag(C_Spell.IsSpellDisabled(id)) then return false end
    if book and book.GetSpellBookItemTradeSkillLink then
        return public(book.GetSpellBookItemTradeSkillLink(slot, bank)) == nil
    elseif C_Spell and C_Spell.GetSpellTradeSkillLink then
        return public(C_Spell.GetSpellTradeSkillLink(id)) == nil
    elseif book or not (GetProfessions and GetProfessionInfo) then
        error("Missing trade skill check", 0)
    end
    return true -- The legacy reader has already excluded profession slots.
end

local function modern(book, bank, spellType)
    local function line(index)
        local info = public(book.GetSpellBookSkillLineInfo(index))
        if excluded(info.isGuild, info.offSpecID) then return end
        if public(info.shouldHide) ~= nil and flag(info.shouldHide) then return end
        return public(info.itemIndexOffset), public(info.numSpellBookItems)
    end

    local function item(slot)
        local info = public(book.GetSpellBookItemInfo(slot, bank))
        if public(info.itemType) ~= spellType then return end
        -- actionID names the base action. An override needs its own learned ID.
        local id = public(info.spellID)
        local offSpec = public(info.isOffSpec)
        if offSpec == nil and book.IsSpellBookItemOffSpec then offSpec = book.IsSpellBookItemOffSpec(slot, bank) end
        if flag(offSpec) or not eligible(id, slot, bank, book, info) then return end
        local name, rank = public(info.name), public(info.subName)
        if name == nil and book.GetSpellBookItemName then
            name, rank = book.GetSpellBookItemName(slot, bank)
        end
        local entry = record(id, name, rank, info.iconID)
        -- Rank discovery is optional. An unavailable flag must never remove
        -- an otherwise usable spell from the manual binding list.
        if book.IsSpellBookItemLowRank then
            local ok, low = pcall(function() return flag(book.IsSpellBookItemLowRank(slot, bank)) end)
            if ok then entry.lowRank = low end
        end
        return entry
    end
    return book.GetNumSpellBookSkillLines, line, item
end

local function legacy()
    local bank = BOOKTYPE_SPELL or "spell"
    local professions = {}
    if GetProfessions and GetProfessionInfo then
        for _, index in pairs({ GetProfessions() }) do
            local _, _, _, _, count, offset = GetProfessionInfo(public(index))
            count, offset = public(count), public(offset)
            if not whole(count, 0) or (count > 0 and not whole(offset, 0)) then
                error("Unknown profession slots", 0)
            elseif count > 0 then
                professions[#professions + 1] = { offset + 1, offset + count }
            end
        end
    end
    local function line(index)
        local _, _, offset, count, guild, offSpec = GetSpellTabInfo(index)
        if excluded(guild, offSpec) then return end
        return public(offset), public(count)
    end

    local function item(slot)
        for _, span in ipairs(professions) do
            if slot >= span[1] and slot <= span[2] then return end
        end
        local kind, id = GetSpellBookItemInfo(slot, bank)
        if public(kind) ~= "SPELL" or not eligible(public(id), slot, bank) then return end
        local name, rank = GetSpellBookItemName(slot, bank)
        local icon
        if GetSpellBookItemTexture then icon = GetSpellBookItemTexture(slot, bank) end
        return record(id, name, rank, icon)
    end
    return GetNumSpellTabs, line, item
end

local function reader()
    local book = C_SpellBook
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
    local spellType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
    if book and bank ~= nil and spellType ~= nil and book.GetNumSpellBookSkillLines
        and book.GetSpellBookSkillLineInfo and book.GetSpellBookItemInfo then
        return modern(book, bank, spellType)
    end
    if GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemInfo and GetSpellBookItemName then
        return legacy()
    end
end

local function scan()
    local count, line, item = reader()
    if not count then return {}, {}, unavailable end
    local total = public(count())
    if not whole(total, 1) or total > 1024 then return {}, {}, waiting end
    local found, incomplete, inspected = {}, false, 0
    local function readLine(tab)
        local offset, size = line(tab)
        if offset == nil and size == nil then return end
        -- Bound the total work even if a malformed book repeats the same line.
        if not whole(offset, 0) or not whole(size, 0) or offset + size > 65535 or inspected + size > 65535 then
            error("Invalid spellbook offsets", 0)
        end
        inspected = inspected + size
        for slot = offset + 1, offset + size do
            local read, entry = pcall(item, slot)
            if not read then
                incomplete = true
            elseif entry then
                entry.line = tab
                local prior = found[entry.id]
                if prior == nil then
                    found[entry.id] = entry
                elseif prior and (prior.name ~= entry.name or prior.rank ~= entry.rank) then
                    -- Conflicting descriptions of a single ID cannot be bound safely.
                    found[entry.id], incomplete = false, true
                elseif prior and (prior.line ~= tab or prior.lowRank ~= entry.lowRank) then
                    prior.lowRank = nil
                    prior.line = nil
                end
            end
        end
    end
    for tab = 1, total do
        if not pcall(readLine, tab) then incomplete = true end
    end

    local list, index, labels = {}, {}, {}
    for id, entry in pairs(found) do
        if entry then
            list[#list + 1], index[id] = entry, entry
            labels[entry.label] = (labels[entry.label] or 0) + 1
        end
    end
    for _, entry in ipairs(list) do
        if labels[entry.label] > 1 then
            local suffix = " [" .. entry.id .. "]"
            repeat entry.label = entry.label .. suffix until not labels[entry.label]
            labels[entry.label] = 1
        end
    end
    table.sort(list, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        if a.label ~= b.label then return a.label < b.label end
        return a.id < b.id
    end)
    if #list == 0 then
        return list, index, incomplete and unavailable or "I couldn't find any active helpful spells in your spellbook."
    end
    return list, index
end

function Catalog.Refresh()
    local ok, list, index, why = pcall(scan)
    if ok then
        entries, byID, reason = list, index, why
    else
        entries, byID, reason = {}, {}, unavailable
    end
end

function Catalog.List()
    return entries, reason
end

function Catalog.Get(id)
    local ok, value = pcall(public, id)
    if ok and whole(value, 1) then return byID[value] end
end
