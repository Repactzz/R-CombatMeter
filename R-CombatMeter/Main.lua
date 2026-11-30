local ADDON, NS = ...
local L = NS.L
local unpack = unpack or table.unpack
local db, guide, menu, detail, profilePanel
local account, characterKey, activeProfile
local overallRun, overallFrozen
local showDetail, refreshDetail, showProfiles, useProfile, applyProfile
local windows = {}
local live, pendingReset, lastZone, resetReason, resetRetry = false, false, nil, nil, 0
local demo = false
local demoClock=0
local historyPage=1
local TEX = "Interface\\Buttons\\WHITE8X8"
local ACC = {0.35, 0.86, 0.78}
local HEADER = {.075,.105,.13}
local DEFAULT_ACC={.35,.86,.78}; local DEFAULT_HEADER={.075,.105,.13}
local ICONS="Interface\\Icons\\"
local UNKNOWN=134400
local MODES = {
    {title=L.DAMAGE, short=L.DMG_FIGHT, amount=L.DMG, rate="DPS", session=1, kind=0},
    {title=L.DAMAGE_OVERALL, short=L.DMG_RUN, amount=L.DMG, rate="DPS", session=0, kind=0},
    {title=L.HEALING, short=L.HEAL_FIGHT, amount=L.HEAL, rate="HPS", session=1, kind=2},
    {title=L.HEALING_OVERALL, short=L.HEAL_RUN, amount=L.HEAL, rate="HPS", session=0, kind=2},
    {title=L.INTERRUPTS, short=L.INTERRUPTS, amount=L.COUNT, rate="", session=1, kind=5, count=true},
    {title=L.DISPELS, short=L.DISPELS, amount=L.COUNT, rate="", session=1, kind=6, count=true},
    {title=L.DEATHS, short=L.DEATHS, amount=L.COUNT, rate="", session=1, kind=9, count=true},
    {title=L.INTERRUPTS_OVERALL, short=L.INTERRUPTS_OVERALL, amount=L.COUNT, rate="", session=0, kind=5, count=true},
    {title=L.DISPELS_OVERALL, short=L.DISPELS_OVERALL, amount=L.COUNT, rate="", session=0, kind=6, count=true},
    {title=L.DEATHS_OVERALL, short=L.DEATHS_OVERALL, amount=L.COUNT, rate="", session=0, kind=9, count=true},
}
local MODE_ORDER={1,2,3,4,5,8,6,9,7,10}
local modeStyle={
    [0]={{1,.48,.32},ICONS.."Ability_Warrior_SavageBlow"},
    [2]={{.40,.93,.55},ICONS.."Spell_Holy_Heal"},
    [5]={{1,.77,.29},ICONS.."Ability_Kick"},
    [6]={{.50,.75,1},ICONS.."Spell_Holy_DispelMagic"},
    [9]={{.79,.57,1},ICONS.."Ability_Rogue_FeignDeath"},
}
for _,m in ipairs(MODES) do
    m.color,m.icon=unpack(modeStyle[m.kind])
end
local utilityEnumNames={[5]="Interrupts",[6]="Dispels",[9]="Deaths"}
local function modeKind(m)
    local names=Enum and Enum.DamageMeterType
    if m.count and names then return names[utilityEnumNames[m.kind]] end
    return m.kind
end
local function modeSupported(m)
    return modeKind(m)~=nil
end
local function sessionKind(m)
    local e=Enum and Enum.DamageMeterSessionType
    if m.count and e then
        if m.session==0 then return e.Overall else return e.Current end
    end
    return m.session
end
local ROW, TOP, FOOT, GAP = 25, 57, 23, 0
local MINW, MAXW, MAXROWS, MAXWINDOWS = 390, 760, 40, 12
local refresh, layout, showMenu, showGuide, makeWindow
local draggingRoot, resizeDrag, dockPreview, dragState
local cursorUI
local minimapButton
local accentPanel
local rgbPhase,rgbElapsed=0,0
local updateMinimap, ensureMinimap
local layoutPending=false
local lastLayoutWidth,lastLayoutHeight
local function clamp(n,a,b) return math.max(a,math.min(b,n)) end
local function secret(v) return issecretvalue and issecretvalue(v) or false end
local function readable(v) return not secret(v) and v ~= nil end
local function num(v) return readable(v) and type(v)=="number" end
local function msg(s) print("|cff59d8c6R-CombatMeter|r: "..s) end
-- Query the exact selected native session; do not silently substitute a
-- different fight or count a cast without a confirmed native action.
local function readUtility(m,historyID)
    if not modeSupported(m) then return nil,"unsupported" end
    if not C_DamageMeter then return nil,"unavailable" end
    local kind=modeKind(m)
    local function query(fn,session)
        if not fn or session==nil then return nil,"unavailable" end
        local ok,v=pcall(fn,session,kind)
        if not ok then return nil,"unavailable" end
        if secret(v) then return nil,"restricted" end
        if type(v)~="table" then return nil,"unavailable" end
        if secret(v.combatSources) then return nil,"restricted" end
        if type(v.combatSources)~="table" then return nil,"unavailable" end
        return v,"ok"
    end
    if historyID then return query(C_DamageMeter.GetCombatSessionFromID,historyID) end
    local data,status=query(C_DamageMeter.GetCombatSessionFromType,sessionKind(m))
    -- The native overall session also has ID 0. When the type query is
    -- unavailable, the documented ID query addresses the same aggregate.
    if m.session==0 and status=="unavailable" then
        return query(C_DamageMeter.GetCombatSessionFromID,0)
    end
    return data,status
end
local utilityTitles={[5]=L.INTERRUPTS,[6]=L.DISPELS,[9]=L.DEATHS}
local utilityEmpty={[5]=L.NO_INTERRUPTS,[6]=L.NO_DISPELS,[9]=L.NO_DEATHS}
local function utilityDiagnostic()
    -- Read-only comparison of the public native current and overall totals.
    -- Never inspect protected fields or print character names.
    local function describe(m)
        local data,status=readUtility(m)
        if status=="unsupported" then return L.MODE_UNAVAILABLE end
        if status=="restricted" then return L.COUNT_RESTRICTED end
        if not data then return L.COUNT_API_UNAVAILABLE end
        local v=data.totalAmount
        if secret(v) then return L.COUNT_RESTRICTED end
        if not num(v) then return L.COUNT_API_UNAVAILABLE end
        return string.format(L.COUNT_DIAG_RESULT,v,#data.combatSources)
    end
    msg(L.COUNT_DIAG_TITLE)
    for i=5,7 do
        local m=MODES[i]; local overall=MODES[i+3]
        msg(utilityTitles[m.kind]..": "..L.CURRENT_FIGHT.." = "..describe(m).." | "..L.OVERALL_FIGHTS.." = "..describe(overall))
    end
end
local function rect(parent, layer, r,g,b,a)
    local t=parent:CreateTexture(nil,layer or "BACKGROUND")
    t:SetColorTexture(r,g,b,a or 1); return t
end
-- A bundled Unicode face covers dynamic names across locales, without
-- inspecting their text (which may be secret combat data).
local NAME_FONT="Interface\\AddOns\\"..ADDON.."\\Fonts\\RCMNameSans-Regular.ttf"
local function setLabelFont(l,size,international)
    if international then
        local ok=pcall(l.SetFont,l,NAME_FONT,size,"")
        if ok then return end
    end
    l:SetFont(STANDARD_TEXT_FONT,size,"")
end
local function label(parent, size, r,g,b, align, international)
    local l=parent:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    setLabelFont(l,size or 11,international)
    l:SetTextColor(r or .88,g or .91,b or .95)
    l:SetJustifyH(align or "LEFT")
    l:SetWordWrap(false)
    return l
end
local function border(f,r,g,b,a)
    f.edge={}
    for i=1,4 do f.edge[i]=rect(f,"BORDER",r,g,b,a) end
    local e=f.edge
    e[1]:SetPoint("TOPLEFT"); e[1]:SetPoint("TOPRIGHT"); e[1]:SetHeight(1)
    e[2]:SetPoint("BOTTOMLEFT"); e[2]:SetPoint("BOTTOMRIGHT"); e[2]:SetHeight(1)
    e[3]:SetPoint("TOPLEFT"); e[3]:SetPoint("BOTTOMLEFT"); e[3]:SetWidth(1)
    e[4]:SetPoint("TOPRIGHT"); e[4]:SetPoint("BOTTOMRIGHT"); e[4]:SetWidth(1)
end
local function button(parent, text, w,h, fn, tip)
    local b=CreateFrame("Button",nil,parent)
    b:SetSize(w,h)
    b.bg=rect(b,"BACKGROUND",.13,.17,.20,.95); b.bg:SetAllPoints()
    b.t=label(b,11,.78,.85,.89,"CENTER"); b.t:SetAllPoints(); b.t:SetText(text)
    b:SetScript("OnClick",fn)
    b:SetScript("OnEnter",function(self)
        self.bg:SetColorTexture(.20,.33,.35,1)
        if tip then
            GameTooltip:SetOwner(self,"ANCHOR_TOP")
            -- The Forever client accepts the text-only signature across API versions.
            -- Legacy RGB / wrap parameters are not compatible with its current signature.
            GameTooltip:SetText(tip)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave",function(self) self.bg:SetColorTexture(.13,.17,.20,.95); GameTooltip:Hide() end)
    return b
end
local function decorate(b,icon,color,selected)
    if not b.modeIcon then
        b.modeIcon=b:CreateTexture(nil,"ARTWORK")
        b.modeIcon:SetSize(18,18); b.modeIcon:SetPoint("LEFT",5,0)
        b.selection=rect(b,"OVERLAY",.8,.9,1,1)
        b.selection:SetSize(2,18); b.selection:SetPoint("LEFT",0,0)
    end
    b.t:ClearAllPoints()
    if icon then
        b.modeIcon:SetTexture(icon); b.modeIcon:SetTexCoord(.07,.93,.07,.93)
        b.modeIcon:Show()
        b.t:SetPoint("LEFT",29,0); b.t:SetPoint("RIGHT",-5,0); b.t:SetJustifyH("LEFT")
    else
        b.modeIcon:Hide(); b.t:SetAllPoints(); b.t:SetJustifyH("CENTER")
    end
    b.t:SetTextColor(unpack(color or {.78,.85,.89}))
    b.selection:SetShown(selected==true)
    if color then b.selection:SetColorTexture(color[1],color[2],color[3],1) end
end
local function createLockIcon(b)
    b.t:Hide()
    local icon=CreateFrame("Frame",nil,b)
    icon:SetSize(16,16); icon:SetPoint("CENTER"); icon:EnableMouse(false)
    local function piece(x,y,w,h)
        local t=rect(icon,"ARTWORK",1,1,1,1)
        t:SetPoint("TOPLEFT",icon,"TOPLEFT",x,-y); t:SetSize(w,h)
        return t
    end
    b.lockIcon={body=piece(2,7,12,8),top=piece(5,1,7,2),
        left=piece(4,2,2,6),right=piece(11,2,2,6),
        openSide=piece(11,2,2,3)}
    local key=rect(icon,"OVERLAY",.075,.105,.13,1)
    key:SetPoint("TOPLEFT",icon,"TOPLEFT",7,-9); key:SetSize(2,4)
end
local function paintLock(b,isLocked)
    local l=b.lockIcon
    local r,g,bl=.82,.87,.91
    if isLocked then r,g,bl=ACC[1],ACC[2],ACC[3] end
    for _,t in pairs(l) do t:SetColorTexture(r,g,bl,1) end
    l.top:Show(); l.left:Show()
    l.right:SetShown(isLocked); l.openSide:SetShown(not isLocked)
end
local function createHistoryIcon(b)
    b.t:Hide()
    local icon=CreateFrame("Frame",nil,b)
    icon:SetSize(16,16); icon:SetPoint("CENTER"); icon:EnableMouse(false)
    local function piece(x,y,w,h,r,g,bl)
        local t=rect(icon,"ARTWORK",r,g,bl,1)
        t:SetPoint("TOPLEFT",icon,"TOPLEFT",x,-y); t:SetSize(w,h)
        return t
    end
    b.paper=piece(3,1,10,14,.73,.83,.88)
    piece(1,1,5,3,.88,.93,.96); piece(10,12,5,3,.88,.93,.96)
    piece(5,5,6,1,.13,.20,.25); piece(5,8,6,1,.13,.20,.25)
end
local function newConfig(mode,x,y,parent)
    db.nextID=db.nextID+1
    local id=db.nextID
    db.windows[id]={mode=mode or 1,x=x or 0,y=y or 0,width=420,rows=5,locked=false,parent=parent}
    return id
end
local function ids()
    local t={} for id in pairs(db.windows) do t[#t+1]=id end table.sort(t); return t
end
local function root(id)
    local seen={}
    while db.windows[id] and db.windows[id].parent and db.windows[db.windows[id].parent] and not seen[id] do
        seen[id]=true; id=db.windows[id].parent
    end
    return id
end
local function child(id)
    for _,i in ipairs(ids()) do if db.windows[i].parent==id then return i end end
end
local function tail(id)
    local i=root(id); local seen={}
    while child(i) and not seen[i] do seen[i]=true; i=child(i) end
    return i
end
local function locked(id) return db.windows[root(id)].locked end
-- Positions belong exclusively to the addon; never persist a temporary
-- UI screen clamp during startup, reload or a scale change.
local function screenSize()
    local w,h=UIParent:GetWidth(),UIParent:GetHeight()
    if type(w)=="number" and type(h)=="number" and w>=MINW and h>=TOP+ROW+FOOT
        and UIParent:GetLeft() and UIParent:GetTop() then return w,h end
end
local function displayedPos(id)
    local f=windows[id]
    if not f or not f:GetLeft() or not f:GetTop() or not screenSize() then return end
    return f:GetLeft()-UIParent:GetLeft(),f:GetTop()-UIParent:GetTop()
end
local function savePos(id)
    local x,y=displayedPos(id)
    if x then local c=db.windows[id]; c.x=x; c.y=y end
end
local function separate(id)
    if not db.windows[id].parent then return end
    savePos(id); db.windows[id].locked=locked(id); db.windows[id].parent=nil
    layout()
end
local function groupMembers(id)
    local r=root(id); local members={}
    for _,i in ipairs(ids()) do if root(i)==r then members[#members+1]=i end end
    return members
end
local function setGroupSize(id,width,rows,fitScreen)
    local members=groupMembers(id)
    width=clamp(width,MINW,MAXW)
    local limit=MAXROWS
    local _,h=screenSize()
    if fitScreen~=false and h then
        limit=math.max(1,math.min(MAXROWS,math.floor((h-(#members-1)*GAP-#members*(TOP+FOOT))/(#members*ROW))))
    end
    rows=clamp(math.floor(rows+.5),1,limit)
    for _,i in ipairs(members) do
        db.windows[i].width=width
        db.windows[i].rows=rows
    end
    return width,rows
end
local function groupHeight(id)
    local n=#groupMembers(id)
    return n*(TOP+db.windows[root(id)].rows*ROW+FOOT)+(n-1)*GAP
end
local function dock(id,target,side)
    local r,t=root(id),root(target)
    if r==t or locked(r) then return false end
    local tc=db.windows[t]
    local tx,ty=displayedPos(t)
    if not tx then tx,ty=tc.x,tc.y end
    local lock=tc.locked
    local width,rows=tc.width,tc.rows
    local movingCount=#groupMembers(r)
    if side=="above" then
        local last=tail(r)
        db.windows[t].parent=last
        db.windows[r].locked=lock
        setGroupSize(r,width,rows)
        db.windows[r].x=tx
        db.windows[r].y=ty+movingCount*(TOP+db.windows[r].rows*ROW+FOOT+GAP)
    else
        db.windows[r].parent=tail(t)
        setGroupSize(t,width,rows)
    end
    layout(); refresh()
    return true
end
-- Only free ends of distinct vertical groups may join; use the same
-- candidate for the preview and the final drop.
local function findDock(id)
    if locked(id) or db.hidden then return end
    local r=root(id)
    local first,last=windows[r],windows[tail(r)]
    if not first or not last then return end
    local ml,mr,mt,mb=first:GetLeft(),first:GetRight(),first:GetTop(),last:GetBottom()
    if not ml or not mr or not mt or not mb then return end
    local best,side,score
    local function consider(i,d,v)
        if not score or v<score then best,side,score=i,d,v end
    end
    for _,i in ipairs(ids()) do
        if root(i)==i and i~=r then
            local a,b=windows[i],windows[tail(i)]
            if a and b and a:IsShown() and b:IsShown() then
                local al,ar,at,ab=a:GetLeft(),a:GetRight(),a:GetTop(),b:GetBottom()
                if al and ar and at and ab then
                    local overlap=math.min(mr,ar)-math.max(ml,al)
                    local dx=math.abs(ml-al)
                    if overlap>=math.min(mr-ml,ar-al)*.45 then
                        local above=math.abs(mb-at-GAP)
                        local below=math.abs(mt-ab+GAP)
                        if above<=38 then consider(i,"above",above+dx*.15) end
                        if below<=38 then consider(i,"below",below+dx*.15) end
                        -- Deliberate overlap: pick the nearest group end even
                        -- if the moving window is directly on the target.
                        local vertical=math.min(mt,at)-math.max(mb,ab)
                        if vertical>0 then
                            local up=(mt+mb)>=(at+ab)
                            consider(i,up and "above" or "below",100+math.min(above,below)+dx*.15)
                        end
                    end
                end
            end
        end
    end
    return best,side
end
local function hideDockPreview()
    if dockPreview then dockPreview:Hide() end
end
local function showDockPreview(target,side)
    if not target then hideDockPreview(); return end
    local targetFrame=windows[side=="above" and root(target) or tail(target)]
    if not dockPreview then
        dockPreview=CreateFrame("Frame",nil,UIParent)
        dockPreview:SetFrameStrata("HIGH"); dockPreview:EnableMouse(false)
        local halo=rect(dockPreview,"BACKGROUND",ACC[1],ACC[2],ACC[3],.24); dockPreview.halo=halo
        halo:SetAllPoints()
        local inner=rect(dockPreview,"ARTWORK",ACC[1],ACC[2],ACC[3],.55); dockPreview.inner=inner
        inner:SetPoint("LEFT"); inner:SetPoint("RIGHT"); inner:SetHeight(6)
        local core=rect(dockPreview,"OVERLAY",ACC[1],ACC[2],ACC[3],1); dockPreview.core=core
        core:SetPoint("LEFT"); core:SetPoint("RIGHT"); core:SetHeight(2)
    end
    dockPreview.halo:SetColorTexture(ACC[1],ACC[2],ACC[3],.24)
    dockPreview.inner:SetColorTexture(ACC[1],ACC[2],ACC[3],.55)
    dockPreview.core:SetColorTexture(ACC[1],ACC[2],ACC[3],1)
    dockPreview:ClearAllPoints()
    local y=side=="above" and GAP/2 or -GAP/2
    local edge=side=="above" and "TOP" or "BOTTOM"
    dockPreview:SetPoint("LEFT",targetFrame,edge.."LEFT",0,y)
    dockPreview:SetPoint("RIGHT",targetFrame,edge.."RIGHT",0,y)
    dockPreview:SetHeight(12); dockPreview:Show()
end
local function count() local n=0 for _ in pairs(db.windows) do n=n+1 end return n end
local function addWindow(id,mode,attach)
    if count()>=MAXWINDOWS then msg(L.MAX_WINDOWS_PREFIX..MAXWINDOWS..L.MAX_WINDOWS_SUFFIX); return end
    local c=db.windows[id]
    local i
    if attach then
        local r=root(id)
        local rc=db.windows[r]
        local x,y=displayedPos(r)
        if not x then x,y=rc.x,rc.y end
        -- Insert directly above the invoking window, not at the group's tail.
        i=newConfig(mode,x,y,c.parent)
        local new=db.windows[i]
        new.width,new.rows,new.locked=rc.width,rc.rows,rc.locked
        c.parent=i
        local newRoot=root(i)
        setGroupSize(newRoot,new.width,new.rows)
        local top=db.windows[newRoot]
        top.x=x
        -- Grow upwards to retain the invoking window's existing position
        -- and the windows below it when space permits.
        top.y=y+TOP+top.rows*ROW+FOOT+GAP
    else
        local w,h=screenSize()
        i=newConfig(mode,0,0,nil)
        local new=db.windows[i]
        if w then
            new.x=(w-new.width)/2
            new.y=-(h-(TOP+new.rows*ROW+FOOT))/2
        else
            new.centerOnLayout=true
        end
    end
    makeWindow(i); layout(); refresh()
end
local function closeWindow(id)
    if count()==1 then msg(L.LAST_WINDOW); return end
    local c=db.windows[id]; local nextID=child(id)
    if nextID then
        savePos(nextID); db.windows[nextID].parent=c.parent; db.windows[nextID].locked=locked(id)
    end
    if detail and detail.owner==windows[id] then detail:Hide() end
    windows[id]:Hide(); windows[id]=nil; db.windows[id]=nil
    layout(); refresh()
end
local function classColor(class)
    local c=readable(class) and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if c then return c.r,c.g,c.b end
    return .56,.65,.74
end
local function setIcon(row,source)
    local class=source.classFilename
    local coords=readable(class) and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
    if coords then
        row.icon:SetTexture("Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES")
        row.icon:SetTexCoord(unpack(coords))
    elseif readable(source.specIconID) and source.specIconID~=0 then
        row.icon:SetTexture(source.specIconID); row.icon:SetTexCoord(.08,.92,.08,.92)
    else
        row.icon:SetTexture(134400); row.icon:SetTexCoord(.08,.92,.08,.92)
    end
end
-- Use the game's native presentation API for protected live combat numbers.
-- Static breakpoints preserve the RCM K/M/B style without inspecting secret values.
local numberAbbrevOptions={
    locale="enUS",
    breakpointData={
        {breakpoint=1000000000, significandDivisor=10000000, fractionDivisor=100, abbreviation="B", abbreviationIsGlobal=false},
        {breakpoint=1000000, significandDivisor=10000, fractionDivisor=100, abbreviation="M", abbreviationIsGlobal=false},
        {breakpoint=1000, significandDivisor=100, fractionDivisor=10, abbreviation="K", abbreviationIsGlobal=false},
        {breakpoint=1, significandDivisor=1, fractionDivisor=1, abbreviation="", abbreviationIsGlobal=false},
    },
}
local function nativeValueText(fs,v)
    -- The result may itself be secret; pass it directly to the display.
    fs:SetText(AbbreviateNumbers(v,numberAbbrevOptions))
end
local function valueText(fs,v)
    if secret(v) then
        -- Older clients may not support native secret-safe abbreviation.
        if type(AbbreviateNumbers)=="function" and pcall(nativeValueText,fs,v) then return end
        fs:SetFormattedText("%.0f",v)
    elseif num(v) then
        if v>=1000000000 then fs:SetFormattedText("%.2fB",v/1000000000)
        elseif v>=1000000 then fs:SetFormattedText("%.2fM",v/1000000)
        elseif v>=1000 then fs:SetFormattedText("%.1fK",v/1000)
        else fs:SetFormattedText("%.0f",v) end
    else fs:SetText("-") end
end
local function createRow(f,i)
    local r=CreateFrame("Button",nil,f); r:SetHeight(ROW-3)
    r.back=rect(r,"BACKGROUND",.11,.14,.18,.91); r.back:SetAllPoints()
    r.bar=CreateFrame("StatusBar",nil,r)
    r.bar:SetAllPoints(); r.bar:SetStatusBarTexture(TEX); r.bar:SetMinMaxValues(0,1); r.bar:SetValue(0)
    r.bar:SetFrameLevel(r:GetFrameLevel()+1)
    local top=CreateFrame("Frame",nil,r); top:SetAllPoints(); top:SetFrameLevel(r.bar:GetFrameLevel()+1)
    r.icon=top:CreateTexture(nil,"ARTWORK"); r.icon:SetSize(20,20); r.icon:SetPoint("LEFT",1,0)
    r.rank=label(top,10,.76,.82,.85,"CENTER"); r.rank:SetPoint("LEFT",24,0); r.rank:SetWidth(20); r.rank:SetText(i)
    r.name=label(top,12,1,1,1,nil,true); r.name:SetPoint("LEFT",47,0); r.name:SetMaxLines(1)
    r.amount=label(top,12,.97,.98,1,"RIGHT")
    r.rate=label(top,12,.85,.91,.94,"RIGHT")
    r.percent=label(top,11,.77,.85,.89,"RIGHT")
    r.percent:SetPoint("RIGHT",-8,0); r.percent:SetWidth(47)
    r.rate:SetPoint("RIGHT",r.percent,"LEFT",-8,0); r.rate:SetWidth(80)
    r.amount:SetPoint("RIGHT",r.rate,"LEFT",-10,0); r.amount:SetWidth(92)
    r.name:SetPoint("RIGHT",r.amount,"LEFT",-7,0)
    r.mark=rect(top,"OVERLAY",ACC[1],ACC[2],ACC[3],1); r.mark:SetPoint("TOPLEFT",0,0); r.mark:SetPoint("BOTTOMLEFT",0,0); r.mark:SetWidth(2); r.mark:Hide()
    r:EnableMouse(true)
    r:SetScript("OnClick",function()
        if r.source then showDetail(f,r) end
    end)
    r:Hide(); return r
end
local function updateWindow(f,data,active,status)
    local c=db.windows[f.id]; local mode=MODES[c.mode]
    if secret(data) or type(data)~="table" then data=nil end
    local sources=data and data.combatSources
    if secret(sources) or type(sources)~="table" then sources=nil end
    f.detailSources=sources
    local n=sources and #sources or 0
    f.offset=clamp(f.offset or 0,0,math.max(0,n-c.rows))
    local total=data and data.totalAmount
    local max=data and data.maxAmount
    -- Respect native order: ordering and aggregation of protected combat values is forbidden.
    if not num(total) and not secret(total) and sources then
        total=0
        for _,s in ipairs(sources) do
            if secret(s) or type(s)~="table" or not num(s.totalAmount) then total=nil; break end
            total=total+s.totalAmount
        end
    end
    for i=1,c.rows do
        local r=f.rows[i]; local s=sources and sources[i+f.offset]
        r.source=nil
        if not secret(s) and type(s)=="table" then
            r.source=s
            local rank=i+f.offset
            r.rank:SetText(rank)
            r.name:SetText(s.name)
            valueText(r.amount,s.totalAmount); if mode.count then r.rate:SetText("") else valueText(r.rate,s.amountPerSecond) end
            if num(s.totalAmount) and num(total) and total>0 then
                r.percent:SetFormattedText("%.1f%%",s.totalAmount*100/total)
            else r.percent:SetText("-") end
            local rr,gg,bb=classColor(s.classFilename)
            r.bar:SetStatusBarColor(rr,gg,bb,.52)
            setIcon(r,s)
            if readable(s.isLocalPlayer) and s.isLocalPlayer then r.mark:Show() else r.mark:Hide() end
            local upper=max
            if not secret(upper) and (not num(upper) or upper<=0) then upper=1 end
            local val=s.totalAmount
            if not readable(val) and not secret(val) then val=0 end
            local interp=Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.ExponentialEaseOut or 1
            r.bar:SetMinMaxValues(0,upper,interp)
            r.bar:SetValue(val,interp)
            r:Show()
        else r:Hide() end
    end
    for i=c.rows+1,#f.rows do f.rows[i].source=nil; f.rows[i]:Hide() end
    f.empty:SetShown(n==0)
    local emptyText=demo and L.NO_DEMO or (not modeSupported(mode) and L.MODE_UNAVAILABLE or (not C_DamageMeter and L.NO_API or L.WAIT_DATA))
    if mode.count and not demo then
        if status=="restricted" then emptyText=L.COUNT_RESTRICTED
        elseif status=="unsupported" then emptyText=L.MODE_UNAVAILABLE
        elseif status=="unavailable" then emptyText=L.COUNT_API_UNAVAILABLE
        elseif status=="ok" then emptyText=utilityEmpty[mode.kind] end
    end
    f.empty:SetText(emptyText)
    f.state:SetText(demo and "DEMO" or (active and "LIVE" or L.READY))
    f.state:SetTextColor(active and .40 or .62,active and .92 or .70,active and .79 or .77)
    local shown=n>0 and string.format("%d-%d / %d",f.offset+1,math.min(n,f.offset+c.rows),n) or L.ZERO_PLAYERS
    f.footer:SetText(shown..(active and L.PERCENT_HINT or ""))
    local duration=data and data.durationSeconds
    if num(duration) then f.timer:SetFormattedText("%02d:%02d",math.floor(duration/60),math.floor(duration%60)) else f.timer:SetText(mode.short) end
end
local DEMO_CLASSES={"PALADIN","ROGUE","MAGE","WARRIOR","HUNTER","PRIEST","DRUID","SHAMAN"}
local DEMO_NAMES={"Repact","Алексей","Éléonore","王小明","김민수","山田太郎","Łukasz","Αλέξης"}
local function availableHistory()
    local entries={}
    if not C_DamageMeter or not C_DamageMeter.GetAvailableCombatSessions then return entries end
    local ok,list=pcall(C_DamageMeter.GetAvailableCombatSessions)
    if not ok or secret(list) or type(list)~="table" then return entries end
    for _,session in ipairs(list) do
        if not secret(session) and type(session)=="table" then
            local id,name=session.sessionID,session.name
            if num(id) then
                if not readable(name) or type(name)~="string" or name=="" then name=L.FIGHT_NUMBER..id end
                entries[#entries+1]={id=id,name=name}
            end
        end
    end
    table.sort(entries,function(a,b) return a.id>b.id end)
    return entries
end
local function demoData(m)
    local t=demoClock%64+1
    local d={combatSources={},maxAmount=0,totalAmount=0,durationSeconds=t}
    for i=1,8 do
        local phase=i*1.75
        local weight=1+0.05*(9-i)
        local amount=math.floor((t*weight + 5*(math.cos(phase)-math.cos(t*.22+phase)))*1200*(m==2 and 4 or m>=3 and .42 or 1))
        if MODES[m].count then amount=math.floor(amount/12000) end
        amount=math.max(1,amount)
        d.combatSources[i]={name=DEMO_NAMES[i],classFilename=DEMO_CLASSES[i],totalAmount=amount,amountPerSecond=amount/t,isLocalPlayer=i==1}
        d.maxAmount=math.max(d.maxAmount,amount); d.totalAmount=d.totalAmount+amount
    end
    table.sort(d.combatSources,function(a,b) return a.totalAmount>b.totalAmount end)
    return d
end
-- Native sessions are shared. A local overall boundary is a snapshot of
-- PUBLIC values only; never reset the native history for an automatic reset.
local function publicString(v)
    if readable(v) and type(v)=="string" then return v end
end
local function sourceKey(s)
    if secret(s.sourceGUID) or secret(s.sourceCreatureID) or secret(s.name) then return end
    local guid=publicString(s.sourceGUID)
    if guid and guid~="" then return "g:"..guid end
    if num(s.sourceCreatureID) and s.sourceCreatureID>0 then return "c:"..s.sourceCreatureID end
    local name=publicString(s.name)
    if name and name~="" then return "n:"..name end
end
local function nativeOverall()
    if not C_DamageMeter or not C_DamageMeter.GetCombatSessionFromType then return end
    local ok,v=pcall(C_DamageMeter.GetCombatSessionFromType,0,0)
    if ok and not secret(v) and type(v)=="table" then return v end
end
local function publicOverall(data)
    if secret(data) or type(data)~="table" then return end
    local sources=data.combatSources
    if secret(sources) or type(sources)~="table" then return end
    local out={combatSources={},byKey={},totalAmount=0,maxAmount=0}
    if num(data.durationSeconds) then
        out.durationSeconds=data.durationSeconds
    elseif C_DamageMeter and C_DamageMeter.GetSessionDurationSeconds then
        local ok,duration=pcall(C_DamageMeter.GetSessionDurationSeconds,0)
        if ok and num(duration) then out.durationSeconds=duration end
    end
    for _,src in ipairs(sources) do
        if secret(src) or type(src)~="table" or not num(src.totalAmount) then return end
        local key=sourceKey(src)
        if not key or out.byKey[key] then return end
        local row={
            name=publicString(src.name) or L.PLAYER,
            sourceGUID=publicString(src.sourceGUID),
            sourceCreatureID=num(src.sourceCreatureID) and src.sourceCreatureID or nil,
            classFilename=publicString(src.classFilename),
            specIconID=num(src.specIconID) and src.specIconID or nil,
            isLocalPlayer=readable(src.isLocalPlayer) and src.isLocalPlayer==true or false,
            totalAmount=src.totalAmount,
            runKey=key,
        }
        out.byKey[key]=row; out.combatSources[#out.combatSources+1]=row
        out.totalAmount=out.totalAmount+row.totalAmount
        out.maxAmount=math.max(out.maxAmount,row.totalAmount)
    end
    -- Native total is preferred only for detecting a reset of the shared source.
    out.nativeTotal=num(data.totalAmount) and data.totalAmount or out.totalAmount
    return out
end
local function publicSpellTotals(data)
    if secret(data) or type(data)~="table" then return end
    local spells=data.combatSpells
    if secret(spells) or type(spells)~="table" then return end
    local totals={}
    for _,sp in ipairs(spells) do
        if secret(sp) or type(sp)~="table" or not num(sp.spellID) or not num(sp.totalAmount) then return end
        totals[sp.spellID]=(totals[sp.spellID] or 0)+sp.totalAmount
    end
    return totals
end
local function baselineSpells(row)
    if not C_DamageMeter or not C_DamageMeter.GetCombatSessionSourceFromType then return end
    if not row.sourceGUID and not row.sourceCreatureID then return end
    local ok,data=pcall(C_DamageMeter.GetCombatSessionSourceFromType,0,0,row.sourceGUID,row.sourceCreatureID)
    if ok then return publicSpellTotals(data) end
end
local function clearOverallRun()
    if not overallRun then return end
    overallRun.baseline=nil; overallRun.last=nil; overallRun.pending=nil
    overallFrozen=false
end
local function localOverall(data)
    overallFrozen=false
    if not overallRun then return data end
    if overallRun.pending then overallFrozen=true; return {combatSources={},maxAmount=0,totalAmount=0} end
    local base=overallRun.baseline
    if not base then return data end
    local current=publicOverall(data)
    if not current then
        overallFrozen=true
        return overallRun.last or {combatSources={},maxAmount=0,totalAmount=0}
    end
    -- The game may start a new native overall automatically (e.g. logout).
    if (num(base.nativeTotal) and current.nativeTotal<base.nativeTotal)
        or (num(base.durationSeconds) and num(current.durationSeconds) and current.durationSeconds<base.durationSeconds) then
        clearOverallRun()
        return data
    end
    local result={combatSources={},totalAmount=0,maxAmount=0}
    if num(current.durationSeconds) and num(base.durationSeconds) then
        result.durationSeconds=math.max(0,current.durationSeconds-base.durationSeconds)
    end
    for _,row in ipairs(current.combatSources) do
        local previous=base.byKey[row.runKey]
        local amount=math.max(0,row.totalAmount-(previous and previous.totalAmount or 0))
        if amount>0 then
            row.totalAmount=amount
            if result.durationSeconds and result.durationSeconds>0 then row.amountPerSecond=amount/result.durationSeconds end
            result.combatSources[#result.combatSources+1]=row
            result.totalAmount=result.totalAmount+amount
            result.maxAmount=math.max(result.maxAmount,amount)
        end
    end
    table.sort(result.combatSources,function(a,b) return a.totalAmount>b.totalAmount end)
    overallRun.last=result
    return result
end
local function localOverallDetails(data,ctx)
    if not ctx.runKey or not overallRun or not overallRun.baseline then return data end
    if overallRun.pending or overallFrozen then return end
    local current=publicSpellTotals(data)
    if not current then return end
    local previous=overallRun.baseline.byKey[ctx.runKey]
    if previous and previous.totalAmount>0 and not previous.spells then return end
    local spells=previous and previous.spells or {}
    local out={combatSpells={},totalAmount=0,maxAmount=0}
    for id,total in pairs(current) do
        local value=math.max(0,total-(spells[id] or 0))
        if value>0 then
            out.combatSpells[#out.combatSpells+1]={spellID=id,totalAmount=value}
            out.totalAmount=out.totalAmount+value; out.maxAmount=math.max(out.maxAmount,value)
        end
    end
    table.sort(out.combatSpells,function(a,b) return a.totalAmount>b.totalAmount end)
    return out
end
local function spellInfo(id)
    if not num(id) then return L.UNKNOWN_SPELL,UNKNOWN end
    if id==0 then return L.MELEE,ICONS.."Ability_MeleeDamage" end
    if C_Spell and C_Spell.GetSpellInfo then
        local ok,info=pcall(C_Spell.GetSpellInfo,id)
        if ok and not secret(info) and type(info)=="table" then
            return readable(info.name) and info.name or L.UNKNOWN_SPELL, readable(info.iconID) and info.iconID or UNKNOWN
        end
    end
    if GetSpellInfo then
        local ok,name,_,icon=pcall(GetSpellInfo,id)
        if ok and readable(name) then return name,readable(icon) and icon or UNKNOWN end
    end
    return L.UNKNOWN_SPELL.." #"..id,UNKNOWN
end
local function fetchDetails(ctx)
    if ctx.demo then
        local total=ctx.amount or 1000
        local spells={}
        for i,id in ipairs({6603,133,116,585,172}) do
            local amount=math.floor(total*({.36,.25,.18,.12,.09})[i])
            spells[i]={spellID=id,totalAmount=amount,amountPerSecond=amount/10}
        end
        return {combatSpells=spells,totalAmount=total,maxAmount=spells[1].totalAmount}
    end
    if not C_DamageMeter or not modeSupported(ctx.mode) then return end
    if not ctx.guid and not ctx.creature then return end
    local fn,session
    if ctx.history then fn=C_DamageMeter.GetCombatSessionSourceFromID; session=ctx.history
    else fn=C_DamageMeter.GetCombatSessionSourceFromType; session=sessionKind(ctx.mode) end
    local function query(api,segment)
        if not api or segment==nil then return false,nil end
        local ok,v=pcall(api,segment,modeKind(ctx.mode),ctx.guid,ctx.creature)
        if not ok and ctx.guid then ok,v=pcall(api,segment,modeKind(ctx.mode),ctx.guid) end
        return ok,v
    end
    local ok,v=query(fn,session)
    if ctx.mode.count and ctx.mode.session==0 and not ctx.history and (not ok or (not secret(v) and type(v)~="table")) then
        ok,v=query(C_DamageMeter.GetCombatSessionSourceFromID,0)
    end
    if ok and not secret(v) and type(v)=="table" then return localOverallDetails(v,ctx) end
end
local function createSpellRow(p,i)
    local r=CreateFrame("Frame",nil,p); r:SetHeight(ROW-3)
    -- Every component of the overlay is on the same explicit foreground
    -- strata, with a deterministic background -> fill -> text order.
    r:SetFrameStrata("HIGH"); r:SetFrameLevel(p:GetFrameLevel()+1)
    r:SetPoint("TOPLEFT",6,-TOP-(i-1)*ROW); r:SetPoint("TOPRIGHT",-6,-TOP-(i-1)*ROW)
    r.back=rect(r,"BACKGROUND",.11,.15,.19,.94); r.back:SetAllPoints()
    r.bar=CreateFrame("StatusBar",nil,r); r.bar:SetAllPoints(); r.bar:SetStatusBarTexture(TEX); r.bar:SetMinMaxValues(0,1)
    local top=CreateFrame("Frame",nil,r); r.top=top
    top:SetFrameStrata("HIGH"); top:SetFrameLevel(p:GetFrameLevel()+3); top:SetAllPoints()
    r.icon=top:CreateTexture(nil,"ARTWORK"); r.icon:SetSize(20,20); r.icon:SetPoint("LEFT",1,0)
    r.share=label(top,11,.84,.90,.95,"RIGHT"); r.share:SetPoint("RIGHT",-8,0); r.share:SetWidth(52)
    r.amount=label(top,12,1,1,1,"RIGHT"); r.amount:SetPoint("RIGHT",r.share,"LEFT",-8,0); r.amount:SetWidth(90)
    r.name=label(top,12,1,1,1,nil,true); r.name:SetPoint("LEFT",27,0); r.name:SetPoint("RIGHT",r.amount,"LEFT",-8,0); r.name:SetMaxLines(1)
    return r
end
-- Keep only readable identity fields. A name-only or local-player
-- selection can become a GUID-based selection after the client releases
-- protected data; never infer identity from rank, class or a secret value.
local function detailIdentity(source)
    if secret(source) or type(source)~="table" then return end
    local guid=publicString(source.sourceGUID)
    local name=publicString(source.name)
    local creature=num(source.sourceCreatureID) and source.sourceCreatureID>0 and source.sourceCreatureID or nil
    return {guid=guid and guid~="" and guid or nil,name=name and name~="" and name or nil,
        creature=creature,own=readable(source.isLocalPlayer) and source.isLocalPlayer==true or false}
end
local function identityKnown(identity)
    return identity and (identity.guid or identity.own or identity.name or identity.creature)
end
local function identityMatches(identity,source)
    local candidate=detailIdentity(source)
    if not identityKnown(identity) or not candidate then return false end
    -- The GUID, when both are readable, is the strongest identity check.
    if identity.guid and candidate.guid then return identity.guid==candidate.guid end
    if identity.own then return candidate.own end
    if identity.name and candidate.name then return identity.name==candidate.name end
    if identity.creature and candidate.creature then return identity.creature==candidate.creature end
    return false
end
local function resolveDetailSource(f,ctx)
    if not identityKnown(ctx.identity) then return nil end
    local sources=f.detailSources
    if secret(sources) or type(sources)~="table" then return end
    local found,rank
    local protectedIdentity=false
    for i,source in ipairs(sources) do
        if secret(source) or (type(source)=="table" and
            (secret(source.sourceGUID) or secret(source.name) or secret(source.sourceCreatureID))) then
            protectedIdentity=true
        end
        if identityMatches(ctx.identity,source) then
            -- A name or creature may be shared; don't show the wrong player.
            if found then return nil,nil,"ambiguous" end
            found,rank=source,i
        end
    end
    if not found then return nil,nil,protectedIdentity and "restricted" or "missing" end
    local i=rank-(f.offset or 0)
    local row=f.rows[i]
    if not row or not row:IsShown() or i>db.windows[f.id].rows then return nil,nil,"offscreen" end
    local identity=detailIdentity(found)
    -- Promote the original public identity only after an unambiguous match.
    ctx.identity.guid=ctx.identity.guid or identity.guid
    ctx.identity.name=ctx.identity.name or identity.name
    ctx.identity.creature=ctx.identity.creature or identity.creature
    ctx.identity.own=ctx.identity.own or identity.own
    ctx.guid=identity.guid
    ctx.creature=identity.creature
    if ctx.demo and num(found.totalAmount) then ctx.amount=found.totalAmount end
    if ctx.mode.kind==0 and ctx.mode.session==0 and not ctx.history then
        ctx.runKey=publicString(found.runKey)
    end
    return row,found
end
local function positionDetail(p)
    local f,ctx=p.owner,p.ctx
    if not f or not ctx or not db or db.hidden or windows[f.id]~=f or not db.windows[f.id] or not f:IsShown()
        or MODES[db.windows[f.id].mode]~=ctx.mode or f.historyID~=ctx.history
        or (demo and not f.historyID)~=ctx.demo then return false end
    local row,source,reason=resolveDetailSource(f,ctx)
    ctx.needsSelection=not identityKnown(ctx.identity)
    ctx.awaitingIdentity=not row and live and reason=="restricted"
    if ctx.needsSelection or ctx.awaitingIdentity then
        -- We cannot track an entirely opaque non-local player across a new
        -- ranking. Keep the explanatory panel only on the original row while
        -- restricted; request an explicit selection when it becomes readable.
        if p.anchorRow and p.anchorRow:IsShown() and p.anchorRow.source then
            row=p.anchorRow
        end
        ctx.guid,ctx.creature=nil,nil
    elseif source then
        p.title:SetText(source.name)
    end
    if not row then return false end
    local width,height=f:GetWidth(),f:GetHeight()
    if not num(width) or not num(height) then return false end
    local screenTop,screenBottom,rowTop,rowBottom=UIParent:GetTop(),UIParent:GetBottom(),row:GetTop(),row:GetBottom()
    local availableAbove,availableBelow=height,height
    if num(screenTop) and num(rowTop) then availableAbove=math.max(0,screenTop-rowTop-3) end
    if num(screenBottom) and num(rowBottom) then availableBelow=math.max(0,rowBottom-screenBottom-3) end
    local minHeight=TOP+ROW+FOOT
    local above=availableAbove>=minHeight or availableAbove>=availableBelow
    local available=above and availableAbove or availableBelow
    -- Screen-edge fallback: fit as many complete rows as possible without
    -- covering the selected row, which must remain clickable.
    local rows=math.min(db.windows[f.id].rows,math.floor((math.min(height,available)-TOP-FOOT)/ROW))
    if rows<1 then return false end
    local targetHeight=TOP+rows*ROW+FOOT
    if p.anchorRow~=row or p.above~=above or not p.anchorSet then
        p:ClearAllPoints()
        if above then p:SetPoint("BOTTOMLEFT",row,"TOPLEFT",-6,3)
        else p:SetPoint("TOPLEFT",row,"BOTTOMLEFT",-6,-3) end
        p.anchorRow,p.above,p.anchorSet=row,above,true
    end
    p:SetWidth(width)
    if p.targetHeight~=targetHeight then
        p.targetHeight=targetHeight
        if not p.animating then p:SetHeight(targetHeight) end
    end
    p.visibleRows=rows
    for i=1,rows do if not p.rows[i] then p.rows[i]=createSpellRow(p,i) end end
    p.headBg:SetColorTexture(HEADER[1],HEADER[2],HEADER[3],1)
    p.line:SetColorTexture(ACC[1],ACC[2],ACC[3],1)
    return true
end
refreshDetail=function()
    if not detail or not detail:IsShown() or not detail.ctx then return end
    local ctx=detail.ctx
    if not positionDetail(detail) then detail:Hide(); return end
    local data=not ctx.needsSelection and not ctx.awaitingIdentity and fetchDetails(ctx) or nil
    local spells=data and data.combatSpells
    if secret(spells) or type(spells)~="table" then spells=nil end
    local n=spells and #spells or 0
    detail.offset=clamp(detail.offset or 0,0,math.max(0,n-detail.visibleRows))
    local total=data and data.totalAmount
    if not num(total) and not secret(total) and spells then
        total=0
        for _,sp in ipairs(spells) do
            if secret(sp) or type(sp)~="table" or not num(sp.totalAmount) then total=nil; break end
            total=total+sp.totalAmount
        end
    end
    local max=data and data.maxAmount
    if not num(max) and not secret(max) then max=1 end
    if num(max) and max<=0 then max=1 end
    for i,r in ipairs(detail.rows) do
        local sp=i<=detail.visibleRows and spells and spells[i+detail.offset]
        if not secret(sp) and type(sp)=="table" then
            local name,icon=spellInfo(sp.spellID)
            r.icon:SetTexture(icon); r.icon:SetTexCoord(.07,.93,.07,.93)
            r.name:SetText(name); valueText(r.amount,sp.totalAmount)
            if num(sp.totalAmount) and num(total) and total>0 then r.share:SetFormattedText("%.1f%%",100*sp.totalAmount/total) else r.share:SetText("-") end
            r.bar:SetStatusBarColor(ctx.mode.color[1],ctx.mode.color[2],ctx.mode.color[3],.35)
            r.bar:SetMinMaxValues(0,max)
            local v=sp.totalAmount; if not num(v) and not secret(v) then v=0 end
            r.bar:SetValue(v); r:Show()
        else r:Hide() end
    end
    detail.empty:SetShown(n==0)
    if ctx.needsSelection and not live then detail.empty:SetText(L.DETAIL_SELECT_AGAIN)
    else detail.empty:SetText(live and L.DETAIL_COMBAT or L.DETAIL_UNAVAILABLE) end
    detail.footer:SetText(n>0 and (string.format("%d–%d / %d",detail.offset+1,math.min(n,detail.offset+detail.visibleRows),n).."  •  "..L.SCROLL) or "")
end
showDetail=function(f,row)
    local source=row and row.source
    if secret(source) or type(source)~="table" then return end
    local m=MODES[db.windows[f.id].mode]
    local identity=detailIdentity(source)
    if detail and detail:IsShown() and detail.owner==f and detail.ctx
        and detail.ctx.mode==m and detail.ctx.history==f.historyID
        and (identityMatches(detail.ctx.identity,source) or (not identityKnown(detail.ctx.identity) and not identityKnown(identity) and detail.anchorRow==row)) then
        detail:Hide(); return
    end
    if not detail then
        -- Render on UIParent, independently of the meter frame tree.
        -- The selected row remains the anchor; owner/ctx govern visibility.
        -- Reparenting the overlay to a meter can inherit its lower draw layer.
        local p=CreateFrame("Frame",nil,UIParent); detail=p
        p:SetFrameStrata("HIGH"); p:SetFrameLevel(100); p:SetClampedToScreen(false)
        p:EnableMouse(true); p:EnableMouseWheel(true)
        p:SetScript("OnMouseWheel",function(_,d) p.offset=math.max(0,p.offset-d); refreshDetail() end)
        p:SetScript("OnHide",function(self) self.animating=false; self:SetAlpha(1) end)
        p:SetScript("OnUpdate",function(self,dt)
            if not self.animating then return end
            self.progress=math.min(1,self.progress+dt/.14)
            local t=1-(1-self.progress)^3
            self:SetHeight(8+(self.targetHeight-8)*t)
            -- Keep the overlay opaque throughout the reveal so meter text
            -- cannot bleed through. Only its clipped height is animated.
            self:SetAlpha(1)
            if self.progress>=1 then self.animating=false; self:SetHeight(self.targetHeight); self:SetAlpha(1) end
        end)
        local back=rect(p,"BACKGROUND",.045,.065,.085,1); p.back=back; back:SetAllPoints(); border(p,.25,.40,.44,1)
        p.headBg=rect(p,"ARTWORK",HEADER[1],HEADER[2],HEADER[3],1)
        p.headBg:SetPoint("TOPLEFT",1,-3); p.headBg:SetPoint("TOPRIGHT",-1,-3); p.headBg:SetHeight(34)
        p.line=rect(p,"OVERLAY",1,1,1,1); p.line:SetPoint("TOPLEFT"); p.line:SetPoint("TOPRIGHT"); p.line:SetHeight(2)
        local close=button(p,"X",25,25,function() p:Hide() end); p.close=close
        close:SetFrameStrata("HIGH"); close:SetFrameLevel(p:GetFrameLevel()+4); close:SetPoint("TOPRIGHT",-5,-6)
        p.title=label(p,14,1,1,1,nil,true); p.title:SetPoint("TOPLEFT",10,-5); p.title:SetPoint("TOPRIGHT",close,"TOPLEFT",-6,1); p.title:SetMaxLines(1)
        p.sub=label(p,10,.72,.83,.88,nil,true); p.sub:SetPoint("TOPLEFT",10,-22); p.sub:SetPoint("TOPRIGHT",-36,-22); p.sub:SetMaxLines(1)
        local a=label(p,10,.67,.78,.82); a:SetPoint("TOPLEFT",12,-39); a:SetText(L.ABILITY)
        local c=label(p,10,.67,.78,.82,"RIGHT"); c:SetPoint("TOPRIGHT",-14,-39); c:SetWidth(52); c:SetText(L.SHARE)
        local b=label(p,10,.67,.78,.82,"RIGHT"); b:SetPoint("RIGHT",c,"LEFT",-8,0); b:SetWidth(90); b:SetText(L.TOTAL)
        p.rows={}
        p.empty=label(p,11,.70,.80,.85,"CENTER"); p.empty:SetPoint("TOPLEFT",10,-TOP); p.empty:SetPoint("BOTTOMRIGHT",-10,FOOT); p.empty:SetWordWrap(true)
        p.footer=label(p,10,.65,.75,.81); p.footer:SetPoint("BOTTOMLEFT",10,6); p.footer:SetPoint("BOTTOMRIGHT",-10,6)
    end
    local p=detail
    p:Hide()
    -- Never reparent to a meter; geometry is linked solely by SetPoint.
    p:SetFrameStrata("HIGH"); p:SetFrameLevel(100)
    p.owner,p.anchorRow,p.anchorSet=f,row,false
    local name=source.name
    if not secret(name) and type(name)~="string" then name=L.PLAYER end
    p.ctx={mode=m,history=f.historyID,demo=demo and not f.historyID,identity=identity,
        guid=identity.guid,
        creature=identity.creature,
        amount=num(source.totalAmount) and source.totalAmount or nil,
        runKey=not f.historyID and m.kind==0 and m.session==0 and publicString(source.runKey) or nil}
    p.title:SetText(name); p.sub:SetText(m.title.."  •  "..(f.historyName or L.LIVE_CURRENT))
    p.line:SetColorTexture(ACC[1],ACC[2],ACC[3],1)
    p.offset,p.targetHeight=0,nil
    p.animating=false
    if not positionDetail(p) then return end
    p:Show(); refreshDetail()
    -- In clients supporting child clipping, reveal from the anchored edge.
    -- Otherwise the panel opens immediately without an unsafe visual overflow.
    if p:IsShown() and p.SetClipsChildren and pcall(p.SetClipsChildren,p,true) then
        p.progress=0; p.animating=true; p:SetHeight(8); p:SetAlpha(1)
    end
end
refresh=function()
    if not db or db.hidden then return end
    local cache,cacheStatus={},{}
    for id,f in pairs(windows) do
        if f:IsShown() then
            local m=db.windows[id].mode; local key=f.historyID and (m..":"..f.historyID) or m; local data=cache[key]
            if data==nil then
                if MODES[m].count and (not demo or f.historyID) then
                    local status
                    data,status=readUtility(MODES[m],f.historyID)
                    cacheStatus[key]=status
                elseif not modeSupported(MODES[m]) and not demo then
                    data=nil
                elseif f.historyID then
                    if C_DamageMeter and C_DamageMeter.GetCombatSessionFromID then
                        local ok,v=pcall(C_DamageMeter.GetCombatSessionFromID,f.historyID,MODES[m].kind)
                        if ok and not secret(v) then data=v end
                    end
                elseif demo then data=demoData(m)
                elseif C_DamageMeter and C_DamageMeter.GetCombatSessionFromType then
                    local a=MODES[m]
                    local ok,v=pcall(C_DamageMeter.GetCombatSessionFromType,a.session,a.kind)
                    if ok and not secret(v) then data=v end
                end
                if m==2 and not f.historyID and not demo then data=localOverall(data) end
                cache[key]=data or false
            end
            updateWindow(f,data or nil,live and not demo and not f.historyID,cacheStatus[key])
            if m==2 and not f.historyID and not demo and overallRun and (overallRun.pending or overallFrozen) then
                f.state:SetText(L.OVERALL_PAUSED)
                f.footer:SetText(overallRun.pending and L.OVERALL_PENDING or L.OVERALL_AFTER_COMBAT)
                if not data or not data.combatSources or #data.combatSources==0 then
                    f.empty:SetText(overallRun.pending and L.OVERALL_PENDING or L.OVERALL_AFTER_COMBAT)
                end
            end
            if not f.historyID then f.mode.t:SetText(MODES[m].title.."  v") end
            if f.historyID then
                f.state:SetText("HIST."); f.state:SetTextColor(ACC[1],ACC[2],ACC[3])
                f.mode.t:SetText(MODES[m].title.."  v")
                f.footer:SetText(f.historyName or L.HISTORY)
                if not data and not MODES[m].count then f.empty:SetText(L.FIGHT_UNAVAILABLE) end
            end
        end
    end
    refreshDetail()
end
layout=function()
    if not db then return end
    local w,h=screenSize()
    if not w then layoutPending=true; return end
    layoutPending=false
    lastLayoutWidth,lastLayoutHeight=w,h
    for _,id in ipairs(ids()) do
        if root(id)==id then local c=db.windows[id]; setGroupSize(id,c.width,c.rows,false) end
    end
    local function place(id,seen)
        if seen[id] then return end
        seen[id]=true
        local c,f=db.windows[id],windows[id]
        c.width=clamp(c.width,MINW,MAXW); c.rows=clamp(math.floor(c.rows),1,MAXROWS)
        if c.parent and windows[c.parent] then place(c.parent,seen) end
        f:SetSize(c.width,TOP+c.rows*ROW+FOOT)
        for i=1,c.rows do
            if not f.rows[i] then f.rows[i]=createRow(f,i) end
            local r=f.rows[i]; r:ClearAllPoints(); r:SetPoint("TOPLEFT",f,"TOPLEFT",6,-TOP-(i-1)*ROW); r:SetPoint("TOPRIGHT",f,"TOPRIGHT",-6,-TOP-(i-1)*ROW)
        end
        if not f.moving then f:ClearAllPoints() end
        if c.parent and windows[c.parent] then
            f:SetPoint("TOPLEFT",windows[c.parent],"BOTTOMLEFT",0,-GAP)
        elseif not f.moving then
            if c.centerOnLayout then
                c.x=(w-c.width)/2; c.y=-(h-groupHeight(id))/2
                c.centerOnLayout=nil
            end
            local x=clamp(c.x,0,math.max(0,w-c.width))
            local y=clamp(c.y,-math.max(0,h-groupHeight(id)),0)
            f:SetPoint("TOPLEFT",UIParent,"TOPLEFT",x,y)
        end
        local m=MODES[c.mode]
        f.mode.t:SetText(m.title.."  v"); decorate(f.mode,m.icon,m.color,false); f.amountHead:SetText(m.amount); f.rateHead:SetText(m.rate)
        paintLock(f.lock,locked(id))
        f.accent:SetColorTexture(ACC[1],ACC[2],ACC[3],1)
        f.brand:SetTextColor(ACC[1],ACC[2],ACC[3])
        f.headBg:SetColorTexture(HEADER[1],HEADER[2],HEADER[3],1)
        for _,row in ipairs(f.rows) do row.mark:SetColorTexture(ACC[1],ACC[2],ACC[3],1) end
        f.resize:SetShown(not locked(id))
        f:EnableMouseWheel(true); f:SetShown(not db.hidden)
    end
    local seen={} for _,id in ipairs(ids()) do place(id,seen) end
end
cursorUI=function()
    local x,y=GetCursorPosition()
    local scale=UIParent:GetEffectiveScale()
    return x/scale,y/scale
end
local function startMove(id)
    if locked(id) or draggingRoot or resizeDrag then return end
    local r=root(id); local f=windows[r]
    local x,y=cursorUI()
    savePos(r)
    local cfg=db.windows[r]
    draggingRoot=r; f.moving=true
    dragState={x=x,y=y,left=cfg.x,top=cfg.y}
    hideDockPreview()
end
local function updateDrag()
    local r=draggingRoot
    if not r or not dragState or not windows[r] then return end
    local f,c=windows[r],db.windows[r]
    local x,y=cursorUI()
    c.x=clamp(dragState.left+x-dragState.x,0,math.max(0,UIParent:GetWidth()-c.width))
    c.y=clamp(dragState.top+y-dragState.y,-math.max(0,UIParent:GetHeight()-groupHeight(r)),0)
    f:ClearAllPoints(); f:SetPoint("TOPLEFT",UIParent,"TOPLEFT",c.x,c.y)
    local target,side=findDock(r)
    dragState.target,dragState.side=target,side
    showDockPreview(target,side)
end
local function stopMove(id)
    local r=draggingRoot
    if not r then return end
    local f=windows[r]
    -- Commit exactly the last visibly indicated candidate. Recomputing
    -- after native StopMoving can change frame geometry and lose the dock.
    local target,side=dragState and dragState.target,dragState and dragState.side
    if f then f.moving=false end
    draggingRoot=nil; dragState=nil; hideDockPreview()
    if f and target and windows[target] and dock(r,target,side) then return end
    layout(); refresh()
end
local function tickResize()
    if not resizeDrag then return end
    local d=resizeDrag
    if not windows[d.id] or locked(d.id) or db.hidden then resizeDrag=nil; return end
    local x,y=cursorUI()
    local w,rows=setGroupSize(d.id,d.width+x-d.x,d.rows+(d.y-y)/ROW)
    if w~=d.lastWidth or rows~=d.lastRows then
        d.lastWidth,d.lastRows=w,rows
        layout(); refresh()
    end
end
local function endResize()
    if resizeDrag then tickResize(); resizeDrag=nil end
end
makeWindow=function(id)
    if windows[id] then return end
    -- Anonymous, manually anchored windows are not subject to the game's
    -- named-frame layout cache or independent native screen clamping.
    local f=CreateFrame("Frame",nil,UIParent)
    windows[id]=f; f.id=id; f.rows={}; f.offset=0; f:Hide()
    f:SetFrameStrata("MEDIUM"); f:SetMovable(true); f:SetResizable(true); f:SetClampedToScreen(false)
    if f.SetResizeBounds then f:SetResizeBounds(MINW,TOP+ROW+FOOT,MAXW,TOP+ROW*MAXROWS+FOOT) end
    f:EnableMouse(true)
    local bg=rect(f,"BACKGROUND",.045,.061,.082,.91); bg:SetAllPoints()
    border(f,.25,.35,.40,.85)
    local accent=rect(f,"ARTWORK",ACC[1],ACC[2],ACC[3],1); f.accent=accent; accent:SetPoint("TOPLEFT",1,-1); accent:SetPoint("TOPRIGHT",-1,-1); accent:SetHeight(2)
    local header=CreateFrame("Frame",nil,f); header:SetPoint("TOPLEFT",2,-3); header:SetPoint("TOPRIGHT",-2,-3); header:SetHeight(33)
    local headBg=rect(header,"BACKGROUND",HEADER[1],HEADER[2],HEADER[3],1); f.headBg=headBg; headBg:SetAllPoints()
    header:EnableMouse(true); header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart",function() startMove(id) end); header:SetScript("OnDragStop",function() stopMove(id) end)
    local brand=label(header,11,ACC[1],ACC[2],ACC[3]); f.brand=brand; brand:SetPoint("LEFT",8,0); brand:SetText("RCM")
    f.mode=button(header,"",182,25,function(b) showMenu(b,id,"mode") end,L.MODE_TOOLTIP)
    f.mode:SetPoint("LEFT",brand,"RIGHT",8,0)
    f.controls=button(header,"+",26,25,function(b) showMenu(b,id,"windows") end,L.WINDOW_CONTROL)
    f.controls:SetPoint("RIGHT",-5,0)
    f.lock=button(header,"",26,25,function()
        endResize()
        local c=db.windows[root(id)]; c.locked=not c.locked; layout()
    end,L.LOCK_TOOLTIP)
    createLockIcon(f.lock)
    f.lock:SetPoint("RIGHT",f.controls,"LEFT",-4,0)
    f.history=button(header,"",26,25,function(b)
        historyPage=1; showMenu(b,id,"history")
    end,L.HISTORY_TOOLTIP)
    createHistoryIcon(f.history)
    f.history:SetPoint("RIGHT",f.lock,"LEFT",-4,0)
    f.state=label(header,10,.62,.70,.77,"RIGHT"); f.state:SetPoint("RIGHT",f.history,"LEFT",-5,0)
    f.state:SetWidth(42)
    local cols=CreateFrame("Frame",nil,f); cols:SetPoint("TOPLEFT",6,-37); cols:SetPoint("TOPRIGHT",-6,-37); cols:SetHeight(18)
    local line=rect(cols,"ARTWORK",.19,.25,.30,.9); line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
    local nameHead=label(cols,10,.60,.70,.77); nameHead:SetPoint("LEFT",47,0); nameHead:SetText(L.PLAYER)
    local percentHead=label(cols,10,.60,.70,.77,"RIGHT"); percentHead:SetPoint("RIGHT",-8,0); percentHead:SetWidth(47); percentHead:SetText(L.SHARE)
    f.rateHead=label(cols,10,.60,.70,.77,"RIGHT"); f.rateHead:SetPoint("RIGHT",percentHead,"LEFT",-8,0); f.rateHead:SetWidth(80)
    f.amountHead=label(cols,10,.60,.70,.77,"RIGHT"); f.amountHead:SetPoint("RIGHT",f.rateHead,"LEFT",-10,0); f.amountHead:SetWidth(92)
    f.empty=label(f,12,.55,.65,.73,"CENTER"); f.empty:SetPoint("TOPLEFT",10,-TOP); f.empty:SetPoint("BOTTOMRIGHT",-10,FOOT); f.empty:SetText(L.READY_TEXT)
    local footer=CreateFrame("Frame",nil,f); footer:SetPoint("BOTTOMLEFT",6,2); footer:SetPoint("BOTTOMRIGHT",-6,2); footer:SetHeight(18)
    f.footer=label(footer,10,.59,.69,.76,nil,true); f.footer:SetPoint("LEFT",3,0); f.footer:SetPoint("RIGHT",footer,"RIGHT",-125,0)
    f.timer=label(footer,10,.72,.82,.87,"RIGHT"); f.timer:SetPoint("RIGHT",-23,0)
    f.resize=button(footer,"/",18,17,function() end,L.RESIZE_TOOLTIP)
    f.resize:SetPoint("RIGHT")
    f.resize:SetScript("OnMouseDown",function(_,btn)
        if btn=="LeftButton" and not locked(id) and not draggingRoot and not resizeDrag then
            local x,y=cursorUI()
            local c=db.windows[root(id)]
            resizeDrag={id=id,x=x,y=y,width=c.width,rows=c.rows,lastWidth=c.width,lastRows=c.rows}
        end
    end)
    f.resize:SetScript("OnMouseUp",function(_,btn)
        if btn=="LeftButton" then endResize() end
    end)
    f:SetScript("OnMouseWheel",function(_,delta)
        f.offset=math.max(0,(f.offset or 0)-delta); refresh()
    end)
end
local function requestReset(reason)
    pendingReset=true; resetReason=reason; resetRetry=0
end
local function performReset()
    if not pendingReset or live or (InCombatLockdown and InCombatLockdown()) then return end
    if not C_DamageMeter or not C_DamageMeter.ResetAllCombatSessions then
        pendingReset=false; msg(L.RESET_UNAVAILABLE); return
    end
    local ok=pcall(C_DamageMeter.ResetAllCombatSessions)
    if ok then
        pendingReset=false
        clearOverallRun()
        for _,f in pairs(windows) do f.offset=0; f.historyID=nil; f.historyName=nil end
        msg(L.RESET_PREFIX..(resetReason or L.MANUAL)..")."); refresh()
    else
        resetRetry=resetRetry+1
        if resetRetry>=3 then pendingReset=false; msg(L.RESET_DENIED) end
    end
end
local function requestOverallReset()
    if not overallRun then return end
    overallRun.pending=true
    overallRun.last=nil
    if detail and detail.ctx and detail.ctx.mode.kind==0 and detail.ctx.mode.session==0 and not detail.ctx.history then detail:Hide() end
    for id,f in pairs(windows) do
        if db.windows[id].mode==2 and not f.historyID then f.offset=0 end
    end
end
local function performOverallReset()
    if not overallRun or not overallRun.pending or live or (InCombatLockdown and InCombatLockdown()) then return end
    local snap=publicOverall(nativeOverall())
    if not snap then return end -- wait until the client exposes usable numbers
    for _,row in ipairs(snap.combatSources) do
        if row.totalAmount>0 then row.spells=baselineSpells(row) end
    end
    overallRun.baseline=snap
    overallRun.last={combatSources={},maxAmount=0,totalAmount=0,durationSeconds=0}
    overallRun.pending=nil
    overallFrozen=false
    refresh()
end
local function instanceKey()
    local inInstance, kind=IsInInstance()
    if not inInstance or (kind~="party" and kind~="raid") then return "world" end
    local name, _, difficulty, _, _, _, _, map=GetInstanceInfo()
    return kind..":"..tostring(map or name)..":"..tostring(difficulty or 0)
end
local function checkZone()
    if not db then return end
    local key=instanceKey()
    if lastZone~=key then
        local previous=lastZone
        lastZone=key; if account then account.lastZones[characterKey]=key end
        if db.autoReset and ((previous and previous~="world") or key~="world") then
            requestOverallReset()
            performOverallReset()
        end
    end
end
showMenu=function(anchor,id,kind)
    if menu and menu:IsShown() and menu.anchor==anchor and kind~="historyPage" then menu:Hide(); return end
    if not menu then
        menu=CreateFrame("Frame",nil,UIParent)
        menu:SetFrameStrata("DIALOG"); menu:SetClampedToScreen(true); menu:EnableMouse(true)
        local bg=rect(menu,"BACKGROUND",.055,.077,.10,.98); bg:SetAllPoints()
        border(menu,.28,.42,.45,1); menu.items={}
    end
    menu.anchor=anchor
    local opts={}
    local function item(t,fn,icon,color,selected) opts[#opts+1]={t,fn,icon,color,selected} end
    if kind=="history" or kind=="historyPage" then
        local f=windows[id]; local entries=availableHistory()
        item((not f.historyID and "> " or "   ")..L.LIVE_CURRENT,function()
            f.historyID=nil; f.historyName=nil; f.offset=0; refresh()
        end,nil,nil,not f.historyID)
        local pages=math.max(1,math.ceil(#entries/9))
        historyPage=clamp(historyPage,1,pages)
        if #entries==0 then item(L.NO_FIGHTS,function() end) end
        for i=(historyPage-1)*9+1,math.min(#entries,historyPage*9) do
            local e=entries[i]
            item((f.historyID==e.id and "> " or "   ")..e.name,function()
                f.historyID=e.id; f.historyName=e.name; f.offset=0; refresh()
            end,nil,nil,f.historyID==e.id)
        end
        if historyPage>1 then item(L.PREV_PAGE,function() historyPage=historyPage-1; showMenu(anchor,id,"historyPage") end) end
        if historyPage<pages then item(L.NEXT_PAGE,function() historyPage=historyPage+1; showMenu(anchor,id,"historyPage") end) end
    elseif kind=="mode" then
        for _,i in ipairs(MODE_ORDER) do
            local m=MODES[i]
            local mode=i
            item((db.windows[id].mode==mode and "> " or "   ")..m.title,function()
                db.windows[id].mode=mode; windows[id].offset=0; layout(); refresh()
            end,m.icon,m.color,db.windows[id].mode==mode)
        end
    else
        item(L.ATTACH_WINDOW,function()
            addWindow(id,(db.windows[id].mode%#MODES)+1,true)
        end)
        item(L.FREE_WINDOW,function()
            addWindow(id,(db.windows[id].mode%#MODES)+1,false)
        end)
        if db.windows[id].parent then item(L.DETACH,function() separate(id) end) end
        if not locked(id) then
            for _,target in ipairs(ids()) do
                local other=target
                if root(other)==other and other~=root(id) then
                    item(L.ATTACH_GROUP..other.." "..MODES[db.windows[other].mode].title,function() dock(id,other) end)
                end
            end
        end
        item(L.CLOSE_WINDOW,function() closeWindow(id) end)
        item(L.SETTINGS,showGuide)
        item(L.RESET_ALL,function()
            if StaticPopup_Show then StaticPopup_Show("RCOMBATMETER_RESET") else requestReset(L.MANUAL) end
        end)
    end
    local menuWidth=(kind=="history" or kind=="historyPage") and 320 or 268
    for _,b in ipairs(menu.items) do b:Hide() end
    for i,opt in ipairs(opts) do
        local b=menu.items[i]
        if not b then b=button(menu,"",258,24,function() end); menu.items[i]=b end
        b:SetWidth(menuWidth-10); b:ClearAllPoints(); b:SetPoint("TOPLEFT",5,-5-(i-1)*26); b.t:SetText(opt[1])
        setLabelFont(b.t,11,kind=="history" or kind=="historyPage")
        decorate(b,opt[3],opt[4],opt[5])
        if (kind=="history" or kind=="historyPage") and opt[1]~=L.PREV_PAGE and opt[1]~=L.NEXT_PAGE then
            b.t:ClearAllPoints(); b.t:SetPoint("LEFT",8,0); b.t:SetPoint("RIGHT",-5,0); b.t:SetJustifyH("LEFT")
        end
        local action=opt[2]; b:SetScript("OnClick",function() menu:Hide(); action() end); b:Show()
    end
    menu:SetSize(menuWidth,10+#opts*26)
    menu:ClearAllPoints()
    local _,y=anchor:GetCenter()
    if y and y<UIParent:GetHeight()/2 then menu:SetPoint("BOTTOMRIGHT",anchor,"TOPRIGHT",0,3)
    else menu:SetPoint("TOPRIGHT",anchor,"BOTTOMRIGHT",0,-3) end
    menu:Show()
end
local function preset(n)
    if detail then detail:Hide() end
    if count()>0 then
        for _,f in pairs(windows) do f:Hide() end
    end
    windows={}; db.windows={}; db.hidden=false
    local w,h=screenSize()
    local x=math.max(0,(w or 448)-448)
    local rows=h and clamp(math.floor((h-120-n*(TOP+FOOT+GAP))/(n*ROW)),1,5) or 5
    local y=h and -math.min(140,math.max(0,h-(60+n*(TOP+rows*ROW+FOOT+GAP)))) or -140
    local prev
    for i=1,n do
        local id=newConfig(i,x,y,prev); db.windows[id].rows=rows
        if not w and not prev then db.windows[id].centerOnLayout=true end
        makeWindow(id); prev=id
    end
    layout(); refresh()
end
local function paintClose()
    if not guide or not guide.finish then return end
    local b=guide.finish
    b.bg:SetColorTexture(ACC[1],ACC[2],ACC[3],1)
    -- Choose a readable label for both dark and bright custom accent colors.
    local luminance=.2126*ACC[1]+.7152*ACC[2]+.0722*ACC[3]
    local v=luminance>.53 and .055 or 1
    b.t:SetTextColor(v,v,v)
end
local function staticAccent()
    local saved=db and db.accentColor
    local out={}
    for i=1,3 do out[i]=type(saved)=="table" and num(saved[i]) and clamp(saved[i],0,1) or DEFAULT_ACC[i] end
    return out
end
local function restoreAccent()
    local c=staticAccent()
    for i=1,3 do ACC[i]=c[i] end
end
local function paintAccent()
    -- Only recolor the small visible accent elements. Never re-layout windows
    -- or query combat data as the hue animates.
    for id,f in pairs(windows) do
        if f:IsShown() then
            f.accent:SetColorTexture(ACC[1],ACC[2],ACC[3],1)
            f.brand:SetTextColor(ACC[1],ACC[2],ACC[3])
            paintLock(f.lock,locked(id))
            if f.historyID then f.state:SetTextColor(ACC[1],ACC[2],ACC[3]) end
            for _,row in ipairs(f.rows) do
                if row.mark:IsShown() then row.mark:SetColorTexture(ACC[1],ACC[2],ACC[3],1) end
            end
        end
    end
    if detail and detail:IsShown() then detail.line:SetColorTexture(ACC[1],ACC[2],ACC[3],1) end
    if dockPreview and dockPreview:IsShown() then
        dockPreview.halo:SetColorTexture(ACC[1],ACC[2],ACC[3],.24)
        dockPreview.inner:SetColorTexture(ACC[1],ACC[2],ACC[3],.55)
        dockPreview.core:SetColorTexture(ACC[1],ACC[2],ACC[3],1)
    end
    if guide then
        guide.accentLine:SetColorTexture(ACC[1],ACC[2],ACC[3],1)
        for _,t in ipairs(guide.accentLabels) do t:SetTextColor(ACC[1],ACC[2],ACC[3]) end
        guide.accentColor.swatch:SetColorTexture(ACC[1],ACC[2],ACC[3],1)
        paintClose()
    end
    if accentPanel then accentPanel.swatch:SetColorTexture(ACC[1],ACC[2],ACC[3],1) end
end
local function updateTheme()
    layout(); refresh(); paintAccent()
    if guide then
        guide.accentColor.t:SetText(L.ACCENT..(db.rgbAccent and " • RGB" or ""))
        guide.headerColor.swatch:SetColorTexture(HEADER[1],HEADER[2],HEADER[3],1)
    end
    if accentPanel then accentPanel.rgb.t:SetText(L.RGB_MODE..(db.rgbAccent and L.ON or L.OFF)) end
end
local function tickRGB(dt)
    if not db.rgbAccent then return end
    rgbPhase=(rgbPhase+dt/9)%1
    rgbElapsed=rgbElapsed+dt
    if rgbElapsed<1/30 then return end
    rgbElapsed=0
    if db.hidden and not (guide and guide:IsShown()) then return end
    -- HSV hue wheel, full saturation softened for readable accent text.
    local h=rgbPhase*6
    local x=1-math.abs(h%2-1)
    local r,g,b
    if h<1 then r,g,b=1,x,0 elseif h<2 then r,g,b=x,1,0
    elseif h<3 then r,g,b=0,1,x elseif h<4 then r,g,b=0,x,1
    elseif h<5 then r,g,b=x,0,1 else r,g,b=1,0,x end
    ACC[1],ACC[2],ACC[3]=.22+.78*r,.22+.78*g,.22+.78*b
    paintAccent()
end
local function chooseColor(key,target)
    if not ColorPickerFrame or not ColorPickerFrame.SetupColorPickerAndShow then
        msg(L.COLOR_UNAVAILABLE); return
    end
    local profile=db
    local isAccent=key=="accentColor"
    local old=isAccent and staticAccent() or {target[1],target[2],target[3]}
    local wasRGB=profile.rgbAccent
    local function apply(a,b,c)
        if db~=profile then return end
        if isAccent then profile.rgbAccent=false end
        target[1],target[2],target[3]=a,b,c
        profile[key]={a,b,c}; updateTheme()
    end
    ColorPickerFrame:SetupColorPickerAndShow({
        r=old[1],g=old[2],b=old[3],hasOpacity=false,
        swatchFunc=function() apply(ColorPickerFrame:GetColorRGB()) end,
        cancelFunc=function()
            if db~=profile then return end
            apply(old[1],old[2],old[3])
            if isAccent then profile.rgbAccent=wasRGB; updateTheme() end
        end
    })
end
local function showAccentMenu()
    if accentPanel and accentPanel:IsShown() then accentPanel:Hide(); return end
    if not accentPanel then
        local p=CreateFrame("Frame",nil,guide); accentPanel=p
        p:SetSize(210,105); p:SetFrameStrata("DIALOG"); p:SetFrameLevel(guide:GetFrameLevel()+20)
        p:EnableMouse(true); p:SetClampedToScreen(true)
        local bg=rect(p,"BACKGROUND",.055,.072,.095,1); bg:SetAllPoints(); border(p,.25,.43,.45,1)
        local title=label(p,12,.83,.88,.92); title:SetPoint("TOPLEFT",10,-9); title:SetText(L.ACCENT)
        p.swatch=rect(p,"ARTWORK",ACC[1],ACC[2],ACC[3],1); p.swatch:SetSize(14,14); p.swatch:SetPoint("TOPRIGHT",-10,-8)
        p.static=button(p,L.STATIC_COLOR,190,28,function()
            p:Hide(); chooseColor("accentColor",ACC)
        end); p.static:SetPoint("TOPLEFT",10,-30)
        p.rgb=button(p,"",190,28,function()
            db.rgbAccent=not db.rgbAccent
            if db.rgbAccent then rgbPhase=0; rgbElapsed=0; tickRGB(1/30)
            else restoreAccent() end
            updateTheme(); p:Hide()
        end); p.rgb:SetPoint("TOPLEFT",10,-64)
    end
    accentPanel:ClearAllPoints(); accentPanel:SetPoint("BOTTOMLEFT",guide.accentColor,"TOPLEFT",0,4)
    accentPanel.rgb.t:SetText(L.RGB_MODE..(db.rgbAccent and L.ON or L.OFF))
    accentPanel.swatch:SetColorTexture(ACC[1],ACC[2],ACC[3],1)
    accentPanel:Show()
end
local function closeSettings()
    if not guide then return end
    db.guideDone=true; demo=false
    if accentPanel then accentPanel:Hide() end
    if profilePanel then profilePanel:Hide() end
    guide:Hide(); refresh()
end
local function toggleMeters()
    if not db then return end
    db.hidden=not db.hidden
    if db.hidden then if detail then detail:Hide() end; if menu then menu:Hide() end end
    layout(); refresh()
end
showGuide=function()
    if menu then menu:Hide() end
    if not guide then
        guide=CreateFrame("Frame","RCombatMeterGuide",UIParent)
        guide:SetSize(540,560); guide:SetPoint("CENTER"); guide:SetFrameStrata("DIALOG"); guide:SetClampedToScreen(true)
        guide:EnableMouse(true); guide:SetMovable(true); guide:RegisterForDrag("LeftButton")
        guide:SetScript("OnDragStart",guide.StartMoving); guide:SetScript("OnDragStop",guide.StopMovingOrSizing)
        local bg=rect(guide,"BACKGROUND",.055,.072,.095,.99); bg:SetAllPoints()
        border(guide,.25,.43,.45,1)
        guide.accentLabels={}
        local line=rect(guide,"ARTWORK",ACC[1],ACC[2],ACC[3],1); guide.accentLine=line; line:SetPoint("TOPLEFT",1,-1); line:SetPoint("TOPRIGHT",-1,-1); line:SetHeight(3)
        local kicker=label(guide,11,ACC[1],ACC[2],ACC[3]); kicker:SetPoint("TOPLEFT",22,-19); kicker:SetText("R-COMBATMETER"); table.insert(guide.accentLabels,kicker)
        guide.author=label(guide,12,.64,.74,.80); guide.author:SetPoint("TOPLEFT",22,-37); guide.author:SetText("by Repact")
        guide.title=label(guide,24,1,1,1); guide.title:SetPoint("TOPLEFT",22,-57); guide.title:SetText(L.GUIDE_TITLE)
        guide.sub=label(guide,12,.64,.74,.80); guide.sub:SetPoint("TOPLEFT",22,-92); guide.sub:SetText(L.GUIDE_SUB)
        local function section(y,titleText)
            local t=label(guide,13,ACC[1],ACC[2],ACC[3]); t:SetPoint("TOPLEFT",22,-y); t:SetText(titleText); table.insert(guide.accentLabels,t)
            return t
        end
        local function divider(y)
            local d=rect(guide,"ARTWORK",.29,.36,.40,.85)
            d:SetPoint("TOPLEFT",22,-y); d:SetPoint("TOPRIGHT",-22,-y); d:SetHeight(1)
        end
        section(124,L.AUTOMATION)
        local body=label(guide,12,.82,.87,.91); body:SetWordWrap(true); body:SetJustifyV("TOP"); body:SetPoint("TOPLEFT",22,-146); body:SetWidth(496); body:SetText(L.AUTOMATION_BODY)
        guide.auto=button(guide,"",496,32,function()
            db.autoReset=not db.autoReset; showGuide()
        end); guide.auto:SetPoint("TOPLEFT",22,-195)
        divider(245)
        section(261,L.APPEARANCE)
        local function colorButton(title,key,target,w)
            local b=button(guide,title,w,32,function()
                if key=="accentColor" then showAccentMenu()
                else if accentPanel then accentPanel:Hide() end; chooseColor(key,target) end
            end)
            b.swatch=rect(b,"OVERLAY",target[1],target[2],target[3],1)
            b.swatch:SetPoint("LEFT",9,0); b.swatch:SetSize(16,16)
            b.t:ClearAllPoints(); b.t:SetPoint("LEFT",28,0); b.t:SetPoint("RIGHT",-5,0)
            return b
        end
        guide.accentColor=colorButton(L.ACCENT,"accentColor",ACC,176)
        guide.accentColor:SetPoint("TOPLEFT",22,-287)
        guide.headerColor=colorButton(L.HEADER,"headerColor",HEADER,176)
        guide.headerColor:SetPoint("LEFT",guide.accentColor,"RIGHT",8,0)
        guide.resetColors=button(guide,L.DEFAULT,128,32,function()
            for i=1,3 do ACC[i]=DEFAULT_ACC[i]; HEADER[i]=DEFAULT_HEADER[i] end
            db.accentColor=nil; db.headerColor=nil; db.rgbAccent=false
            if accentPanel then accentPanel:Hide() end
            updateTheme()
        end)
        guide.resetColors:SetPoint("LEFT",guide.headerColor,"RIGHT",8,0)
        guide.preview=button(guide,"",496,32,function()
            demo=not demo; if demo then demoClock=0 end; showGuide(); refresh()
        end); guide.preview:SetPoint("TOPLEFT",22,-330)
        divider(380)
        section(396,L.PROFILES_SECTION)
        local active=label(guide,12,.64,.74,.80); active:SetPoint("TOPLEFT",22,-420); active:SetText(L.ACTIVE_PROFILE)
        guide.profiles=button(guide,L.PROFILES,496,32,function() showProfiles() end)
        guide.profiles:SetPoint("TOPLEFT",22,-442); setLabelFont(guide.profiles.t,11,true)
        guide.finish=button(guide,L.FINISH,496,35,closeSettings); guide.finish:SetPoint("BOTTOMLEFT",22,19)
        guide.finish:SetScript("OnEnter",function() paintClose(); guide.finish.bg:SetAlpha(.85) end)
        guide.finish:SetScript("OnLeave",function() guide.finish.bg:SetAlpha(1); paintClose() end)
        local x=button(guide,"X",25,25,closeSettings); x:SetPoint("TOPRIGHT",-10,-10)
    end
    guide.accentColor.t:SetText(L.ACCENT..(db.rgbAccent and " • RGB" or ""))
    guide.profiles.t:SetText((activeProfile or "").."   ›")
    guide.auto.t:SetText(L.AUTO_RESET..(db.autoReset and L.ON or L.OFF))
    guide.preview.t:SetText(L.DEMO_PREVIEW..(demo and L.ON or L.OFF))
    paintClose()
    guide:Show()
end
-- Native minimap button. Store the angle, not screen coordinates, so the
-- icon follows the minimap even when the UI is moved or scaled.
local MINIMAP_DEFAULT_ANGLE=315
updateMinimap=function()
    if not db or not minimapButton or not Minimap then return end
    local w,h=Minimap:GetWidth(),Minimap:GetHeight()
    if not num(w) or not num(h) or w<=0 or h<=0 then return end
    local angle=db.minimapAngle
    if not num(angle) or angle~=angle or angle==math.huge or angle==-math.huge then angle=MINIMAP_DEFAULT_ANGLE end
    local x,y=math.cos(math.rad(angle)),math.sin(math.rad(angle))
    -- Square minimap replacements: project onto their edge instead.
    if GetMinimapShape then
        local ok,shape=pcall(GetMinimapShape)
        if ok and readable(shape) and shape=="SQUARE" then
            local d=math.max(math.abs(x),math.abs(y))
            x,y=x/d,y/d
        end
    end
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER",Minimap,"CENTER",x*w/2,y*h/2)
end
local function dragMinimap()
    if not db or not Minimap then return end
    local mx,my=Minimap:GetCenter()
    local x,y=GetCursorPosition()
    local scale=Minimap:GetEffectiveScale()
    if not num(mx) or not num(my) or not num(x) or not num(y) or not num(scale) or scale<=0 then return end
    x,y=x/scale-mx,y/scale-my
    if x==0 and y==0 then return end
    local angle
    if math.atan2 then angle=math.atan2(y,x)
    elseif x>0 then angle=math.atan(y/x)
    elseif x<0 then angle=math.atan(y/x)+(y>=0 and math.pi or -math.pi)
    else angle=y>0 and math.pi/2 or -math.pi/2 end
    db.minimapAngle=math.deg(angle)%360
    updateMinimap()
end
ensureMinimap=function()
    if not db or not Minimap then return end
    if not minimapButton then
        local b=CreateFrame("Button","RCombatMeterMinimapButton",Minimap)
        minimapButton=b
        b:SetSize(31,31)
        b:SetFrameStrata("MEDIUM"); b:SetFrameLevel(Minimap:GetFrameLevel()+8)
        b:EnableMouse(true); b:RegisterForClicks("LeftButtonUp","RightButtonUp")
        b:RegisterForDrag("LeftButton")
        b:SetHighlightTexture(136477)
        local background=b:CreateTexture(nil,"BACKGROUND")
        background:SetSize(22,22); background:SetPoint("CENTER",1,1)
        background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
        b.icon=b:CreateTexture(nil,"ARTWORK")
        b.icon:SetSize(22,22); b.icon:SetPoint("CENTER",1,1)
        b.icon:SetTexture("Interface\\AddOns\\"..ADDON.."\\Media\\MinimapIcon.tga")
        local ring=b:CreateTexture(nil,"OVERLAY")
        ring:SetSize(53,53); ring:SetPoint("TOPLEFT",0,0); ring:SetTexture(136430)
        b:SetScript("OnEnter",function(self)
            if self.dragging or not GameTooltip then return end
            GameTooltip:SetOwner(self,"ANCHOR_LEFT")
            GameTooltip:SetText(L.MINIMAP_TOOLTIP)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave",function() if GameTooltip then GameTooltip:Hide() end end)
        b:SetScript("OnMouseDown",function(self) self.skipClick=false end)
        b:SetScript("OnClick",function(self,which)
            if self.dragging or self.skipClick or not db then return end
            if which=="RightButton" then toggleMeters()
            elseif guide and guide:IsShown() then closeSettings()
            else showGuide() end
        end)
        local function stopDrag(self)
            if not self.dragging then return end
            dragMinimap()
            self.dragging=false; self.skipClick=true
            self:SetScript("OnUpdate",nil)
        end
        b:SetScript("OnDragStart",function(self)
            if not db then return end
            self.dragging=true; self.skipClick=true
            if GameTooltip then GameTooltip:Hide() end
            dragMinimap()
            self:SetScript("OnUpdate",function(s)
                if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then stopDrag(s)
                else dragMinimap() end
            end)
        end)
        b:SetScript("OnDragStop",stopDrag)
        b:SetScript("OnHide",function(self)
            self.dragging=false; self:SetScript("OnUpdate",nil)
        end)
        b:SetScript("OnShow",updateMinimap)
        if Minimap.HookScript then pcall(Minimap.HookScript,Minimap,"OnSizeChanged",updateMinimap) end
        b:Show()
    end
    updateMinimap()
end
local function clone(t)
    if type(t)~="table" then return t end
    local r={} for k,v in pairs(t) do r[k]=clone(v) end
    return r
end
applyProfile=function(name)
    if not account or not account.profiles[name] then return end
    if menu then menu:Hide() end
    if detail then detail:Hide() end
    draggingRoot=nil; dragState=nil; resizeDrag=nil; hideDockPreview()
    for _,f in pairs(windows) do f:Hide() end
    windows={}
    activeProfile=name; account.active[characterKey]=name
    if minimapButton then minimapButton.dragging=false; minimapButton:SetScript("OnUpdate",nil) end
    if accentPanel then accentPanel:Hide() end
    db=account.profiles[name]
    rgbPhase,rgbElapsed=0,0
    local function restore(target,key,defaults)
        local saved=db[key]
        for i=1,3 do target[i]=type(saved)=="table" and type(saved[i])=="number" and clamp(saved[i],0,1) or defaults[i] end
    end
    restore(ACC,"accentColor",DEFAULT_ACC); restore(HEADER,"headerColor",DEFAULT_HEADER)
    db.windows=db.windows or {}; db.nextID=db.nextID or 0
    if db.autoReset==nil then db.autoReset=true end
    if not next(db.windows) then preset(1) else
        for _,id in ipairs(ids()) do
            local c=db.windows[id]
            c.mode=clamp(tonumber(c.mode) or 1,1,#MODES)
            c.width=tonumber(c.width) or 420; c.rows=tonumber(c.rows) or 5
            c.x=tonumber(c.x) or 0; c.y=tonumber(c.y) or -100
            if c.parent==id or not db.windows[c.parent] then c.parent=nil end
            db.nextID=math.max(db.nextID,id)
            makeWindow(id)
        end
        layout()
    end
    updateTheme()
    ensureMinimap()
    if guide and guide:IsShown() then showGuide() end
    refresh()
end
local function profileNames()
    local a={} for name in pairs(account.profiles) do a[#a+1]=name end
    table.sort(a)
    return a
end
local function confirmProfile(action,name)
    if StaticPopup_Show and StaticPopupDialogs then
        if profilePanel then profilePanel:Hide() end
        StaticPopup_Show(action=="delete" and "RCOMBATMETER_PROFILE_DELETE" or "RCOMBATMETER_PROFILE_RESET",name,nil,name)
    end
end
local function resetProfile(name)
    if not account.profiles[name] then return end
    account.profiles[name]={guideDone=true}
    if name==activeProfile then applyProfile(name) end
    showProfiles()
end
local function deleteProfile(name)
    if not account.profiles[name] then return end
    account.profiles[name]=nil
    for char,selected in pairs(account.active) do if selected==name then account.active[char]=nil end end
    if name==activeProfile then
        local fallback=account.profiles[characterKey] and characterKey or profileNames()[1]
        if not fallback then fallback=characterKey; account.profiles[fallback]={guideDone=true} end
        applyProfile(fallback)
    end
    showProfiles()
end
useProfile=function(name)
    if name==activeProfile then return end
    applyProfile(name); showProfiles()
end
showProfiles=function()
    if not profilePanel then
        local p=CreateFrame("Frame",nil,UIParent); profilePanel=p
        p:SetSize(470,424); p:SetPoint("CENTER"); p:SetFrameStrata("FULLSCREEN_DIALOG"); p:SetClampedToScreen(true)
        p:EnableMouse(true); p:EnableMouseWheel(true); p:SetMovable(true); p:RegisterForDrag("LeftButton")
        p:SetScript("OnDragStart",p.StartMoving); p:SetScript("OnDragStop",p.StopMovingOrSizing)
        p:SetScript("OnMouseWheel",function(_,d) p.offset=math.max(0,(p.offset or 0)-d); showProfiles() end)
        local bg=rect(p,"BACKGROUND",.045,.065,.085,.99); bg:SetAllPoints(); border(p,.25,.42,.45,1)
        local title=label(p,20,1,1,1); title:SetPoint("TOPLEFT",15,-14); title:SetText(L.PROFILES)
        local x=button(p,"X",26,26,function() p:Hide() end); x:SetPoint("TOPRIGHT",-10,-10)
        p.desc=label(p,12,.68,.80,.86); p.desc:SetPoint("TOPLEFT",15,-45); p.desc:SetWidth(440); p.desc:SetWordWrap(true); p.desc:SetText(L.PROFILE_DESC)
        p.items={}
        for i=1,7 do
            local b=button(p,"",440,30,function() end); b:SetPoint("TOPLEFT",15,-98-(i-1)*33)
            setLabelFont(b.t,11,true); p.items[i]=b
        end
        p.page=label(p,11,.65,.75,.81); p.page:SetPoint("TOPLEFT",15,-335)
        local new=button(p,L.OWN_PROFILE,440,28,function()
            if not account.profiles[characterKey] then account.profiles[characterKey]={guideDone=true} end
            useProfile(characterKey); showProfiles()
        end); new:SetPoint("BOTTOMLEFT",15,48)
        local reset=button(p,L.RESET_PROFILE,215,30,function() confirmProfile("reset",activeProfile) end); reset:SetPoint("BOTTOMLEFT",15,12)
        local del=button(p,L.DELETE_PROFILE,215,30,function() confirmProfile("delete",activeProfile) end); del:SetPoint("BOTTOMRIGHT",-15,12)
    end
    local p=profilePanel; local names=profileNames()
    p.offset=clamp(p.offset or 0,0,math.max(0,#names-7))
    for i,b in ipairs(p.items) do
        local name=names[i+p.offset]
        if name then
            b.t:SetText((name==activeProfile and "> " or "   ")..name)
            b.t:SetTextColor(name==activeProfile and ACC[1] or .78,name==activeProfile and ACC[2] or .85,name==activeProfile and ACC[3] or .89)
            b:SetScript("OnClick",function() useProfile(name) end); b:Show()
        else b:Hide() end
    end
    p.page:SetText(string.format("%d–%d / %d",p.offset+1,math.min(#names,p.offset+7),#names).."  •  "..L.SCROLL)
    p:Show()
end
local function init()
    RCombatMeterProfiles=RCombatMeterProfiles or {}
    account=RCombatMeterProfiles
    account.profiles=account.profiles or {}; account.active=account.active or {}; account.portraits=nil; account.lastZones=account.lastZones or {}
    account.migrated=account.migrated or {}
    account.overallRuns=account.overallRuns or {}
    local name,realm
    if UnitFullName then name,realm=UnitFullName("player") end
    if not name and UnitName then name=UnitName("player") end
    if (UnitFullName or UnitName) and not name then return end
    if not realm or realm=="" then realm=GetRealmName and GetRealmName() or "Realm" end
    characterKey=(name or "Player").." - "..realm
    account.overallRuns[characterKey]=account.overallRuns[characterKey] or {}
    overallRun=account.overallRuns[characterKey]
    if not account.migrated[characterKey] then
        if not account.profiles[characterKey] then account.profiles[characterKey]=clone(RCombatMeterDB or {}) end
        account.lastZones[characterKey]=(RCombatMeterDB or {}).lastZone
        account.migrated[characterKey]=true
    end
    local selected=account.active[characterKey]
    if not selected or not account.profiles[selected] then
        selected=characterKey
        if not account.profiles[selected] then account.profiles[selected]={} end
    end
    lastZone=account.lastZones[characterKey]
    applyProfile(selected)
    if StaticPopupDialogs then
        StaticPopupDialogs.RCOMBATMETER_PROFILE_DELETE={
            text=L.PROFILE_DELETE_CONFIRM,button1=L.DELETE_PROFILE,button2=L.CANCEL,timeout=0,whileDead=true,hideOnEscape=true,
            OnAccept=function(_,name) deleteProfile(name) end,
            OnCancel=function() showProfiles() end,
        }
        StaticPopupDialogs.RCOMBATMETER_PROFILE_RESET={
            text=L.PROFILE_RESET_CONFIRM,button1=L.RESET,button2=L.CANCEL,timeout=0,whileDead=true,hideOnEscape=true,
            OnAccept=function(_,name) resetProfile(name) end,
            OnCancel=function() showProfiles() end,
        }
        StaticPopupDialogs.RCOMBATMETER_RESET={
            text=L.RESET_CONFIRM,
            button1=L.RESET,button2=L.CANCEL,timeout=0,whileDead=true,hideOnEscape=true,
            OnAccept=function() requestReset(L.MANUAL) end,
        }
    end
    -- New characters start with one live meter, not a mandatory setup screen.
    db.guideDone=true
    refresh()
end
SLASH_RCOMBATMETER1="/rcm"
SlashCmdList.RCOMBATMETER=function(command)
    if not db then return end
    local cmd=command:lower():match("^%s*(%S*)") or ""
    if cmd=="check" then
        utilityDiagnostic()
    elseif cmd=="hide" then
        toggleMeters()
    elseif cmd=="demo" then demo=not demo; if demo then demoClock=0 end; if guide and guide:IsShown() then showGuide() end; refresh()
    elseif cmd=="reset" then if StaticPopup_Show then StaticPopup_Show("RCOMBATMETER_RESET") else requestReset(L.MANUAL) end
    elseif cmd=="lock" then
        local a=ids(); local state=not locked(a[1])
        for _,id in ipairs(a) do if root(id)==id then db.windows[id].locked=state end end
        layout()
    else showGuide() end
end
local events=CreateFrame("Frame")
for _,event in ipairs({"ADDON_LOADED","PLAYER_LOGIN","PLAYER_ENTERING_WORLD","PLAYER_REGEN_DISABLED","PLAYER_REGEN_ENABLED","ZONE_CHANGED_NEW_AREA","UI_SCALE_CHANGED","DISPLAY_SIZE_CHANGED","DAMAGE_METER_COMBAT_SESSION_UPDATED","DAMAGE_METER_CURRENT_SESSION_UPDATED","DAMAGE_METER_RESET","LFG_COMPLETION_REWARD","CHALLENGE_MODE_COMPLETED"}) do
    pcall(events.RegisterEvent,events,event)
end
local dirty,zoneAt,elapsed,checkElapsed= true,nil,0,0
events:SetScript("OnEvent",function(_,event,arg)
    if event=="ADDON_LOADED" and arg==ADDON then
        init()
    elseif event=="PLAYER_LOGIN" then
        if not db then init() else ensureMinimap() end
    elseif not db then return
    elseif event=="PLAYER_ENTERING_WORLD" or event=="ZONE_CHANGED_NEW_AREA" then
        live=UnitAffectingCombat("player") or false
        zoneAt=GetTime()+0.8
        if event=="PLAYER_ENTERING_WORLD" then ensureMinimap(); layout(); dirty=true end
    elseif event=="PLAYER_REGEN_DISABLED" then
        live=true; dirty=true
        for _,f in pairs(windows) do if not f.historyID and MODES[db.windows[f.id].mode].session==1 then f.offset=0 end end
    elseif event=="PLAYER_REGEN_ENABLED" then live=false; dirty=true; elapsed=math.max(elapsed,.20)
    elseif event=="UI_SCALE_CHANGED" or event=="DISPLAY_SIZE_CHANGED" then ensureMinimap(); layout(); dirty=true
    elseif event=="LFG_COMPLETION_REWARD" or event=="CHALLENGE_MODE_COMPLETED" then
        -- Keep the final run visible until the player actually leaves the instance.
        dirty=true
    elseif event=="DAMAGE_METER_RESET" then
        clearOverallRun()
        for _,f in pairs(windows) do f.offset=0; f.historyID=nil; f.historyName=nil end
        dirty=true
    else dirty=true end
end)
events:SetScript("OnUpdate",function(_,dt)
    if not db then return end
    local w,h=screenSize()
    if w and (layoutPending or w~=lastLayoutWidth or h~=lastLayoutHeight) then
        layout(); dirty=true
    end
    if draggingRoot then
        if not windows[draggingRoot] or db.hidden then
            local f=windows[draggingRoot]
            if f then f.moving=false end
            draggingRoot=nil; dragState=nil; hideDockPreview()
        elseif IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
            stopMove(draggingRoot)
        else updateDrag() end
    end
    if resizeDrag then
        tickResize()
        if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then endResize() end
    end
    if db.rgbAccent then tickRGB(dt) end
    if demo then demoClock=demoClock+dt end
    elapsed=elapsed+dt; checkElapsed=checkElapsed+dt
    if zoneAt and GetTime()>=zoneAt then zoneAt=nil; checkZone(); dirty=true end
    if checkElapsed>=1 then
        checkElapsed=0
        if pendingReset then performReset() end
        if not zoneAt then checkZone() end
        performOverallReset()
        dirty=true
    end
    if elapsed>=(demo and .12 or .20) and (dirty or live or demo) then
        elapsed=0; dirty=false; refresh()
    end
end)
