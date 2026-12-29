-- These are invented rank names and IDs. No client state is consulted.
local root=os.getenv("SHIFT_SOURCE") or "src/ShiftHeal"
local host=assert(loadfile("tools/preview_frames.lua"))(1280,800)
local ns={}
for _,module in ipairs({"Core","Widgets","Ranks"}) do
    assert(loadfile(root.."/"..module..".lua"))("ShiftHeal",ns)
end
local rows,byID={},{}
ns.Catalog={List=function() return rows end,Get=function(id) return byID[id] end}
ns.runtime={ready=true}
local R=ns.Ranks
local function add(id,name,rank,line,low,icon)
    local entry={id=id,name=name,rank=rank,line=line,lowRank=low,icon=icon,
        label=name..(rank and " ("..rank..")" or "")}
    rows[#rows+1]=entry
    byID[id]=entry
    return entry
end
local function reset()
    rows,byID={},{}
    R.remembered,R.learned={},{}
    ns.current=ns.Defaults()
    ns.current.bindings={["4"]=9009,["5"]=9009,["alt-1"]=9009}
end
local function expect(count)
    local plan=R.Plan(ns.current)
    assert(plan.count==count,"Unexpected proposal count "..plan.count..", wanted "..count)
    return plan
end
for _,pattern in ipairs({"Rank %d","Rang %d","Grado %d","Nivel %d","等级 %d","%d 레벨","Rango %d","Ранг %d"}) do
    reset()
    -- The newest spell has the smallest numeric identifier.
    add(9009,"Mend",pattern:format(1),3,true,18)
    add(105,"Mend",pattern:format(10),3,false,18)
    add(210,"Mend",pattern:format(9),3,true,18)
    add(211,"Mend",pattern:format(10),7,false,18)
    add(99,"Mending",pattern:format(11),3,false,18)
    local p=expect(3)
    assert(#p.rows==1 and p.changes["5"]==105 and p.changes["4"]==105)
    assert(ns.current.bindings["5"]==9009)
end

-- If evidence is missing or inconsistent, leave all existing bindings alone.
for _,variant in ipairs({"same","lower","unknown-old","unknown-new","new-still-low","multiple-highest",
    "ambiguous","other-line","other-icon","no-rank","missing-name","inconsistent","two-numbers","reversed"}) do
    reset()
    local a=add(9009,"Bright","Rank 2",1,true,17)
    local b=add(9010,"Bright","Rank 4",1,false,17)
    if variant=="same" then b.rank="Rank 2"
    elseif variant=="lower" then b.rank="Rank 1"
    elseif variant=="unknown-old" then a.lowRank=nil
    elseif variant=="unknown-new" then b.lowRank=nil
    elseif variant=="new-still-low" then b.lowRank=true
    elseif variant=="multiple-highest" then add(100,"Bright","Rank 3",1,false,17)
    elseif variant=="ambiguous" then add(101,"Bright","Rank 4",1,true,17)
    elseif variant=="other-line" then b.line=2
    elseif variant=="other-icon" then b.icon=56
    elseif variant=="no-rank" then b.rank=nil
    elseif variant=="missing-name" then b.name="Bright II"
    elseif variant=="inconsistent" then a.rank="Rang 2"
    elseif variant=="two-numbers" then b.rank="Rank 4/7"
    elseif variant=="reversed" then add(101,"Bright","Rank 5",1,true,17) end
    expect(0)
end

reset()
local original=add(9009,"Bright","Rank 3",1,false,17)
R.AcceptSetup()
rows,byID={},{}
add(9010,"Bright","Rank 4",1,false,17)
expect(0)
R.Learned(9010,true)
expect(0)
R.Learned(9010,false)
expect(3)
R.remembered[9009]=nil
expect(0)
assert(original.lowRank==false)

-- Twenty distinct upgrades on seven pages. One approval must address the
-- entire verified set, irrespective of which page is visible.
reset()
for i,g in ipairs(ns.gestures) do
    ns.current.bindings[g.key]=i
    add(i,"Arc "..i,"Rank 1",1,true,i)
    add(i+100,"Arc "..i,"Rank 2",1,false,i)
end
local review=expect(20)
ns.Settings={Refresh=function() end}
local writes=0
function ns.Commit(draft,token)
    assert(token==review.signature and not ns.InCombat())
    for i,g in ipairs(ns.gestures) do assert(draft.bindings[g.key]==i+100) end
    writes=writes+1
    ns.current=ns.Copy(draft)
    R.AcceptSetup()
    return true
end
R.Refresh(true)
local f=R.window
assert(f:IsVisible() and #R.shown.rows==20 and not f.back:IsEnabled())
for i=2,7 do f.next:Click(); assert(f.index==i) end
assert(not f.next:IsEnabled())
f.later:Click()
R.Refresh()
assert(not f:IsShown() and writes==0)
R.Refresh(true)
assert(f.index==1 and f:IsShown())
host.combat=true
f.upgrade:Click()
assert(writes==0)
assert(R.Pause() and not f:IsShown())
host.combat=false
R.Refresh()
assert(f:IsShown())
f.upgrade:Click()
assert(writes==1 and not f:IsShown())
expect(0)
reset()
add(9009,"Mend","Rank 1",1,true,7)
add(100,"Mend","Rank 2",1,false,7)
for _,g in ipairs(ns.gestures) do ns.current.bindings[g.key]=9009 end
R.Refresh(true)
assert(f:GetHeight()==183 and f.entries[1].inputs:GetStringWidth()<=424)
assert(f.entries[1].inputs:GetText():find("+18 more",1,true))
assert(f.upgrade:IsVisible() and not f.next:IsShown())
expect(20)
print("PASS multi-rank and multi-page offers, 8 rank formats, ambiguous alternatives, removed spell, defer and approve")
