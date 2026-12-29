-- ShiftHeal Forever. All runtime state is private to the addon's shared table.
local addonName, ns = ...
local rt={interface=0, loaded=false, ready=false, queued=false, pending=false}
ns.runtime=rt
local events=CreateFrame("Frame")
local function say(text)
    print("|cff66eac3"..ns.title.."|r  "..text)
end

local function capabilities()
    if not GetBuildInfo then return false end
    local ok,_,_,_,interface=pcall(GetBuildInfo)
    if ok then rt.interface=tonumber(interface) or 0 end
    return rt.interface==16001 and type(InCombatLockdown)=="function"
end

-- A failed rebind leaves the database unchanged. The units module either
-- restored every old attribute or deactivated the entire live surface.
local function install(config)
    if not rt.supported then return false,"This build needs WoW Forever interface 16001." end
    local effective=ns.Effective(config)
    if not rt.resize and rt.applied and ns.Differences(rt.applied,effective)==0
        and ns.Units.Active()==effective.enabled then
        rt.issue=nil
        return true
    end
    -- The last working installation stops being safe when a rank is lost.
    -- In that case a failed refresh must leave the surface inactive.
    local allowRollback=true
    if rt.applied and rt.applied.enabled then
        local _,unavailable=ns.Effective(rt.applied)
        allowRollback=#unavailable==0
    end
    local ok,why=ns.Units.Apply(effective,allowRollback)
    if ok then
        rt.resize=nil
        rt.applied=effective
        rt.issue=nil
    else
        if not ns.Units.Active() then rt.applied=nil end
        rt.issue=why
    end
    return ok,why
end

function ns.Commit(draft,upgradeToken)
    if not rt.ready then return false,"Wait for the spellbook to load." end
    if rt.storageError then return false,rt.storageError end
    if ns.InCombat() then return false,"Review after combat. Your draft is kept." end
    -- A rank can disappear while its confirmation is open.
    ns.Catalog.Refresh()
    if upgradeToken and ns.Ranks.Plan(ns.current).signature~=upgradeToken then
        install(ns.current)
        return false,"Your spellbook changed. Check the new ranks again."
    end
    local checked,why=ns.CheckDraft(draft)
    if not checked then
        install(ns.current)
        return false,why
    end
    local ok,issue=install(checked)
    if not ok then return false,issue end
    ns.current=checked
    _G[ns.database]=ns.Copy(checked)
    ns.Ranks.AcceptSetup()
    return true
end

function ns.Rescan(manualRanks)
    if not rt.loaded or not rt.loggedIn then return false,"Waiting for login." end
    if ns.InCombat() then
        rt.pending=true
        return false,"Your spellbook will refresh after combat."
    end
    rt.pending=false
    if rt.resize then ns.Settings.Resize() end
    ns.Catalog.Refresh()
    local ok,why=install(ns.current)
    rt.ready=true
    ns.Settings.Refresh()
    ns.Ranks.Refresh(manualRanks==true)
    return ok,why
end

local function requestScan()
    if not rt.loaded or not rt.loggedIn then return end
    if ns.InCombat() then rt.pending=true; return end
    if rt.queued then return end
    rt.queued=true
    local function run()
        rt.queued=false
        ns.Rescan()
    end
    if C_Timer and C_Timer.After then C_Timer.After(.15,run) else run() end
end

function ns.RegisterEscape(frame)
    local key=addonName.."SetupWindow"
    if type(UISpecialFrames)=="table" and _G[key]==nil then
        _G[key]=frame
        UISpecialFrames[#UISpecialFrames+1]=key
    end
end

local function open(page)
    local ok,why=ns.Settings.Open(page)
    if not ok then say(why) end
end
local function handle(message)
    local command=(message or ""):match("^%s*(.-)%s*$"):lower()
    if command=="status" and ns.InCombat() then
        say("In combat. Live plan "..(ns.Units.Active() and "on." or "off."))
    elseif command=="ranks" then
        ns.Ranks.Check()
    elseif command=="refresh" then
        local ok,why=ns.Rescan()
        say(why or (ok and "Spellbook refreshed." or "Please try again."))
    elseif command=="" then
        open()
    elseif command=="clicks" or command=="practice" or command=="bars" or command=="status"
        or command=="cleanse" or command=="auras" then
        open(command)
    else
        say("Use "..ns.command.." with clicks, cleanse, auras, bars, practice, ranks, refresh or status.")
    end
end

local function registerCommand()
    local key=addonName:upper()
    local alias="SLASH_"..key.."1"
    if type(SlashCmdList)~="table" or SlashCmdList[key] or _G[alias]~=nil then return false end
    for k,v in pairs(_G) do
        if type(k)=="string" and k:match("^SLASH_.+%d+$") and type(v)=="string"
           and not (issecretvalue and issecretvalue(v)) and v:lower()==ns.command then
            return false
        end
    end
    _G[alias]=ns.command
    SlashCmdList[key]=handle
    return true
end

-- This is an entry point, not a hook on a Blizzard panel.
local function settingsEntry()
    if not Settings or not Settings.RegisterCanvasLayoutCategory or not Settings.RegisterAddOnCategory then return end
    local landing=CreateFrame("Frame")
    local category=Settings.RegisterCanvasLayoutCategory(landing,ns.title)
    local W=ns.Widgets
    W.Mark(landing,22,22)
    W.Label(landing,69,16,342,44,ns.title,20)
    W.Label(landing,22,78,398,60,"Choose a friendly spell, try it on a sample party and review the changes before using your bars.",14,ns.colors.sub,"LEFT",true)
    W.Button(landing,22,153,183,42,"Open setup",function() open("clicks") end,"action")
    W.Button(landing,215,153,181,42,"Try practice",function() open("practice") end)
    Settings.RegisterAddOnCategory(category)
    rt.category=category
end

local function start()
    if not rt.loaded or not rt.loggedIn or rt.started then return end
    if ns.InCombat() then rt.pending=true; return end
    rt.started=true
    pcall(settingsEntry)
    local ok,why=ns.Rescan()
    if not ok then say(why) end
    if rt.storageError then say(rt.storageError) end
    if not rt.hasCommand then
        say("The setup command is in use. Look for "..ns.title.." in the addon settings.")
    elseif rt.fresh and rt.supported then
        say("Use "..ns.command.." to choose a heal and try it on sample bars.")
    end
end

local function initialize()
    if rt.loaded then return end
    rt.loaded=true
    rt.supported=capabilities()
    local raw=_G[ns.database]
    rt.fresh=raw==nil
    if rt.fresh then
        ns.current=ns.Defaults()
    else
        ns.current,rt.storageError=ns.Validate(raw)
        if not ns.current then ns.current=ns.Defaults() end
    end
    if not rt.supported then
        rt.storageError="This build needs WoW Forever interface 16001."
    end
    local success,registered=pcall(registerCommand)
    rt.hasCommand=success and registered
    if IsLoggedIn and IsLoggedIn() then rt.loggedIn=true end
    start()
end

events:SetScript("OnEvent",function(_,event,arg,skillLine,guild)
    if event=="ADDON_LOADED" then
        if arg==addonName then initialize() end
    elseif event=="PLAYER_LOGIN" or event=="PLAYER_ENTERING_WORLD" then
        rt.loggedIn=true
        if not rt.started then start() else requestScan() end
    elseif event=="PLAYER_REGEN_DISABLED" then
        if ns.Ranks.Pause() then rt.pending=true end
        ns.Settings.Pause()
    elseif event=="PLAYER_REGEN_ENABLED" then
        if not rt.started then start() elseif rt.pending then requestScan() end
    elseif event=="UI_SCALE_CHANGED" or event=="DISPLAY_SIZE_CHANGED" then
        if ns.InCombat() then
            rt.pending=true
            rt.resize=true
        else
            rt.resize=true
            requestScan()
        end
    elseif event=="LEARNED_SPELL_IN_SKILL_LINE" then
        ns.Ranks.Learned(arg,guild)
        requestScan()
    elseif event~="PLAYER_SPECIALIZATION_CHANGED" or arg=="player" then
        requestScan()
    end
end)
for _,event in ipairs({"ADDON_LOADED","PLAYER_LOGIN","PLAYER_ENTERING_WORLD",
        "PLAYER_REGEN_DISABLED","PLAYER_REGEN_ENABLED"}) do
    events:RegisterEvent(event)
end
for _,event in ipairs({"SPELLS_CHANGED","SPELL_TEXT_UPDATE","LEARNED_SPELL_IN_SKILL_LINE",
        "LEARNED_SPELL_IN_TAB","ACTIVE_TALENT_GROUP_CHANGED","PLAYER_SPECIALIZATION_CHANGED",
        "UI_SCALE_CHANGED","DISPLAY_SIZE_CHANGED"}) do
    pcall(events.RegisterEvent,events,event)
end
