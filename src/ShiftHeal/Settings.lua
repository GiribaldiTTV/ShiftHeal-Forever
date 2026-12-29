-- A single draft spans all pages. Only the review dialog may call Commit.
local _, ns = ...
local W,c = ns.Widgets,ns.colors
local Settings={}
ns.Settings=Settings
local order={
    {"clicks","Clicks","Click bindings","Choose an input and a spell, then try it on a sample bar."},
    {"cleanse","Cleanse","Cleanse","Set up one or two clicks. Reorder the cues without changing your spells."},
    {"auras","Auras","Aura tracking","Choose which buffs and debuffs appear under each name."},
    {"bars","Frames","Healing frames","Arrange your party and raid bars without moving live frames."},
    {"practice","Practice","Practice","Try any click on the sample party. Nothing here casts a spell."},
    {"status","Status","Character status","Check the active setup and look for new spell ranks."},
}
local width,height=1100,628
local fieldOrder={
    {"enabled","Live bars"},{"showSolo","Solo"},{"showParty","Party"},{"showRaid","Raid"},
    {"width","Width"},{"height","Height"},{"gap","Spacing"},{"columns","Columns"},
    {"x","From left"},{"y","From top"},{"textSize","Text size"},{"palette","Color"},
    {"healthText","Health display"},{"showRange","Range state"},{"showPower","Power"},
    {"showIncoming","Incoming heals"},{"showDispel","Raid debuffs"},{"showThreat","High threat"},
    {"buffMode","Buffs"},{"debuffMode","Debuffs"},{"buffWatch","Priority buff"},{"debuffWatch","Priority debuff"},
    {"cleanseA","First cleanse click"},{"cleanseB","Second cleanse click"},
    {"dispelOrder","Dispel priority"},{"showHints","Cleanse hints"},
}
local function word(value,key)
    if key=="cleanseA" or key=="cleanseB" then return ns.keys[value].label end
    if key=="dispelOrder" then return ns.Cleanse.Describe(value," > ") end
    if (key=="buffWatch" or key=="debuffWatch") and value==0 then return "Automatic" end
    if type(value)=="boolean" then return value and "On" or "Off" end
    return tostring(value)
end
local function changes(a,b)
    local lines={}
    for _,g in ipairs(ns.gestures) do
        local from,to=a.bindings[g.key],b.bindings[g.key]
        if from~=to then
            lines[#lines+1]=g.label.."    "..ns.SpellLabel(from).."  →  "..ns.SpellLabel(to)
        end
    end
    for _,pair in ipairs(fieldOrder) do
        local k=pair[1]
        if a[k]~=b[k] then
            if k=="dispelOrder" then
                lines[#lines+1]="Priority was    "..word(a[k],k)
                lines[#lines+1]="Priority now    "..word(b[k],k)
            else
                lines[#lines+1]=pair[2].."    "..word(a[k],k).."  →  "..word(b[k],k)
            end
        end
    end
    return lines
end

local function buildStatus(parent, s)
    local flags=W.Frame(parent,0,0,508,436,c.panel)
    local help=W.Frame(parent,524,0,372,436,c.panel)
    W.Label(flags,20,14,459,34,"Current setup",20)
    W.Label(flags,20,47,454,25,"Saved settings for this character",13,c.sub)
    local values={}
    for i,name in ipairs({"Live bars","Supported spells","Assigned inputs","Unresolved spells","Client interface","Settings storage"}) do
        local y=81+(i-1)*42
        W.Fill(flags,20,y,467,1,c.line,"ARTWORK")
        W.Label(flags,20,y+1,216,40,name,14)
        values[i]=W.Label(flags,225,y+1,262,40,"",14,c.accent,"RIGHT")
    end
    local reason=W.Label(flags,20,337,469,72,"",13,c.sub,"LEFT",true)
    W.Label(help,20,14,323,34,"How clicks work",20)
    local notes={
        {"Only on these bars","Each click uses a friendly unit on this addon's bars. Your regular target stays selected."},
        {"Check the exact rank","If an assigned rank disappears, the assignment stays saved but is unavailable."},
        {"While in combat","Your last applied setup stays in place. Changes remain in the draft until you review them."},
    }
    for i,pair in ipairs(notes) do
        local y=57+(i-1)*97
        W.Label(help,20,y,332,23,pair[1],15,c.accent)
        W.Label(help,20,y+23,328,62,pair[2],13,c.sub,"LEFT",true)
    end
    local rescan=W.Button(help,20,359,160,47,"Refresh spells",function()
        if not ns.Rescan then return end
        local ok,why=ns.Rescan()
        s:Notice(why or "Spellbook refreshed.",ok and c.accent or c.gold)
        s:Refresh()
    end)
    local ranks=W.Button(help,188,359,164,47,"Check for upgrades",function()
        if ns.Ranks then ns.Ranks.Check() end
    end)
    function parent:Refresh()
        local list,why=ns.Catalog.List()
        local _,missing,known=ns.Effective(ns.current)
        local live=ns.Units and ns.Units.Active and ns.Units.Active()
        local runtime=ns.runtime or {}
        local info={live and "On" or "Off",#list, (known+#missing).." of "..#ns.gestures,#missing,
            runtime.interface or "Offline preview",runtime.storageError and "Read only" or "This character"}
        for i,v in ipairs(info) do
            values[i]:SetText(tostring(v))
            W.Ink(values[i],((i==4 and #missing>0) or (i==6 and runtime.storageError)) and c.gold or c.ink)
        end
        local message=runtime.storageError or runtime.issue or why or
            (#missing>0 and ("Check "..missing[1].." in Clicks.")) or
            (live and "Each input belongs only to these bars." or "Turn on Live bars and apply a learned spell to begin.")
        reason:SetText(message)
        W.Style(rescan,"plain",nil,not ns.InCombat())
    end
    parent.values=values
    parent.rescan=rescan
    parent.ranks=ranks
end

local function buildPrompt(s)
    local layer=W.Frame(s,0,0,width,height,c.well)
    layer:EnableMouse(true)
    layer:SetFrameLevel(s:GetFrameLevel()+30)
    W.Paint(layer.paint,c.well,.87)
    local box=W.Frame(layer,255,120,590,382,c.panel)
    W.Fill(box,0,0,590,3,c.accent,"BORDER")
    local title=W.Label(box,23,16,545,38,"",20)
    local detail=W.Label(box,23,56,545,64,"",14,c.sub,"LEFT",true)
    local list={}
    for i=1,6 do list[i]=W.Label(box,24,119+(i-1)*26,542,26,"",13) end
    local index=0
    local previous,nextPage,update,confirm
    local pageLabel=W.Label(box,23,287,336,28,"",12,c.sub)
    previous=W.Button(box,382,285,88,29,"Previous",function() index=index-1; update() end)
    nextPage=W.Button(box,478,285,88,29,"Next",function() index=index+1; update() end)
    local function hide()
        layer.callback=nil
        layer:Hide()
    end
    local cancel=W.Button(box,270,328,140,36,"Cancel",hide)
    confirm=W.Button(box,420,328,146,36,"Apply",function()
        local act=layer.callback
        hide()
        if act and not ns.InCombat() then act() end
    end,"action")
    update=function()
        local items=layer.items
        local pages=math.max(1,math.ceil(#items/6))
        index=math.min(math.max(0,index),pages-1)
        for i,f in ipairs(list) do f:SetText(items[index*6+i] or "") end
        previous:SetShown(pages>1)
        nextPage:SetShown(pages>1)
        W.Style(previous,"plain",nil,index>0)
        W.Style(nextPage,"plain",nil,index<pages-1)
        pageLabel:SetText(pages>1 and ("Page "..(index+1).." of "..pages) or "")
        W.Style(confirm,"action",nil,index==pages-1)
    end
    function s:Confirm(heading,message,accept,callback,items)
        if ns.InCombat() then return end
        self.pages.clicks.search:ClearFocus()
        self.pages.auras:ReleaseFocus()
        title:SetText(heading)
        detail:SetText(message)
        layer.callback,layer.items=callback,items or {}
        confirm.label:SetText(accept)
        index=0
        local compact=#layer.items==0
        box:ClearAllPoints()
        W.Anchor(box,layer,255,compact and 210 or 120,590,compact and 198 or 382)
        for i,b in ipairs({cancel,confirm}) do
            b:ClearAllPoints()
            W.Anchor(b,box,i==1 and 270 or 420,compact and 139 or 328,i==1 and 140 or 146,36)
        end
        for _,f in ipairs(list) do f:SetShown(not compact) end
        pageLabel:SetShown(not compact)
        update()
        layer:Show()
    end
    layer.accept,layer.cancel,layer.nextPage,layer.previous=confirm,cancel,nextPage,previous
    layer.dismiss=hide
    s.prompt=layer
    layer:Hide()
end

local function buildWindow()
    local s=CreateFrame("Frame",nil,UIParent)
    s:Hide()
    s:SetSize(width,height)
    s:SetFrameStrata("DIALOG")
    s:SetClampedToScreen(true)
    s:SetPoint("CENTER",UIParent,"CENTER")
    s:SetMovable(true)
    s:EnableMouse(true)
    s:RegisterForDrag("LeftButton")
    s:SetScript("OnDragStart",function(self) if not ns.InCombat() then self:StartMoving() end end)
    s:SetScript("OnDragStop",function(self) self:StopMovingOrSizing() end)
    s.draft=ns.Copy(ns.current)
    s.page="clicks"
    s.history={}
    s.pages,s.tabs={},{}
    W.Fill(s,0,0,width,height,c.base)
    W.Fill(s,0,0,164,height,c.well,"BORDER")
    W.Fill(s,164,0,1,height,c.line,"BORDER")
    W.Fill(s,0,0,164,3,c.accent,"ARTWORK")
    W.Fill(s,165,549,width-165,1,c.line,"BORDER")
    W.Mark(s,17,28)
    W.Label(s,58,17,101,31,"ShiftHeal",20)
    W.Label(s,59,44,95,21,"F O R E V E R",11,c.accent)
    W.Label(s,21,99,132,19,"SETUP",11,c.sub)
    W.Label(s,21,341,132,19,"CHECK",11,c.sub)
    W.Fill(s,18,481,127,1,c.line,"BORDER")
    W.Label(s,20,500,136,26,"This character",14)
    local meter=W.Label(s,20,526,136,22,"",12,c.sub)
    local meters={}
    for i in ipairs(ns.gestures) do
        meters[i]=W.Fill(s,20+((i-1)%5)*25,558+math.floor((i-1)/5)*10,21,5,c.line,"ARTWORK")
    end
    local heading=W.Label(s,185,14,603,36,"",25)
    local subtitle=W.Label(s,186,50,647,23,"",14,c.sub)
    for i,pair in ipairs(order) do
        local id,name=pair[1],pair[2]
        local pos=127+(i-1)*48+(i>4 and 44 or 0)
        local item=W.Button(s,11,pos,142,42,"",function() Settings.Open(id) end,"dark")
        item.name=W.Label(item,17,0,110,42,name,15)
        item.stripe=W.Fill(item,0,6,3,30,c.accent,"ARTWORK")
        item.heading,item.subtitle=pair[3],pair[4]
        s.tabs[id]=item
        s.pages[id]=W.Frame(s,185,92,896,436)
    end
    local live=W.Button(s,876,25,152,38,"",function()
        s:Modify(function(cfg) cfg.enabled=not cfg.enabled end,"Review to change live bars.")
    end)
    local close=W.Button(s,1043,25,38,38,"×",function() s:Hide() end,"flat",23)
    local countLabel=W.Label(s,185,562,476,22,"",14)
    local note=W.Label(s,185,584,492,26,"",12,c.sub)
    local undo,discard,review
    function s:Notice(text,ink)
        note:SetText(text)
        W.Ink(note,ink or c.sub)
    end
    function s:Refresh()
        local tab=self.tabs[self.page]
        heading:SetText(tab.heading)
        subtitle:SetText(tab.subtitle)
        local mapped=0
        for i,g in ipairs(ns.gestures) do
            local id=self.draft.bindings[g.key]
            if id then mapped=mapped+1 end
            W.Paint(meters[i],id and (ns.Catalog.Get(id) and c.accent or c.gold) or c.line)
        end
        meter:SetText(mapped.." of 20 clicks set")
        for id,view in pairs(self.pages) do
            local active=id==self.page
            view:SetShown(active)
            local t=self.tabs[id]
            t.stripe:SetShown(active)
            W.Ink(t.name,active and c.accent or c.sub)
            W.Style(t,active and "selected" or "dark")
        end
        local count,clicks=ns.Differences(ns.current,self.draft)
        local staged=ns.current.enabled~=self.draft.enabled
        local runtime=ns.runtime or {}
        local paused=not staged and self.draft.enabled and ns.Units and not ns.Units.Active()
        local state=paused and "Paused" or self.draft.enabled and "On" or "Off"
        W.Style(live,self.draft.enabled and not paused and "selected" or "plain",
            (staged and "Draft" or "Live bars").."  ·  "..state)
        if runtime.storageError then
            countLabel:SetText("Settings are read only")
            self:Notice(runtime.storageError,c.gold)
        elseif count==0 then
            countLabel:SetText("No pending changes")
        else
            countLabel:SetText(count.." pending "..(count==1 and "change" or "changes")..
                "   ·   "..clicks.." click "..(clicks==1 and "assignment" or "assignments"))
        end
        W.Style(undo,"plain",nil,#self.history>0)
        W.Style(discard,"plain",nil,count>0)
        W.Style(review,"action",nil,count>0 and not runtime.storageError and not ns.InCombat())
        self.pages[self.page]:Refresh()
    end
    function s:Modify(change,notice)
        if ns.InCombat() or self.prompt:IsShown() then return end
        local updated=ns.Copy(self.draft)
        change(updated)
        if ns.Differences(self.draft,updated)==0 then return end
        local good,why=ns.Validate(updated)
        if not good then return self:Notice(why,c.gold) end
        self.history[#self.history+1]=self.draft
        if #self.history>30 then table.remove(self.history,1) end
        self.draft=good
        self:Notice(notice or "Change kept in draft.")
        self:Refresh()
    end
    function s:MoveExample(raid)
        if not ns.InCombat() then ns.BuildMoveExample(self,raid) end
    end
    undo=W.Button(s,682,568,84,38,"Undo",function()
        if #s.history>0 then
            s.draft=table.remove(s.history)
            s:Notice("Previous choice restored in draft.")
            s:Refresh()
        end
    end)
    discard=W.Button(s,775,568,103,38,"Discard",function()
        s:Confirm("Discard your edits?","Your last applied setup will stay in place.","Discard",function()
            s.draft=ns.Copy(ns.current)
            s.history={}
            s:Notice("Draft discarded.")
            s:Refresh()
        end)
    end)
    review=W.Button(s,888,568,193,38,"Review changes",function()
        local draft,err=ns.CheckDraft(s.draft)
        if not draft then return s:Notice(err,c.gold) end
        local prior=ns.Copy(ns.current)
        local items=changes(prior,draft)
        s:Confirm("Apply to this character?",draft.enabled and
            "Your own healing bars will use these settings. Only the listed assignments or options will change." or
            "Your settings will be saved. Live healing bars will stay off until you enable them.",
            "Apply",function()
                if ns.Differences(s.draft,draft)>0 or ns.Differences(ns.current,prior)>0 then
                    return s:Notice("Your setup changed. Review again.",c.gold)
                end
                local ok,why=ns.Commit(draft)
                if ok then
                    s.draft=ns.Copy(ns.current)
                    s.history={prior}
                    s:Notice("Applied. Undo restores the previous setup as a draft.",c.accent)
                else
                    s:Notice(why or "Could not apply these settings.",c.gold)
                end
                s:Refresh()
            end,items)
    end,"action",14)
    s.undo,s.discard,s.review,s.live,s.close,s.note=undo,discard,review,live,close,note
    ns.BuildClicks(s.pages.clicks,s)
    ns.BuildLayout(s.pages.bars,s)
    ns.BuildTracking(s.pages.auras,s)
    ns.BuildDispelPanel(s.pages.cleanse,s)
    ns.Practice.Build(s.pages.practice,s)
    buildStatus(s.pages.status,s)
    buildPrompt(s)
    s:SetScript("OnHide",function(self)
        self:StopMovingOrSizing()
        self.prompt.dismiss()
        self.pages.clicks.search:ClearFocus()
        self.pages.auras:ReleaseFocus()
    end)
    s:Notice("Edit a click, then try it in Practice before applying.")
    return s
end

function Settings.Resize()
    local s=Settings.window
    if not s or ns.InCombat() then return end
    s:SetScale(math.max(.25,math.min(1,(UIParent:GetWidth()-24)/width,(UIParent:GetHeight()-24)/height)))
end
function Settings.Open(page)
    if ns.InCombat() then return false,"Open settings after combat. Your draft is kept." end
    if not ns.current then return false,"Settings are still loading." end
    local s=Settings.window
    if not s then
        s=buildWindow()
        Settings.window=s
        if ns.RegisterEscape then ns.RegisterEscape(s) end
    end
    if s.sample then s.sample:Hide(); s.moveMenu:Hide() end
    s.prompt.dismiss()
    if page and s.pages[page] then
        s.page=page
        local prompts={
            clicks="Choose a click, then choose a spell.",
            cleanse="Move a type up or down to change which cue appears first.",
            auras="Enter a spell ID and press Enter to pin it.",
            bars="Try different layouts before moving your bars.",
            practice="Try a mouse button or choose a sample assignment.",
            status="These are the settings saved for this character.",
        }
        s:Notice(prompts[page])
    end
    Settings.Resize()
    s:Refresh()
    s:Show()
    return true
end
function Settings.Pause()
    local s=Settings.window
    if not s then return end
    if s.sample then s.sample:Hide(); s.moveMenu:Hide() end
    s:Hide()
    s:Notice("Draft kept. Review your edits after combat.",c.gold)
end
function Settings.Refresh()
    local s=Settings.window
    if s and s:IsShown() and not ns.InCombat() then
        s.prompt.dismiss()
        s:Refresh()
    end
end
