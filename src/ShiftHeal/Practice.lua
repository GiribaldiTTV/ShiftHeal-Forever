-- Local examples have no unit tokens. They are always ordinary, unprotected
-- buttons. A rehearsal produces a description and no game action.
local _, ns = ...
local W, c, P = ns.Widgets, ns.colors, {}
ns.Practice = P
local examples = {
    {name="You", hp=87, power=74},
    {name="Mira", hp=34, power=52},
    {name="Oren", hp=68, power=86, range="unknown"},
    {name="Tavi", hp=55, power=28, range="far"},
    {name="Sol", offline=true},
}

function P.Bar(parent, x, y, w, h, callback)
    local row = W.Frame(parent,x,y,w,h,c.well,callback and "Button" or "Frame")
    row.hp = W.Fill(row,0,0,1,h,c.active,"BORDER")
    row.mp = W.Fill(row,0,h-3,1,3,c.power,"ARTWORK")
    row.marker = W.Label(row,8,0,42,h,"",12,c.gold)
    row.unitName = W.Label(row,12,0,w-78,h,"",14)
    row.value = W.Label(row,w-78,0,68,h,"",14,c.ink,"RIGHT")
    row.edge = W.Fill(row,0,0,3,h,c.accent,"ARTWORK")
    row.edge:Hide()
    row.incoming = W.Fill(row,0,h-7,1,2,c.accent,"ARTWORK")
    row.debuff = W.Fill(row,0,0,3,h,c.iris,"ARTWORK")
    row.threat = W.Fill(row,w-3,0,3,h,c.danger,"ARTWORK")
    row.good,row.bad={},{}
    for j=1,3 do
        for _,list in ipairs({row.good,row.bad}) do
            local tile=W.Frame(row,0,0,14,14,c.well)
            tile.caption=W.Label(tile,0,0,14,14,"",10,c.ink,"CENTER")
            tile.strip=W.Fill(tile,0,13,14,1,list==row.good and c.accent or c.danger,"ARTWORK")
            tile.cap=W.Fill(tile,0,0,14,1,c.gold,"ARTWORK")
            list[j]=tile
        end
    end
    row.cue=W.Label(row,0,0,38,15,"",11,c.gold,"CENTER")
    if callback then
        row:RegisterForClicks("AnyUp")
        row:SetScript("OnClick",function(self,mouse)
            local key=ns.Gesture(mouse,IsShiftKeyDown(),IsControlKeyDown(),IsAltKeyDown())
            callback(self.index,key)
        end)
    end
    return row
end

local function resizeText(f,size)
    local path = f:GetFont()
    if path then f:SetFont(path,size,"") end
end

-- Sample initials stand in for aura icons without needing any game art or
-- player data. Show the same order, eligible type and input as the draft.
local effects={{},{M=true,D=true,P=true},{C=true,D=true},{P=true},{}}
local function sampleEffects(row,index,cfg,w,h,size)
    local geometry=ns.Copy(cfg)
    geometry.width,geometry.height,geometry.textSize=w,h,size
    local count,side,shift,font=ns.Auras.Layout(geometry)
    local good=cfg.buffMode=="off" and 0 or cfg.buffMode=="mine" and 1 or 2
    if index==5 then good=0 end
    local labels,key,slot={},nil,nil
    if count>0 and cfg.debuffMode~="off" then
        local effective=ns.Effective(cfg)
        for tag in cfg.dispelOrder:gmatch(".") do
            if effects[index][tag] then
                local kind=ns.Cleanse.names[tag]
                local assigned=ns.Cleanse.Key(effective,kind)
                if cfg.debuffMode=="all" or assigned then
                    if #labels<count then labels[#labels+1]=tag end
                    if assigned and cfg.showHints and not key then
                        slot=#labels
                        labels[slot]=tag
                        key=ns.Cleanse.Hint(effective,kind)
                    end
                end
            end
        end
    end
    local y=h-(cfg.showPower and 8 or 4)-side
    for j=1,3 do
        local function place(tile,x,tag,tint,gold)
            tile:SetShown(tag~=nil)
            if not tag then return end
            tile:ClearAllPoints()
            W.Anchor(tile,row,x,y,side,side)
            tile.caption:SetText(tag)
            tile.caption:SetSize(side,side)
            W.Ink(tile.caption,tint)
            resizeText(tile.caption,math.min(12,math.max(7,side-2)))
            tile.strip:ClearAllPoints()
            W.Anchor(tile.strip,tile,0,side,side,1)
            tile.cap:SetSize(side,1)
            tile.cap:SetShown(gold)
        end
        local x=6+(j-1)*(side+2)
        place(row.good[j],x,j<=good and j<=count and "+" or nil,c.accent,false)
        local tag=labels[j]
        place(row.bad[j],w-x-side,tag,tag and ns.Cleanse.tones[tag] or c.ink,j==slot)
    end
    row.cue:SetText(key or "")
    row.cue:ClearAllPoints()
    W.Anchor(row.cue,row,(w-38)/2,y-1,38,side+2)
    resizeText(row.cue,math.min(12,math.max(8,side-1)))
    return shift,font
end
function P.Paint(row, i, cfg, w, h, font)
    local sample=examples[i]
    row.index=i
    row:SetSize(w,h)
    local far=cfg.showRange and sample.range=="far"
    local uncertain=cfg.showRange and sample.range=="unknown"
    row.hp:SetSize(math.max(1,w*(sample.hp or 0)/100),h)
    W.Paint(row.hp,ns.palettes[cfg.palette],far and 0.42 or 1)
    row.hp:SetShown(not sample.offline)
    row.mp:ClearAllPoints()
    W.Anchor(row.mp,row,0,h-3,math.max(1,w*(sample.power or 0)/100),3)
    row.mp:SetShown(cfg.showPower and not sample.offline)
    local marker=far and "Far" or uncertain and "?" or ""
    row.marker:SetText(marker)
    W.Ink(row.marker,far and c.gold or c.ink)
    local text=""
    if sample.offline then
        text="Offline"
    elseif cfg.healthText=="percent" then
        text=sample.hp.."%"
    elseif cfg.healthText=="missing" then
        text="-"..(100-sample.hp)*10
    end
    local size=math.min(font or cfg.textSize,math.floor(w/9),h-6)
    local shift
    shift,size=sampleEffects(row,i,cfg,w,h,size)
    local labelHeight=h-2*shift
    local inset=marker=="" and 8 or far and 34 or 22
    local right=sample.offline and 52 or text=="" and 0 or math.ceil(size*2.8)
    row.unitName:ClearAllPoints()
    W.Anchor(row.unitName,row,inset,0,math.max(w-inset-right-10,24),labelHeight)
    row.unitName:SetText(sample.name)
    row.value:ClearAllPoints()
    W.Anchor(row.value,row,w-right-8,0,math.max(right,1),labelHeight)
    row.value:SetText(text)
    W.Ink(row.unitName,sample.offline and c.sub or c.ink)
    W.Ink(row.value,sample.offline and c.sub or c.ink)
    resizeText(row.unitName,size)
    resizeText(row.value,sample.offline and math.min(size,13) or size)
    row.marker:SetHeight(labelHeight)
    resizeText(row.marker,math.min(size,12))
    row.edge:SetHeight(h)
    row.incoming:ClearAllPoints()
    W.Anchor(row.incoming,row,0,h-(cfg.showPower and 7 or 3),w*.23,2)
    row.incoming:SetShown(cfg.showIncoming and i==2)
    row.debuff:SetHeight(h)
    row.debuff:SetShown(cfg.showDispel and i==3)
    row.threat:ClearAllPoints()
    W.Anchor(row.threat,row,w-3,0,3,h)
    row.threat:SetShown(cfg.showThreat and i==1)
end

-- No synthetic name ever becomes a saved spell ID. In an empty setup the
-- player can still discover the practice surface before choosing a real spell.
function P.Resolve(settings, index, key)
    local example=examples[index]
    local gesture=ns.keys[key]
    if not example or not gesture then return "Use one modifier at a time.",false end
    if example.offline then return example.name.." is offline. No action.",false end
    local id=settings.bindings[key]
    local action
    if not id then
        if key=="1" and not next(settings.bindings) then action="Sample mend"
        else return gesture.label.." has no assignment.",false end
    else
        local entry=ns.Catalog.Get(id)
        if not entry then return gesture.label.." needs an available spell.",false end
        action=entry.label
    end
    local range=example.range
    local suffix=range=="far" and "  ·  Out of range" or range=="unknown" and "  ·  Range unknown" or ""
    return action.."  →  "..example.name..suffix,true
end

function P.Build(parent, s)
    local panel=W.Frame(parent,0,0,430,436,c.panel)
    W.Label(panel,20,14,237,34,"Sample party",20)
    W.Label(panel,252,15,158,32,"NO LIVE CASTS",11,c.accent,"RIGHT")
    W.Label(panel,20,52,390,21,"Click any row with the gesture you want to check.",13,c.sub)
    local right=W.Frame(parent,446,0,450,436,c.panel)
    local title=W.Label(right,20,14,292,34,"Your assignments",20)
    local hint=W.Label(right,20,48,410,35,"",13,c.sub,"LEFT",true)
    local rows,buttons,ordered={},{},{}
    local selected,offset=2,0
    local result=W.Frame(right,18,325,414,93,c.well)
    local resultTitle=W.Label(result,14,7,386,23,"PRACTICE RESULT",11,c.accent)
    local resultText=W.Label(result,14,29,386,54,"",15,c.ink,"LEFT",true)
    local function highlight()
        for i,r in ipairs(rows) do r.edge:SetShown(i==selected) end
    end
    local function try(index,key)
        selected=index
        highlight()
        local text,ok=P.Resolve(s.draft,index,key)
        resultTitle:SetText(ns.keys[key] and ("SAMPLE  /  "..ns.keys[key].label) or "SAMPLE")
        resultText:SetText(text)
        W.Ink(resultTitle,ok and c.accent or c.gold)
    end
    for i=1,5 do rows[i]=P.Bar(panel,20,88+(i-1)*60,390,52,try) end
    W.Label(panel,20,388,390,37,"+ Buff   ·   M Magic   C Curse   D Disease   P Poison\n? Range unknown    Far Out of range",12,c.sub,"LEFT",true)
    local back,more,paint
    for i=1,5 do
        local btn=W.Button(right,18,88+(i-1)*45,414,40,"",function(self)
            if self.key then try(selected,self.key) end
        end,"dark")
        btn.input=W.Label(btn,12,0,153,40,"",13,c.sub)
        btn.spell=W.Label(btn,165,0,235,40,"",13,c.ink,"RIGHT")
        buttons[i]=btn
    end
    back=W.Button(right,345,15,38,30,"<",function() offset=math.max(0,offset-5); paint() end)
    more=W.Button(right,391,15,38,30,">",function() offset=offset+5; paint() end)
    paint=function()
        if offset>=#ordered then offset=0 end
        for i,btn in ipairs(buttons) do
            local item=ordered[i+offset]
            btn:SetShown(item~=nil)
            if item then
                btn.key=item.key
                btn.input:SetText(ns.keys[item.key].label)
                btn.spell:SetText(item.text)
                W.Ink(btn.spell,item.valid and c.ink or c.gold)
            end
        end
        back:SetShown(#ordered>5)
        more:SetShown(#ordered>5)
        W.Style(back,"plain",nil,offset>0)
        W.Style(more,"plain",nil,offset+5<#ordered)
    end
    function parent:Refresh()
        ordered={}
        for _,g in ipairs(ns.gestures) do
            local id=s.draft.bindings[g.key]
            if id then
                local found=ns.Catalog.Get(id)
                ordered[#ordered+1]={key=g.key,text=found and found.label or "Unavailable",valid=found~=nil}
            end
        end
        if #ordered==0 then
            title:SetText("Example click")
            ordered[1]={key="1",text="Sample mend",valid=true}
            hint:SetText("This example stays here. Choose a spell in Clicks to try your own setup.")
        else
            title:SetText("Your assignments")
            hint:SetText("Pick an assignment to try it on the highlighted row.")
        end
        for i,r in ipairs(rows) do P.Paint(r,i,s.draft,390,52,16) end
        paint()
        highlight()
        resultTitle:SetText("PRACTICE RESULT")
        W.Ink(resultTitle,c.accent)
        resultText:SetText("Try a click to see the spell and recipient.")
    end
    parent.rows,parent.choices=rows,buttons
    parent.outcome=resultText
end
