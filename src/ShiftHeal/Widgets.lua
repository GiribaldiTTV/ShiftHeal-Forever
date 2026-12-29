-- Small, anonymous controls for the configuration window.
local _, ns = ...
local W, c = {}, ns.colors
ns.Widgets = W

local function anchor(object, parent, x, y, w, h)
    object:SetSize(w, h)
    object:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
    return object
end
W.Anchor = anchor

function W.Paint(texture, rgb, alpha)
    texture:SetColorTexture(rgb[1], rgb[2], rgb[3], alpha or 1)
end

function W.Fill(parent, x, y, w, h, rgb, layer, alpha)
    local tex = parent:CreateTexture(nil, layer or "BACKGROUND")
    anchor(tex, parent, x, y, w, h)
    W.Paint(tex, rgb, alpha)
    return tex
end

function W.Frame(parent, x, y, w, h, rgb, kind)
    local f = anchor(CreateFrame(kind or "Frame", nil, parent), parent, x, y, w, h)
    if rgb then
        f.paint = f:CreateTexture(nil, "BACKGROUND")
        f.paint:SetAllPoints(f)
        W.Paint(f.paint, rgb)
    end
    return f
end

function W.Ink(font, rgb)
    font:SetTextColor(rgb[1],rgb[2],rgb[3],1)
end

local function typography(obj, size, template)
    local font = template or GameFontNormal
    if font then obj:SetFontObject(font) end
    local path
    if font and font.GetFont then path = font:GetFont() end
    path = path or STANDARD_TEXT_FONT
    if path then obj:SetFont(path, size, "") end
end

function W.Label(parent, x, y, w, h, text, size, color, justify, wrap)
    local f = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    anchor(f, parent, x, y, w, h)
    typography(f, size or 13)
    f:SetJustifyH(justify or "LEFT")
    f:SetJustifyV("MIDDLE")
    f:SetWordWrap(not not wrap)
    W.Ink(f, color or c.ink)
    f:SetText(text or "")
    return f
end

-- No action is inferred from the text shown on a button. Labels can change
-- between locales without changing what a click does.
local surfaces = {
    plain = {c.muted,c.ink}, quiet = {c.panel,c.sub}, action = {c.accent,c.darkInk},
    selected = {c.active,c.accent}, warn = {c.gold,c.well}, flat = {c.base,c.sub},
    dark = {c.well,c.ink}, link = {c.panel,c.accent},
}
local function repaint(b)
    local pair = surfaces[b.style]
    local hot = b.hot and b:IsEnabled()
    local bg = hot and b.style ~= "action" and b.style ~= "warn" and c.line or pair[1]
    W.Paint(b.paint, bg)
    W.Ink(b.label, hot and bg == c.line and c.ink or pair[2])
end
function W.Button(parent, x, y, w, h, label, action, style, size)
    local b = W.Frame(parent,x,y,w,h,c.muted,"Button")
    b.label = W.Label(b,3,0,w-6,h,label,size or 13,c.ink,"CENTER")
    b.style = style or "plain"
    b:SetScript("OnEnter",function(self) self.hot=true; repaint(self) end)
    b:SetScript("OnLeave",function(self) self.hot=nil; repaint(self) end)
    b:SetScript("OnClick",function(self,key)
        if self:IsEnabled() and action then action(self,key) end
    end)
    repaint(b)
    return b
end
function W.Style(b, style, label, enabled)
    if label ~= nil then b.label:SetText(label) end
    if enabled ~= nil then
        b:SetEnabled(enabled)
        b:SetAlpha(enabled and 1 or 0.67)
    end
    b.style = style
    repaint(b)
end

function W.Input(parent,x,y,w,h,hint,change)
    local edit = W.Frame(parent,x,y,w,h,c.well,"EditBox")
    typography(edit,14,GameFontHighlight)
    edit:SetTextInsets(11,11,0,0)
    edit:SetTextColor(c.ink[1],c.ink[2],c.ink[3],1)
    edit:SetAutoFocus(false)
    edit:SetMaxLetters(64)
    edit:SetMultiLine(false)
    edit.hint = W.Label(edit,11,0,w-22,h,hint,13,c.sub)
    edit.mark = W.Fill(edit,0,h-2,w,2,c.line,"ARTWORK")
    edit:SetScript("OnEditFocusGained",function(self)
        W.Paint(self.mark,c.accent)
        self.hint:Hide()
    end)
    edit:SetScript("OnEditFocusLost",function(self)
        W.Paint(self.mark,c.line)
        self.hint:SetShown((self:GetText() or "")=="")
    end)
    edit:SetScript("OnEscapePressed",function(self) self:ClearFocus() end)
    edit:SetScript("OnEnterPressed",function(self) self:ClearFocus() end)
    edit:SetScript("OnTextChanged",function(self,userInput)
        local value = self:GetText() or ""
        self.hint:SetShown(value=="" and not self:HasFocus())
        if change and userInput then change(value) end
    end)
    edit:SetScript("OnHide",function(self) self:ClearFocus() end)
    return edit
end

-- A single reusable stepper. Text entry, mouse wheel and the two buttons
-- use exactly the same limits. Invalid typing never updates the draft.
function W.Step(parent,x,y,w,title,key,change)
    local holder = W.Frame(parent,x,y,w,36)
    W.Label(holder,0,0,w-156,36,title,14)
    local current, limits = 0, ns.limits[key]
    local function step(delta)
        change(key,math.max(limits[1],math.min(limits[2],current+delta)))
    end
    local less = W.Button(holder,w-146,1,34,34,"-",function() step(-1) end,"plain",18)
    local more = W.Button(holder,w-34,1,34,34,"+",function() step(1) end,"plain",18)
    local edit = W.Input(holder,w-107,1,68,34,"")
    edit:SetNumeric(true)
    edit:SetMaxLetters(4)
    edit:SetJustifyH("CENTER")
    edit:SetScript("OnEnterPressed",function(self)
        local v=tonumber(self:GetText())
        self:ClearFocus()
        if v and v==math.floor(v) then
            change(key,math.max(limits[1],math.min(limits[2],v)))
        end
    end)
    edit:HookScript("OnEditFocusLost",function(self) self:SetText(tostring(current)) end)
    holder:EnableMouseWheel(true)
    holder:SetScript("OnMouseWheel",function(_,delta) step(delta>0 and 1 or -1) end)
    function holder:SetNumberValue(v)
        current=v
        if not edit:HasFocus() then edit:SetText(tostring(v)) end
        W.Style(less,"plain",nil,v>limits[1])
        W.Style(more,"plain",nil,v<limits[2])
    end
    holder.edit, holder.less, holder.more = edit, less, more
    return holder
end

function W.Switch(parent,x,y,w,title,change)
    local btn=W.Button(parent,x,y,w,36,"",change,"dark")
    W.Label(btn,11,0,w-99,36,title,13)
    local state=W.Label(btn,w-70,0,56,36,"",13,c.accent,"RIGHT")
    function btn:SetOn(on)
        state:SetText(on and "On" or "Off")
        W.Ink(state,on and c.accent or c.sub)
        W.Style(self,on and "selected" or "dark")
    end
    return btn
end

-- An original rhythm mark built from five rectangles. Nothing to install.
function W.Mark(parent,x,y)
    for i,height in ipairs({10,21,31,18,8}) do
        W.Fill(parent,x+(i-1)*7,y+math.floor((32-height)/2),4,height,i==3 and c.ink or c.accent,"ARTWORK")
    end
end
