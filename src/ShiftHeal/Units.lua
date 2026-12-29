local _, ns = ...
local Units = {}
ns.Units = Units

local panel, applied
local combinations = { "ctrl-shift-", "alt-ctrl-", "alt-shift-", "alt-ctrl-shift-" }
local gestures = {}
for _, gesture in ipairs(ns.gestures) do
    local prefix, n = gesture.key:match("^(.-)(%d)$")
    gestures[gesture.key] = {
        help = prefix .. "helpbutton" .. n,
        alias = "aid" .. n,
        kind = prefix .. "type-aid" .. n,
        spell = prefix .. "spell-aid" .. n,
    }
end

local function assign(button, key, value)
    if button:GetAttribute(key) ~= value then button:SetAttribute(key, value) end
end

-- There is no ordinary click type. Only the client's assistable-unit branch
-- can translate a hardware click to a virtual button with a spell action.
-- Empty strings explicitly suppress an unbound or unsupported modifier.
local function bind(button, bindings)
    for key, gesture in pairs(gestures) do
        local id = bindings and bindings[key]
        assign(button, gesture.spell, id)
        assign(button, gesture.kind, id and "spell" or nil)
        assign(button, gesture.help, id and gesture.alias or "")
    end
end

local function addUnit(group, unit, fallback)
    local button = CreateFrame("Button", nil, group.frame, "SecureActionButtonTemplate")
    button:Hide()
    button:SetAttribute("unit", unit)
    button:SetAttribute("useOnKeyDown", false)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp", "MiddleButtonUp", "Button4Up", "Button5Up")
    for _, prefix in ipairs(combinations) do
        for n = 1, 5 do button:SetAttribute(prefix .. "helpbutton" .. n, "") end
    end
    local row = { button = button, unit = unit, fallback = fallback }
    ns.Vitals.Create(row)
    group.rows[#group.rows + 1] = row
end

local function newGroup(root)
    local frame = CreateFrame("Frame", nil, root, "SecureHandlerStateTemplate")
    frame:Hide()
    return { frame = frame, rows = {} }
end

local function createPanel()
    local root = CreateFrame("Frame", nil, UIParent)
    root:Hide()
    root:SetPoint("TOPLEFT", UIParent, "TOPLEFT")
    root:SetSize(1, 1)
    root:SetScript("OnEvent", function() Units.Refresh() end)
    local party, raid = newGroup(root), newGroup(root)
    addUnit(party, "player", "You")
    for i = 1, 4 do addUnit(party, "party" .. i, "Party " .. i) end
    for i = 1, 40 do addUnit(raid, "raid" .. i, "Raid " .. i) end
    return { root = root, party = party, raid = raid }
end

local function position(group, cfg, columns, count)
    local dx, dy = cfg.width + cfg.gap, cfg.height + cfg.gap
    local width = columns * dx - cfg.gap
    local height = math.ceil(count / columns) * dy - cfg.gap
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    assert(sw > 0 and sh > 0)
    local scale = math.min(1, sw / width, sh / height)
    local x = math.max(0, math.min(cfg.x / scale, sw / scale - width))
    local y = math.max(0, math.min(cfg.y / scale, sh / scale - height))
    local frame = group.frame
    frame:ClearAllPoints()
    frame:SetScale(scale)
    frame:SetSize(width, height)
    frame:SetPoint("TOPLEFT", panel.root, "TOPLEFT", x, -y)
    for index, row in ipairs(group.rows) do
        local i = index - 1
        row.button:ClearAllPoints()
        row.button:SetSize(cfg.width, cfg.height)
        row.button:SetPoint("TOPLEFT", frame, "TOPLEFT", (i % columns) * dx, -math.floor(i / columns) * dy)
    end
end

-- Two native drivers select the group. Native watches handle the existence
-- of individual tokens, even if membership changes during combat.
local function configureGroup(group, cfg, condition, columns, count)
    if group.registered then
        UnregisterStateDriver(group.frame, "visibility")
        group.registered = nil
    end
    group.frame:Hide()
    if condition then position(group, cfg, columns, count) end
    for index, row in ipairs(group.rows) do
        local active = condition and index <= count
        if row.watched and not active then
            UnregisterUnitWatch(row.button)
            row.watched = nil
            row.button:Hide()
        end
        bind(row.button, active and cfg.bindings or nil)
        ns.Vitals.Configure(row, active and cfg or nil)
        if active and not row.watched then
            RegisterUnitWatch(row.button)
            row.watched = true
        end
    end
    if condition then
        group.registered = true
        RegisterStateDriver(group.frame, "visibility", condition)
    end
end

local function install(cfg)
    if not panel then
        if not cfg.enabled then return end
        panel = createPanel()
    end
    panel.root:Hide()
    panel.root:UnregisterAllEvents()
    local party, raid
    if cfg.enabled then
        if cfg.showParty or cfg.showSolo then
            party = "[group:raid] hide; [group:party] " .. (cfg.showParty and "show" or "hide")
                    .. "; " .. (cfg.showSolo and "show" or "hide")
        end
        if cfg.showRaid then raid = "[group:raid] show; hide" end
    end
    configureGroup(panel.party, cfg, party, 1, cfg.showParty and 5 or 1)
    configureGroup(panel.raid, cfg, raid, cfg.columns, 40)
    if party or raid then
        for _, event in ipairs({"PLAYER_ENTERING_WORLD","GROUP_ROSTER_UPDATE","PLAYER_REGEN_DISABLED",
                "PLAYER_REGEN_ENABLED","PLAYER_ALIVE","PLAYER_UNGHOST","PLAYER_DEAD"}) do
            assert(panel.root:RegisterEvent(event) ~= false, event)
        end
        panel.root:Show()
    end
end

function Units.Refresh()
    if not panel or not panel.root:IsVisible() then return end
    for _, row in ipairs(panel.party.rows) do ns.Vitals.Refresh(row) end
    for _, row in ipairs(panel.raid.rows) do ns.Vitals.Refresh(row) end
end

-- This describes the installed plan even when the current group is hidden.
function Units.Active()
    return applied ~= nil and applied.enabled and (applied.showSolo or applied.showParty or applied.showRaid)
end

function Units.Apply(cfg, allowRollback)
    local nextConfig, reason = ns.Validate(cfg)
    if not nextConfig then return false, reason end
    if not nextConfig.enabled and not panel then return true end
    if not InCombatLockdown or InCombatLockdown() then
        return false, "You can change your live bars after combat."
    end
    if pcall(install, nextConfig) then
        applied = nextConfig
        return true
    end
    -- A failed write must not expose a partially rebound set of buttons.
    -- Reinstall the entire last good snapshot while the root stays hidden.
    if allowRollback ~= false and applied and applied.enabled and pcall(install, applied) then
        return false, "I couldn’t update the bars. Your previous settings are still active."
    end
    if panel then
        panel.root:Hide()
        pcall(install, { enabled = false })
    end
    applied = nil
    return false, "I couldn’t set up the live bars, so I turned them off."
end
