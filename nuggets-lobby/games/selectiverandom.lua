-- Nuggets custom lobby: the local player's selective-random faction panel.
--
-- This module owns only the panel and the persisted local selection. Applying the
-- selection to FAF's launch-time random faction roll is intentionally a later step.

local UI          = import('/nuggetslobby/ui.lua')
local FactionData = import('/lua/factions.lua')
local GameColors  = import('/lua/gamecolors.lua').GameColors
local Prefs       = import('/lua/user/prefs.lua')

local C = UI.COLORS

local PREF_WINDOW = 'NuggetsLobby_RandomFactionsWindow_v1'
local PREF_POOL   = 'NuggetsLobby_RandomFactionsPool_v1'
local PREF_COLOR  = 'NuggetsLobby_PreferredColor_v1'
local WIDTH       = 390

local panel = nil
local PublishPreferences
local sessionPreferredSlot = nil

local function Factions()
    local result = {}
    for index, faction in FactionData.Factions do
        if type(faction) == 'table' and type(faction.Key) == 'string' then
            table.insert(result, {
                index = index,
                key = string.lower(faction.Key),
                name = LOC(faction.DisplayName or faction.Key),
            })
        end
    end
    return result
end

local function LoadPool(factions)
    local saved = Prefs.GetFromCurrentProfile(PREF_POOL)
    local pool = {}
    for i = 1, table.getn(factions) do
        local key = factions[i].key
        -- New factions default to included. A saved false is the only exclusion.
        pool[key] = not (type(saved) == 'table' and saved[key] == false)
    end
    return pool
end

local function SavePool(pool, factions)
    local saved = {}
    for i = 1, table.getn(factions) do
        local key = factions[i].key
        saved[key] = pool[key] ~= false
    end
    Prefs.SetToCurrentProfile(PREF_POOL, saved)
    if PublishPreferences then PublishPreferences() end
end

local function IncludedCount(pool, factions)
    local count = 0
    for i = 1, table.getn(factions) do
        if pool[factions[i].key] then count = count + 1 end
    end
    return count
end

local function LoadPreferredColor()
    local color = tonumber(Prefs.GetFromCurrentProfile(PREF_COLOR))
    if color and color >= 1 and color <= table.getn(GameColors.PlayerColors) then
        return color
    end
    return nil
end

local function SavePreferredColor(color)
    Prefs.SetToCurrentProfile(PREF_COLOR, color or 0)
    if PublishPreferences then PublishPreferences() end
end

local function LobbyFunction(name)
    local modules = rawget(_G, '__modules')
    local lobby = modules and modules['/lua/ui/lobby/lobby.lua']
    return lobby and rawget(lobby, name) or nil
end

PublishPreferences = function()
    local send = LobbyFunction('NuggetsLobby_SendFightClubPreferences')
    if send then send(GetPreferences()) end
end

local function MaxPlayerSlots()
    local getSlots = LobbyFunction('NuggetsLobby_MaxPlayerSlots')
    local slots = getSlots and tonumber(getSlots()) or 0
    if slots < 1 then slots = 16 end
    return math.floor(slots)
end

local function SlotAvailability(maxSlots)
    local getAvailability = LobbyFunction('NuggetsLobby_SlotAvailability')
    local availability = getAvailability and getAvailability() or {}
    local result = {}
    for slot = 1, maxSlots do
        result[slot] = availability[slot] == true
    end
    return result
end

local function LoadPreferredSlot(maxSlots)
    local slot = tonumber(sessionPreferredSlot)
    if slot and slot >= 1 and slot <= maxSlots then return math.floor(slot) end
    return nil
end

local function SavePreferredSlot(slot)
    sessionPreferredSlot = slot
    if PublishPreferences then PublishPreferences() end
end

local function DrawPreferredColor()
    if not panel then return end
    panel.noColor:SetStyle(panel.preferredColor == nil and 'gold' or 'normal')
    for i = 1, table.getn(panel.colorCells) do
        panel.colorCells[i].border:SetColor(panel.preferredColor == i and C.accent or C.line)
    end
    if panel.preferredColor then
        UI.Txt(panel.colorLabel, 'Selected: color ' .. panel.preferredColor)
    else
        UI.Txt(panel.colorLabel, 'Selected: no preference')
    end
end

local function DrawPreferredSlot()
    if not panel then return end
    panel.noSlot:SetStyle(panel.preferredSlot == nil and 'gold' or 'normal')
    for i = 1, table.getn(panel.slotButtons) do
        panel.slotButtons[i]:SetStyle(panel.preferredSlot == i and 'gold' or 'normal')
    end
    if panel.preferredSlot then
        if panel.slotAvailability[panel.preferredSlot] then
            UI.Txt(panel.slotLabel, 'Selected: slot ' .. panel.preferredSlot .. ' or its mirror')
        else
            UI.Txt(panel.slotLabel, 'Selected slot ' .. panel.preferredSlot .. ' is unavailable')
        end
    else
        UI.Txt(panel.slotLabel, 'Selected: no preference')
    end
end

local function RefreshSlotAvailability()
    if not panel then return end
    panel.slotAvailability = SlotAvailability(panel.maxSlots)
    if panel.preferredSlot and not panel.slotAvailability[panel.preferredSlot] then
        local getReserved = LobbyFunction('NuggetsLobby_MyReservedSlot')
        local reserved = getReserved and getReserved() or nil
        panel.preferredSlot = reserved
        SavePreferredSlot(reserved)
    end
    for slot = 1, table.getn(panel.slotButtons) do
        panel.slotButtons[slot]:SetEnabled(panel.slotAvailability[slot])
    end
    DrawPreferredSlot()
end

local function Close()
    if panel and not IsDestroyed(panel.frame) then panel.frame:Destroy() end
    panel = nil
end

local function Build(parent)
    local factions = Factions()
    local maxSlots = MaxPlayerSlots()
    local colorRows = math.ceil(table.getn(GameColors.PlayerColors) / 10)
    local slotRows = math.ceil(maxSlots / 10)
    local footerY = 72 + table.getn(factions) * 34
    local colorY = footerY + 42
    local colorsY = colorY + 84
    local slotY = colorsY + colorRows * 35 + 24
    local slotsY = slotY + 84
    local height = slotsY + slotRows * 35 + 26 + 37
    panel = {
        factions = factions,
        pool = LoadPool(factions),
        toggles = {},
        preferredColor = LoadPreferredColor(),
        colorCells = {},
        maxSlots = maxSlots,
        preferredSlot = LoadPreferredSlot(maxSlots),
        slotButtons = {},
        slotAvailability = SlotAvailability(maxSlots),
    }

    local frame = UI.Frame(parent, 'Fight Club Lobby', PREF_WINDOW, WIDTH, height, Close)
    panel.frame = frame
    local body = frame.body

    UI.Label(body, 'INCLUDED WHEN YOU SELECT RANDOM', 10, C.dim, UI.FONT_BOLD, 18, 14, 6)
    UI.Label(body, 'Choose the factions that may be selected for you.', 12, C.text, UI.FONT, 18, 34, 6)

    for i = 1, table.getn(factions) do
        local faction = factions[i]
        local y = 64 + (i - 1) * 34
        UI.Panel(body, 18, y - 5, WIDTH - 36, 28, C.row, C.line, 2)
        local toggle
        toggle = UI.Toggle(body, faction.name, 28, y, panel.pool[faction.key], function(on)
            if not on and IncludedCount(panel.pool, factions) == 1 then
                toggle:SetChecked(true)
                return
            end
            panel.pool[faction.key] = on
            SavePool(panel.pool, factions)
        end, 8)
        panel.toggles[faction.key] = toggle
    end

    UI.Label(body, 'At least one faction must remain included.', 11, C.dim, UI.FONT, 18, footerY, 6)
    UI.Button(body, 'INCLUDE ALL', 'normal', WIDTH - 138, footerY - 7, 120, 28, function()
        for i = 1, table.getn(factions) do
            local key = factions[i].key
            panel.pool[key] = true
            panel.toggles[key]:SetChecked(true)
        end
        SavePool(panel.pool, factions)
    end, 11, 8)

    UI.Label(body, 'PREFERRED COLOR', 10, C.dim, UI.FONT_BOLD, 18, colorY, 6)
    UI.Label(body, 'Pick your first choice. Conflicts will be resolved by the host.', 11, C.text, UI.FONT, 18, colorY + 19, 6)
    panel.noColor = UI.Button(body, 'NO PREFERENCE', 'normal', 18, colorY + 43, 128, 28, function()
        panel.preferredColor = nil
        SavePreferredColor(nil)
        DrawPreferredColor()
    end, 10, 8)
    panel.colorLabel = UI.Label(body, '', 11, C.dim, UI.FONT, 158, colorY + 51, 8)

    for i = 1, table.getn(GameColors.PlayerColors) do
        local column = (i - 1) - math.floor((i - 1) / 10) * 10
        local row = math.floor((i - 1) / 10)
        local x = 18 + column * 35
        local y = colorsY + row * 35
        local colorIndex = i
        local cell = UI.Panel(body, x, y, 29, 29, C.bg2, C.line, 6)
        local button = UI.Button(body, '', 'ghost', x + 2, y + 2, 25, 25, function()
            panel.preferredColor = colorIndex
            SavePreferredColor(colorIndex)
            DrawPreferredColor()
        end, 10, 8)
        local swatch = UI.Rect(body, GameColors.PlayerColors[i], x + 5, y + 5, 19, 19, 10)
        swatch:DisableHitTest()
        cell.button = button
        cell.swatch = swatch
        panel.colorCells[i] = cell
    end
    DrawPreferredColor()

    UI.Label(body, 'PREFERRED SLOT', 10, C.dim, UI.FONT_BOLD, 18, slotY, 6)
    UI.Label(body, 'Request this slot or its mirrored partner for your matchup.', 11, C.text, UI.FONT, 18, slotY + 19, 6)
    panel.noSlot = UI.Button(body, 'NO PREFERENCE', 'normal', 18, slotY + 43, 128, 28, function()
        panel.preferredSlot = nil
        SavePreferredSlot(nil)
        DrawPreferredSlot()
    end, 10, 8)
    panel.slotLabel = UI.Label(body, '', 11, C.dim, UI.FONT, 158, slotY + 51, 8)

    for i = 1, maxSlots do
        local column = (i - 1) - math.floor((i - 1) / 10) * 10
        local row = math.floor((i - 1) / 10)
        local x = 18 + column * 35
        local y = slotsY + row * 35
        local slot = i
        panel.slotButtons[i] = UI.Button(body, tostring(i), 'normal', x, y, 29, 29, function()
            panel.preferredSlot = slot
            SavePreferredSlot(slot)
            DrawPreferredSlot()
        end, 11, 8)
    end
    RefreshSlotAvailability()

    local frameRef = frame
    frame.OnDestroy = function(self)
        if panel and panel.frame == frameRef then panel = nil end
    end
    ForkThread(function()
        while panel and panel.frame == frameRef and not IsDestroyed(frameRef) do
            RefreshSlotAvailability()
            WaitSeconds(1)
        end
    end)
end

--- Opens or closes the local player's selective-random panel.
function Toggle()
    if panel and not IsDestroyed(panel.frame) then
        Close()
        return
    end
    local lobby = rawget(_G, '__modules') and __modules['/lua/ui/lobby/lobby.lua']
    local getGUI = lobby and rawget(lobby, 'NuggetsLobby_GUI')
    local gui = getGUI and getGUI()
    if not gui or IsDestroyed(gui) then return end
    Build(gui)
end

--- Returns a copy keyed by lowercase faction key. Used by later networking and
--- launch-resolution steps without exposing the panel's mutable state.
function GetPool()
    local factions = Factions()
    local pool = LoadPool(factions)
    local copy = {}
    for i = 1, table.getn(factions) do
        local key = factions[i].key
        copy[key] = pool[key]
    end
    return copy
end

--- The local player's preferred FAF color index, or nil for no preference.
function GetPreferredColor()
    return LoadPreferredColor()
end

--- The local player's preferred map slot, or nil for no preference.
function GetPreferredSlot()
    return LoadPreferredSlot(MaxPlayerSlots())
end

--- Slot reservations last only for the current lobby and are never written to prefs.
function ResetPreferredSlot()
    sessionPreferredSlot = nil
end

--- Complete local preference payload for the Fight Club host.
function GetPreferences()
    return {
        Version = 1,
        Factions = GetPool(),
        Color = GetPreferredColor(),
        Slot = GetPreferredSlot(),
    }
end

function IsOpen()
    return panel ~= nil and not IsDestroyed(panel.frame)
end
