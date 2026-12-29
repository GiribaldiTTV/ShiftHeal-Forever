-- Run from the project root in Lua 5.1. SHIFT_SOURCE also supports an extracted build.
local host=assert(loadfile("tools/preview_frames.lua"))(1280,800)
local ns=assert(loadfile("tools/preview_scenes.lua"))("first","ShiftHeal")
local saved=ns.Copy(ns.current)
local s=ns.Settings.window
s.tabs.auras:Click()
local page=s.pages.auras
local total=#host.objects
local buff,debuff=page.buff,page.debuff
assert(page.rows[1].index==2 and page.rows[2].index==3)
local sample=page.rows[1]
assert(sample.good[1]:IsVisible() and not sample.good[2]:IsVisible() and sample.bad[1]:IsVisible())
assert(s.draft.buffMode=="mine" and s.draft.debuffMode=="all")
assert(not buff.clear:IsEnabled() and not debuff.clear:IsEnabled())
assert(buff.edit:GetText()=="" and debuff.edit:GetText()=="")
local function enter(field,text)
    field:EnterText(text)
    field:fire("OnEnterPressed")
end

buff.modes.all:Click()
assert(sample.good[2]:IsVisible(),"the sample should include another caster's buff")
debuff.modes.raid:Click()
assert(s.draft.buffMode=="all" and s.draft.debuffMode=="raid")
assert(debuff.guide:GetText():find("dispel",1,true))
buff.modes.all:Click()
assert(#s.history==2,"repeat clicks should not create duplicate edits")
enter(buff.edit," 012345 ")
enter(debuff.edit,"2147483647")
assert(s.draft.buffWatch==12345 and buff.edit:GetText()=="12345")
assert(s.draft.debuffWatch==2147483647 and debuff.edit:GetText()=="2147483647")
assert(not buff.edit:HasFocus() and not debuff.edit:HasFocus())
for _,side in ipairs({buff,debuff}) do
    side.modes.off:Click()
    assert(side.clear:IsEnabled())
end
assert(s.draft.buffMode=="off" and s.draft.debuffMode=="off")
for _,row in ipairs(page.rows) do
    for i=1,3 do assert(not row.good[i]:IsVisible() and not row.bad[i]:IsVisible()) end
end
assert(s.draft.buffWatch==12345 and s.draft.debuffWatch==2147483647)
buff.modes.mine:Click()
debuff.modes.all:Click()

local before=#s.history
for _,bad in ipairs({"-1","+2","1.5","1e5","0x10","12 34","2147483648","99999999999","wrong"}) do
    enter(buff.edit,bad)
    assert(buff.edit:HasFocus() and buff.edit:GetText()==bad)
    assert(buff.hint:GetText():find("2147483647",1,true))
    buff.edit:fire("OnTabPressed")
    assert(buff.edit:HasFocus() and not debuff.edit:HasFocus())
    buff.edit:fire("OnEscapePressed")
    assert(not buff.edit:HasFocus() and buff.edit:GetText()=="12345")
end
assert(#s.history==before and s.draft.buffWatch==12345)
buff.edit:EnterText("321")
page:Refresh()
assert(buff.edit:GetText()=="321" and s.draft.buffWatch==12345)
buff.edit:fire("OnTabPressed")
assert(debuff.edit:HasFocus() and s.draft.buffWatch==321)
debuff.edit:EnterText("69")
debuff.edit:fire("OnTabPressed")
assert(buff.edit:HasFocus() and s.draft.debuffWatch==69)

-- Unsubmitted IDs must not survive a blur, modal, hidden page or undo.
buff.edit:EnterText("777")
debuff.edit:SetFocus()
assert(not buff.edit:HasFocus() and buff.edit:GetText()=="321")
debuff.edit:EnterText("100")
s.review:Click()
assert(s.prompt:IsVisible() and #s.prompt.items==2)
assert(not debuff.edit:HasFocus() and debuff.edit:GetText()=="69")
s.prompt.cancel:Click()
buff.edit:EnterText("88")
s.tabs.clicks:Click()
s.tabs.auras:Click()
assert(not buff.edit:HasFocus() and buff.edit:GetText()=="321")
debuff.edit:EnterText("100")
s.undo:Click()
assert(not debuff.edit:HasFocus() and debuff.edit:GetText()=="2147483647")
host.combat=true
enter(buff.edit,"544")
host.combat=false
assert(buff.edit:GetText()=="321" and s.draft.buffWatch==321)
s.review:Click()
debuff.clear:Click()
s.prompt.cancel:Click()
assert(debuff.edit:GetText()=="2147483647")
buff.clear:Click()
enter(debuff.edit,"0")
assert(s.draft.buffWatch==0 and s.draft.debuffWatch==0)
enter(buff.edit,"1")
enter(buff.edit,"")
assert(s.draft.buffWatch==0 and not buff.clear:IsEnabled())
assert(ns.Differences(saved,ns.current)==0 and ns.Differences(saved,s.draft)==0)
assert(not s.review:IsEnabled())
-- The only save target is the preview scene's in-memory character.
enter(buff.edit,"731")
debuff.modes.raid:Click()
enter(debuff.edit,"732")
s.review:Click()
assert(s.prompt:IsVisible() and #s.prompt.items==3)
assert(ns.Differences(saved,ns.current)==0)
s.prompt.accept:Click()
assert(ns.current.buffWatch==731 and ns.current.debuffWatch==732 and ns.current.debuffMode=="raid")
s.undo:Click()
assert(ns.Differences(saved,s.draft)==0 and ns.current.buffWatch==731)
assert(#host.objects==total,"refresh should reuse the sample bars and controls")
print("PASS tracking: filters, both spell IDs, draft isolation, input validation, tab, escape, clear, undo and focus")
