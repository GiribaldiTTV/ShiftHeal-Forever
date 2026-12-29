-- Run alone to test the model, or via tools/preview_ui.py for a page capture.
-- Never loaded by the addon. Each page runs in its own Lua 5.1 process.
local page, w, h, addonID = ...
local width, height = tonumber(w) or 1280, tonumber(h) or 800
local host = assert(loadfile("tools/preview_frames.lua"))(width, height)

local function exercise(sourceID)
    local function check(frame, left, top, expectedWidth, expectedHeight)
        local x, y, fw, fh = frame:rect()
        assert(x == left and y == top and fw == expectedWidth and fh == expectedHeight,
            ("wrong rectangle %.2f %.2f %.2f %.2f"):format(x, y, fw, fh))
    end
    local window = CreateFrame("Frame", nil, UIParent)
    window:SetSize(940, 612)
    window:SetPoint("CENTER")
    check(window, 170, 94, 940, 612)
    local line = window:CreateTexture(nil, "BORDER")
    line:SetPoint("TOPLEFT", window, "TOPLEFT", 10, -8)
    line:SetPoint("TOPRIGHT", window, "TOPRIGHT", -10, -8)
    line:SetHeight(2)
    check(line, 180, 102, 920, 2)
    local button = CreateFrame("Button", nil, window)
    button:SetSize(42, 32)
    button:SetPoint("BOTTOMRIGHT", -24, 10)
    check(button, 1044, 664, 42, 32)
    local label = button:CreateFontString()
    label:SetAllPoints()
    check(label, 1044, 664, 42, 32)
    assert(label:IsVisible())
    window:Hide()
    assert(not label:IsVisible() and label:IsShown())
    window:Show()
    window:SetScale(.5)
    check(window, 405, 247, 470, 306)
    check(line, 410, 251, 460, 1)
    check(label, 842, 532, 21, 16)
    button:SetScript("OnClick", function(_, click) label:SetText(click) end)
    button:Click()
    assert(label:GetText() == "LeftButton")
    local edit = CreateFrame("EditBox", nil, button)
    local edits = 0
    edit:SetScript("OnTextChanged", function(_, input) assert(not input) edits = edits + 1 end)
    edit:SetText("A")
    edit:SetText("A")
    assert(edits == 1)
    assert(not pcall(CreateFrame, "Button", nil, window, "SecureActionButtonTemplate"))
    if not sourceID then
        print("preview_host: anchor, resize, visibility, input and isolation checks passed")
        return
    end
    assert(sourceID:match("^[A-Za-z][A-Za-z_0-9]*$"), "invalid source ID")
    local ns = {}
    local source = os.getenv("SHIFT_SOURCE")
    if not source or source == "" then source = "src/" .. sourceID end
    for _, file in ipairs({"Core", "Widgets"}) do
        assert(loadfile(source .. "/" .. file .. ".lua"))(sourceID, ns)
    end
    local key, number
    local step = ns.Widgets.Step(window, 30, 50, 308, "Width", "width", function(k, v)
        key, number = k, v
    end)
    step:SetNumberValue(164)
    step.more:Click()
    assert(key == "width" and number == 165)
    step.edit:SetFocus()
    step.edit:SetText("4000")
    step.edit:fire("OnEnterPressed")
    assert(number == ns.limits.width[2])
    step.edit:SetFocus()
    window:Hide()
    assert(not step.edit:HasFocus())
    print("preview_host: anchor, resize, visibility, input, widget and isolation checks passed")
end
if not page then return exercise(os.getenv("ADDON_ID")) end
if page == "--widgets" then return exercise(assert(w, "specify the source ID")) end
local layoutTab = ({readouts = 2, position = 3, signals = 4})[page]
local entryPage = layoutTab and "bars" or page == "replace" and "clicks" or page
if page=="cleansekey" or page=="priority" then entryPage="cleanse" end
assert(({first=true, clicks=true, bars=true, practice=true, status=true, mouse=true, ranks=true,
    review=true,cleanse=true,auras=true})[entryPage], "unknown preview page")
local ns = assert(loadfile("tools/preview_scenes.lua"))(entryPage, addonID)
if entryPage=="cleanse" then
    local window=ns.Settings.window
    local pane=window.pages.cleanse
    pane.setup:Click()
    if page=="cleansekey" then
        pane.cards[1]:Click()
        pane.editor.mods[2]:Click()
        pane.editor.buttons[5]:Click()
        assert(pane.editor.save:IsEnabled())
    elseif page=="priority" then
        pane.priority[3].up:Click()
        pane.priority[2].up:Click()
        assert(window.draft.dispelOrder=="DMCPO")
    end
    assert(window.draft.bindings["ctrl-1"]==988 and window.draft.bindings["ctrl-2"]==552)
    assert(not ns.current.bindings["ctrl-1"] and ns.current.dispelOrder=="MCDPO")
elseif page == "replace" then
    local window = ns.Settings.window
    local original = ns.Copy(ns.current)
    local firstSpell = window.pages.clicks.spells[1]
    assert(firstSpell.id and firstSpell.id ~= original.bindings["1"], "expected a different spell")
    firstSpell:Click("LeftButton")
    assert(window.prompt:IsVisible(), "replacement must display a confirmation")
    assert(ns.Differences(original, window.draft) == 0, "replacement landed without confirmation")
    assert(ns.Differences(original, ns.current) == 0, "replacement changed saved settings")
elseif layoutTab then
    local pane = ns.Settings.window.pages.bars
    assert(pane:IsVisible(), "layout tabs are hidden")
    local original = ns.Copy(ns.current)
    pane.tabs[layoutTab]:Click()
    if page == "readouts" then pane.views[2]:Click() end
    if page == "signals" then
        -- Preview all three signals through the exposed setting controls.
        for _, key in ipairs({"showIncoming", "showDispel", "showThreat"}) do
            local control = pane.controls[key]
            assert(control:IsVisible(), "a signal control is missing")
            if not ns.Settings.window.draft[key] then control:Click() end
            assert(ns.Settings.window.draft[key], "signal not enabled in draft")
        end
    end
    assert(ns.Differences(original, ns.current) == 0, "switching tabs changed saved settings")
elseif page == "practice" then
    -- Show the actual practice result, not a hand-written result label.
    local pane = ns.Settings.window.pages.practice
    local sample = assert(pane.rows[2], "no second sample party member")
    local original = ns.Copy(ns.current)
    sample:Click("LeftButton")
    local result = ns.Practice.Resolve(ns.current, sample.index, "1")
    assert(pane.outcome:GetText() == result, "unexpected practice result")
    assert(ns.Differences(original, ns.current) == 0, "practice changed saved settings")
end

-- Emit one flat UTF-8 JSON record per line.  Rendered text is escaped again for SVG.
local function encode(value)
    if type(value) == "number" then return ("%.6g"):format(value) end
    if type(value) == "boolean" then return tostring(value) end
    return '"' .. tostring(value):gsub('[%z\1-\31\\"]', function(ch)
        return ("\\u%04x"):format(ch:byte())
    end) .. '"'
end

local function emit(fields)
    local props = {}
    for k, v in pairs(fields) do
        props[#props + 1] = encode(k) .. ":" .. encode(v)
    end
    table.sort(props)
    io.write("{" .. table.concat(props, ",") .. "}\n")
end

emit({kind = "viewport", width = width, height = height, page = page})
for i, obj in ipairs(host.objects) do
    if obj ~= UIParent and obj:IsVisible() and obj:GetEffectiveAlpha() > 0 then
        local x, y, rw, rh = obj:rect()
        local scale = obj:GetEffectiveScale()
        local c, fill = obj.color, obj.fill
        local record = {
            kind = obj.kind, order = i, parent = obj.parent.order,
            frame = obj.region and obj.parent.order or i,
            strata = obj:GetFrameStrata(), level = obj:GetFrameLevel(),
            layer = obj.layer, sub = obj.sub, template = obj.template,
            x = x, y = y, w = rw, h = rh, scale = scale, alpha = obj:GetEffectiveAlpha(),
            enabled = obj.enabled, checked = obj.checked,
        }
        if obj == ns.Settings.window.prompt.paint then record.modalStart = true end
        if fill or obj.texture then
            record.icon = not not obj.texture
            fill = fill or {1, 1, 1, 1}
            record.r, record.g, record.b = fill[1] * c[1], fill[2] * c[2], fill[3] * c[3]
            record.alpha = record.alpha * (fill[4] or 1) * (c[4] or 1)
            if obj.kind == "StatusBar" and obj.max and obj.max > obj.min then
                record.w = rw * ((obj.value or obj.min) - obj.min) / (obj.max - obj.min)
            end
        elseif obj.kind == "FontString" or obj.kind == "EditBox" or
            (obj.kind == "Button" and type(obj.text) == "string" and obj.text ~= "") then
            record.text, record.font = obj.text, obj.fontSize * scale
            record.justify, record.vertical, record.wrap = obj.justify, obj.vertical, obj.wrap
            record.r, record.g, record.b = c[1], c[2], c[3]
            record.alpha = record.alpha * (c[4] or 1)
            if obj.insets then
                local l, r, t, b = unpack(obj.insets)
                record.x, record.y = x + l * scale, y + t * scale
                record.w, record.h = rw - (l + r) * scale, rh - (t + b) * scale
            end
        end
        emit(record)
    end
end
