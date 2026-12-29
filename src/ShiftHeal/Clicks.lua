-- Editing a binding only changes the staged map. A different spell cannot
-- displace an existing choice until the player reviews the exact change.
local _, ns = ...
local W, c = ns.Widgets, ns.colors
local modifiers = {
    {key="", label="Plain"}, {key="shift-", label="Shift"},
    {key="ctrl-", label="Ctrl"}, {key="alt-", label="Alt"},
}

function ns.SpellLabel(id)
    if not id then return "Unassigned" end
    local entry=ns.Catalog.Get(id)
    return entry and entry.label or ("Unavailable #"..id)
end

local function normalize(text)
    return (strlower or string.lower)((text or ""):gsub("^%s+",""):gsub("%s+$",""))
end

function ns.BuildClicks(parent, s)
    local inputs=W.Frame(parent,0,0,336,436,c.panel)
    local book=W.Frame(parent,352,0,544,436,c.panel)
    local selected,searchText,offset="1","",0
    local rows, tabs, spells, results={},{},{},{}
    local paintList, refresh
    W.Label(inputs,18,12,195,32,"Mouse buttons",19)
    local assigned=W.Label(inputs,216,15,100,28,"",12,c.accent,"RIGHT")
    local target=W.Label(book,18,12,344,32,"",19)
    local clear=W.Button(book,387,13,139,30,"Remove spell",function()
        local key=selected
        if not s.draft.bindings[key] then return end
        s:Modify(function(cfg) cfg.bindings[key]=nil end,ns.keys[key].label.." cleared in draft.")
    end,"quiet")

    local function selectKey(key)
        selected=key
        parent.selected=key
        refresh()
    end
    for i,mod in ipairs(modifiers) do
        tabs[i]=W.Button(inputs,18+(i-1)*76,55,72,31,mod.label,function()
            selectKey(mod.key..selected:sub(-1))
        end)
    end
    for i=1,5 do
        local n=tostring(i)
        local b=W.Button(inputs,18,99+(i-1)*54,300,49,"",function()
            selectKey(ns.keys[selected].modifier..n)
        end,"dark")
        b.stripe=W.Fill(b,0,0,3,49,c.accent,"ARTWORK")
        b.cap=W.Frame(b,12,8,36,33,c.muted)
        W.Fill(b.cap,1,31,34,2,c.line,"BORDER")
        b.letter=W.Label(b.cap,0,0,36,31,({"L","R","M","4","5"})[i],15,c.ink,"CENTER")
        b.name=W.Label(b,61,3,202,21,ns.keys[n].button,14)
        b.action=W.Label(b,61,22,213,22,"",12,c.sub)
        b.glyph=W.Label(b,270,3,22,42,">",15,c.accent,"CENTER")
        rows[i]=b
    end
    local capture=W.Button(inputs,18,377,300,40,"Press a mouse combo here",function(_,mouse)
        local key=ns.Gesture(mouse,IsShiftKeyDown(),IsControlKeyDown(),IsAltKeyDown())
        if key then
            selectKey(key)
            s:Notice(ns.keys[key].label.." selected. Pick a spell.",c.accent)
        else
            s:Notice("Choose a button with at most one modifier.",c.gold)
        end
    end,"plain")
    capture:RegisterForClicks("AnyUp")
    capture:HookScript("OnEnter",function()
        s:Notice("Press your mouse button here. Side buttons often map to Back and Forward.",c.ink)
    end)
    capture:HookScript("OnLeave",function()
        s:Notice("Choose a spell for "..ns.keys[selected].label..".")
    end)

    local search=W.Input(book,18,54,508,36,"Search learned spells by name, rank or ID",function(text)
        searchText=normalize(text)
        offset=0
        paintList()
    end)
    search:SetScript("OnEscapePressed",function(self)
        self:SetText("")
        self:ClearFocus()
        searchText,offset="",0
        paintList()
    end)
    local noSpells=W.Label(book,43,136,458,107,"",15,c.sub,"CENTER",true)
    local tally=W.Label(book,20,381,272,32,"",13,c.sub)
    local back,more
    local function choose(id)
        local key,prior=selected,s.draft.bindings[selected]
        local entry=ns.Catalog.Get(id)
        if not entry or prior==id then return end
        search:ClearFocus()
        local text=entry.label
        local function assign()
            local current=ns.Catalog.Get(id)
            if not current or current.label~=text or s.draft.bindings[key]~=prior then
                return s:Notice("The spell or assignment changed. Choose it again.",c.gold)
            end
            s:Modify(function(cfg) cfg.bindings[key]=id end,ns.keys[key].label.." updated in draft.")
        end
        if prior then
            s:Confirm("Replace "..ns.keys[key].label.."?",ns.SpellLabel(prior).."  →  "..text..
                "\nOnly this draft assignment will change.","Replace",assign)
        else
            assign()
        end
    end
    for i=1,6 do
        local col,row=(i-1)%2,math.floor((i-1)/2)
        local b=W.Button(book,18+col*258,105+row*90,250,81,"",function(self)
            if self.id then choose(self.id) end
        end,"dark")
        b.icon=b:CreateTexture(nil,"ARTWORK")
        b.border=W.Fill(b,12,17,47,47,c.line,"BORDER")
        b.line=W.Fill(b,0,0,250,2,c.accent,"ARTWORK")
        W.Anchor(b.icon,b,14,19,43,43)
        b.icon:SetTexCoord(.08,.92,.08,.92)
        b.text=W.Label(b,71,6,168,43,"",14,c.ink,"LEFT",true)
        b.detail=W.Label(b,71,46,168,24,"",12,c.sub)
        b:HookScript("OnEnter",function(self)
            local spell=ns.Catalog.Get(self.id)
            if spell then s:Notice(spell.label.."    ·    #"..spell.id,c.ink) end
        end)
        b:HookScript("OnLeave",function()
            if not s.prompt:IsShown() then s:Notice("Choose a spell for "..ns.keys[selected].label..".") end
        end)
        spells[i]=b
    end
    local function advance(direction)
        local last=math.max(0,math.floor((#results-1)/6)*6)
        offset=math.max(0,math.min(last,offset+direction*6))
        paintList()
    end
    back=W.Button(book,351,381,82,32,"Previous",function() advance(-1) end)
    more=W.Button(book,441,381,85,32,"Next",function() advance(1) end)
    book:EnableMouseWheel(true)
    book:SetScript("OnMouseWheel",function(_,delta) advance(delta>0 and -1 or 1) end)
    paintList=function()
        local available,reason=ns.Catalog.List()
        results={}
        for _,spell in ipairs(available) do
            if searchText=="" or normalize(spell.label):find(searchText,1,true)
                or tostring(spell.id):find(searchText,1,true) then
                results[#results+1]=spell
            end
        end
        if offset>=#results then offset=0 end
        local prior=s.draft.bindings[selected]
        for i,b in ipairs(spells) do
            local spell=results[i+offset]
            b:SetShown(spell~=nil)
            b.id=spell and spell.id
            if spell then
                local chosen=prior==spell.id
                b.text:SetText(spell.name or spell.label)
                b.icon:SetTexture(spell.icon or 134400)
                local detail=spell.rank or (ns.Cleanse.Covers(spell.id) and "Cleanse") or ""
                if detail~="" then detail=detail.."    ·    " end
                b.detail:SetText(detail..(chosen and "Assigned" or ("#"..spell.id)))
                b.line:SetShown(chosen)
                W.Paint(b.border,chosen and c.accent or c.line)
                W.Ink(b.detail,chosen and c.accent or c.sub)
                W.Style(b,chosen and "selected" or "dark")
            end
        end
        noSpells:SetShown(#results==0)
        if #results==0 then
            noSpells:SetText(#available==0 and (reason or "Spellbook unavailable. You can still open Practice.") or
                "No matching spells. Try another name or clear your search.")
            tally:SetText("0 matches")
        else
            tally:SetText((offset+1).."–"..math.min(offset+6,#results).." of "..#results.." helpful spells")
        end
        W.Style(back,"plain",nil,offset>0)
        W.Style(more,"plain",nil,offset+6<#results)
    end
    refresh=function()
        local mod=ns.keys[selected].modifier
        local count=0
        for _,g in ipairs(ns.gestures) do
            if s.draft.bindings[g.key] then count=count+1 end
        end
        assigned:SetText(count.." / "..#ns.gestures.." set")
        for i,m in ipairs(modifiers) do W.Style(tabs[i],mod==m.key and "selected" or "plain") end
        for i,b in ipairs(rows) do
            local k=mod..i
            local id=s.draft.bindings[k]
            W.Style(b,selected==k and "selected" or "dark")
            b.stripe:SetShown(k==selected)
            b.glyph:SetShown(k==selected)
            W.Paint(b.cap.paint,k==selected and c.accent or c.muted)
            W.Ink(b.letter,k==selected and c.darkInk or c.ink)
            b.action:SetText(ns.SpellLabel(id))
            W.Ink(b.action,id and (ns.Catalog.Get(id) and c.accent or c.gold) or c.sub)
        end
        target:SetText("Spell for "..ns.keys[selected].label)
        W.Style(clear,"plain",nil,s.draft.bindings[selected]~=nil)
        paintList()
    end
    parent.Refresh=refresh
    parent.rows,parent.mods,parent.spells,parent.search=rows,tabs,spells,search
    parent.capture,parent.clear,parent.back,parent.more=capture,clear,back,more
    parent.selected=selected
end
