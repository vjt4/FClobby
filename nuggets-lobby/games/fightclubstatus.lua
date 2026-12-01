local UI         = import('/nuggetslobby/ui.lua')
local GameColors = import('/lua/gamecolors.lua').GameColors
local Prefs      = import('/lua/user/prefs.lua')

local C = UI.COLORS
local PREF_WINDOW = 'NuggetsLobby_FightClubStatusWindow_v1'
local ROW_HEIGHT = 27

local panel = nil
local parentRef = nil
local wantedVisible = true
local updaterRunning = false

local function LobbyFunction(name)
    local modules = rawget(_G, '__modules')
    local lobby = modules and modules['/lua/ui/lobby/lobby.lua']
    return lobby and rawget(lobby, name) or nil
end

local function Status()
    local getStatus = LobbyFunction('NuggetsLobby_FightClubStatus')
    return getStatus and getStatus() or {}
end

local function FactionText(factions)
    if type(factions) ~= 'table' then return '-' end
    local text = ''
    if factions.uef then text = text .. 'U' end
    if factions.cybran then text = text .. 'C' end
    if factions.aeon then text = text .. 'A' end
    if factions.seraphim then text = text .. 'S' end
    return text ~= '' and text or '-'
end

local function SlotText(player)
    local slot = tonumber(player.Slot)
    local mirror = tonumber(player.Mirror)
    if not slot or not mirror then return '-' end
    if mirror < slot then slot, mirror = mirror, slot end
    return tostring(slot) .. '/' .. tostring(mirror)
end

local function Dimensions(players)
    local longest = 12
    for i = 1, table.getn(players) do
        longest = math.max(longest, string.len(tostring(players[i].Name or '?')))
    end
    local nameWidth = math.max(105, math.min(190, longest * 7 + 10))
    local width = nameWidth + 178
    local rows = math.max(1, table.getn(players))
    local height = 37 + 27 + rows * ROW_HEIGHT + 9
    return width, height, nameWidth
end

local function Signature(players, width, height)
    local names = ''
    for i = 1, table.getn(players) do names = names .. '\n' .. tostring(players[i].Name) end
    return tostring(width) .. ':' .. tostring(height) .. names
end

local function Build(players, width, height, nameWidth, signature)
    if panel and panel.frame and not IsDestroyed(panel.frame) then panel.frame:Destroy() end
    local hadPosition = type(Prefs.GetFromCurrentProfile(PREF_WINDOW)) == 'table'
    local frame = UI.Frame(parentRef, 'FIGHT CLUB STATUS', PREF_WINDOW, width, height, nil)
    frame.close:Hide()
    if not hadPosition then
        frame.Left:Set(math.max(parentRef.Left(), parentRef.Right() - frame.Width() - UI.S(12)))
        frame.Top:Set(parentRef.Top() + UI.S(45))
    end

    panel = { frame = frame, rows = {}, signature = signature }
    local body = frame.body
    local colorX = 18 + nameWidth
    local slotX = colorX + 49
    local randomX = slotX + 48
    UI.Label(body, 'PLAYER', 10, C.dim, UI.FONT_BOLD, 14, 8, 7)
    UI.Label(body, 'COLOR', 10, C.dim, UI.FONT_BOLD, colorX - 10, 8, 7)
    UI.Label(body, 'SLOT', 10, C.dim, UI.FONT_BOLD, slotX, 8, 7)
    UI.Label(body, 'RANDOM', 10, C.dim, UI.FONT_BOLD, randomX - 3, 8, 7)

    local count = table.getn(players)
    if count == 0 then
        UI.Label(body, 'Waiting for Fight Club preferences...', 11, C.dim, UI.FONT, 14, 34, 7)
    else
        for i = 1, count do
            local y = 27 + (i - 1) * ROW_HEIGHT
            panel.rows[i] = {
                panel = UI.Panel(body, 9, y, width - 18, ROW_HEIGHT - 2, C.row, C.line, 4),
                name = UI.Label(body, '', 12, C.text, UI.FONT, 15, y + 5, 7),
                swatch = UI.Rect(body, C.faint, colorX, y + 4, 18, 18, 7),
                slot = UI.Label(body, '', 12, C.text, UI.FONT_BOLD, slotX, y + 5, 7),
                factions = UI.Label(body, '', 12, C.text, UI.FONT_BOLD, randomX, y + 5, 7),
            }
        end
    end
    UI.Show(frame, wantedVisible)
end

local function Refresh()
    if not parentRef or IsDestroyed(parentRef) then return end
    local players = Status()
    local width, height, nameWidth = Dimensions(players)
    local signature = Signature(players, width, height)
    if not panel or not panel.frame or IsDestroyed(panel.frame) or panel.signature ~= signature then
        Build(players, width, height, nameWidth, signature)
    end
    for i = 1, table.getn(players) do
        local row = panel.rows[i]
        local player = players[i]
        UI.SetFitted(row.name, player.Name or '?', nameWidth - 10)
        local color = tonumber(player.Color)
        row.swatch:SetSolidColor(color and GameColors.PlayerColors[color] or C.faint)
        UI.Txt(row.slot, SlotText(player))
        UI.Txt(row.factions, FactionText(player.Factions))
    end
end

function Create(parent)
    parentRef = parent
    Refresh()
    if updaterRunning then return end
    updaterRunning = true
    ForkThread(function()
        while parentRef == parent and not IsDestroyed(parent) do
            Refresh()
            WaitSeconds(1)
        end
        updaterRunning = false
    end)
end

function SetVisible(visible)
    wantedVisible = visible and true or false
    if panel and panel.frame and not IsDestroyed(panel.frame) then UI.Show(panel.frame, wantedVisible) end
end

