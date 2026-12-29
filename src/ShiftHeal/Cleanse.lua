-- The spellbook controls what can be assigned. The type list is only a
-- suggestion for the public, friendly, direct dispels in Forever 1.60.1.
local _,ns=...
local C={}
ns.Cleanse=C
C.names={M="Magic",C="Curse",D="Disease",P="Poison",O="Other"}
C.tones={M=ns.colors.power,C=ns.colors.iris,D=ns.colors.gold,P=ns.colors.accent,O=ns.colors.sub}
local code={Magic="M",Curse="C",Disease="D",Poison="P"}
local ordered={
    {4987,"MDP"}, {1152,"DP"}, -- Paladin
    {988,"M"}, {527,"M"}, {552,"D"}, {528,"D"}, -- Priest
    {2782,"C"}, {2893,"P"}, {8946,"P"}, -- Druid
    {475,"C"}, -- Mage
    {2870,"D"}, {526,"P"}, -- Shaman
}
local types,compact={},{}
for _,row in ipairs(ordered) do types[row[1]]=row[2] end
for _,g in ipairs(ns.gestures) do
    local prefix=({[""]="",["shift-"]="S+",["ctrl-"]="C+",["alt-"]="A+"})[g.modifier]
    compact[g.key]=prefix..({"L","R","M","4","5"})[tonumber(g.key:sub(-1))]
end

function C.Priority(cfg,kind)
    local place=(cfg.dispelOrder or ns.defaultPriority):find(code[kind] or "O",1,true)
    return place
end

function C.Describe(sequence,separator)
    local text={}
    for id in sequence:gmatch(".") do text[#text+1]=C.names[id] end
    return table.concat(text,separator or "  ·  ")
end

function C.Covers(id)
    return types[id] and C.Describe(types[id]) or nil
end

-- Unit buttons receive the revalidated effective map, never a proposed
-- shortcut. This lookup only paints text. It cannot pick a secure action.
local function matches(map,key,k)
    local t=types[map[key]]
    return t and t:find(k,1,true)
end
function C.Key(cfg,kind)
    local k=code[kind]
    if not k then return end
    local map=cfg.bindings
    if matches(map,cfg.cleanseA,k) then return cfg.cleanseA end
    if matches(map,cfg.cleanseB,k) then return cfg.cleanseB end
    for _,g in ipairs(ns.gestures) do
        if matches(map,g.key,k) then return g.key end
    end
end

function C.Hint(cfg,kind)
    if cfg.showHints==false then return nil end
    local key=C.Key(cfg,kind)
    return key and compact[key] or nil
end

function C.List()
    local out={}
    for _,row in ipairs(ordered) do
        local spell=ns.Catalog.Get(row[1])
        if spell then out[#out+1]=spell end
    end
    return out
end

-- Pick broad coverage first within a type. Retain both higher and lower
-- learned alternatives in the picker. Do not suggest a redundant second cast.
function C.Suggest(cfg)
    local book=C.List()
    local covered,plan={},{}
    -- Preserve explicit choices and intentional lower ranks. With one slot
    -- filled the other suggestion must add coverage, never change that slot.
    for i,key in ipairs({cfg.cleanseA,cfg.cleanseB}) do
        local id=cfg.bindings[key]
        if types[id] and ns.Catalog.Get(id) then
            plan[i]=id
            for k in types[id]:gmatch(".") do covered[k]=true end
        end
    end
    for tag in cfg.dispelOrder:gmatch(".") do
        if plan[1] and plan[2] then break end
        if not covered[tag] then
            for _,spell in ipairs(book) do
                local t=types[spell.id]
                if t:find(tag,1,true) then
                    plan[plan[1] and 2 or 1]=spell.id
                    for k in t:gmatch(".") do covered[k]=true end
                    break
                end
            end
        end
    end
    return plan
end

-- Reorder the cues independently of any existing button assignments.
function C.Move(order,position,direction)
    local j=position+direction
    if position<1 or position>#order or j<1 or j>#order or math.abs(direction)~=1 then return order end
    local i=math.min(position,j)
    return order:sub(1,i-1)..order:sub(i+1,i+1)..order:sub(i,i)..order:sub(i+2)
end

-- Stage an exact ID on a specific gesture. Leave any unrelated spell on
-- the old key alone. The UI lists all affected bindings before a replacement.
function C.Edit(cfg,slot,key,id)
    if slot~=1 and slot~=2 then return nil,"Choose a cleanse slot." end
    if not ns.keys[key] then return nil,"Choose one of the five buttons." end
    if id and (not types[id] or not ns.Catalog.Get(id)) then return nil,"Choose a learned cleanse." end
    local field=slot==1 and "cleanseA" or "cleanseB"
    local other=slot==1 and "cleanseB" or "cleanseA"
    local old=cfg[field]
    local out=ns.Copy(cfg)
    if not id then
        if not types[out.bindings[old]] then return nil,"This click has no cleanse to remove." end
        out.bindings[old]=nil
        return out
    end
    if key==out[other] then
        if types[out.bindings[key]] then return nil,"The other cleanse uses that click. Move it first." end
        out[other]=old
    end
    if old~=key and types[out.bindings[old]] then out.bindings[old]=nil end
    out[field]=key
    out.bindings[key]=id
    return out
end
