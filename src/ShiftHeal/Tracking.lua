-- Both filters belong to the settings draft. The sample bars have no units.
local _,ns=...
local W,P,c=ns.Widgets,ns.Practice,ns.colors

local buffs={
    title="Buffs", slot="LEFT SIDE", color=c.accent, mode="buffMode", watch="buffWatch",
    choices={
        {"mine","Mine","Show buffs you applied."},
        {"all","All buffs","Show buffs from any caster."},
        {"off","Off","Buff icons are hidden. Your pin is kept."},
    },
}
local debuffs={
    title="Debuffs", slot="RIGHT SIDE", color=c.danger, mode="debuffMode", watch="debuffWatch",
    choices={
        {"all","All debuffs","Show any visible debuff."},
        {"raid","Dispellable","Use the raid filter for debuffs you can dispel."},
        {"off","Off","Debuff icons are hidden. Your pin is kept."},
    },
}

-- Check the entire text before converting so a decimal, sign or exponent
-- cannot select another spell. An empty field returns to automatic selection.
local function parseID(text)
    text=text or ""
    if text:match("^%s*$") then return 0 end
    local digits=text:match("^%s*(%d+)%s*$")
    local id=digits and #digits<=10 and tonumber(digits)
    if id and id<=2147483647 then return id end
end

local function buildSide(parent,s,spec,x)
    local panel=W.Frame(parent,x,0,404,244)
    local tone=spec.color
    local side={modes={}}
    -- The plus/minus and selected tab underline remain distinct without color.
    W.Fill(panel,0,19,30,30,tone,"BACKGROUND",.14)
    W.Fill(panel,8,33,14,2,tone,"ARTWORK")
    if spec==buffs then W.Fill(panel,14,27,2,14,tone,"ARTWORK") end
    W.Label(panel,42,13,230,40,spec.title,21)
    W.Label(panel,278,17,126,34,spec.slot,11,tone,"RIGHT")
    local guide=W.Label(panel,0,108,404,28,"",14,c.sub)
    W.Fill(panel,0,144,404,1,c.line,"BORDER")
    W.Label(panel,0,154,192,26,"Pin by spell ID",14)
    local hint=W.Label(panel,180,154,224,26,"",12,c.sub,"RIGHT")
    local edit=W.Input(panel,0,185,308,39,"Automatic")
    local clear
    local function draftID() return s.draft[spec.watch] end

    local function updateHint()
        local typing=edit:HasFocus()
        local id=typing and parseID(edit:GetText()) or nil
        local bad=typing and not id
        local label
        if bad then label="Use 1–10 digits, up to 2147483647"
        elseif typing then label=id==0 and "Press Enter for automatic" or "Press Enter to pin"
        elseif draftID()==0 then label="Optional"
        elseif s.draft[spec.mode]=="off" then label="Kept while off"
        else label="Pinned" end
        hint:SetText(label)
        W.Ink(hint,bad and c.danger or ((typing or draftID()~=0) and tone or c.sub))
        W.Paint(edit.mark,bad and c.danger or (typing and tone or c.line))
        W.Style(clear,"plain",nil,draftID()~=0 or (typing and (edit:GetText() or "")~=""))
    end
    local function restore()
        local id=draftID()
        edit:SetText(id==0 and "" or tostring(id))
        updateHint()
    end
    local function save(id)
        edit:ClearFocus()
        if id~=draftID() then
            s:Modify(function(cfg) cfg[spec.watch]=id end,
                id==0 and (spec.title.." set to automatic in draft.") or (spec.title.." updated in draft."))
        end
        restore()
    end
    local function submit()
        local id=parseID(edit:GetText())
        if not id then
            updateHint()
            edit:HighlightText()
            return false
        end
        save(id)
        return true
    end
    clear=W.Button(panel,316,185,88,39,"Clear",function() save(0) end)
    edit:HookScript("OnEditFocusGained",function()
        parent:ReleaseFocus(edit)
        side.startID=draftID()
        edit:HighlightText()
        updateHint()
    end)
    edit:HookScript("OnEditFocusLost",restore)
    edit:HookScript("OnTextChanged",function(_,userInput) if userInput then updateHint() end end)
    edit:SetScript("OnEnterPressed",submit)
    edit:SetScript("OnTabPressed",function()
        if submit() then
            local other=spec==buffs and parent.debuff or parent.buff
            other.edit:SetFocus()
        end
    end)
    side.edit,side.clear,side.hint,side.guide=edit,clear,hint,guide

    local track=W.Frame(panel,0,64,404,40,c.well)
    for i,option in ipairs(spec.choices) do
        local value,title=option[1],option[2]
        local button=W.Button(track,2+(i-1)*134,2,132,36,title,function()
            parent:ReleaseFocus()
            if s.draft[spec.mode]~=value then
                s:Modify(function(cfg) cfg[spec.mode]=value end,spec.title.." filter updated in draft.")
            end
        end,"dark",14)
        local tint=W.Fill(button,0,0,132,36,tone,"BORDER",.13)
        local line=W.Fill(button,12,34,108,2,tone,"ARTWORK")
        function button:RenderSelection()
            local selected=s.draft[spec.mode]==value
            tint:SetShown(selected)
            line:SetShown(selected)
            W.Ink(self.label,selected and tone or (self.hot and c.ink or c.sub))
        end
        button:HookScript("OnEnter",button.RenderSelection)
        button:HookScript("OnLeave",button.RenderSelection)
        side.modes[value]=button
    end

    function side:Refresh()
        for _,option in ipairs(spec.choices) do
            self.modes[option[1]]:RenderSelection()
            if option[1]==s.draft[spec.mode] then guide:SetText(option[3]) end
        end
        if edit:HasFocus() and side.startID~=draftID() then edit:ClearFocus() end
        if not edit:HasFocus() then restore() end
    end
    return side
end

function ns.BuildTracking(parent,s)
    W.Fill(parent,0,0,896,244,c.panel)
    W.Fill(parent,447,20,1,204,c.line,"BORDER")
    parent.buff=buildSide(parent,s,buffs,22)
    parent.debuff=buildSide(parent,s,debuffs,470)
    function parent:ReleaseFocus(except)
        if self.buff.edit~=except then self.buff.edit:ClearFocus() end
        if self.debuff.edit~=except then self.debuff.edit:ClearFocus() end
    end

    local sample=W.Frame(parent,0,260,896,176,c.panel)
    W.Label(sample,22,11,400,34,"Sample bars",18)
    parent.rows={P.Bar(sample,22,52,404,48),P.Bar(sample,22,106,404,48)}
    W.Label(sample,470,11,404,34,"Icon priority",18)
    W.Fill(sample,470,56,3,40,c.accent,"ARTWORK")
    W.Label(sample,486,47,386,58,
        "A pin reserves an icon if its exact spell ID appears in the first 24 visible buffs or debuffs.",
        14,c.ink,"LEFT",true)
    W.Fill(sample,470,115,3,34,c.danger,"ARTWORK")
    W.Label(sample,486,107,386,50,"A priority cleanse can override your debuff pin.",
        14,c.sub,"LEFT",true)

    function parent:Refresh()
        self.buff:Refresh()
        self.debuff:Refresh()
        for i,row in ipairs(self.rows) do P.Paint(row,i+1,s.draft,404,48) end
    end
end
