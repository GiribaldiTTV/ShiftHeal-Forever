-- Editing a shortcut and reordering a cue are independent operations.
local _,ns=...
local C,W,c=ns.Cleanse,ns.Widgets,ns.colors
local modKeys={{"","Plain"},{"shift-","Shift"},{"ctrl-","Ctrl"},{"alt-","Alt"}}
local names={"Left","Right","Middle","Mouse 4","Mouse 5"}
local function icon(parent,x,y,size)
    local t=parent:CreateTexture(nil,"ARTWORK")
    W.Anchor(t,parent,x,y,size,size)
    t:SetTexCoord(.08,.92,.08,.92)
    return t
end

function ns.BuildDispelPanel(parent,s)
    local left=W.Frame(parent,0,0,461,436,c.panel)
    local view=W.Frame(left,0,0,461,436)
    local editor=W.Frame(left,0,0,461,436)
    local right=W.Frame(parent,477,0,419,436,c.panel)
    local function changeOrder(order)
        s:Modify(function(cfg) cfg.dispelOrder=order end,"Cue order updated. Your spells stay on the same clicks.")
    end
    W.Label(right,20,13,259,33,"Dispel priority",19)
    parent.restore=W.Button(right,284,15,115,29,"Reset order",function()
        changeOrder(ns.defaultPriority)
    end,"quiet")
    W.Label(right,20,48,383,24,"Higher types get the first cue on each bar.",13,c.sub)
    parent.priority={}
    for i=1,5 do
        local y=83+(i-1)*49
        local row=W.Frame(right,20,y,379,44,c.well)
        row.mark=W.Fill(row,0,0,3,44,c.sub,"ARTWORK")
        W.Label(row,12,0,27,44,string.format("%02d",i),12,c.sub,"CENTER")
        row.type=W.Label(row,50,0,111,44,"",15)
        row.key=W.Label(row,164,0,106,44,"",12,c.sub,"RIGHT")
        local function move(direction)
            changeOrder(C.Move(s.draft.dispelOrder,i,direction))
        end
        row.up=W.Button(row,292,5,36,34,"↑",function() move(-1) end,"plain",18)
        row.down=W.Button(row,335,5,36,34,"↓",function() move(1) end,"plain",18)
        W.Style(row.up,"plain",nil,i>1)
        W.Style(row.down,"plain",nil,i<5)
        parent.priority[i]=row
    end
    parent.hints=W.Switch(right,20,339,379,"Show the matching click on bars",function()
        s:Modify(function(cfg) cfg.showHints=not cfg.showHints end,"Click hint updated in draft.")
    end)
    local description=W.Label(right,20,381,377,46,"",12,c.sub,"LEFT",true)

    local editing,selected,picked
    local cards={}
    local function field(i) return i==1 and "cleanseA" or "cleanseB" end
    local function apply(proposal)
        local before=ns.Copy(s.draft)
        local replacing,lines,ids=false,{},{}
        for _,g in ipairs(ns.gestures) do
            local a,b=before.bindings[g.key],proposal.bindings[g.key]
            if a~=b then
                if a then replacing=true end
                if b then ids[b]=true end
                lines[#lines+1]=g.label.."    "..ns.SpellLabel(a).."  →  "..ns.SpellLabel(b)
            end
        end
        local function stage()
            if ns.Differences(s.draft,before)>0 then return s:Notice("The draft changed. Check the clicks again.",c.gold) end
            for id in pairs(ids) do
                if not ns.Catalog.Get(id) then return s:Notice("A spell is unavailable. Choose again.",c.gold) end
            end
            editing=nil
            s:Modify(function(cfg)
                cfg.cleanseA,cfg.cleanseB=proposal.cleanseA,proposal.cleanseB
                cfg.bindings=proposal.bindings
            end,"Cleanse clicks staged. Try them in Practice before applying.")
            parent:Refresh()
        end
        if replacing then
            s:Confirm("Change these clicks?","Check the old and new spells before adding them to your draft.",
                "Change draft",stage,lines)
        else stage() end
    end

    W.Label(view,20,13,395,33,"Your cleanse clicks",19)
    local intro=W.Label(view,20,45,416,27,"",13,c.sub)
    for i=1,2 do
        local card=W.Button(view,20,82+(i-1)*75,421,67,"",function()
            local cfg=s.draft
            editing=i
            selected=cfg[field(i)]
            local prior=cfg.bindings[selected]
            local eligible=C.List()
            picked=(C.Covers(prior) and ns.Catalog.Get(prior) and prior) or
                C.Suggest(cfg)[i] or (eligible[1] and eligible[1].id)
            parent:Refresh()
        end,"dark")
        card.icon=icon(card,13,13,41)
        card.number=W.Label(card,10,10,46,46,string.format("%02d",i),20,c.sub,"CENTER")
        card.title=W.Label(card,67,6,205,27,"",14)
        card.types=W.Label(card,67,33,222,25,"",12,c.sub)
        card.badge=W.Frame(card,282,16,126,35,c.muted)
        card.key=W.Label(card.badge,2,0,122,35,"",12,c.ink,"CENTER")
        cards[i]=card
    end
    parent.cards=cards
    parent.setup=W.Button(view,20,240,421,39,"Use suggested clicks",function()
        local cfg=ns.Copy(s.draft)
        for i,id in pairs(C.Suggest(cfg)) do cfg.bindings[cfg[field(i)]]=id end
        apply(cfg)
    end,"selected",14)
    W.Fill(view,20,299,421,1,c.line,"ARTWORK")
    W.Label(view,20,307,210,24,"SAMPLE  /  MIRA",11,c.accent)
    local example=W.Label(view,20,333,423,31,"",16)
    W.Label(view,20,366,420,55,"Each press casts one assigned spell. A single spell can clear several effects. Your buttons stay fixed in combat.",13,c.sub,"LEFT",true)

    local editHeading=W.Label(editor,20,13,302,33,"",19)
    editor.back=W.Button(editor,344,15,97,30,"Cancel",function()
        editing=nil
        parent:Refresh()
    end,"plain")
    local choice=W.Frame(editor,20,62,421,65,c.well)
    local currentIcon=icon(choice,10,11,42)
    local currentTitle=W.Label(choice,64,6,249,28,"",15)
    local currentTypes=W.Label(choice,64,32,266,26,"",12,c.sub)
    local function cycle(n)
        local list=C.List()
        if #list<1 then return end
        local pos=1
        for i,entry in ipairs(list) do if picked==entry.id then pos=i end end
        picked=list[(pos-1+n)%#list+1].id
        parent:Refresh()
    end
    editor.prev=W.Button(choice,331,14,36,36,"<",function() cycle(-1) end)
    editor.next=W.Button(choice,374,14,36,36,">",function() cycle(1) end)
    W.Label(editor,20,142,390,22,"MODIFIER",11,c.accent)
    W.Label(editor,20,218,390,22,"MOUSE BUTTON",11,c.accent)
    editor.mods,editor.buttons={},{}
    for i,v in ipairs(modKeys) do
        editor.mods[i]=W.Button(editor,20+(i-1)*107,169,100,35,v[2],function()
            selected=v[1]..selected:sub(-1)
            parent:Refresh()
        end)
    end
    for i,label in ipairs(names) do
        editor.buttons[i]=W.Button(editor,20+(i-1)*85,244,80,35,label,function()
            selected=ns.keys[selected].modifier..i
            parent:Refresh()
        end)
    end
    editor.capture=W.Button(editor,20,293,421,34,"Press a mouse combo here",function(_,mouse)
        local key=ns.Gesture(mouse,IsShiftKeyDown(),IsControlKeyDown(),IsAltKeyDown())
        if not key then return s:Notice("Use one mouse button and at most one modifier.",c.gold) end
        selected=key
        parent:Refresh()
    end,"selected")
    editor.capture:RegisterForClicks("AnyUp")
    local conflict=W.Label(editor,21,332,418,40,"",12,c.sub,"LEFT",true)
    editor.clear=W.Button(editor,20,379,137,37,"Clear click",function()
        local nextCfg,why=C.Edit(s.draft,editing,selected,nil)
        if nextCfg then apply(nextCfg) else s:Notice(why,c.gold) end
    end)
    editor.save=W.Button(editor,167,379,274,37,"Use click",function()
        if not picked then return end
        local nextCfg,why=C.Edit(s.draft,editing,selected,picked)
        if nextCfg then apply(nextCfg) else s:Notice(why,c.gold) end
    end,"action")
    parent.editor=editor
    function parent:Refresh()
        local cfg=s.draft
        local effective=ns.Effective(cfg)
        local plan,list=C.Suggest(cfg),C.List()
        view:SetShown(not editing)
        editor:SetShown(editing~=nil)
        W.Style(parent.restore,"plain",nil,cfg.dispelOrder~=ns.defaultPriority)
        parent.hints:SetOn(cfg.showHints)
        description:SetText(cfg.debuffMode=="off" and "Debuffs are off. Turn them on under Auras to see cleanse hints." or
            "C, S and A mean Ctrl, Shift and Alt. L, R and M are mouse buttons. A gold mark pairs the click with an effect.")
        local first
        for i,row in ipairs(self.priority) do
            local letter=cfg.dispelOrder:sub(i,i)
            local kind=C.names[letter]
            local key=C.Key(effective,kind)
            local tint=C.tones[letter]
            W.Paint(row.mark,tint)
            row.type:SetText(kind)
            W.Ink(row.type,tint)
            row.key:SetText(key and ns.keys[key].label or "—")
            if not first and key then first=kind.."    →    "..ns.keys[key].label end
        end
        if editing then
            local spell=ns.Catalog.Get(picked)
            local mapped=cfg.bindings[selected]
            editHeading:SetText(editing==1 and "First cleanse click" or "Second cleanse click")
            currentIcon:SetTexture(spell and (spell.icon or 134400) or nil)
            currentTitle:SetText(spell and spell.label or "No learned cleanse")
            currentTypes:SetText(spell and C.Covers(picked) or "")
            W.Style(editor.prev,"plain",nil,#list>1)
            W.Style(editor.next,"plain",nil,#list>1)
            local key=ns.keys[selected]
            for i,b in ipairs(editor.mods) do W.Style(b,key.modifier==modKeys[i][1] and "selected" or "plain") end
            for i,b in ipairs(editor.buttons) do W.Style(b,selected:sub(-1)==tostring(i) and "selected" or "plain") end
            local proposal,why=C.Edit(cfg,editing,selected,picked)
            local chosen=cfg[field(editing)]
            local possible=proposal and ns.Differences(cfg,proposal)>0
            W.Style(editor.save,"action","Use "..key.label,spell~=nil and possible==true)
            W.Style(editor.clear,"plain",nil,C.Covers(cfg.bindings[chosen])~=nil)
            conflict:SetText(why or (key.label.."    ·    "..ns.SpellLabel(mapped)))
            W.Ink(conflict,(why or (mapped and mapped~=picked)) and c.gold or c.sub)
            return
        end
        local count=0
        for i,card in ipairs(cards) do
            local key=cfg[field(i)]
            local current=cfg.bindings[key]
            local set=C.Covers(current)~=nil
            local id=set and current or plan[i]
            local spell=ns.Catalog.Get(id)
            local changed=plan[i] and plan[i]~=current
            if changed then count=count+1 end
            card.icon:SetTexture(spell and (spell.icon or 134400) or nil)
            card.number:SetShown(not spell)
            card.title:SetText(spell and spell.label or (set and "Spell unavailable" or (i==2 and "Optional second click" or "No cleanse learned")))
            card.types:SetText(set and (C.Covers(id) or "") or current and "Click already in use" or
                (spell and ("Suggested   ·   "..C.Covers(id)) or (#list>0 and "Choose a spell" or "Check your spellbook")))
            W.Ink(card.types,current and (not set or not spell) and c.gold or (set and c.accent or c.sub))
            card.key:SetText(ns.keys[key].label)
            W.Paint(card.badge.paint,set and c.active or c.muted)
            W.Ink(card.key,set and c.accent or c.ink)
            W.Style(card,"dark",nil,set or #list>0)
        end
        intro:SetText(#list>0 and "Select a spell row to change its spell or mouse button." or "No supported friendly dispel found in your spellbook.")
        local txt=#list==0 and "No suggested clicks" or (count>0 and
            (count==1 and "Use suggested click" or "Use both suggestions") or "Your clicks are set")
        W.Style(parent.setup,count>0 and "action" or "plain",txt,count>0)
        example:SetText(first or "Add a cleanse to see its click here.")
    end
end
