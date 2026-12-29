-- All layout editing uses local examples, never a live protected unit button.
local _, ns = ...
local W, P, c = ns.Widgets, ns.Practice, ns.colors

local function gridShape(cfg, count, columns)
    local lines=math.ceil(count/columns)
    return (cfg.width+cfg.gap)*columns-cfg.gap,(cfg.height+cfg.gap)*lines-cfg.gap
end

local function populatePreview(view)
    local stack=W.Frame(view,0,0,1,1)
    local rows,tiles={},{}
    for i=1,5 do
        rows[i]=P.Bar(stack,0,0,165,46)
        W.Paint(rows[i].paint,c.muted)
    end
    -- A small raid preview shows geometry rather than 40 unreadable names.
    for i=1,40 do
        local tile=W.Frame(stack,0,0,1,1,c.line)
        tile.bar=W.Fill(tile,0,0,1,1,c.active,"ARTWORK")
        tile.mp=W.Fill(tile,0,0,1,1,c.power,"OVERLAY")
        tiles[i]=tile
    end
    return function(cfg,raid)
        local count,columns=raid and 40 or 5,raid and cfg.columns or 1
        local width,height=gridShape(cfg,count,columns)
        local scale=math.min(raid and 1 or 1.35,394/width,238/height)
        stack:ClearAllPoints()
        stack:SetScale(scale)
        stack:SetSize(width,height)
        stack:SetPoint("CENTER",view,"CENTER")
        for i,row in ipairs(rows) do
            row:SetShown(not raid)
            if not raid then
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT",stack,"TOPLEFT",0,-(i-1)*(cfg.height+cfg.gap))
                P.Paint(row,i,cfg,cfg.width,cfg.height)
            end
        end
        for i,tile in ipairs(tiles) do
            tile:SetShown(raid)
            if raid then
                local x,y=(i-1)%columns,math.floor((i-1)/columns)
                tile:ClearAllPoints()
                W.Anchor(tile,stack,x*(cfg.width+cfg.gap),y*(cfg.height+cfg.gap),cfg.width,cfg.height)
                local fill=(42+((i*11+7)%59))/100
                tile.bar:SetSize(cfg.width*fill,cfg.height)
                W.Paint(tile.bar,ns.palettes[cfg.palette])
                tile.mp:ClearAllPoints()
                W.Anchor(tile.mp,tile,0,cfg.height-3,cfg.width*(.4+fill*.52),3)
                tile.mp:SetShown(cfg.showPower)
            end
        end
        return width,height
    end
end

function ns.BuildLayout(parent, s)
    local tools=W.Frame(parent,0,0,416,436,c.panel)
    local model=W.Frame(parent,432,0,464,436,c.panel)
    local tabs,pages,controls={},{},{}
    local tab,raid=1,false
    local repaint
    for i,name in ipairs({"Size","Readouts","Position","Signals"}) do
        tabs[i]=W.Button(tools,18+(i-1)*96,17,91,35,name,function()
            tab=i
            repaint()
        end)
        pages[i]=W.Frame(tools,18,68,379,354)
    end
    local function change(key,value)
        if s.draft[key]==value then return end
        if key=="columns" then raid=true end
        s:Modify(function(d) d[key]=value end,"Layout updated in draft.")
    end
    local function toggle(p,y,w,title,key,x)
        local button=W.Switch(p,x or 0,y,w,title,function() change(key,not s.draft[key]) end)
        controls[key]=button
    end
    local function step(p,y,title,key)
        controls[key]=W.Step(p,0,y,379,title,key,change)
    end

    local size=pages[1]
    W.Label(size,0,2,370,21,"BAR SIZE",11,c.accent)
    step(size,32,"Width","width")
    step(size,78,"Height","height")
    step(size,124,"Space between bars","gap")
    step(size,170,"Raid columns","columns")
    step(size,216,"Text size","textSize")
    W.Label(size,0,264,379,29,"Type a value and press Enter, or use the wheel.",13,c.sub)
    local function preset(values)
        s:Modify(function(d)
            for k,v in pairs(values) do d[k]=v end
        end,"Size preset applied to draft.")
    end
    local presets={
        {"Compact",{width=126,height=33,textSize=11,gap=2,columns=5}},
        {"Comfort",{width=164,height=44,textSize=13,gap=4,columns=5}},
        {"Large text",{width=212,height=56,textSize=17,gap=6,columns=4}},
    }
    for i,item in ipairs(presets) do
        W.Button(size,(i-1)*128,306,123,36,item[1],function() preset(item[2]) end)
    end

    local look=pages[2]
    W.Label(look,0,2,372,21,"HEALTH DISPLAY",11,c.accent)
    local displays,tones={},{}
    for i,item in ipairs({{"Percent","percent"},{"Missing","missing"},{"No number","none"}}) do
        displays[item[2]]=W.Button(look,(i-1)*128,32,123,35,item[1],function()
            change("healthText",item[2])
        end)
    end
    W.Label(look,0,83,372,21,"FILL COLOR",11,c.accent)
    for i,key in ipairs({"jade","sky","iris","amber"}) do
        local button=W.Button(look,(i-1)*96,111,91,48,key:sub(1,1):upper()..key:sub(2),function()
            change("palette",key)
        end)
        W.Fill(button,4,39,83,6,ns.palettes[key],"ARTWORK")
        tones[key]=button
    end
    toggle(look,181,379,"Show power strip","showPower")
    toggle(look,226,379,"Show range state","showRange")
    W.Label(look,1,276,375,66,"Far means the client reported out of range. A question mark means it could not confirm range. This check is separate from any one spell.",13,c.sub,"LEFT",true)

    local place=pages[3]
    W.Label(place,0,2,379,21,"SHOW HEALING BARS",11,c.accent)
    toggle(place,31,379,"When solo","showSolo")
    toggle(place,75,379,"In a party","showParty")
    toggle(place,119,379,"In a raid","showRaid")
    W.Label(place,0,172,379,22,"FROM TOP LEFT OF SCREEN",11,c.accent)
    step(place,205,"Right","x")
    step(place,249,"Down","y")
    W.Button(place,0,306,379,36,"Move a sample on screen",function() s:MoveExample(raid) end)

    local signals=pages[4]
    W.Label(signals,0,2,378,21,"OPTIONAL SIGNALS",11,c.accent)
    toggle(signals,31,379,"Incoming heals","showIncoming")
    W.Label(signals,5,70,370,50,"A mint strip shows incoming healing relative to maximum health. A separate gold strip shows absorbs.",13,c.sub,"LEFT",true)
    toggle(signals,127,379,"Raid debuffs","showDispel")
    W.Label(signals,5,166,370,52,"The violet edge marks a debuff in your dispel filter. It does not check range, mana or cooldowns.",13,c.sub,"LEFT",true)
    toggle(signals,224,379,"High threat","showThreat")
    W.Label(signals,5,263,370,64,"The red edge marks a high threat state. Some information can be unavailable during combat.",13,c.sub,"LEFT",true)
    parent.move=place

    W.Label(model,20,11,202,40,"Layout preview",20)
    local partyBtn=W.Button(model,249,15,92,32,"Party",function() raid=false; repaint() end)
    local raidBtn=W.Button(model,349,15,94,32,"Raid",function() raid=true; repaint() end)
    local view=W.Frame(model,18,68,428,270,c.well)
    local populate=populatePreview(view)
    local dimension=W.Label(model,20,347,424,28,"",15,c.ink)
    local detail=W.Label(model,20,377,424,43,"",13,c.sub,"LEFT",true)
    repaint=function()
        local cfg=s.draft
        for i,page in ipairs(pages) do
            page:SetShown(i==tab)
            W.Style(tabs[i],i==tab and "selected" or "plain")
        end
        for k,ctrl in pairs(controls) do
            if ns.limits[k] then ctrl:SetNumberValue(cfg[k]) else ctrl:SetOn(cfg[k]) end
        end
        for k,b in pairs(displays) do W.Style(b,k==cfg.healthText and "selected" or "plain") end
        for k,b in pairs(tones) do W.Style(b,k==cfg.palette and "selected" or "plain") end
        W.Style(partyBtn,not raid and "selected" or "plain")
        W.Style(raidBtn,raid and "selected" or "plain")
        local width,height=populate(cfg,raid)
        dimension:SetText((raid and "40 player slots" or "5 player slots").."   ·   "..width.." × "..height.." UI units")
        local shown=(raid and cfg.showRaid) or (not raid and cfg.showParty)
        detail:SetText(shown and "Scaled sample. Live bars stay within the screen and use your selected visibility settings." or
            "This layout is hidden in Position. You can still adjust its appearance here.")
    end
    parent.Refresh=repaint
    parent.controls,parent.tabs,parent.views=controls,tabs,{partyBtn,raidBtn}
    parent.tones,parent.displays=tones,displays
end

function ns.BuildMoveExample(s,raid)
    if not s.sample then
        local ghost=CreateFrame("Frame",nil,UIParent)
        ghost:SetFrameStrata("DIALOG")
        ghost:SetMovable(true)
        ghost:SetClampedToScreen(true)
        ghost:EnableMouse(true)
        ghost:RegisterForDrag("LeftButton")
        ghost:SetScript("OnDragStart",function(self) if not ns.InCombat() then self:StartMoving() end end)
        ghost:SetScript("OnDragStop",function(self) self:StopMovingOrSizing() end)
        ghost:SetScript("OnHide",function(self) self:StopMovingOrSizing() end)
        ghost.bg=ghost:CreateTexture(nil,"BACKGROUND")
        ghost.bg:SetAllPoints(ghost)
        W.Paint(ghost.bg,c.active,.90)
        ghost.band=W.Fill(ghost,0,0,1,3,c.accent,"ARTWORK")
        ghost.text=W.Label(ghost,4,0,1,32,"Drag",14,c.ink,"CENTER")
        local menu=W.Frame(UIParent,0,0,408,80,c.panel)
        menu:ClearAllPoints()
        menu:SetPoint("BOTTOM",UIParent,"BOTTOM",0,32)
        menu:SetFrameStrata("FULLSCREEN_DIALOG")
        menu:EnableMouse(true)
        W.Label(menu,13,5,381,26,"Drag the sample to position your bars.",14,c.ink,"CENTER")
        local function finish(keep)
            if ns.InCombat() then return end
            ghost:StopMovingOrSizing()
            local x=math.floor((ghost:GetLeft() or 0)+.5)
            local y=math.floor(UIParent:GetHeight()-(ghost:GetTop() or 0)+.5)
            ghost:Hide()
            menu:Hide()
            s:Show()
            if keep then
                s:Modify(function(d)
                    d.x=math.min(4096,math.max(0,x))
                    d.y=math.min(4096,math.max(0,y))
                end,"New position in draft.")
            end
        end
        menu.cancel=W.Button(menu,14,36,183,32,"Cancel",function() finish(false) end)
        menu.use=W.Button(menu,206,36,188,32,"Keep in draft",function() finish(true) end,"action")
        s.sample,s.moveMenu=ghost,menu
    end
    local cfg=s.draft
    local w,h=gridShape(cfg,raid and 40 or 5,raid and cfg.columns or 1)
    local scale=math.min(1,UIParent:GetWidth()/w,UIParent:GetHeight()/h)
    w,h=w*scale,h*scale
    s:Hide()
    local ghost=s.sample
    ghost:ClearAllPoints()
    W.Anchor(ghost,UIParent,math.min(cfg.x,UIParent:GetWidth()-w),math.min(cfg.y,UIParent:GetHeight()-h),w,h)
    ghost.band:SetWidth(w)
    ghost.text:SetWidth(math.max(1,w-8))
    ghost:Show()
    s.moveMenu:Show()
end
