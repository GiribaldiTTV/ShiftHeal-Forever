-- Small, offline view of the WoW widget API used by the settings screens.
-- All positions returned by rect() are physical pixels relative to the top left.
-- Deliberately has no secure buttons, spell API, user data, filesystem or network.
local width, height = ...
local host = { objects = {} }
local object = {}
object.__index = object

local anchors = {
    TOPLEFT = {0, 0}, TOP = {.5, 0}, TOPRIGHT = {1, 0},
    LEFT = {0, .5}, CENTER = {.5, .5}, RIGHT = {1, .5},
    BOTTOMLEFT = {0, 1}, BOTTOM = {.5, 1}, BOTTOMRIGHT = {1, 1},
}

local function new(kind, name, parent, template, layer, sub)
    local region = kind == "Texture" or kind == "FontString"
    local obj = setmetatable({
        kind = kind, name = name, parent = parent, template = template,
        order = #host.objects + 1, region = region, points = {}, scripts = {},
        layer = layer or "ARTWORK", sub = sub or 0,
        scale = 1, alpha = 1, shown = true, enabled = true,
        fontSize = 12, text = "", justify = kind == "EditBox" and "LEFT" or "CENTER",
        vertical = "MIDDLE", color = {1, 1, 1, 1}, children = {},
    }, object)
    host.objects[obj.order] = obj
    if name then
        assert(not _G[name], "duplicate mock global " .. name)
        _G[name] = obj
    end
    if parent then parent.children[#parent.children + 1] = obj end
    return obj
end

function CreateFrame(kind, name, parent, template)
    assert(not (template and template:find("Secure")), "preview must not load protected controls")
    return new(kind, name, parent or UIParent, template)
end
function object:CreateTexture(name, layer, template, sub)
    return new("Texture", name, self, template, layer, sub)
end
function object:CreateFontString(name, layer, template)
    return new("FontString", name, self, template, layer)
end
function object:GetParent() return self.parent end
function object:GetName() return self.name end
function object:GetObjectType() return self.kind end
function object:SetSize(w, h) self.w, self.h = w, h end
function object:SetWidth(w) self.w = w end
function object:SetHeight(h) self.h = h end
function object:SetScale(s) assert(s > 0) self.scale = s end
function object:GetScale() return self.scale end
function object:GetEffectiveScale()
    return self.scale * (self.parent and self.parent:GetEffectiveScale() or 1)
end
function object:SetFrameStrata(value) self.strata = value end
function object:GetFrameStrata() return self.strata or self.parent and self.parent:GetFrameStrata() or "MEDIUM" end
function object:SetFrameLevel(value) self.level = value end
function object:GetFrameLevel()
    return self.level or self.parent and (self.parent:GetFrameLevel() + (self.region and 0 or 1)) or 0
end
function object:SetDrawLayer(layer, sub) self.layer, self.sub = layer, sub or 0 end
function object:ClearAllPoints() self.points = {} end
function object:SetPoint(point, relative, target, x, y)
    if type(relative) == "number" then
        x, y, relative, target = relative, target, nil, nil
    elseif type(target) == "number" then
        x, y, target = target, x, nil
    end
    if type(relative) == "string" then relative = assert(_G[relative], "unknown relative " .. relative) end
    relative, target = relative or self.parent, target or point
    assert(anchors[point] and anchors[target] and relative and relative ~= self, "bad anchor")
    local i = #self.points + 1
    for j, row in ipairs(self.points) do
        if row[1] == point then i = j break end
    end
    self.points[i] = {point, relative, target, x or 0, y or 0}
end
function object:SetAllPoints(relative)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", relative)
    self:SetPoint("BOTTOMRIGHT", relative)
end
function object:GetPoint(index) return unpack(self.points[index or 1] or {}) end
function object:GetNumPoints() return #self.points end

-- Resolve lazily so that siblings, stretch anchors and resized parents follow
-- their targets. A positive y offset in a SetPoint call moves the control up.
local function axis(a, size)
    if not a[1] then return 0, size end
    for i = 2, #a do
        if a[i][1] ~= a[1][1] then
            size = (a[i][2] - a[1][2]) / (a[i][1] - a[1][1])
            break
        end
    end
    return a[1][2] - a[1][1] * size, size
end
function object:rect()
    assert(not self.resolving, "circular anchor in preview")
    self.resolving = true
    local scale, xs, ys = self:GetEffectiveScale(), {}, {}
    for i, row in ipairs(self.points) do
        local x, y, w, h = row[2]:rect()
        local here, there = anchors[row[1]], anchors[row[3]]
        xs[i] = {here[1], x + w * there[1] + row[4] * scale}
        ys[i] = {here[2], y + h * there[2] - row[5] * scale}
    end
    local text = self.kind == "FontString"
    local x, w = axis(xs, (self.w or text and self:GetStringWidth() or 0) * scale)
    local y, h = axis(ys, (self.h or text and self:GetStringHeight() or 0) * scale)
    self.resolving = nil
    return x, y, w, h
end
function object:GetWidth() return select(3, self:rect()) / self:GetEffectiveScale() end
function object:GetHeight() return select(4, self:rect()) / self:GetEffectiveScale() end
function object:GetSize() return self:GetWidth(), self:GetHeight() end
function object:GetLeft() return self:rect() / self:GetEffectiveScale() end
function object:GetTop() return (height - select(2, self:rect())) / self:GetEffectiveScale() end
function object:GetRight() return self:GetLeft() + self:GetWidth() end
function object:GetBottom() return self:GetTop() - self:GetHeight() end
function object:GetCenter() return self:GetLeft() + self:GetWidth() / 2, self:GetTop() - self:GetHeight() / 2 end

function object:SetScript(event, fn) self.scripts[event] = fn end
function object:GetScript(event) return self.scripts[event] end
function object:fire(event, ...)
    if self.scripts[event] then return self.scripts[event](self, ...) end
end
function object:HookScript(event, fn)
    local previous = self.scripts[event]
    self.scripts[event] = function(...)
        if previous then previous(...) end
        return fn(...)
    end
end
local function visibilityChanged(self, event)
    self:fire(event)
    for _, child in ipairs(self.children) do
        if child.shown and not child.region then visibilityChanged(child, event) end
    end
end
function object:Show()
    if self.shown then return end
    self.shown = true
    if self:IsVisible() then visibilityChanged(self, "OnShow") end
end
function object:Hide()
    if not self.shown then return end
    local wasVisible = self:IsVisible()
    self.shown = false
    if wasVisible then visibilityChanged(self, "OnHide") end
end
function object:SetShown(value) if value then self:Show() else self:Hide() end end
function object:IsShown() return self.shown end
function object:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
function object:SetAlpha(value) self.alpha = value end
function object:GetAlpha() return self.alpha end
function object:GetEffectiveAlpha() return self.alpha * (self.parent and self.parent:GetEffectiveAlpha() or 1) end
function object:SetEnabled(value) self.enabled = not not value end
function object:Enable() self.enabled = true end
function object:Disable() self.enabled = false end
function object:IsEnabled() return self.enabled end
function object:SetChecked(value) self.checked = not not value end
function object:GetChecked() return self.checked end
function object:Click(button)
    assert(self:IsVisible() and self.enabled, "attempted to click an unavailable control")
    if self.kind == "CheckButton" then self:SetChecked(not self.checked) end
    self:fire("OnClick", button or "LeftButton", false)
end

function object:SetColorTexture(r, g, b, a) self.fill, self.texture = {r, g, b, a or 1}, nil end
function object:SetTexture(file) self.fill, self.texture = nil, file end
function object:SetVertexColor(r, g, b, a) self.color = {r, g, b, a or 1} end
function object:SetTextColor(r, g, b, a) self.color = {r, g, b, a or 1} end
function object:SetFont(file, size, flags)
    self.font, self.fontSize, self.flags = file, size, flags
    return true
end
function object:GetFont() return self.font or STANDARD_TEXT_FONT, self.fontSize, self.flags or "" end
function object:SetFontObject(font) self:SetFont(font:GetFont()) end
function object:SetJustifyH(value) self.justify = value end
function object:SetJustifyV(value) self.vertical = value end
function object:SetWordWrap(value) self.wrap = value end
function object:SetText(value)
    local text = tostring(value or "")
    if text == self.text then return end
    self.text = text
    if self.kind == "EditBox" then self:fire("OnTextChanged", false) end
end
function object:SetFormattedText(format, ...) self:SetText(format:format(...)) end
function object:GetText() return self.text end
function object:EnterText(text)
    assert(self.kind == "EditBox" and self:IsVisible(), "input requires a visible edit box")
    if not self:HasFocus() then self:SetFocus() end
    if self.text ~= text then
        self.text = text
        self:fire("OnTextChanged", true)
    end
end
function object:GetStringWidth()
    local plain = self.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local length = 0
    for line in plain:gmatch("[^\n]+") do
        -- Coarse fallback only for auto-sized labels. Font files are never read.
        length = math.max(length, #line:gsub("[\128-\191]", ""))
    end
    return length * self.fontSize * .55
end
function object:GetStringHeight() return self.fontSize * 1.2 * (1 + select(2, self.text:gsub("\n", ""))) end
function object:SetFocus() self.focus = true self:fire("OnEditFocusGained") end
function object:HasFocus() return self.focus or false end
function object:ClearFocus() if self.focus then self.focus = false self:fire("OnEditFocusLost") end end
function object:SetTextInsets(left, right, top, bottom) self.insets = {left, right, top, bottom} end
function object:SetNumber(number) self:SetText(number) end
function object:GetNumber() return tonumber(self.text) or 0 end
function object:SetMinMaxValues(min, max) self.min, self.max = min, max end
function object:SetValue(value)
    local nextValue = math.min(self.max or value, math.max(self.min or value, value))
    if self.value == nextValue then return end
    self.value = nextValue
    self:fire("OnValueChanged", nextValue, false)
end
function object:GetValue() return self.value or 0 end
function object:SetStatusBarColor(...) self.fill = {...} end

-- These affect live input, dragging and native text effects only.
for _, method in ipairs({
    "SetMovable", "SetClampedToScreen", "EnableMouse", "EnableMouseWheel",
    "RegisterForDrag", "RegisterForClicks", "StartMoving", "StopMovingOrSizing",
    "SetAutoFocus", "SetMultiLine", "SetMaxLetters", "SetNumeric", "SetCursorPosition", "HighlightText",
    "SetShadowColor", "SetShadowOffset", "SetNonSpaceWrap", "SetTexCoord",
    "SetOrientation", "SetValueStep", "SetObeyStepOnDrag", "SetStatusBarTexture",
}) do object[method] = function() end end

UIParent = new("Frame")
UIParent:SetSize(width, height)
STANDARD_TEXT_FONT = "mock-default"
GameFontNormal = setmetatable({fontSize = 12}, object)
GameFontHighlight = GameFontNormal
ChatFontNormal = GameFontNormal
UISpecialFrames = {}
function InCombatLockdown() return not not host.combat end
function IsShiftKeyDown() return not not host.shift end
function IsControlKeyDown() return not not host.ctrl end
function IsAltKeyDown() return not not host.alt end
return host
