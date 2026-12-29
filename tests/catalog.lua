-- Synthetic player spellbooks only. Run with stock Lua 5.1 from the project root.
local function loadCatalog(api)
    local ns = {}
    local chunk = assert(loadfile((os.getenv("SHIFT_SOURCE") or "src/ShiftHeal") .. "/Catalog.lua"))
    setfenv(chunk, setmetatable({}, {
        __index = function(_, key)
            if api[key] ~= nil then return api[key] end
            return _G[key]
        end,
        __newindex = function(_, key) error("Global write: " .. key) end,
    }))
    chunk("TestOnly", ns)
    local list, why = ns.Catalog.List()
    assert(#list == 0 and why and not ns.Catalog.Get(1))
    return ns.Catalog
end

local function check(catalog, ...)
    catalog.Refresh()
    local list, why = catalog.List()
    local ids = { ... }
    assert(#ids == #list, ("Expected %d spells, got %d (%s)"):format(#ids, #list, why or ""))
    if #list == 0 then
        assert(type(why) == "string" and #why > 0)
    else
        assert(why == nil)
    end
    local labels = {}
    for i, id in ipairs(ids) do
        local entry = list[i]
        assert(entry.id == id and catalog.Get(id) == entry, "Wrong spell at position " .. i)
        assert(not labels[entry.label], "Duplicate label")
        labels[entry.label] = true
    end
end

local secret, inaccessible = {}, {}
local function modern(rows, lines)
    local book, spells = {}, {}
    local bank, spellType = 0, 17
    local api = {
        C_SpellBook = book, C_Spell = spells,
        Enum = { SpellBookSpellBank = { Player = bank }, SpellBookItemType = { Spell = spellType } },
        issecretvalue = function(value) return value == secret end,
        canaccessvalue = function(value) return value ~= inaccessible end,
    }
    local reads = 0
    function book.GetNumSpellBookSkillLines()
        reads = reads + 1
        return lines and #lines or 1
    end
    function book.GetSpellBookSkillLineInfo(tab)
        if lines then return lines[tab] end
        return { itemIndexOffset = 0, numSpellBookItems = #rows, isGuild = false, shouldHide = false }
    end
    function book.GetSpellBookItemInfo(slot, which)
        assert(which == bank)
        if rows[slot].fault then error("Unreadable slot") end
        return rows[slot]
    end
    function book.IsSpellKnown(id, which)
        assert(which == bank and type(id) == "number")
        return id ~= 101
    end
    function book.IsSpellBookItemHelpful(slot, which)
        assert(which == bank)
        return rows[slot].helpful
    end
    function book.GetSpellBookItemTradeSkillLink(slot, which)
        assert(which == bank)
        return rows[slot].trade
    end
    function spells.IsSpellDisabled(id) return id == 102 end
    local catalog = loadCatalog(api)
    assert(reads == 0, "The catalog should wait for initialization")
    return catalog, api
end

local function spell(id, name, rank)
    return {
        itemType = 17, name = name, spellID = id, actionID = id, subName = rank or "",
        iconID = 808, isPassive = false, isOffSpec = false, helpful = true,
    }
end

do
    -- IDs are the saved identity. Different ranks stay selectable individually.
    local rows = {
        spell(20, "Élan", "Rang 2"), spell(10, "Élan", "Rang 1"),
        spell(30, "Abri"), spell(35, "Abri"), spell(30, "Abri"),
        spell(60, "光", "等级 1"), spell(71, "Voile"), spell(71, "Tissu"), spell(71, "Voile"),
    }
    rows[1].actionID = 19
    rows[3].iconID = "old texture path"
    local catalog = modern(rows)
    check(catalog, 30, 35, 10, 20, 60)
    assert(catalog.Get(20).rank == "Rang 2" and catalog.Get(20).label == "Élan (Rang 2)")
    assert(catalog.Get(60).label == "光 (等级 1)" and catalog.Get(60).icon == 808)
    assert(not catalog.Get(30).rank and not catalog.Get(30).icon)
    assert(catalog.Get(30).label:find("30") and catalog.Get(35).label:find("35"))
    assert(not catalog.Get(19) and not catalog.Get(71) and not catalog.Get("20"))
    assert(not catalog.Get(secret) and not catalog.Get(inaccessible) and not catalog.Get(0/0))
    rows[1].spellID = 101
    check(catalog, 30, 35, 10, 60)
    assert(not catalog.Get(20) and not catalog.Get(19), "Never reuse another rank or the base action")
end

do
    local rows = {}
    for i = 1, 17 do rows[i] = spell(100 + i, "Test " .. i) end
    -- 101 unknown, 102 disabled, 103 passive, 104 off-spec, 105 harmful.
    rows[3].isPassive, rows[4].isOffSpec, rows[5].helpful = true, true, false
    rows[6].trade = "trade"
    rows[7].itemType, rows[8].itemType, rows[9].itemType = 4, 9, "SPELL"
    rows[10].spellID, rows[11].spellID, rows[12].spellID = nil, 0, 3.5
    rows[13].name = "|Hunsafe"
    local lines = {
        { itemIndexOffset = 0, numSpellBookItems = 1, isGuild = true },
        { itemIndexOffset = 0, numSpellBookItems = 14, offSpecID = 0 },
        { itemIndexOffset = 14, numSpellBookItems = 1, shouldHide = true },
        { itemIndexOffset = 15, numSpellBookItems = 1, offSpecID = 6 },
        { itemIndexOffset = 16, numSpellBookItems = 1, isGuild = true },
    }
    local catalog = modern(rows, lines)
    check(catalog, 114)
    lines[2].offSpecID = secret
    check(catalog)
    assert(not catalog.Get(114))
end

do
    local rows = { spell(11, "Mend"), spell(22, "Shelter") }
    local catalog, api = modern(rows)
    local book, spells = api.C_SpellBook, api.C_Spell
    local fallback = 0
    function spells.IsSpellHelpful(id) fallback = fallback + 1; return id == 11 end
    local legacyReads = 0
    function api.GetNumSpellTabs() legacyReads = legacyReads + 1; return 0 end
    api.GetSpellTabInfo, api.GetSpellBookItemInfo, api.GetSpellBookItemName = error, error, error
    check(catalog, 11, 22)
    for _, field in ipairs({ "spellID", "itemType", "name", "subName", "iconID", "isPassive", "isOffSpec", "trade", "helpful" }) do
        local old = rows[1][field]
        rows[1][field] = secret
        check(catalog, 22)
        assert(not catalog.Get(11))
        rows[1][field] = old
    end
    rows[1].name, rows[2].fault = inaccessible, true
    check(catalog)
    rows[1].name, rows[2].fault, rows[2].helpful = "", false, nil
    check(catalog)
    assert(fallback == 0 and legacyReads == 0)
    rows[1] = spell(11, "Mend")
    rows[1].isOffSpec, rows[1].isPassive, rows[1].name = nil, nil, nil
    function book.IsSpellBookItemOffSpec() return false end
    function book.GetSpellBookItemName() return "Mend", "Rank 4" end
    function spells.IsSpellPassive(id) return id ~= 11 end
    book.IsSpellBookItemHelpful = nil
    check(catalog, 11)
    assert(catalog.Get(11).label == "Mend (Rank 4)" and fallback > 0)
    spells.IsSpellHelpful = nil
    check(catalog)
    assert(not catalog.Get(11))
    book.GetNumSpellBookSkillLines = function() error("Unloaded book") end
    check(catalog)
    book.GetNumSpellBookSkillLines = function() return secret end
    check(catalog)
    assert(legacyReads == 0)
end

do
    local rows = { spell(4, "Arc"), spell(5, "Arc"), spell(6, "Arc [4]") }
    local catalog, api = modern(rows)
    check(catalog, 4, 5, 6)
    local book, spells = api.C_SpellBook, api.C_Spell
    book.GetSpellBookItemTradeSkillLink = nil
    check(catalog)
    function spells.GetSpellTradeSkillLink(id)
        if id == 4 then return "trade" end
        if id == 5 then return secret end
    end
    check(catalog, 6)
    local fallback = 0
    function api.IsPlayerSpell() fallback = fallback + 1; return true end
    function book.IsSpellKnown() return secret end
    check(catalog)
    assert(fallback == 0)
    book.IsSpellKnown = nil
    check(catalog, 6)
    rows[3].isPassive = nil
    check(catalog)
    function book.IsSpellBookItemPassive() return false end
    check(catalog, 6)
    rows[3].isOffSpec = nil
    check(catalog)
    function book.IsSpellBookItemOffSpec() return false end
    check(catalog, 6)
end

do
    local api = { BOOKTYPE_SPELL = "player-only", C_SpellBook = {} }
    function api.GetNumSpellTabs() return 4 end
    function api.GetSpellTabInfo(tab)
        if tab == 1 then return "Abilities", nil, 2, 8, false, 0 end
        if tab == 2 then return "Guild", nil, 10, 1, true end
        if tab == 3 then return "Other spec", nil, 11, 1, false, 4 end
        return "Bad data", nil, -1, math.huge
    end
    function api.GetProfessions() return nil, 8, nil end
    function api.GetProfessionInfo(index)
        assert(index == 8)
        return "Trade skill", nil, 1, 1, 1, 8
    end
    local visited = {}
    function api.GetSpellBookItemInfo(slot, which)
        assert(which == "player-only")
        visited[slot] = true
        if slot == 3 then return "PET_ACTION", 33 end
        if slot == 4 then return "FUTURESPELL", 34 end
        if slot == 5 then return "FLYOUT", 35 end
        return "SPELL", 30 + slot
    end
    function api.IsSpellKnown(id, pet) assert(pet == false); return id ~= 36 end
    function api.IsPassiveSpell(slot, bank) assert(bank == "player-only"); return slot == 7 and 1 or 0 end
    function api.IsHelpfulSpell(slot, bank) assert(bank == "player-only"); return slot == 8 and 0 or 1 end
    function api.GetSpellBookItemName(slot) return "Luce", "Grado " .. slot end
    function api.GetSpellBookItemTexture(slot) return 500 + slot end
    local catalog = loadCatalog(api)
    check(catalog, 40)
    assert(not visited[1] and not visited[9] and not visited[11] and not visited[12])
    assert(catalog.Get(40).label == "Luce (Grado 10)" and catalog.Get(40).icon == 510)
    api.IsSpellKnown = nil
    check(catalog)
    function api.IsPlayerSpell(id) return id == 40 end
    check(catalog, 40)
    local professionInfo = api.GetProfessionInfo
    api.GetProfessionInfo = function() return "Unknown" end
    check(catalog)
    api.GetProfessionInfo = professionInfo
    api.IsHelpfulSpell = nil
    check(catalog)
end

check(loadCatalog({}))
local empty = modern({})
check(empty)
print("catalog: passed")
