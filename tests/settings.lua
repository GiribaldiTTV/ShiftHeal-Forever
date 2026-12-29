-- Run from the project root with Lua 5.1. Only the offline preview supplies
-- frames, spells and a save target. All gestures below use the actual UI.
local function scene(width, height)
    local host = assert(loadfile("tools/preview_frames.lua"))(width or 1280, height or 800)
    local ns = assert(loadfile("tools/preview_scenes.lua"))("first", "ShiftHeal")
    return host, ns, ns.Settings.window
end

local function contains(text, fragment)
    assert(text:find(fragment, 1, true), text .. " lacks " .. fragment)
end

-- Presets, movement and the practice pager have no public widget handles.
local function button(host, text)
    local found
    for _, obj in ipairs(host.objects) do
        if obj.kind == "Button" and obj:IsVisible() and obj.label and obj.label:GetText() == text then
            assert(not found, "ambiguous button " .. text)
            found = obj
        end
    end
    return assert(found, "missing button " .. text)
end

local function enter(step, value)
    step.edit:EnterText(tostring(value))
    step.edit:fire("OnEnterPressed")
    assert(not step.edit:HasFocus())
end

local function layout()
    local host, ns, s = scene()
    local bars, practice = s.pages.bars, s.pages.practice
    local controls = bars.controls
    s.tabs.bars:Click()
    button(host, "Compact"):Click()
    assert(s.draft.width == 126 and s.draft.height == 33 and s.draft.gap == 2)
    button(host, "Large text"):Click()
    assert(s.draft.textSize == 17 and s.draft.columns == 4)
    s.undo:Click()
    assert(s.draft.width == 126 and s.draft.textSize == 11 and #s.history == 1)
    button(host, "Comfort"):Click()
    assert(ns.Differences(ns.current, s.draft) == 0 and not s.review:IsEnabled())

    for _, key in ipairs({"width", "height", "gap", "columns", "textSize"}) do
        local step, limits = controls[key], ns.limits[key]
        enter(step, 9999)
        assert(s.draft[key] == limits[2] and not step.more:IsEnabled(), key)
        local count = #s.history
        step:fire("OnMouseWheel", 1)
        enter(step, "")
        assert(#s.history == count and step.edit:GetNumber() == limits[2], key)
        step.less:Click()
        assert(s.draft[key] == limits[2] - 1)
        enter(step, 0)
        assert(s.draft[key] == limits[1] and not step.less:IsEnabled(), key)
        step:fire("OnMouseWheel", 1)
        assert(s.draft[key] == limits[1] + 1, key)
    end
    assert(bars.views[2].style == "selected", "changing columns should preview the raid")
    bars.views[1]:Click()
    bars.tabs[2]:Click()
    bars.tones.iris:Click()
    bars.displays.missing:Click()
    controls.showPower:Click()
    controls.showRange:Click()
    assert(s.draft.healthText == "missing" and s.draft.palette == "iris")
    bars.tabs[3]:Click()
    controls.x.more:Click()
    controls.y.less:Click()
    assert(s.draft.x == 61 and s.draft.y == 169)
    s.tabs.practice:Click()
    local rows = practice.rows
    assert(rows[2].value:GetText() == "-660" and not rows[2].mp:IsVisible())
    assert(rows[3].marker:GetText() == "" and rows[4].marker:GetText() == "")
    assert(rows[2].incoming:IsVisible() and rows[3].debuff:IsVisible() and not rows[1].threat:IsVisible())
    s.tabs.bars:Click()
    bars.tabs[4]:Click()
    controls.showIncoming:Click()
    assert(not s.draft.showIncoming and s.draft.showDispel and not s.draft.showThreat)
    controls.showDispel:Click()
    assert(not s.draft.showIncoming and not s.draft.showDispel and not s.draft.showThreat)
    controls.showThreat:Click()
    assert(not s.draft.showIncoming and not s.draft.showDispel and s.draft.showThreat)
    s.tabs.practice:Click()
    assert(not rows[2].incoming:IsVisible() and not rows[3].debuff:IsVisible() and rows[1].threat:IsVisible())
    assert(ns.Differences(ns.Defaults(), ns.current) == 0)

    -- More than two pages of changes. Backtracking must lock Apply again.
    s.review:Click()
    local p = s.prompt
    assert(#p.items == 14 and not p.previous:IsEnabled() and not p.accept:IsEnabled())
    contains(p.items[12], "Incoming heals")
    contains(p.items[13], "Raid debuffs")
    contains(p.items[14], "High threat")
    p.nextPage:Click()
    assert(p.previous:IsEnabled() and p.nextPage:IsEnabled() and not p.accept:IsEnabled())
    p.nextPage:Click()
    assert(not p.nextPage:IsEnabled() and p.accept:IsEnabled())
    p.previous:Click()
    assert(not p.accept:IsEnabled())
    p.nextPage:Click()
    p.accept:Click()
    assert(ns.Differences(ns.current, s.draft) == 0 and not ns.current.enabled)
    assert(not ns.current.showIncoming and not ns.current.showDispel and ns.current.showThreat)
    assert(#s.history == 1 and s.draft.bindings ~= ns.current.bindings)
    s.undo:Click()
    assert(ns.Differences(ns.Defaults(), s.draft) == 0 and ns.current.showThreat)
    s.discard:Click()
    p.cancel:Click()
    assert(not s.draft.showThreat and s.review:IsEnabled())
    s.discard:Click()
    p.accept:Click()
    assert(s.draft.showThreat and #s.history == 0 and not s.undo:IsEnabled())
end

local function spellbook()
    local host, ns, s = scene()
    local c, p = s.pages.clicks, s.prompt
    assert(not c.back:IsEnabled() and c.more:IsEnabled())
    c.more:Click()
    assert(c.spells[1].id == 910007 and c.spells[4].id == 910010 and not c.more:IsEnabled())
    assert(not c.spells[5]:IsVisible() and not c.spells[5].id)
    c.spells[1]:GetParent():fire("OnMouseWheel", 1)
    assert(c.spells[1].id == 910001)
    c.more:Click()
    c.search:EnterText("  DAWNlight (Rank  ")
    assert(c.spells[1].id == 910002 and c.spells[2].id == 910003 and not c.spells[3]:IsVisible())
    assert(not c.more:IsEnabled() and not c.back:IsEnabled())
    c.search:EnterText("[")
    assert(not c.spells[1]:IsVisible() and not c.spells[1].id)
    c.search:fire("OnEscapePressed")
    assert(not c.search:HasFocus() and c.spells[1].id == 910001)
    c.spells[2]:Click()
    assert(s.draft.bindings["1"] == 910002 and not c.search:HasFocus())

    -- Lose the new rank after the replacement question opens. The old
    -- rank must survive both disappearance and a changed display identity.
    local book = ns.Catalog.List()
    c.spells[3]:Click()
    assert(p:IsVisible())
    local rank = table.remove(book, 3)
    p.accept:Click()
    assert(s.draft.bindings["1"] == 910002 and #s.history == 1)
    contains(s.note:GetText(), "changed")
    table.insert(book, 3, rank)
    c.spells[3]:Click()
    local label = rank.label
    rank.label = "Different spell"
    p.accept:Click()
    assert(s.draft.bindings["1"] == 910002 and #s.history == 1)
    rank.label = label
    c.spells[3]:Click()
    p.accept:Click()
    assert(s.draft.bindings["1"] == rank.id)
    s.live:Click()
    s.review:Click()
    contains(p.items[1], label)
    table.remove(book, 3)
    p.accept:Click()
    assert(not ns.current.enabled and not ns.current.bindings["1"] and s.draft.bindings["1"] == rank.id)
    contains(c.rows[1].action:GetText(), "Unavailable #910003")
    s.review:Click()
    assert(not p:IsShown())
    contains(s.note:GetText(), "available spell")
    table.insert(book, 3, rank)
    ns.Settings.Refresh()
    assert(c.rows[1].action:GetText() == label)

    -- Seven plain and modified assignments cross both pagination boundaries.
    for i = 2, 7 do
        c.mods[math.ceil(i / 3)]:Click()
        c.rows[(i - 1) % 3 + 1]:Click()
        c.spells[1]:Click()
    end
    s.tabs.practice:Click()
    local practice = s.pages.practice
    assert(practice.choices[1].key == "1" and not button(host, "<"):IsEnabled())
    button(host, ">"):Click()
    assert(practice.choices[1].key == "shift-3" and practice.choices[2].key == "ctrl-1")
    assert(not practice.choices[3]:IsVisible() and not button(host, ">"):IsEnabled())
    practice.choices[2]:Click()
    contains(practice.outcome:GetText(), "Amber Shield")
    button(host, "<"):Click()
    practice.choices[1]:Click()
    contains(practice.outcome:GetText(), label)
    s.review:Click()
    assert(#p.items == 8 and not p.accept:IsEnabled())
    p.nextPage:Click()
    p.accept:Click()
    assert(ns.current.enabled and ns.current.bindings["1"] == rank.id)
end

local function movement()
    local host, ns, s = scene()
    local bars = s.pages.bars
    s.tabs.bars:Click()
    bars.tabs[3]:Click()
    enter(bars.controls.x, 9999)
    enter(bars.controls.y, 9999)
    local move = button(host, "Move a sample on screen")
    move:Click()
    local ghost, menu = s.sample, s.moveMenu
    assert(ghost:IsVisible() and menu:IsVisible() and not s:IsShown())
    assert(ghost:GetWidth() == 164 and ghost:GetHeight() == 236)
    assert(ghost:GetRight() == UIParent:GetWidth() and ghost:GetBottom() == 0)
    -- The preview host has no physical cursor. Move the frame between the
    -- real drag handlers and observe whether moving was started and stopped.
    local moving
    function ghost:StartMoving() moving = true end
    function ghost:StopMovingOrSizing() moving = false end
    local function drag()
        ghost:fire("OnDragStart")
        assert(moving)
        ghost:ClearAllPoints()
        ghost:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 105.4, -96.7)
        ghost:fire("OnDragStop")
        assert(not moving)
    end
    drag()
    menu.cancel:Click()
    assert(s:IsVisible() and not menu:IsShown() and not ghost:IsShown())
    assert(s.draft.x == 4096 and s.draft.y == 4096 and #s.history == 2)
    bars.views[2]:Click()
    move:Click()
    assert(ghost:GetWidth() == 836 and ghost:GetHeight() == 380)
    drag()
    menu.use:Click()
    assert(s.draft.x == 105 and s.draft.y == 97 and #s.history == 3)
    assert(ns.current.x == 60 and ns.current.y == 170)
    move:Click()
    ghost:fire("OnDragStart")
    assert(moving)
    host.combat = true
    ns.Settings.Pause()
    assert(not moving and not ghost:IsShown() and not menu:IsShown() and not s:IsShown())
    assert(not ns.Settings.Open("bars"))
    host.combat = false
    assert(ns.Settings.Open("bars") and not menu:IsShown())
    assert(s.draft.x == 105 and s.draft.y == 97 and #s.history == 3)
    s.undo:Click()
    assert(s.draft.x == 4096 and s.draft.y == 4096)
end

local function smallScreen()
    local host, ns, s = scene(720, 480)
    assert(s:GetScale() < 1)
    local bars = s.pages.bars
    s.tabs.bars:Click()
    enter(bars.controls.columns, 2)
    enter(bars.controls.height, 70)
    bars.tabs[3]:Click()
    button(host, "Move a sample on screen"):Click()
    local x, y, w, h = s.sample:rect()
    assert(x >= 0 and y >= 0 and x + w <= 720.01 and y + h <= 480.01)
    -- At two columns the unscaled raid grid would be 332 by 1476.
    assert(math.abs(h - 480) < .01 and math.abs(w / h - 332 / 1476) < .001)
    assert(ns.Settings.Open("clicks"))
    assert(not s.sample:IsShown() and not s.moveMenu:IsShown())
    assert(s.draft.x == ns.current.x and s.draft.y == ns.current.y)
end

local function validation()
    local host, ns, s = scene()
    local bars, p = s.pages.bars, s.prompt
    s.live:Click()
    s.review:Click()
    assert(not p:IsShown() and not ns.current.enabled)
    contains(s.note:GetText(), "at least one spell")
    s.pages.clicks.spells[1]:Click()
    s.tabs.bars:Click()
    bars.tabs[3]:Click()
    for _, field in ipairs({"showSolo", "showParty", "showRaid"}) do bars.controls[field]:Click() end
    s.review:Click()
    assert(not p:IsShown())
    contains(s.note:GetText(), "group size")
    bars.controls.showParty:Click()
    s.review:Click()
    assert(p:IsVisible())
    ns.current.width = 167 -- a concurrent change while the prompt is open
    p.accept:Click()
    assert(ns.current.width == 167 and not ns.current.enabled and s.draft.enabled)
    contains(s.note:GetText(), "Review again")
    local commit = ns.Commit
    ns.Commit = function() return false, "Synthetic apply failure" end
    s.review:Click()
    p.accept:Click()
    assert(not ns.current.enabled and s.draft.enabled and s.note:GetText() == "Synthetic apply failure")
    ns.Commit = commit
    s.review:Click()
    host.combat = true
    p.accept:Click()
    assert(not ns.current.enabled and s.draft.enabled)
    host.combat = false
    s.review:Click()
    p.accept:Click()
    assert(ns.current.enabled and ns.current.showParty and not ns.current.showSolo and not ns.current.showRaid)
    bars.tabs[1]:Click()
    for i = 1, 35 do bars.controls.width.more:Click() end
    assert(#s.history == 30)
    for i = 1, 30 do s.undo:Click() end
    assert(s.draft.width == ns.current.width + 5 and not s.undo:IsEnabled())
    s.close:Click()
    assert(ns.Settings.Open("bars") and s.draft.width == ns.current.width + 5)
    s.discard:Click()
    p.accept:Click()
    assert(not s.review:IsEnabled() and not s.discard:IsEnabled() and ns.Differences(ns.current, s.draft) == 0)
end

layout()
spellbook()
movement()
smallScreen()
validation()
print("PASS settings: layout, signals, pagination, ranks, movement, combat, history and validation")
