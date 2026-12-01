-- Nuggets custom lobby: appended by the engine to the end of /lua/ui/lobby/lobby.lua,
-- so it can use the file's own top-level locals (lobbyOptions, gameInfo, Mods,
-- ModOptionMapping, IsDefaultOption, IsOptionUsedByGivenMods, lobbyComm, GUI,
-- localPlayerName, MessageHandlers, UIUtil, LayoutHelpers).
--
-- Everything sits in a do-block so no new top-level locals outlive this file.
--
-- FEATURE: hide lobby options of mods that are not active.
--   FAF loads the lobby options of EVERY installed mod into one list (AIOpts)
--   and shows all of them. While the lobby draws its option summary, and while
--   the Options dialog builds its list (see the mapselect.lua hook), that list
--   is swapped for a filtered copy and put back straight after.
--   Display only: game options themselves are never changed, and FAF already
--   drops options of disabled mods at launch.

do
    LOG('NuggetsLobby: hook appended to lobby.lua')

    local function NuggetsLoadedModule(name)
        local modules = rawget(_G, '__modules')
        if modules then
            return modules[name]
        end
        return nil
    end

    -- The mods whose options are shown: the game's sim mods (chosen by the
    -- host, synced to every player) plus this player's own UI mods.
    local function NuggetsEnabledMods()
        local enabled = {}
        if gameInfo and gameInfo.GameMods then
            for k, v in gameInfo.GameMods do
                -- normally uid -> true; at launch FAF turns it into a list of mod infos
                if type(v) == 'table' and v.uid then
                    enabled[v.uid] = true
                else
                    enabled[k] = true
                end
            end
        end
        local ok, uiMods = pcall(Mods.GetUiMods)
        if ok and uiMods then
            for _, mod in uiMods do
                enabled[mod.uid] = true
            end
        end
        return enabled
    end

    --- Returns a new list without the options of inactive mods. Options of FAF
    --- itself, and options no installed mod claims, are always kept.
    function NuggetsLobby_VisibleOptions(options)
        local enabled = NuggetsEnabledMods()
        local visible = {}
        for i = 1, table.getn(options) do
            local option = options[i]
            local key = option.key
            if IsDefaultOption(key) or not ModOptionMapping[key] or IsOptionUsedByGivenMods(key, enabled) then
                table.insert(visible, option)
            end
        end
        return visible
    end

    --- Calls fn(arg1) while lobbyoptions.lua's AIOpts holds only the visible
    --- options, then restores the full list, also when fn raises an error.
    --- If filtering itself fails, fn runs on the full list as in stock FAF.
    function NuggetsLobby_WithVisibleAIOpts(fn, arg1)
        local all = lobbyOptions.AIOpts
        local ok, visible = pcall(NuggetsLobby_VisibleOptions, all)
        if not ok then
            WARN('NuggetsLobby: option filter failed, showing all options: ' .. tostring(visible))
            fn(arg1)
            return
        end
        lobbyOptions.AIOpts = visible
        local fnOk, fnErr = pcall(fn, arg1)
        lobbyOptions.AIOpts = all
        if not fnOk then
            error(fnErr, 0)
        end
    end

    -- The option summary on the lobby screen, on every player's lobby.
    local oldRefreshOptionDisplayData = RefreshOptionDisplayData
    if type(oldRefreshOptionDisplayData) == 'function' then
        RefreshOptionDisplayData = function(scenarioInfo)
            NuggetsLobby_WithVisibleAIOpts(oldRefreshOptionDisplayData, scenarioInfo)
        end
    else
        WARN('NuggetsLobby: RefreshOptionDisplayData not found, lobby option summary unfiltered')
    end

    -- Mods switched on or off from inside the host's Options dialog: rebuild
    -- that dialog's option list. The lobby summary refreshes by itself.
    local oldOnModsChanged = OnModsChanged
    if type(oldOnModsChanged) == 'function' then
        OnModsChanged = function(simMods, UIMods, ignoreRefresh)
            oldOnModsChanged(simMods, UIMods, ignoreRefresh)
            local mapselect = NuggetsLoadedModule('/lua/ui/dialogs/mapselect.lua')
            local refresh = mapselect and rawget(mapselect, 'NuggetsLobby_RefreshModOptions')
            if refresh then
                local ok, err = pcall(refresh)
                if not ok then
                    WARN('NuggetsLobby: could not refresh the Options dialog: ' .. tostring(err))
                end
            end
        end
    else
        WARN('NuggetsLobby: OnModsChanged not found, Options dialog will not refresh on mod changes')
    end
end

-- FEATURE: minigames in the lobby (the game side is /nuggetslobby/minigames.lua, from
--          nuggets-lobby\games; the lobby needs no mod for it).
--
--   Players running this lobby find each other with a NuggetsLobbyHello message. Each
--   connected player is greeted at most twice; a player on the stock lobby drops it and
--   logs one "Unknown message type" warning per greeting. Both sides greet, so a missed
--   greeting is made up by the other side's.
--   The greeting says whether this lobby's bundled games and Liar's Dice are present.
--   Minigame messages (NuggetsMinigames) go only to players who run this lobby with
--   them; a challenge goes only to the player picked in the Minigames window. Liar's
--   Dice has its own message type (NuggetsLiarsDice) for the players who have it.

do
    -- capable[id]   : that player runs this lobby
    -- minigames[id] : ... with the bundled games present (they said so in their greeting)
    -- liarsdice[id] : ... with Liar's Dice
    -- fightclub[id] : ... with the Fight Club preference protocol
    local NuggetsPeerState = { comm = nil, capable = {}, minigames = {}, liarsdice = {}, fightclub = {}, preferences = {}, reservations = {}, reservationOrder = {}, tries = {} }

    -- reset for every new lobby connection
    local function NuggetsPeers()
        if NuggetsPeerState.comm ~= lobbyComm then
            NuggetsPeerState = { comm = lobbyComm, capable = {}, minigames = {}, liarsdice = {}, fightclub = {}, preferences = {}, reservations = {}, reservationOrder = {}, tries = {} }
        end
        return NuggetsPeerState
    end

    local function NuggetsHasFile(path)
        local ok, found = pcall(exists, path)
        return ok and found and true or false
    end

    -- nuggets-lobby\games\minigames, mounted by init_nuggets.lua
    local function NuggetsHasMinigames()
        return NuggetsHasFile('/nuggetslobby/minigames/main.lua')
    end

    local function NuggetsHasLiarsDice()
        return NuggetsHasFile('/nuggetslobby/liarsdice/table.lua')
    end

    local function NuggetsSendHello(peerId, reply)
        local hasMinigames = NuggetsHasMinigames()
        local hasLiarsDice = NuggetsHasLiarsDice()
        local ok, err = pcall(function()
            lobbyComm:SendData(peerId, { Type = 'NuggetsLobbyHello', Version = 5, Reply = reply, Minigames = hasMinigames, LiarsDice = hasLiarsDice, FightClub = true })
        end)
        if not ok then
            WARN('NuggetsLobby: hello to ' .. tostring(peerId) .. ' failed: ' .. tostring(err))
        end
    end

    local function NuggetsEstablishedPeers()
        if not lobbyComm then return {} end
        local ok, peers = pcall(function() return lobbyComm:GetPeers() end)
        if not ok or type(peers) ~= 'table' then return {} end
        local list = {}
        for _, peer in peers do
            if peer.status == 'Established' then
                table.insert(list, peer)
            end
        end
        return list
    end

    local function NuggetsValidateFightClubPreferences(payload)
        if type(payload) ~= 'table' then return nil end
        local valid = { Version = 1, Factions = {}, Color = nil, Slot = nil }
        local included = 0
        local factions = payload.Factions
        if type(factions) == 'table' then
            for _, faction in FactionData.Factions do
                local key = string.lower(faction.Key)
                if factions[key] == true then
                    valid.Factions[key] = true
                    included = included + 1
                end
            end
        end
        if included == 0 then return nil end
        local color = tonumber(payload.Color)
        if color and color >= 1 and color <= table.getn(gameColors.PlayerColors) then
            valid.Color = math.floor(color)
        end
        local slot = tonumber(payload.Slot)
        if slot and slot >= 1 and slot <= LobbyComm.maxPlayerSlots then
            slot = math.floor(slot)
            if slot <= numOpenSlots and not gameInfo.ClosedSlots[slot] then valid.Slot = slot end
        end
        return valid
    end

    local function NuggetsCurrentFightClubPreferences()
        local ok, preferences = pcall(function()
            return import('/nuggetslobby/selectiverandom.lua').GetPreferences()
        end)
        if ok then return preferences end
        WARN('NuggetsLobby: could not read Fight Club preferences: ' .. tostring(preferences))
        return nil
    end

    local function NuggetsMirrorSlots()
        local groups = {}
        local groupKeys = {}
        local autoTeams = gameInfo.GameOptions.AutoTeams
        for slot = 1, numOpenSlots do
            if not gameInfo.ClosedSlots[slot] then
                local team
                if autoTeams == 'pvsi' then
                    team = math.mod(slot, 2) ~= 0 and 2 or 3
                elseif autoTeams == 'manual' then
                    team = gameInfo.AutoTeams[slot]
                elseif autoTeams == 'lvsr' and GUI.mapView.startPositions[slot] then
                    local middle = GUI.mapView.Left() + GUI.mapView.Width() / 2
                    team = GUI.mapView.startPositions[slot].Left() < middle and 2 or 3
                elseif autoTeams == 'tvsb' and GUI.mapView.startPositions[slot] then
                    local middle = GUI.mapView.Top() + GUI.mapView.Height() / 2
                    team = GUI.mapView.startPositions[slot].Top() < middle and 2 or 3
                else
                    local player = gameInfo.PlayerOptions[slot]
                    team = player and player.Team
                end
                if team then
                    if not groups[team] then
                        groups[team] = {}
                        table.insert(groupKeys, team)
                    end
                    table.insert(groups[team], slot)
                end
            end
        end
        if table.getn(groupKeys) ~= 2 then return {} end
        local left = groups[groupKeys[1]]
        local right = groups[groupKeys[2]]
        if table.getn(left) ~= table.getn(right) then return {} end
        local mirrors = {}
        for i = 1, table.getn(left) do
            mirrors[left[i]] = right[i]
            mirrors[right[i]] = left[i]
        end
        return mirrors
    end

    local function NuggetsReservationSnapshot(state)
        local slots = {}
        local mirrors = NuggetsMirrorSlots()
        for i = 1, table.getn(state.reservationOrder) do
            local name = state.reservationOrder[i]
            local requested = state.reservations[name]
            local mirror = mirrors[requested]
            if mirror and not slots[requested] and not slots[mirror] then
                slots[requested] = name
                slots[mirror] = name
            end
        end
        return slots
    end

    local function NuggetsPublishReservations(state)
        if not lobbyComm:IsHost() then return end
        local payload = NuggetsReservationSnapshot(state)
        local peers = NuggetsEstablishedPeers()
        for i = 1, table.getn(peers) do
            local peer = peers[i]
            if state.fightclub[peer.id] then
                lobbyComm:SendData(peer.id, { Type = 'NuggetsFightClubReservations', Version = 1, Slots = payload })
            end
        end
    end

    local function NuggetsFightClubStatusSnapshot(state)
        local status = {}
        local mirrors = NuggetsMirrorSlots()
        for slot = 1, numOpenSlots do
            local player = gameInfo.PlayerOptions[slot]
            local preference = player and player.Human and state.preferences[player.PlayerName]
            if preference then
                table.insert(status, {
                    Name = player.PlayerName,
                    Color = preference.Color,
                    Slot = preference.Slot,
                    Mirror = preference.Slot and mirrors[preference.Slot] or nil,
                    Factions = preference.Factions,
                })
            end
        end
        return status
    end

    local function NuggetsPublishFightClubStatus(state)
        if not lobbyComm:IsHost() then return end
        state.status = NuggetsFightClubStatusSnapshot(state)
        local peers = NuggetsEstablishedPeers()
        for i = 1, table.getn(peers) do
            local peer = peers[i]
            if state.fightclub[peer.id] then
                lobbyComm:SendData(peer.id, { Type = 'NuggetsFightClubStatus', Version = 1, Players = state.status })
            end
        end
    end

    local function NuggetsReserveSlot(state, name, requested)
        local previous = state.reservations[name]
        if not requested then
            state.reservations[name] = nil
            return nil
        end
        local mirrors = NuggetsMirrorSlots()
        local mirror = mirrors[requested]
        if not mirror then return nil end
        local occupied = NuggetsReservationSnapshot(state)
        local owner = occupied[requested]
        if owner and owner ~= name then
            LOG('NuggetsLobby: preferred slot ' .. tostring(requested) .. ' rejected for ' .. tostring(name)
                .. '; mirrored pair is reserved by ' .. tostring(owner))
            return previous
        end
        if not previous then table.insert(state.reservationOrder, name) end
        state.reservations[name] = requested
        LOG('NuggetsLobby: preferred slot ' .. tostring(requested) .. ' reserved for ' .. tostring(name))
        return requested
    end

    local function NuggetsApplyFightClubColors(state)
        local reserved = {}
        local preferred = {}
        -- Slot order is the deterministic tie-breaker when two Fight Club players
        -- request the same color. Native selections never reserve a requested color.
        for slot = 1, numOpenSlots do
            local player = gameInfo.PlayerOptions[slot]
            local preference = player and player.Human and state.preferences[player.PlayerName]
            local color = preference and preference.Color
            if color and not reserved[color] then
                reserved[color] = player.PlayerName
                preferred[player.PlayerName] = color
            end
        end

        local final = {}
        local used = {}
        for slot = 1, numOpenSlots do
            local player = gameInfo.PlayerOptions[slot]
            if player and preferred[player.PlayerName] then
                final[slot] = preferred[player.PlayerName]
                used[final[slot]] = true
            end
        end
        -- Players without an accepted preference keep their native selection only
        -- when it is not reserved by Fight Club and has not already been retained.
        for slot = 1, numOpenSlots do
            local player = gameInfo.PlayerOptions[slot]
            if player and not final[slot] then
                local current = player.PlayerColor
                if current and not reserved[current] and not used[current] then
                    final[slot] = current
                    used[current] = true
                end
            end
        end
        for slot = 1, numOpenSlots do
            local player = gameInfo.PlayerOptions[slot]
            if player and not final[slot] then
                for _, color in gameColors.LobbyColorOrder do
                    if not used[color] then
                        final[slot] = color
                        used[color] = true
                        break
                    end
                end
            end
        end

        local changed = false
        for slot = 1, numOpenSlots do
            local player = gameInfo.PlayerOptions[slot]
            local color = final[slot]
            if player and color and player.PlayerColor ~= color then
                SetPlayerColor(player, color)
                lobbyComm:BroadcastData({ Type = 'SetColor', Color = color, Slot = slot })
                SetSlotInfo(slot, player)
                LOG('NuggetsLobby: Fight Club assigned color ' .. color .. ' to ' .. tostring(player.PlayerName))
                changed = true
            end
        end
        if changed then
            Check_Availaible_Color()
            UpdateGame()
        end
    end

    local function NuggetsApplyFightClubPreferences()
        if not lobbyComm or not lobbyComm:IsHost() then return end
        local state = NuggetsPeers()
        NuggetsApplyFightClubColors(state)
    end

    -- Native lobby color selections can change after Fight Club preferences have
    -- been received. Re-resolve the reservations at the launch boundary so the
    -- launched GameInfo always honors Fight Club colors. This deliberately does
    -- not apply preferred slots; those are constraints for Optimal Balance
    -- (Mirrored) only.
    local oldTryLaunch = TryLaunch
    if type(oldTryLaunch) == 'function' then
        TryLaunch = function(skipNoObserversCheck)
            NuggetsApplyFightClubPreferences()
            oldTryLaunch(skipNoObserversCheck)
        end
    else
        WARN('NuggetsLobby: TryLaunch not found, Fight Club colors cannot be enforced at launch')
    end

    local function NuggetsApplyPreferredMatchupSlots(state)
        if gameInfo.GameOptions.TeamSpawn ~= 'balanced_reveal_mirrored' then return end
        local mirrors = NuggetsMirrorSlots()
        local pairs = {}
        local pairForSlot = {}
        for slot = 1, numOpenSlots do
            local mirror = mirrors[slot]
            if mirror and slot < mirror then
                local pair = { slots = { slot, mirror }, players = {
                    gameInfo.PlayerOptions[slot], gameInfo.PlayerOptions[mirror],
                } }
                table.insert(pairs, pair)
                pairForSlot[slot] = pair
                pairForSlot[mirror] = pair
            end
        end

        local playerPair = {}
        for i = 1, table.getn(pairs) do
            local pair = pairs[i]
            for j = 1, 2 do
                local player = pair.players[j]
                if player then playerPair[player.PlayerName] = pair end
            end
        end

        local assignedTargets = {}
        local assignedPairs = {}
        local placements = {}
        for i = 1, table.getn(state.reservationOrder) do
            local name = state.reservationOrder[i]
            local requested = state.reservations[name]
            local source = playerPair[name]
            local target = requested and pairForSlot[requested]
            if source and target and not assignedPairs[source] and not assignedTargets[target] then
                assignedPairs[source] = true
                assignedTargets[target] = true
                placements[target] = source
            end
        end
        local remaining = {}
        for i = 1, table.getn(pairs) do
            if not assignedPairs[pairs[i]] then table.insert(remaining, pairs[i]) end
        end
        local nextRemaining = 1
        for i = 1, table.getn(pairs) do
            local target = pairs[i]
            if not assignedTargets[target] then
                placements[target] = remaining[nextRemaining]
                nextRemaining = nextRemaining + 1
            end
        end

        local reordered = {}
        local changed = false
        for i = 1, table.getn(pairs) do
            local target = pairs[i]
            local source = placements[target]
            if source then
                -- A mirrored pair must remain a bijection. Team identifiers are
                -- useful for orienting the pair only when they distinguish both
                -- sides; choosing each player independently can otherwise select
                -- the same player for both slots.
                local first = source.players[1]
                local second = source.players[2]
                local targetFirst = gameInfo.PlayerOptions[target.slots[1]]
                local targetSecond = gameInfo.PlayerOptions[target.slots[2]]
                if first and second and targetFirst and targetSecond
                    and targetFirst.Team ~= targetSecond.Team
                    and first.Team == targetSecond.Team
                    and second.Team == targetFirst.Team
                then
                    first, second = second, first
                end
                local orderedPlayers = { first, second }
                for targetIndex = 1, 2 do
                    local targetSlot = target.slots[targetIndex]
                    local player = orderedPlayers[targetIndex]
                    if player then
                        reordered[targetSlot] = player
                        if player.StartSpot ~= targetSlot then changed = true end
                    end
                end
            end
        end
        if not changed then return end
        for slot, player in reordered do
            player.StartSpot = slot
            gameInfo.PlayerOptions[slot] = player
            HostUtils.SendPlayerSettingsToServer(slot)
        end
        LOG('NuggetsLobby: applied Fight Club preferred matchup slots to Optimal Balance (Mirrored)')
    end

    local oldAssignRandomStartSpots = AssignRandomStartSpots
    if type(oldAssignRandomStartSpots) == 'function' then
        AssignRandomStartSpots = function()
            oldAssignRandomStartSpots()
            NuggetsApplyPreferredMatchupSlots(NuggetsPeers())
        end
    else
        WARN('NuggetsLobby: AssignRandomStartSpots not found, preferred matchup slots are unavailable')
    end

    local oldAssignRandomFactions = AssignRandomFactions
    if type(oldAssignRandomFactions) == 'function' then
        AssignRandomFactions = function()
            local state = NuggetsPeers()
            for slot, player in gameInfo.PlayerOptions do
                local available = GUI.slots[slot] and GUI.slots[slot].AvailableFactions
                local randomIndex = available and table.getn(available) or 0
                local preference = player.Human and state.preferences[player.PlayerName]
                if preference and randomIndex >= 2 and player.Faction >= randomIndex then
                    local choices = {}
                    for factionIndex = 1, randomIndex - 1 do
                        local key = available[factionIndex]
                        if preference.Factions[key] then table.insert(choices, factionIndex) end
                    end
                    if table.getn(choices) > 0 then
                        player.Faction = choices[math.random(1, table.getn(choices))]
                        LOG('NuggetsLobby: Fight Club selected random faction '
                            .. tostring(available[player.Faction]) .. ' for ' .. tostring(player.PlayerName))
                    end
                end
            end
            -- Stock players, and Fight Club players with no locally available
            -- selected faction, retain FAF's normal random-faction behavior.
            oldAssignRandomFactions()
        end
    else
        WARN('NuggetsLobby: AssignRandomFactions not found, selective random is unavailable')
    end

    function NuggetsLobby_FightClubEnabled()
        if lobbyComm and lobbyComm:IsHost() then return true end
        return hostID ~= nil and NuggetsPeers().fightclub[hostID] == true
    end

    function NuggetsLobby_SendFightClubPreferences(payload)
        if not lobbyComm then return false end
        payload = payload or NuggetsCurrentFightClubPreferences()
        local valid = NuggetsValidateFightClubPreferences(payload)
        if not valid then return false end
        local state = NuggetsPeers()
        if lobbyComm:IsHost() then
            valid.Slot = NuggetsReserveSlot(state, localPlayerName, valid.Slot)
            state.preferences[localPlayerName] = valid
            LOG('NuggetsLobby: stored Fight Club preferences for host ' .. tostring(localPlayerName)
                .. ' (color=' .. tostring(valid.Color) .. ', slot=' .. tostring(valid.Slot) .. ')')
            NuggetsPublishReservations(state)
            NuggetsPublishFightClubStatus(state)
            NuggetsApplyFightClubPreferences()
            return true
        end
        if not hostID or not state.fightclub[hostID] then return false end
        local ok, err = pcall(function()
            lobbyComm:SendData(hostID, { Type = 'NuggetsFightClubPreferences', Version = 1, Payload = valid })
        end)
        if not ok then
            WARN('NuggetsLobby: Fight Club preferences send failed: ' .. tostring(err))
            return false
        end
        LOG('NuggetsLobby: sent Fight Club preferences to host (color=' .. tostring(valid.Color)
            .. ', slot=' .. tostring(valid.Slot) .. ')')
        return true
    end

    function NuggetsLobby_FightClubPreferences()
        return NuggetsPeers().preferences
    end

    function NuggetsLobby_FightClubStatus()
        local state = NuggetsPeers()
        if lobbyComm:IsHost() then
            state.status = NuggetsFightClubStatusSnapshot(state)
        end
        return state.status or {}
    end

    function NuggetsLobby_FightClubReservations()
        local state = NuggetsPeers()
        return lobbyComm:IsHost() and NuggetsReservationSnapshot(state) or (state.reservationSlots or {})
    end

    function NuggetsLobby_MyReservedSlot()
        local reservations = NuggetsLobby_FightClubReservations()
        for slot = 1, LobbyComm.maxPlayerSlots do
            if reservations[slot] == localPlayerName then return slot end
        end
        return nil
    end

    --- { { id = peerId, name = playerName }, ... } of connected players who run this
    --- lobby with its bundled games
    function NuggetsLobby_MinigamePeers()
        local state = NuggetsPeers()
        local list = {}
        local peers = NuggetsEstablishedPeers()
        for i = 1, table.getn(peers) do
            local peer = peers[i]
            if state.capable[peer.id] and state.minigames[peer.id] then
                table.insert(list, { id = peer.id, name = peer.name })
            end
        end
        return list
    end

    --- { { id = peerId, name = playerName }, ... } of connected players who run this
    --- lobby with Liar's Dice
    function NuggetsLobby_LiarsDicePeers()
        local state = NuggetsPeers()
        local list = {}
        local peers = NuggetsEstablishedPeers()
        for i = 1, table.getn(peers) do
            local peer = peers[i]
            if state.capable[peer.id] and state.liarsdice[peer.id] then
                table.insert(list, { id = peer.id, name = peer.name })
            end
        end
        return list
    end

    --- Sends a Liar's Dice message to the players named in `names` (a list), or to every
    --- player from NuggetsLobby_LiarsDicePeers when `names` is nil.
    function NuggetsLobby_SendLiarsDice(payload, names)
        local wanted = nil
        if names ~= nil then
            wanted = {}
            for i = 1, table.getn(names) do
                wanted[names[i]] = true
            end
        end
        local peers = NuggetsLobby_LiarsDicePeers()
        for i = 1, table.getn(peers) do
            local peerId = peers[i].id
            if wanted == nil or wanted[peers[i].name] then
                local ok, err = pcall(function()
                    lobbyComm:SendData(peerId, { Type = 'NuggetsLiarsDice', Payload = payload })
                end)
                if not ok then
                    WARN("NuggetsLobby: Liar's Dice message to " .. tostring(peerId) .. ' failed: ' .. tostring(err))
                end
            end
        end
    end

    --- Sends a minigame message to the players named in `names` (a list), or to every
    --- player from NuggetsLobby_MinigamePeers when `names` is nil.
    function NuggetsLobby_SendMinigames(payload, names)
        local wanted = nil
        if names ~= nil then
            wanted = {}
            for i = 1, table.getn(names) do
                wanted[names[i]] = true
            end
        end
        local peers = NuggetsLobby_MinigamePeers()
        for i = 1, table.getn(peers) do
            local peerId = peers[i].id
            if wanted == nil or wanted[peers[i].name] then
                local ok, err = pcall(function()
                    lobbyComm:SendData(peerId, { Type = 'NuggetsMinigames', Payload = payload })
                end)
                if not ok then
                    WARN('NuggetsLobby: minigame message to ' .. tostring(peerId) .. ' failed: ' .. tostring(err))
                end
            end
        end
    end

    function NuggetsLobby_MyName() return localPlayerName end
    function NuggetsLobby_GUI() return GUI end
    function NuggetsLobby_MaxPlayerSlots()
        return LobbyComm.maxPlayerSlots
    end
    function NuggetsLobby_SlotAvailability()
        local availability = {}
        local state = NuggetsPeers()
        local reserved = lobbyComm:IsHost() and NuggetsReservationSnapshot(state) or (state.reservationSlots or {})
        for slot = 1, LobbyComm.maxPlayerSlots do
            local owner = reserved[slot]
            availability[slot] = slot <= numOpenSlots
                and not gameInfo.ClosedSlots[slot]
                and (not owner or owner == localPlayerName)
        end
        return availability
    end
    function NuggetsLobby_Chat(text) AddChatText(text) end

    -- The lobby keeps the keyboard on its chat box: when the box loses it, it takes it
    -- straight back, so in-game hotkeys cannot fire in the lobby. Snake lends it for a
    -- run: the box's take-back is switched off, `control` takes the keyboard with
    -- key presses blocked from everything else, and returning restores both.
    local NuggetsKeyboard = { chat = nil, control = nil, handler = nil }

    local function NuggetsKeyboardState()
        local chat = GUI and GUI.chatEdit or nil
        if NuggetsKeyboard.chat ~= chat then
            NuggetsKeyboard = { chat = chat, control = nil, handler = nil }
        end
        return NuggetsKeyboard
    end

    function NuggetsLobby_BorrowKeyboard(control)
        local state = NuggetsKeyboardState()
        if state.chat == nil or IsDestroyed(state.chat) or control == nil or IsDestroyed(control) then
            return false
        end
        if state.control == nil then
            state.handler = state.chat.OnLoseKeyboardFocus
            state.chat.OnLoseKeyboardFocus = function(self) end
        end
        state.control = control
        state.chat:AbandonFocus()
        control:AcquireKeyboardFocus(true)
        return true
    end

    function NuggetsLobby_ReturnKeyboard(control)
        local state = NuggetsKeyboardState()
        if state.control == nil or state.control ~= control then return end
        state.control = nil
        if not IsDestroyed(control) then
            control:AbandonKeyboardFocus()
        end
        if state.chat ~= nil and not IsDestroyed(state.chat) then
            state.chat.OnLoseKeyboardFocus = state.handler
            state.chat:AcquireFocus()
        end
        state.handler = nil
    end

    local function NuggetsSenderName(data)
        if type(data.SenderName) == 'string' and data.SenderName ~= '' then
            return data.SenderName
        end
        return FindNameForID(data.SenderID)
    end

    MessageHandlers.NuggetsLobbyHello = {
        Handle = function(data)
            local state = NuggetsPeers()
            state.capable[data.SenderID] = true
            state.minigames[data.SenderID] = (data.Minigames == true)
            state.liarsdice[data.SenderID] = (data.LiarsDice == true)
            state.fightclub[data.SenderID] = (data.FightClub == true and (tonumber(data.Version) or 0) >= 5)
            if not data.Reply then
                NuggetsSendHello(data.SenderID, true)
            end
            if state.fightclub[data.SenderID] then
                if lobbyComm:IsHost() then
                    pcall(function()
                        lobbyComm:SendData(data.SenderID, { Type = 'NuggetsFightClubRequest', Version = 1 })
                    end)
                    NuggetsPublishFightClubStatus(state)
                elseif data.SenderID == hostID then
                    NuggetsLobby_SendFightClubPreferences()
                end
            end
        end,
    }

    MessageHandlers.NuggetsFightClubRequest = {
        Handle = function(data)
            local state = NuggetsPeers()
            if not lobbyComm:IsHost() and data.SenderID == hostID and state.fightclub[data.SenderID] then
                NuggetsLobby_SendFightClubPreferences()
            end
        end,
    }

    MessageHandlers.NuggetsFightClubPreferences = {
        Handle = function(data)
            if not lobbyComm:IsHost() then return end
            local state = NuggetsPeers()
            if not state.fightclub[data.SenderID] then return end
            local sender = NuggetsSenderName(data)
            local valid = NuggetsValidateFightClubPreferences(data.Payload)
            if type(sender) ~= 'string' or sender == '' or not valid then
                WARN('NuggetsLobby: rejected invalid Fight Club preferences')
                return
            end
            state.preferences[sender] = valid
            valid.Slot = NuggetsReserveSlot(state, sender, valid.Slot)
            LOG('NuggetsLobby: received Fight Club preferences for ' .. sender
                .. ' (color=' .. tostring(valid.Color) .. ', slot=' .. tostring(valid.Slot) .. ')')
            NuggetsPublishReservations(state)
            NuggetsPublishFightClubStatus(state)
            NuggetsApplyFightClubPreferences()
        end,
    }

    MessageHandlers.NuggetsFightClubReservations = {
        Handle = function(data)
            if lobbyComm:IsHost() or data.SenderID ~= hostID or type(data.Slots) ~= 'table' then return end
            NuggetsPeers().reservationSlots = data.Slots
        end,
    }

    MessageHandlers.NuggetsFightClubStatus = {
        Handle = function(data)
            if lobbyComm:IsHost() or data.SenderID ~= hostID or type(data.Players) ~= 'table' then return end
            NuggetsPeers().status = data.Players
        end,
    }

    MessageHandlers.NuggetsMinigames = {
        Handle = function(data)
            local state = NuggetsPeers()
            state.capable[data.SenderID] = true
            state.minigames[data.SenderID] = true
            local sender = NuggetsSenderName(data)
            local payload = data.Payload
            local ok, err = pcall(function()
                import('/nuggetslobby/minigames.lua').Receive(sender, payload)
            end)
            if not ok then
                WARN('NuggetsLobby: minigame message failed: ' .. tostring(err))
            end
        end,
    }

    MessageHandlers.NuggetsLiarsDice = {
        Handle = function(data)
            local state = NuggetsPeers()
            state.capable[data.SenderID] = true
            state.liarsdice[data.SenderID] = true
            local sender = NuggetsSenderName(data)
            local payload = data.Payload
            local ok, err = pcall(function()
                import('/nuggetslobby/liarsdice/table.lua').Receive(sender, payload)
            end)
            if not ok then
                WARN("NuggetsLobby: Liar's Dice message failed: " .. tostring(err))
            end
        end,
    }

    -- Greets every connected player that has not answered yet, at most twice each,
    -- for as long as this lobby window exists.
    local function NuggetsDiscover(gui)
        while lobbyComm and GUI == gui do
            local state = NuggetsPeers()
            local peers = NuggetsEstablishedPeers()
            for i = 1, table.getn(peers) do
                local peerId = peers[i].id
                if not state.capable[peerId] then
                    local tries = state.tries[peerId] or 0
                    if tries < 2 then
                        state.tries[peerId] = tries + 1
                        NuggetsSendHello(peerId, false)
                    end
                end
            end
            if GUI and GUI.NuggetsRandomFactionsButton then
                local enabled = NuggetsLobby_FightClubEnabled()
                if NuggetsLobby_FightClubEnabled() then
                    GUI.NuggetsRandomFactionsButton:Show()
                    if GUI.NuggetsFightClubArt then GUI.NuggetsFightClubArt:Show() end
                else
                    GUI.NuggetsRandomFactionsButton:Hide()
                    if GUI.NuggetsFightClubArt then GUI.NuggetsFightClubArt:Hide() end
                end
                pcall(function()
                    import('/nuggetslobby/fightclubstatus.lua').SetVisible(enabled)
                end)
            end
            WaitSeconds(3)
        end
    end

    local function NuggetsAddMinigamesButton()
        if not GUI or not GUI.panel or not GUI.LobbyOptions then return end
        local btn = UIUtil.CreateButtonWithDropshadow(GUI.panel, '/BUTTON/medium/', 'Minigames')
        LayoutHelpers.LeftOf(btn, GUI.LobbyOptions, -10)
        btn.OnClick = function(self, modifiers)
            local anchor = self
            local ok, err = pcall(function()
                import('/nuggetslobby/minigames.lua').ToggleMenu(anchor)
            end)
            if not ok then
                WARN('NuggetsLobby: Minigames window failed: ' .. tostring(err))
                AddChatText('Minigames window failed: ' .. tostring(err))
            end
        end
        GUI.NuggetsMinigamesButton = btn
    end

    local function NuggetsToggleFightClub()
        local ok, err = pcall(function()
            import('/nuggetslobby/selectiverandom.lua').Toggle()
        end)
        if not ok then
            WARN('NuggetsLobby: Fight Club Lobby window failed: ' .. tostring(err))
            AddChatText('Fight Club Lobby window failed: ' .. tostring(err))
        end
    end

    local function NuggetsAddRandomFactionsButton()
        if not GUI or not GUI.panel or not GUI.LobbyOptions then return end
        local anchor = GUI.NuggetsMinigamesButton or GUI.LobbyOptions
        local btn = UIUtil.CreateButtonWithDropshadow(GUI.panel, '/BUTTON/medium/', 'Fight Club Lobby')
        LayoutHelpers.LeftOf(btn, anchor, -10)
        btn.OnClick = function(self, modifiers)
            NuggetsToggleFightClub()
        end
        GUI.NuggetsRandomFactionsButton = btn
        if NuggetsLobby_FightClubEnabled() then btn:Show() else btn:Hide() end
    end

    local function NuggetsAddFightClubArt()
        if not GUI or not GUI.panel or not GUI.panelWideLeft then return end
        local art = Bitmap(GUI, '/nuggetslobby/art/fight_club_lobby.png')
        local margin = LayoutHelpers.ScaleNumber(20)
        local maximum = LayoutHelpers.ScaleNumber(420)
        art.Width:Set(function()
            return math.min(maximum, math.max(0, GUI.panel.Left() - GUI.Left() - 2 * margin))
        end)
        art.Height:Set(art.Width)
        art.Left:Set(function()
            return GUI.Left() + math.floor((GUI.panel.Left() - GUI.Left() - art.Width()) / 2)
        end)
        art.Top:Set(function()
            return GUI.panel.Top() + math.floor((GUI.panel.Height() - art.Height()) / 2)
        end)
        LayoutHelpers.DepthOverParent(art, GUI.panelWideLeft, 1)
        art.HandleEvent = function(self, event)
            if event.Type == 'ButtonPress' and event.KeyCode == 1 then
                NuggetsToggleFightClub()
                return true
            end
        end
        GUI.NuggetsFightClubArt = art
        if NuggetsLobby_FightClubEnabled() then art:Show() else art:Hide() end
    end

    local oldCreateUI = CreateUI
    if type(oldCreateUI) == 'function' then
        CreateUI = function(maxPlayers)
            oldCreateUI(maxPlayers)
            local ok, err = pcall(NuggetsAddMinigamesButton)
            if not ok then
                WARN('NuggetsLobby: could not add the Minigames button: ' .. tostring(err))
            end
            local randomOK, randomErr = pcall(NuggetsAddRandomFactionsButton)
            if not randomOK then
                WARN('NuggetsLobby: could not add the Random Factions button: ' .. tostring(randomErr))
            end
            local artOK, artErr = pcall(NuggetsAddFightClubArt)
            if not artOK then
                WARN('NuggetsLobby: could not add the Fight Club artwork: ' .. tostring(artErr))
            end
            local statusOK, statusErr = pcall(function()
                local status = import('/nuggetslobby/fightclubstatus.lua')
                status.Create(GUI)
                status.SetVisible(NuggetsLobby_FightClubEnabled())
            end)
            if not statusOK then
                WARN('NuggetsLobby: could not add the Fight Club status panel: ' .. tostring(statusErr))
            end
            local resetOK, resetErr = pcall(function()
                import('/nuggetslobby/selectiverandom.lua').ResetPreferredSlot()
            end)
            if not resetOK then
                WARN('NuggetsLobby: could not reset the lobby-only preferred slot: ' .. tostring(resetErr))
            end
            NuggetsLobby_SendFightClubPreferences()
            ForkThread(NuggetsDiscover, GUI)
        end
    else
        WARN('NuggetsLobby: CreateUI not found, no minigames in this lobby')
    end
end
