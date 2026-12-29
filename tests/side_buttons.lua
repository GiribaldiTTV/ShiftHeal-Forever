-- Run with Lua 5.1. Drive the actual picker, capture, draft, practice and review.
local host=assert(loadfile("tools/preview_frames.lua"))(1280,800)
local ns=assert(loadfile("tools/preview_scenes.lua"))("first","ShiftHeal")
local s=ns.Settings.window
local click=s.pages.clicks
local expected={}
local function modifier(m)
    host.shift=m=="shift-"
    host.ctrl=m=="ctrl-"
    host.alt=m=="alt-"
end
local function contains(text,value)
    assert(text:find(value,1,true),text.." lacks "..value)
end
local function sameBindings(tab)
    local n=0
    for key,value in pairs(tab) do
        n=n+1
        assert(value==expected[key],key)
    end
    assert(n==8)
end
local counter=0
for i,m in ipairs({"","shift-","ctrl-","alt-"}) do
    modifier(m)
    for n=4,5 do
        counter=counter+1
        local key=m..n
        local mouse="Button"..n
        assert(not s.draft.bindings[key] and not ns.current.bindings[key])
        assert(click.rows[n].name:GetText()=="Mouse "..n)
        click.capture:Click(mouse)
        assert(click.selected==key)
        assert(ns.Gesture(mouse,host.shift,host.ctrl,host.alt)==key)
        local id=910000+counter
        click.search:EnterText(tostring(id))
        assert(click.spells[1].id==id and not click.spells[2]:IsShown())
        click.spells[1]:Click()
        assert(s.draft.bindings[key]==id and not ns.current.bindings[key])
        expected[key]=id
        click.search:fire("OnEscapePressed")
        assert(click.search:GetText()=="")
        s.tabs.practice:Click()
        local practice=s.pages.practice
        practice.rows[2]:Click(mouse)
        contains(practice.outcome:GetText(),ns.Catalog.Get(id).label)
        contains(practice.outcome:GetText(),"Mira")
        practice.rows[3]:Click(mouse)
        contains(practice.outcome:GetText(),"Range unknown")
        practice.rows[4]:Click(mouse)
        contains(practice.outcome:GetText(),"Out of range")
        practice.rows[5]:Click(mouse)
        contains(practice.outcome:GetText(),"offline")
        s.tabs.clicks:Click()
        click.mods[i]:Click()
        click.rows[n]:Click()
        assert(click.selected==key)
        assert(next(ns.current.bindings)==nil)
    end
end
sameBindings(s.draft.bindings)
local before=click.selected
host.shift,host.ctrl=true,true
click.capture:Click("Button4")
assert(click.selected==before and not ns.Gesture("Button4",true,true,false))
modifier("")
click.capture:Click("Button6")
assert(click.selected==before and not ns.Gesture("Button6",false,false,false))
click.capture:Click("Button5")
click.spells[4]:Click()
assert(s.prompt:IsShown() and s.draft.bindings["5"]==expected["5"])
s.prompt.cancel:Click()
sameBindings(s.draft.bindings)
click.spells[4]:Click()
s.prompt.accept:Click()
assert(s.draft.bindings["5"]==910004)
s.undo:Click()
sameBindings(s.draft.bindings)
s.live:Click()
s.review:Click()
assert(s.prompt:IsShown() and #s.prompt.items==9 and not s.prompt.accept:IsEnabled())
s.prompt.nextPage:Click()
assert(s.prompt.accept:IsEnabled())
s.prompt.accept:Click()
assert(ns.current.enabled and ns.current.bindings~=s.draft.bindings)
sameBindings(ns.current.bindings)
click.clear:Click()
assert(s.draft.bindings["5"]==nil and ns.current.bindings["5"]==expected["5"])
s.close:Click()
ns.Settings.Open("clicks")
assert(not s.draft.bindings["5"])
s.discard:Click()
s.prompt.accept:Click()
sameBindings(s.draft.bindings)
print("PASS 8 side-button assignments from capture and manual selection through practice, review and save")
