-- SafeLava: addon port of the "Lava Damage STOP" WeakAura (wago.io/C6uU3EEbM).
-- On lava damage a 2s bar starts. Jump right before the bar reaches the green
-- tick; if you jump while the bar is running, the next cycle starts on its own
-- when the bar ends (no damage event arrives when you dodge the tick).

local ADDON = ...
local CYCLE = 2 -- seconds between lava damage ticks

local defaults = {
    point = "CENTER", relPoint = "CENTER", x = -25, y = 15,
    width = 300, height = 30,
    tick = 0.7, -- seconds remaining at which the green tick sits
    locked = true,
}

local db
local expiration -- GetTime() at which the current bar ends, or nil
local pendingTimer -- timer that starts the next cycle after a jump

----------------------------------------------------------------------------
-- Frame
----------------------------------------------------------------------------
local bar = CreateFrame("StatusBar", "SafeLavaBar", UIParent)
bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
bar:SetStatusBarColor(1, 0, 0, 1)
bar:SetMinMaxValues(0, CYCLE)
bar:SetClampedToScreen(true)
bar:SetMovable(true)
bar:Hide()

local bg = bar:CreateTexture(nil, "BACKGROUND")
bg:SetAllPoints()
bg:SetColorTexture(0, 0, 0, 0.5)

local tick = bar:CreateTexture(nil, "OVERLAY")
tick:SetColorTexture(0, 1, 0, 1)
tick:SetWidth(3)

local text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
text:SetPoint("RIGHT", -4, 0)

local function ApplyLayout()
    bar:ClearAllPoints()
    bar:SetPoint(db.point, UIParent, db.relPoint, db.x, db.y)
    bar:SetSize(db.width, db.height)
    tick:ClearAllPoints()
    tick:SetPoint("LEFT", bar, "LEFT", db.width * db.tick / CYCLE - 1, 0)
    tick:SetHeight(db.height)
end

-- Moving: Shift + right-drag at any time, or left-drag while unlocked.
-- Hovering always works (for the tooltip), but while locked the bar takes
-- clicks only while Shift is held, so it never blocks right-click camera
-- turning in lava.
local moving = false

local function UpdateMouse()
    bar:SetMouseMotionEnabled(true)
    bar:SetMouseClickEnabled(moving or not db.locked or IsShiftKeyDown())
end

local function ShowTooltip(self)
    if moving then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("|TInterface\\AddOns\\SafeLava\\Media\\logo:24:24|t SafeLava")
    GameTooltip:AddLine("Jump right before the bar reaches the green tick.", 1, 1, 1, true)
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Shift + Right-drag", "Move the bar", 0, 1, 0, 1, 1, 1)
    if not db.locked then
        GameTooltip:AddDoubleLine("Left-drag", "Move the bar", 0, 1, 0, 1, 1, 1)
    end
    GameTooltip:AddDoubleLine("/safelava", "All commands", 0, 1, 0, 1, 1, 1)
    GameTooltip:Show()
end

bar:SetScript("OnEnter", ShowTooltip)
bar:SetScript("OnLeave", GameTooltip_Hide)

local function SetUnlocked(unlocked)
    db.locked = not unlocked
    UpdateMouse()
    if unlocked then
        bar:SetValue(CYCLE)
        text:SetText("SafeLava")
        bar:Show()
    elseif not expiration then
        bar:Hide()
    end
end

bar:RegisterEvent("MODIFIER_STATE_CHANGED")
bar:SetScript("OnEvent", UpdateMouse)
bar:SetScript("OnShow", UpdateMouse)
bar:SetScript("OnHide", function(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
end)

bar:SetScript("OnMouseDown", function(self, button)
    if (button == "RightButton" and IsShiftKeyDown()) or (button == "LeftButton" and not db.locked) then
        moving = true
        GameTooltip:Hide()
        UpdateMouse()
        self:StartMoving()
    end
end)

bar:SetScript("OnMouseUp", function(self)
    if not moving then return end
    moving = false
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    db.point, db.relPoint, db.x, db.y = point, relPoint, x, y
    UpdateMouse()
    if db.locked and not expiration then
        self:Hide()
    elseif self:IsMouseOver() then
        ShowTooltip(self)
    end
end)

bar:SetScript("OnUpdate", function(self)
    if not expiration then return end
    local remaining = expiration - GetTime()
    if remaining <= 0 then
        expiration = nil
        if db.locked and not moving then self:Hide() end
        return
    end
    self:SetValue(remaining)
    text:SetFormattedText("%.1f", remaining)
end)

----------------------------------------------------------------------------
-- Logic
----------------------------------------------------------------------------
local function StartCycle()
    if pendingTimer then
        pendingTimer:Cancel()
        pendingTimer = nil
    end
    expiration = GetTime() + CYCLE
    bar:SetValue(CYCLE)
    bar:Show()
end

local debugJump -- set by the debug code below

local function OnJump()
    if debugJump then debugJump() end
    if not expiration or pendingTimer or IsFalling() then return end
    local remaining = expiration - GetTime()
    if remaining <= 0 then return end
    pendingTimer = C_Timer.NewTimer(remaining, function()
        pendingTimer = nil
        StartCycle()
    end)
end

hooksecurefunc("JumpOrAscendStart", OnJump)

-- On WoW Forever, registering COMBAT_LOG_EVENT_UNFILTERED is a protected action
-- for addons, so lava damage is read from UNIT_COMBAT (the hit numbers shown on
-- the player frame). Lava is Fire damage (school mask 4) taken while standing
-- in liquid, or taken while out of combat.
local isSecret = issecretvalue or function() return false end
local SCHOOL_FIRE = 4
local debugMode = false
local lastHit -- GetTime() of the previous lava hit, for debug timing

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffff5500SafeLava:|r " .. msg)
end

local function Show(v)
    if isSecret(v) then return "<secret>" end
    return tostring(v)
end

debugJump = function()
    if not debugMode then return end
    local falling = IsFalling() and " (already airborne, ignored)" or ""
    if expiration and expiration > GetTime() then
        Print(("jump with %.2fs left on the bar (green tick at %.2fs)%s"):format(
            expiration - GetTime(), db.tick, falling))
    else
        Print("jump, no bar running" .. falling)
    end
end

local function OnUnitCombat(unit, action, flag, amount, school)
    if isSecret(unit) or unit ~= "player" then return end
    local swimming = IsSwimming() and true or false
    local inCombat = UnitAffectingCombat("player") and true or false
    if debugMode then
        Print(("UNIT_COMBAT action=%s flag=%s amount=%s school=%s swimming=%s combat=%s"):format(
            Show(action), Show(flag), Show(amount), Show(school), tostring(swimming), tostring(inCombat)))
    end
    if isSecret(action) or action ~= "WOUND" then return end
    local fire = isSecret(school) or school == SCHOOL_FIRE
    if fire and (swimming or not inCombat) then
        local now = GetTime()
        if debugMode then
            if lastHit and now - lastHit < 10 then
                Print(("|cffff0000LAVA HIT|r %.2fs after the previous hit"):format(now - lastHit))
            else
                Print("|cffff0000LAVA HIT|r (first)")
            end
        end
        lastHit = now
        StartCycle()
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_DEAD")
events:RegisterUnitEvent("UNIT_COMBAT", "player")
events:SetScript("OnEvent", function(self, event, arg1, ...)
    if event == "UNIT_COMBAT" then
        OnUnitCombat(arg1, ...)
    elseif event == "ADDON_LOADED" and arg1 == ADDON then
        SafeLavaDB = SafeLavaDB or {}
        db = SafeLavaDB
        for k, v in pairs(defaults) do
            if db[k] == nil then db[k] = v end
        end
        ApplyLayout()
        SetUnlocked(not db.locked)
    elseif event == "PLAYER_DEAD" then
        if pendingTimer then pendingTimer:Cancel(); pendingTimer = nil end
        expiration = nil
        if db.locked then bar:Hide() end
    end
end)

----------------------------------------------------------------------------
-- Slash commands
----------------------------------------------------------------------------
SLASH_SAFELAVA1 = "/safelava"
SLASH_SAFELAVA2 = "/slava"
SlashCmdList.SAFELAVA = function(msg)
    local cmd, arg = strsplit(" ", strtrim(msg or ""):lower(), 2)
    if cmd == "unlock" then
        SetUnlocked(true)
        Print("bar unlocked, drag it with the left mouse button. /safelava lock when done.")
    elseif cmd == "lock" then
        SetUnlocked(false)
        Print("bar locked.")
    elseif cmd == "tick" and tonumber(arg) then
        local v = tonumber(arg)
        if v < 0.1 or v > CYCLE then
            Print("tick must be between 0.1 and " .. CYCLE .. ".")
            return
        end
        db.tick = v
        ApplyLayout()
        Print(("green tick at %.2fs remaining."):format(v))
    elseif cmd == "size" and arg then
        local w, h = strsplit(" ", arg)
        w, h = tonumber(w), tonumber(h)
        if not w or not h then Print("usage: /safelava size <width> <height>") return end
        db.width, db.height = w, h
        ApplyLayout()
    elseif cmd == "reset" then
        for k, v in pairs(defaults) do db[k] = v end
        ApplyLayout()
        SetUnlocked(false)
        Print("settings reset.")
    elseif cmd == "test" then
        StartCycle()
    elseif cmd == "debug" then
        debugMode = not debugMode
        Print("debug " .. (debugMode and "on: damage you take is printed to chat." or "off."))
    else
        Print("Shift + right-drag the bar to move it (/safelava test shows it).")
        Print("commands: unlock | lock | tick <seconds> (now " .. db.tick .. ") | size <w> <h> | test | debug | reset")
    end
end
