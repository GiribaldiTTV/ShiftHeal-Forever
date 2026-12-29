-- A suggestion is a list of verified replacements, never a cast or a live
-- binding change. The spellbook is checked again when Upgrade all is pressed.
local _,ns=...
local R,W,c={learned={},remembered={}},ns.Widgets,ns.colors
ns.Ranks=R

local function report(message)
    print("|cff66eac3"..ns.title.."|r  "..message)
end

local function rank(value)
    if type(value)~="string" then return end
    local a,d,b=value:match("^([^0-9]*)([0-9]+)([^0-9]*)$")
    if not d or #d>3 or tonumber(d)<1 then return end
    return tonumber(d),a.."#"..b
end

local function bestMatch(old, list, removed)
    if not old or not old.line or (not removed and old.lowRank~=true) then return end
    local prior,style=rank(old.rank)
    if not prior then return end
    local best,top,seen=nil,0,{}
    for _,entry in ipairs(list) do
        if entry.name==old.name and entry.line==old.line then
            local n,format=rank(entry.rank)
            if not n or style~=format or entry.lowRank==nil or seen[n] then return end
            if old.icon and entry.icon and old.icon~=entry.icon then return end
            seen[n]=true
            if n>top then top=n end
            if entry.lowRank==false then
                if best then return end
                best=entry
            end
        end
    end
    if not best or top<=prior or rank(best.rank)~=top or old.id==best.id then return end
    -- If a rank vanished, require the exact successor's learned event and a
    -- public observation of the former binding from this login.
    if removed and (not R.learned[best.id] or not old.icon or best.icon~=old.icon) then return end
    return best
end

function R.Learned(id,guild)
    if issecretvalue and (issecretvalue(id) or issecretvalue(guild)) then return end
    if canaccessvalue and (not canaccessvalue(id) or not canaccessvalue(guild)) then return end
    if type(id)=="number" and id>0 and id==math.floor(id) and not guild then R.learned[id]=true end
end

function R.Plan(settings)
    local plan={rows={},changes={},count=0}
    local list=ns.Catalog.List()
    local groups,tokens={},{}
    for _,g in ipairs(ns.gestures) do
        local id=settings.bindings[g.key]
        if id then
            local present=ns.Catalog.Get(id)
            local from=present or R.remembered[id]
            local to=bestMatch(from,list,not present)
            if to then
                local row=groups[id]
                if not row then
                    row={from=from,to=to,inputs={}}
                    groups[id]=row
                    plan.rows[#plan.rows+1]=row
                end
                row.inputs[#row.inputs+1]=g.label
                plan.changes[g.key]=to.id
                plan.count=plan.count+1
                tokens[#tokens+1]=g.key.."/"..id.."/"..to.id
            end
        end
    end
    plan.signature=table.concat(tokens,",")
    return plan
end

local function remember()
    local nextBook={}
    for _,id in pairs(ns.current.bindings) do
        nextBook[id]=ns.Catalog.Get(id) or R.remembered[id]
    end
    R.remembered=nextBook
end

local function dismiss()
    if R.window then R.window:Hide() end
end
function R.AcceptSetup()
    dismiss()
    remember()
    -- A manual lower-rank choice is intentional. Offer again for a newly
    -- available upgrade, or immediately when the player requests a check.
    R.last=R.Plan(ns.current).signature
end

local function upgrade()
    local plan=R.shown
    if not plan or ns.InCombat() then return end
    local s=ns.Settings.window
    if s and ns.Differences(ns.current,s.draft)~=0 then
        dismiss()
        report("Finish or discard your draft, then use "..ns.command.." ranks.")
        return
    end
    local before=ns.Copy(ns.current)
    local after=ns.Copy(before)
    for key,id in pairs(plan.changes) do after.bindings[key]=id end
    dismiss()
    local ok,why=ns.Commit(after,plan.signature)
    if ok then
        if s then
            s.draft=ns.Copy(ns.current)
            s.history={before}
            s:Notice("Ranks updated. Undo restores the old ranks in a draft.",c.accent)
        end
        report(plan.count==1 and "Updated one assignment." or ("Updated "..plan.count.." assignments."))
    else
        report(why or "No spell ranks changed.")
    end
    ns.Settings.Refresh()
end

local function panel()
    local f=CreateFrame("Frame",nil,UIParent)
    f:Hide()
    f:SetSize(480,277)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetPoint("TOP",UIParent,"TOP",0,-54)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    local backing=W.Fill(f,0,0,480,277,c.panel)
    W.Fill(f,0,0,480,3,c.accent,"BORDER")
    W.Label(f,18,12,289,36,"New spell ranks",20)
    W.Label(f,299,13,162,34,ns.title,12,c.accent,"RIGHT")
    f.summary=W.Label(f,18,46,445,25,"",13,c.sub)
    local entries={}
    for i=1,3 do
        local item=W.Frame(f,17,79+(i-1)*47,446,44,c.well)
        item.label=W.Label(item,11,1,424,23,"",14)
        item.inputs=W.Label(item,11,22,424,20,"",12,c.sub)
        entries[i]=item
    end
    local function page(delta)
        local plan=R.shown
        local limit=math.ceil(#plan.rows/3)
        local h=277-(3-math.min(3,#plan.rows))*47
        f:SetHeight(h)
        backing:SetHeight(h)
        for _,btn in ipairs({f.back,f.next,f.later,f.upgrade}) do
            btn:ClearAllPoints()
            btn:SetPoint("TOPLEFT",f,"TOPLEFT",btn.offsetX,49-h)
        end
        f.index=math.max(1,math.min(limit,(f.index or 1)+delta))
        f.summary:SetText(plan.count.." bound "..(plan.count==1 and "click" or "clicks")..
            " can use a higher learned rank."..(limit>1 and ("    "..f.index.." / "..limit) or ""))
        for i,item in ipairs(entries) do
            local row=plan.rows[(f.index-1)*3+i]
            item:SetShown(row~=nil)
            if row then
                item.label:SetText(row.from.label.."  →  "..row.to.rank)
                local summary=table.concat(row.inputs,"  ·  ",1,math.min(2,#row.inputs))
                if #row.inputs>2 then summary=summary.."  ·  +"..(#row.inputs-2).." more" end
                item.inputs:SetText(summary)
            end
        end
        f.back:SetShown(limit>1)
        f.next:SetShown(limit>1)
        W.Style(f.back,"plain",nil,f.index>1)
        W.Style(f.next,"plain",nil,f.index<limit)
    end
    f.back=W.Button(f,17,228,38,34,"<",function() page(-1) end)
    f.next=W.Button(f,62,228,38,34,">",function() page(1) end)
    f.later=W.Button(f,196,228,101,34,"Later",dismiss)
    f.upgrade=W.Button(f,305,228,158,34,"Upgrade all",upgrade,"action")
    f.back.offsetX,f.next.offsetX,f.later.offsetX,f.upgrade.offsetX=17,62,196,305
    f.entries=entries
    f.draw=page
    return f
end

function R.Refresh(manual)
    if not ns.current or ns.InCombat() or ns.runtime.storageError then return end
    local plan=R.Plan(ns.current)
    remember()
    if plan.count==0 then
        dismiss()
        R.last=""
        if manual then report("No verified upgrades for your bound spells.") end
        return
    end
    if not manual and R.last==plan.signature then return end
    R.last=plan.signature
    local s=ns.Settings.window
    if s and ns.Differences(ns.current,s.draft)~=0 then
        dismiss()
        report("New spell ranks are ready. Finish your edits, then use "..ns.command.." ranks.")
        return
    end
    R.shown=plan
    R.window=R.window or panel()
    local f=R.window
    f.index=1
    f:SetScale(math.min(1,(UIParent:GetWidth()-24)/480,(UIParent:GetHeight()-24)/277))
    f.draw(0)
    f:Show()
end

function R.Check()
    if not ns.runtime.ready or ns.InCombat() then
        report("Check spell ranks after loading and combat.")
        return
    end
    if ns.runtime.storageError then return report(ns.runtime.storageError) end
    -- Checking manually also retires a lost rank from the live buttons.
    ns.Rescan(true)
end

function R.Pause()
    if not R.window or not R.window:IsShown() then return false end
    dismiss()
    R.last=nil
    return true
end
