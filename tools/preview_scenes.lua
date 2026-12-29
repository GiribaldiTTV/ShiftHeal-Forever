-- Synthetic state for screenshots. These are not labels, IDs or icons obtained
-- from a client. Include two ranks so rank ambiguity stays visible in the UI.
local page, addonID = ...
local source = os.getenv("SHIFT_SOURCE")
if source == "" then source = nil end
addonID = assert(addonID or os.getenv("ADDON_ID") or source and source:match("([^\\/]+)[\\/]*$"),
    "pass the addon ID or set ADDON_ID")
assert(addonID:match("^[A-Za-z][A-Za-z_0-9]*$"), "invalid source ID")
source = source or ("src/" .. addonID)
local ns = {}
local spells = {
    {id = 910001, name = "Amber Shield", label = "Amber Shield", icon = 1},
    {id = 910002, name = "Dawnlight", label = "Dawnlight (Rank 1)", rank = "Rank 1", icon = 2,
        line = 1, lowRank = true},
    {id = 910003, name = "Dawnlight", label = "Dawnlight (Rank 2)", rank = "Rank 2", icon = 2,
        line = 1, lowRank = false},
    {id = 910004, name = "Gentle Rain", label = "Gentle Rain", icon = 3},
    {id = 910005, name = "Heartleaf", label = "Heartleaf", icon = 4},
    {id = 910006, name = "Moonlit Spring", label = "Moonlit Spring", icon = 5},
    {id = 910007, name = "Quiet Bloom", label = "Quiet Bloom", icon = 6},
    {id = 910008, name = "Skyward", label = "Skyward", icon = 7},
    {id = 910009, name = "Sunbeam", label = "Sunbeam", icon = 8},
    {id = 910010, name = "Winter's Grace", label = "Winter's Grace", icon = 9},
}
ns.Catalog = {
    List = function() return spells end,
    Get = function(id)
        for _, entry in ipairs(spells) do
            if entry.id == id then return entry end
        end
    end,
}
function ns.Commit(draft)
    local checked, reason = ns.CheckDraft(draft)
    if not checked then return false, reason end
    ns.current = ns.Copy(checked)
    return true
end
local function loadPart(part)
    local module = assert(loadfile(source .. "/" .. part .. ".lua"))
    module(addonID, ns)
end
loadPart("Core")
loadPart("Cleanse")
loadPart("Auras")
ns.current = ns.Defaults()
if page=="cleanse" or page=="auras" or page=="practice" then
    spells[#spells+1]={id=988,name="Dispel Magic",label="Dispel Magic (Rank 2)",icon=10}
    spells[#spells+1]={id=552,name="Abolish Disease",label="Abolish Disease",icon=11}
end
local sideButtons = page == "mouse" or page == "review"
local higherRank
if page == "ranks" then
    ns.current.bindings = {["4"] = 910002, ["5"] = 910002}
    higherRank = table.remove(spells, 3)
    spells[2].lowRank = false
    ns.runtime = {ready = true}
elseif page ~= "first" and not sideButtons then
    ns.current.bindings = {["1"] = 910003, ["2"] = 910001, ["shift-1"] = 910007}
    if page=="auras" or page=="practice" then
        ns.current.bindings["ctrl-1"],ns.current.bindings["ctrl-2"]=988,552
    end
end
loadPart("Widgets")
loadPart("Practice")
loadPart("Clicks")
loadPart("Layout")
loadPart("Tracking")
loadPart("DispelPanel")
loadPart("Settings")
loadPart("Ranks")
local original = ns.Copy(ns.current)
local target = (sideButtons or page == "ranks" or page == "first") and "clicks" or page
if page == "first" then ns.Settings.Open() else ns.Settings.Open(target) end
local window = assert(ns.Settings.window, "settings window was not created")
assert(window:IsVisible(), "settings window is hidden")
assert(window.page == target, "unexpected settings page")
assert(ns.Differences(original, ns.current) == 0, "opening settings changed saved settings")
assert(window.draft ~= ns.current and window.draft.bindings ~= ns.current.bindings,
    "draft must not share the saved bindings table")
local x, y, width, height = window:rect()
assert(width > 0 and height > 0 and x >= 0 and y >= 0 and
       x + width <= UIParent:GetWidth() + .01 and y + height <= UIParent:GetHeight() + .01,
       "settings window extends beyond UIParent")

if sideButtons then
    local pane = window.pages.clicks
    for index, key in ipairs({"4", "5"}) do
        pane.capture:Click("Button" .. key)
        assert(pane.selected == key, "side button did not select its assignment")
        local choice = pane.spells[index + 1]
        assert(choice.id == 910001 + index, "unexpected synthetic rank")
        choice:Click("LeftButton")
        assert(window.draft.bindings[key] == choice.id, "side button assignment was not staged")
    end
    for _, button in ipairs({4, 5}) do
        local cell = pane.rows[button]
        local spell = ns.Catalog.Get(window.draft.bindings[tostring(button)])
        assert(cell:IsVisible() and cell.action:GetText() == spell.label,
            "both side button assignments must be visible together")
    end
    if page == "review" then
        window.live:Click("LeftButton")
        assert(window.draft.enabled and window.review:IsEnabled(), "draft did not enable live bars")
        window.review:Click("LeftButton")
        local prompt = window.prompt
        assert(prompt:IsVisible() and #prompt.items == 3, "expected two assignments and one toggle")
        for index, key in ipairs({"4", "5"}) do
            local item = prompt.items[index]
            assert(item:find(ns.keys[key].label, 1, true) and
                item:find(ns.Catalog.Get(window.draft.bindings[key]).label, 1, true),
                "review is missing a side button or exact rank")
        end
        assert(prompt.items[3]:find("Live bars", 1, true), "review is missing the enable toggle")
    end
    local edits, bindings = ns.Differences(original, window.draft)
    assert(edits == (page == "review" and 3 or 2) and bindings == 2)
elseif page == "ranks" then
    -- The higher rank is initially unavailable. Show only an offer produced by
    -- the real rank checker after the synthetic spellbook changes.
    window.close:Click("LeftButton")
    assert(not window:IsVisible(), "the rank offer should appear by itself")
    ns.Ranks.Refresh()
    assert(not ns.Ranks.window, "rank notice appeared before a new rank was learned")
    spells[2].lowRank = true
    table.insert(spells, 3, higherRank)
    ns.Ranks.Learned(higherRank.id, false)
    ns.Ranks.Refresh()
    local offer = assert(ns.Ranks.shown, "missing rank suggestion")
    assert(ns.Ranks.window:IsVisible() and offer.count == 2 and #offer.rows == 1,
        "expected one grouped suggestion for both buttons")
    local row = offer.rows[1]
    assert(row.from.id == 910002 and row.to.id == 910003 and #row.inputs == 2)
    for index, key in ipairs({"4", "5"}) do
        assert(row.inputs[index] == ns.keys[key].label and offer.changes[key] == 910003)
    end
    assert(ns.Differences(original, window.draft) == 0, "rank suggestion modified the draft")
end
assert(ns.Differences(original, ns.current) == 0, "viewing a scene changed saved settings")
return ns
