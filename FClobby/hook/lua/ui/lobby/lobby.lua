-- FClobby: appended by the engine to the end of /lua/ui/lobby/lobby.lua,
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
    LOG('FCLobby: hook appended to lobby.lua')

    local function FCLoadedModule(name)
        local modules = rawget(_G, '__modules')
        if modules then
            return modules[name]
        end
        return nil
    end

    -- The mods whose options are shown: the game's sim mods (chosen by the
    -- host, synced to every player) plus this player's own UI mods.
    local function FCEnabledMods()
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
    function FCLobby_VisibleOptions(options)
        local enabled = FCEnabledMods()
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
    function FCLobby_WithVisibleAIOpts(fn, arg1)
        local all = lobbyOptions.AIOpts
        local ok, visible = pcall(FCLobby_VisibleOptions, all)
        if not ok then
            WARN('FCLobby: option filter failed, showing all options: ' .. tostring(visible))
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
            FCLobby_WithVisibleAIOpts(oldRefreshOptionDisplayData, scenarioInfo)
        end
    else
        WARN('FCLobby: RefreshOptionDisplayData not found, lobby option summary unfiltered')
    end

    -- Mods switched on or off from inside the host's Options dialog: rebuild
    -- that dialog's option list. The lobby summary refreshes by itself.
    local oldOnModsChanged = OnModsChanged
    if type(oldOnModsChanged) == 'function' then
        OnModsChanged = function(simMods, UIMods, ignoreRefresh)
            oldOnModsChanged(simMods, UIMods, ignoreRefresh)
            local mapselect = FCLoadedModule('/lua/ui/dialogs/mapselect.lua')
            local refresh = mapselect and rawget(mapselect, 'FCLobby_RefreshModOptions')
            if refresh then
                local ok, err = pcall(refresh)
                if not ok then
                    WARN('FCLobby: could not refresh the Options dialog: ' .. tostring(err))
                end
            end
        end
    else
        WARN('FCLobby: OnModsChanged not found, Options dialog will not refresh on mod changes')
    end
end

-- FEATURE: Optimal Avoid for Optimal Balance (Mirrored).
--
-- Only the existing mirrored optimal mode is intercepted. All other team
-- sorting modes continue through FAF's original AssignRandomStartSpots.
-- Fight Club preferred slots wrap this later and move complete mirrored
-- matchups, so they do not change the teams selected here.
do
    local MODE = 'balanced_reveal_mirrored'
    local PREF_KEY = 'nuggets_avoided_teammates'

    local function AvoidedPlayers()
        local value = Prefs.GetFromCurrentProfile(PREF_KEY)
        return type(value) == 'table' and value or {}
    end

    local function AvoidLists()
        if type(FCLobby_GetAvoidLists) == 'function' then
            local lists = FCLobby_GetAvoidLists()
            if type(lists) == 'table' then return lists end
        end
        return { [hostID] = AvoidedPlayers() }
    end

    local function BuildTeamSlots()
        local teams = {}
        local positionGroups = {}
        local count = GetNumAvailStartSpots()
        if not count then return nil, 'no-start-spots' end
        for slot = 1, count do
            if not gameInfo.ClosedSlots[slot] then
                local team
                local auto = gameInfo.GameOptions.AutoTeams
                if auto == 'pvsi' then
                    team = math.mod(slot, 2) ~= 0 and 2 or 3
                elseif auto == 'manual' then
                    team = gameInfo.AutoTeams[slot]
                elseif auto == 'lvsr' then
                    local middle = GUI.mapView.Left() + GUI.mapView.Width() / 2
                    team = GUI.mapView.startPositions[slot].Left() < middle and 2 or 3
                elseif auto == 'tvsb' then
                    local middle = GUI.mapView.Top() + GUI.mapView.Height() / 2
                    team = GUI.mapView.startPositions[slot].Top() < middle and 2 or 3
                elseif gameInfo.PlayerOptions[slot] then
                    team = gameInfo.PlayerOptions[slot].Team
                end
                if team then
                    teams[team] = teams[team] or {}
                    positionGroups[team] = positionGroups[team] or {}
                    table.insert(teams[team], slot)
                    table.insert(positionGroups[team], slot)
                end
            end
        end
        gameInfo.GameOptions.RandomPositionGroups = positionGroups

        -- TrueSkill expects dense team identifiers beginning at one. Lobby
        -- AutoTeams normally identifies the two sides as teams 2 and 3.
        local teamIDs = {}
        for team in pairs(teams) do table.insert(teamIDs, team) end
        table.sort(teamIDs)
        local normalizedTeams = {}
        for index = 1, table.getn(teamIDs) do
            normalizedTeams[index] = teams[teamIDs[index]]
        end
        return normalizedTeams
    end

    local function FindBaseline(players, teams)
        local ratingTable = {}
        for _, player in pairs(players) do
            table.insert(ratingTable, { pos = player.slot, rating = player.rating })
        end
        table.sort(ratingTable, function(a, b) return a.rating > b.rating end)
        local best
        local generators = { autobalance_rr, autobalance_bestworst, autobalance_avg }
        local function consider(setup)
            if not setup then return false end
            local quality = autobalance_quality(setup)
            if not best or quality > best.quality then
                best = { setup = setup, quality = quality }
                return true
            end
            return false
        end
        for _, generator in pairs(generators) do consider(generator(ratingTable, teams)) end
        local improvements = 0
        for _ = 1, 100 do
            if consider(autobalance_random(ratingTable, teams)) then
                improvements = improvements + 1
                if improvements >= 3 then break end
            end
        end
        return best
    end

    local function ApplySetup(result)
        local original = {}
        local nextPlayer, playerState, playerKey
        if type(gameInfo.PlayerOptions.pairs) == 'function' then
            nextPlayer, playerState, playerKey = gameInfo.PlayerOptions:pairs()
        else
            nextPlayer, playerState, playerKey = pairs(gameInfo.PlayerOptions)
        end
        for slot, player in nextPlayer, playerState, playerKey do original[slot] = player end
        for _, row in pairs(result.setup) do
            local player = original[row.player]
            LOG(string.format(
                'FCLobby: Optimal Avoid assignment %s -> team %s, slot %s',
                tostring(player.PlayerName),
                tostring(row.team),
                tostring(row.slot)
            ))
        end
        for _, pair in pairs(result.violationPairs or {}) do
            local direction = pair.aAvoidsB and pair.bAvoidsA and 'mutual'
                or pair.aAvoidsB and (pair.a .. ' avoids ' .. pair.b)
                or (pair.b .. ' avoids ' .. pair.a)
            LOG('FCLobby: Optimal Avoid violated pairing ' .. pair.a .. ' / ' .. pair.b
                .. ' (' .. direction .. ')')
        end

        -- PlayerOptions is a WatchedValueArray. Preserve the container and
        -- update its fixed slots rather than replacing it with a plain table.
        for slot = 1, numOpenSlots do gameInfo.PlayerOptions[slot] = nil end
        for _, row in pairs(result.setup) do
            local player = original[row.player]
            player.Team = row.team + 1
            player.StartSpot = row.slot
            gameInfo.PlayerOptions[row.slot] = player
        end
        gameInfo.GameOptions.Quality = result.quality
        for _, row in pairs(result.setup) do HostUtils.SendPlayerSettingsToServer(row.slot) end
    end

    -- Use exactly the slot subset selected by the ordinary optimal baseline.
    -- This keeps games with fewer players than map slots at the proper size.
    local function UsedTeamSlots(setup)
        local teams = {}
        for _, row in pairs(setup) do
            teams[row.team] = teams[row.team] or {}
            table.insert(teams[row.team], row.slot)
        end
        return teams
    end

    local oldAssignRandomStartSpots = AssignRandomStartSpots
    if type(oldAssignRandomStartSpots) == 'function' then
        AssignRandomStartSpots = function()
            if gameInfo.GameOptions.TeamSpawn ~= MODE then
                return oldAssignRandomStartSpots()
            end
            local ok, err = pcall(function()
                local engine = import('/fclobby/optimalavoid.lua')
                local teams, teamReason = BuildTeamSlots()
                if not teams then error(teamReason) end
                local players = engine.MakePlayers(gameInfo.PlayerOptions, hostID, AvoidLists())
                local baseline = FindBaseline(players, teams)
                if not baseline then error('could not create ordinary optimal baseline') end
                local result, reason = engine.Select(
                    players,
                    UsedTeamSlots(baseline.setup),
                    baseline.quality,
                    autobalance_quality,
                    50
                )
                if not result then error(reason) end
                LOG(string.format(
                    'FCLobby: Optimal Avoid examined %s combinations; quality %.2f (floor %.2f), violations %s',
                    tostring(result.examined), result.quality, result.floor, tostring(result.violations)
                ))
                ApplySetup(result)
            end)
            if not ok then
                WARN('FCLobby: Optimal Avoid failed, using ordinary Optimal Balance (Mirrored): ' .. tostring(err))
                oldAssignRandomStartSpots()
            end
        end
    else
        WARN('FCLobby: AssignRandomStartSpots not found, Optimal Avoid is unavailable')
    end
end

-- FEATURE: minigames in the lobby (the game side is /fclobby/minigames.lua, from
--          FClobby\games; the lobby needs no mod for it).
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
    -- avoidProtocol[id] : ... with private avoid-list transfer support
    local FCPeerState = { comm = nil, capable = {}, minigames = {}, liarsdice = {}, fightclub = {}, avoidProtocol = {}, avoidLists = {}, preferences = {}, reservations = {}, reservationOrder = {}, tries = {} }

    -- reset for every new lobby connection
    local function FCPeers()
        if FCPeerState.comm ~= lobbyComm then
            FCPeerState = { comm = lobbyComm, capable = {}, minigames = {}, liarsdice = {}, fightclub = {}, avoidProtocol = {}, avoidLists = {}, preferences = {}, reservations = {}, reservationOrder = {}, tries = {} }
        end
        return FCPeerState
    end

    local function FCHasFile(path)
        local ok, found = pcall(exists, path)
        return ok and found and true or false
    end

    -- FClobby\games\minigames, mounted by init_fclobby.lua
    local function FCHasMinigames()
        return FCHasFile('/fclobby/minigames/main.lua')
    end

    local function FCHasLiarsDice()
        return FCHasFile('/fclobby/liarsdice/table.lua')
    end

    local function FCValidateAvoidList(value)
        if type(value) ~= 'table' then return {} end
        local valid = {}
        local seen = {}
        for _, name in pairs(value) do
            if type(name) == 'string' and name ~= '' then
                local key = string.lower(name)
                if not seen[key] and table.getn(valid) < 256 then
                    seen[key] = true
                    table.insert(valid, name)
                end
            end
        end
        return valid
    end

    local function FCLocalAvoidList()
        return FCValidateAvoidList(Prefs.GetFromCurrentProfile('nuggets_avoided_teammates'))
    end

    local function FCLogAvoidList(owner, names, source)
        LOG('FCLobby: private avoid list for ' .. tostring(owner) .. ' (' .. source .. '): '
            .. (table.getn(names) > 0 and table.concat(names, ', ') or '<empty>'))
    end

    local function FCPlayerNameForOwnerID(ownerID)
        local nextPlayer, playerState, playerKey
        if gameInfo.PlayerOptions and type(gameInfo.PlayerOptions.pairs) == 'function' then
            nextPlayer, playerState, playerKey = gameInfo.PlayerOptions:pairs()
        else
            nextPlayer, playerState, playerKey = pairs(gameInfo.PlayerOptions or {})
        end
        for _, player in nextPlayer, playerState, playerKey do
            if player.OwnerID == ownerID then return player.PlayerName end
        end
        return tostring(ownerID)
    end

    function FCLobby_GetAvoidLists()
        local lists = {}
        local state = FCPeers()
        for ownerID, names in pairs(state.avoidLists) do
            lists[ownerID] = FCValidateAvoidList(names)
        end
        lists[localPlayerID] = FCLocalAvoidList()
        for ownerID, names in pairs(lists) do
            FCLogAvoidList(FCPlayerNameForOwnerID(ownerID), names, ownerID == localPlayerID and 'local' or 'client')
        end
        return lists
    end

    local function FCSendAvoidList()
        if lobbyComm:IsHost() then return end
        local names = FCLocalAvoidList()
        lobbyComm:SendData(hostID, { Type = 'FCAvoidList', Version = 1, Players = names })
        FCLogAvoidList(localPlayerName or localPlayerID, names, 'sent privately to host')
    end

    FCLobby_SendAvoidList = FCSendAvoidList

    local function FCSendHello(peerId, reply)
        local hasMinigames = FCHasMinigames()
        local hasLiarsDice = FCHasLiarsDice()
        local ok, err = pcall(function()
            lobbyComm:SendData(peerId, { Type = 'NuggetsLobbyHello', Version = 6, Reply = reply, Minigames = hasMinigames, LiarsDice = hasLiarsDice, FightClub = true, Avoids = true })
        end)
        if not ok then
            WARN('FCLobby: hello to ' .. tostring(peerId) .. ' failed: ' .. tostring(err))
        end
    end

    local function FCEstablishedPeers()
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

    local function FCValidateFightClubPreferences(payload)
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

    local function FCCurrentFightClubPreferences()
        local ok, preferences = pcall(function()
            return import('/fclobby/selectiverandom.lua').GetPreferences()
        end)
        if ok then return preferences end
        WARN('FCLobby: could not read Fight Club preferences: ' .. tostring(preferences))
        return nil
    end

    local function FCMirrorSlots()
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

    local function FCReservationSnapshot(state)
        local slots = {}
        local mirrors = FCMirrorSlots()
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

    local function FCPublishReservations(state)
        if not lobbyComm:IsHost() then return end
        local payload = FCReservationSnapshot(state)
        local peers = FCEstablishedPeers()
        for i = 1, table.getn(peers) do
            local peer = peers[i]
            if state.fightclub[peer.id] then
                lobbyComm:SendData(peer.id, { Type = 'FCFightClubReservations', Version = 1, Slots = payload })
            end
        end
    end

    local function FCFightClubStatusSnapshot(state)
        local status = {}
        local mirrors = FCMirrorSlots()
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

    local function FCPublishFightClubStatus(state)
        if not lobbyComm:IsHost() then return end
        state.status = FCFightClubStatusSnapshot(state)
        local peers = FCEstablishedPeers()
        for i = 1, table.getn(peers) do
            local peer = peers[i]
            if state.fightclub[peer.id] then
                lobbyComm:SendData(peer.id, { Type = 'FCFightClubStatus', Version = 1, Players = state.status })
            end
        end
    end

    local function FCReserveSlot(state, name, requested)
        local previous = state.reservations[name]
        if not requested then
            state.reservations[name] = nil
            return nil
        end
        local mirrors = FCMirrorSlots()
        local mirror = mirrors[requested]
        if not mirror then return nil end
        local occupied = FCReservationSnapshot(state)
        local owner = occupied[requested]
        if owner and owner ~= name then
            LOG('FCLobby: preferred slot ' .. tostring(requested) .. ' rejected for ' .. tostring(name)
                .. '; mirrored pair is reserved by ' .. tostring(owner))
            return previous
        end
        if not previous then table.insert(state.reservationOrder, name) end
        state.reservations[name] = requested
        LOG('FCLobby: preferred slot ' .. tostring(requested) .. ' reserved for ' .. tostring(name))
        return requested
    end

    -- Case-insensitive FAF usernames whose colors are reserved by Fight Club.
    -- These rules are host-authoritative and do not require the named player to
    -- run FClobby.
    local FCForcedPlayerColors = {
        ['sanman27'] = 4,                 -- Brown
        ['specterslays137(mvp)'] = 5,    -- Sera Gold
        ['twitchymofo'] = 6,             -- Yellow
        ['hyp3r2001'] = 9,               -- Sea Green
        ['prince0fwrath'] = 10,           -- Dark Olive Green
        ['masterofseasons'] = 11,         -- Royal Blue
        ['angelafterlife42'] = 14,        -- Purple
        ['bharg6516'] = 16,               -- White
        ['specterslave137'] = 17,         -- Grey
        ['weckethr'] = 18,                -- Pink
    }

    local FCResolvingColors = false
    local function FCApplyFightClubColors(state)
        if FCResolvingColors then return end
        FCResolvingColors = true
        local reserved = {}
        local preferred = {}
        -- Forced username colors have first priority, including for stock
        -- clients. All forced colors are unique by definition.
        for slot = 1, numOpenSlots do
            local player = gameInfo.PlayerOptions[slot]
            local name = player and player.Human and player.PlayerName
            local color = name and FCForcedPlayerColors[string.lower(name)]
            if color then
                reserved[color] = name
                preferred[name] = color
            end
        end
        -- Slot order is the deterministic tie-breaker when two Fight Club players
        -- request the same non-forced color. Native selections never reserve a
        -- requested color.
        for slot = 1, numOpenSlots do
            local player = gameInfo.PlayerOptions[slot]
            local preference = player and player.Human and state.preferences[player.PlayerName]
            local color = preference and preference.Color
            if color and not preferred[player.PlayerName] and not reserved[color] then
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
                LOG('FCLobby: Fight Club assigned color ' .. color .. ' to ' .. tostring(player.PlayerName))
                changed = true
            end
        end
        if changed then
            Check_Availaible_Color()
            UpdateGame()
        end
        FCResolvingColors = false
    end

    local function FCApplyFightClubPreferences()
        if not lobbyComm or not lobbyComm:IsHost() then return end
        local state = FCPeers()
        FCApplyFightClubColors(state)
    end

    -- Apply forced username reservations as players join, leave, or change lobby
    -- state. The re-entry guard above prevents the UpdateGame call made by color
    -- assignment from resolving recursively.
    local FCOldUpdateGame = UpdateGame
    if type(FCOldUpdateGame) == 'function' then
        UpdateGame = function()
            FCOldUpdateGame()
            FCApplyFightClubPreferences()
        end
    else
        WARN('FCLobby: UpdateGame not found, forced player colors apply only at launch')
    end

    -- Native lobby color selections can change after Fight Club preferences have
    -- been received. Re-resolve the reservations at the launch boundary so the
    -- launched GameInfo always honors Fight Club colors. This deliberately does
    -- not apply preferred slots; those are constraints for Optimal Balance
    -- (Mirrored) only.
    local oldTryLaunch = TryLaunch
    if type(oldTryLaunch) == 'function' then
        TryLaunch = function(skipNoObserversCheck)
            FCApplyFightClubPreferences()
            oldTryLaunch(skipNoObserversCheck)
        end
    else
        WARN('FCLobby: TryLaunch not found, Fight Club colors cannot be enforced at launch')
    end

    local function FCApplyPreferredMatchupSlots(state)
        if gameInfo.GameOptions.TeamSpawn ~= 'balanced_reveal_mirrored' then return end
        local mirrors = FCMirrorSlots()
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
        LOG('FCLobby: applied Fight Club preferred matchup slots to Optimal Balance (Mirrored)')
    end

    local oldAssignRandomStartSpots = AssignRandomStartSpots
    if type(oldAssignRandomStartSpots) == 'function' then
        AssignRandomStartSpots = function()
            oldAssignRandomStartSpots()
            FCApplyPreferredMatchupSlots(FCPeers())
        end
    else
        WARN('FCLobby: AssignRandomStartSpots not found, preferred matchup slots are unavailable')
    end

    local oldAssignRandomFactions = AssignRandomFactions
    if type(oldAssignRandomFactions) == 'function' then
        AssignRandomFactions = function()
            local state = FCPeers()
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
                        LOG('FCLobby: Fight Club selected random faction '
                            .. tostring(available[player.Faction]) .. ' for ' .. tostring(player.PlayerName))
                    end
                end
            end
            -- Stock players, and Fight Club players with no locally available
            -- selected faction, retain FAF's normal random-faction behavior.
            oldAssignRandomFactions()
        end
    else
        WARN('FCLobby: AssignRandomFactions not found, selective random is unavailable')
    end

    function FCLobby_FightClubEnabled()
        if lobbyComm and lobbyComm:IsHost() then return true end
        return hostID ~= nil and FCPeers().fightclub[hostID] == true
    end

    function FCLobby_SendFightClubPreferences(payload)
        if not lobbyComm then return false end
        payload = payload or FCCurrentFightClubPreferences()
        local valid = FCValidateFightClubPreferences(payload)
        if not valid then return false end
        local state = FCPeers()
        if lobbyComm:IsHost() then
            valid.Slot = FCReserveSlot(state, localPlayerName, valid.Slot)
            state.preferences[localPlayerName] = valid
            LOG('FCLobby: stored Fight Club preferences for host ' .. tostring(localPlayerName)
                .. ' (color=' .. tostring(valid.Color) .. ', slot=' .. tostring(valid.Slot) .. ')')
            FCPublishReservations(state)
            FCPublishFightClubStatus(state)
            FCApplyFightClubPreferences()
            return true
        end
        if not hostID or not state.fightclub[hostID] then return false end
        local ok, err = pcall(function()
            lobbyComm:SendData(hostID, { Type = 'FCFightClubPreferences', Version = 1, Payload = valid })
        end)
        if not ok then
            WARN('FCLobby: Fight Club preferences send failed: ' .. tostring(err))
            return false
        end
        LOG('FCLobby: sent Fight Club preferences to host (color=' .. tostring(valid.Color)
            .. ', slot=' .. tostring(valid.Slot) .. ')')
        return true
    end

    function FCLobby_FightClubPreferences()
        return FCPeers().preferences
    end

    function FCLobby_FightClubStatus()
        local state = FCPeers()
        if lobbyComm:IsHost() then
            state.status = FCFightClubStatusSnapshot(state)
        end
        return state.status or {}
    end

    function FCLobby_FightClubReservations()
        local state = FCPeers()
        return lobbyComm:IsHost() and FCReservationSnapshot(state) or (state.reservationSlots or {})
    end

    function FCLobby_MyReservedSlot()
        local reservations = FCLobby_FightClubReservations()
        for slot = 1, LobbyComm.maxPlayerSlots do
            if reservations[slot] == localPlayerName then return slot end
        end
        return nil
    end

    --- { { id = peerId, name = playerName }, ... } of connected players who run this
    --- lobby with its bundled games
    function NuggetsLobby_MinigamePeers()
        local state = FCPeers()
        local list = {}
        local peers = FCEstablishedPeers()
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
        local state = FCPeers()
        local list = {}
        local peers = FCEstablishedPeers()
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
                    WARN("FCLobby: Liar's Dice message to " .. tostring(peerId) .. ' failed: ' .. tostring(err))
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
                    WARN('FCLobby: minigame message to ' .. tostring(peerId) .. ' failed: ' .. tostring(err))
                end
            end
        end
    end

    function NuggetsLobby_MyName() return localPlayerName end
    function NuggetsLobby_GUI() return GUI end
    function FCLobby_GUI() return NuggetsLobby_GUI() end
    function FCLobby_MaxPlayerSlots()
        return LobbyComm.maxPlayerSlots
    end
    function FCLobby_SlotAvailability()
        local availability = {}
        local state = FCPeers()
        local reserved = lobbyComm:IsHost() and FCReservationSnapshot(state) or (state.reservationSlots or {})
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
    local FCKeyboard = { chat = nil, control = nil, handler = nil }

    local function FCKeyboardState()
        local chat = GUI and GUI.chatEdit or nil
        if FCKeyboard.chat ~= chat then
            FCKeyboard = { chat = chat, control = nil, handler = nil }
        end
        return FCKeyboard
    end

    function NuggetsLobby_BorrowKeyboard(control)
        local state = FCKeyboardState()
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
        local state = FCKeyboardState()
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

    local function FCSenderName(data)
        if type(data.SenderName) == 'string' and data.SenderName ~= '' then
            return data.SenderName
        end
        return FindNameForID(data.SenderID)
    end

    MessageHandlers.NuggetsLobbyHello = {
        Handle = function(data)
            local state = FCPeers()
            state.capable[data.SenderID] = true
            state.minigames[data.SenderID] = (data.Minigames == true)
            state.liarsdice[data.SenderID] = (data.LiarsDice == true)
            state.fightclub[data.SenderID] = (data.FightClub == true and (tonumber(data.Version) or 0) >= 5)
            state.avoidProtocol[data.SenderID] = (data.Avoids == true and (tonumber(data.Version) or 0) >= 6)
            if not data.Reply then
                FCSendHello(data.SenderID, true)
            end
            if state.avoidProtocol[data.SenderID] then
                if lobbyComm:IsHost() then
                    state.avoidLists[data.SenderID] = nil
                    pcall(function()
                        lobbyComm:SendData(data.SenderID, { Type = 'FCAvoidListRequest', Version = 1 })
                    end)
                elseif data.SenderID == hostID then
                    FCSendAvoidList()
                end
            end
            if state.fightclub[data.SenderID] then
                if lobbyComm:IsHost() then
                    pcall(function()
                        lobbyComm:SendData(data.SenderID, { Type = 'FCFightClubRequest', Version = 1 })
                    end)
                    FCPublishFightClubStatus(state)
                elseif data.SenderID == hostID then
                    FCLobby_SendFightClubPreferences()
                end
            end
        end,
    }

    MessageHandlers.FCAvoidListRequest = {
        Handle = function(data)
            local state = FCPeers()
            if not lobbyComm:IsHost() and data.SenderID == hostID and state.avoidProtocol[data.SenderID] then
                FCSendAvoidList()
            end
        end,
    }

    MessageHandlers.FCAvoidList = {
        Handle = function(data)
            if not lobbyComm:IsHost() then return end
            local state = FCPeers()
            if not state.avoidProtocol[data.SenderID] then
                WARN('FCLobby: rejected private avoid list from client without negotiated support')
                return
            end
            local sender = FCSenderName(data)
            if type(sender) ~= 'string' or sender == '' or type(data.Players) ~= 'table' then
                WARN('FCLobby: rejected invalid private avoid list')
                return
            end
            local names = FCValidateAvoidList(data.Players)
            state.avoidLists[data.SenderID] = names
            FCLogAvoidList(sender, names, 'received privately by host')
        end,
    }

    MessageHandlers.FCFightClubRequest = {
        Handle = function(data)
            local state = FCPeers()
            if not lobbyComm:IsHost() and data.SenderID == hostID and state.fightclub[data.SenderID] then
                FCLobby_SendFightClubPreferences()
            end
        end,
    }

    MessageHandlers.FCFightClubPreferences = {
        Handle = function(data)
            if not lobbyComm:IsHost() then return end
            local state = FCPeers()
            if not state.fightclub[data.SenderID] then return end
            local sender = FCSenderName(data)
            local valid = FCValidateFightClubPreferences(data.Payload)
            if type(sender) ~= 'string' or sender == '' or not valid then
                WARN('FCLobby: rejected invalid Fight Club preferences')
                return
            end
            state.preferences[sender] = valid
            valid.Slot = FCReserveSlot(state, sender, valid.Slot)
            LOG('FCLobby: received Fight Club preferences for ' .. sender
                .. ' (color=' .. tostring(valid.Color) .. ', slot=' .. tostring(valid.Slot) .. ')')
            FCPublishReservations(state)
            FCPublishFightClubStatus(state)
            FCApplyFightClubPreferences()
        end,
    }

    MessageHandlers.FCFightClubReservations = {
        Handle = function(data)
            if lobbyComm:IsHost() or data.SenderID ~= hostID or type(data.Slots) ~= 'table' then return end
            FCPeers().reservationSlots = data.Slots
        end,
    }

    MessageHandlers.FCFightClubStatus = {
        Handle = function(data)
            if lobbyComm:IsHost() or data.SenderID ~= hostID or type(data.Players) ~= 'table' then return end
            FCPeers().status = data.Players
        end,
    }

    MessageHandlers.NuggetsMinigames = {
        Handle = function(data)
            local state = FCPeers()
            state.capable[data.SenderID] = true
            state.minigames[data.SenderID] = true
            local sender = FCSenderName(data)
            local payload = data.Payload
            local ok, err = pcall(function()
                import('/fclobby/minigames.lua').Receive(sender, payload)
            end)
            if not ok then
                WARN('FCLobby: minigame message failed: ' .. tostring(err))
            end
        end,
    }

    MessageHandlers.NuggetsLiarsDice = {
        Handle = function(data)
            local state = FCPeers()
            state.capable[data.SenderID] = true
            state.liarsdice[data.SenderID] = true
            local sender = FCSenderName(data)
            local payload = data.Payload
            local ok, err = pcall(function()
                import('/fclobby/liarsdice/table.lua').Receive(sender, payload)
            end)
            if not ok then
                WARN("FCLobby: Liar's Dice message failed: " .. tostring(err))
            end
        end,
    }

    -- Greets every connected player that has not answered yet, at most twice each,
    -- for as long as this lobby window exists.
    local function FCDiscover(gui)
        while lobbyComm and GUI == gui do
            local state = FCPeers()
            local peers = FCEstablishedPeers()
            for i = 1, table.getn(peers) do
                local peerId = peers[i].id
                if not state.capable[peerId] then
                    local tries = state.tries[peerId] or 0
                    if tries < 2 then
                        state.tries[peerId] = tries + 1
                        FCSendHello(peerId, false)
                    end
                end
            end
            if GUI and GUI.FCRandomFactionsButton then
                local enabled = FCLobby_FightClubEnabled()
                if FCLobby_FightClubEnabled() then
                    GUI.FCRandomFactionsButton:Show()
                    if GUI.FCFightClubArt then GUI.FCFightClubArt:Show() end
                else
                    GUI.FCRandomFactionsButton:Hide()
                    if GUI.FCFightClubArt then GUI.FCFightClubArt:Hide() end
                end
                pcall(function()
                    import('/fclobby/fightclubstatus.lua').SetVisible(enabled)
                end)
            end
            WaitSeconds(3)
        end
    end

    local function FCAddMinigamesButton()
        if not GUI or not GUI.panel or not GUI.LobbyOptions then return end
        local btn = UIUtil.CreateButtonWithDropshadow(GUI.panel, '/BUTTON/medium/', 'Minigames')
        LayoutHelpers.LeftOf(btn, GUI.LobbyOptions, -10)
        btn.OnClick = function(self, modifiers)
            local anchor = self
            local ok, err = pcall(function()
                import('/fclobby/minigames.lua').ToggleMenu(anchor)
            end)
            if not ok then
                WARN('FCLobby: Minigames window failed: ' .. tostring(err))
                AddChatText('Minigames window failed: ' .. tostring(err))
            end
        end
        GUI.NuggetsMinigamesButton = btn
    end

    local function FCToggleFightClub()
        local ok, err = pcall(function()
            import('/fclobby/selectiverandom.lua').Toggle()
        end)
        if not ok then
            WARN('FCLobby: FClobby window failed: ' .. tostring(err))
            AddChatText('FClobby window failed: ' .. tostring(err))
        end
    end

    local function FCAddRandomFactionsButton()
        if not GUI or not GUI.panel or not GUI.LobbyOptions then return end
        local anchor = GUI.NuggetsMinigamesButton or GUI.LobbyOptions
        local btn = UIUtil.CreateButtonWithDropshadow(GUI.panel, '/BUTTON/medium/', 'FClobby')
        LayoutHelpers.LeftOf(btn, anchor, -10)
        btn.OnClick = function(self, modifiers)
            FCToggleFightClub()
        end
        GUI.FCRandomFactionsButton = btn
        if FCLobby_FightClubEnabled() then btn:Show() else btn:Hide() end
    end

    local function FCAddFightClubArt()
        if not GUI or not GUI.panel or not GUI.panelWideLeft then return end
        local art = Bitmap(GUI, '/fclobby/art/fight_club_lobby.png')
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
                FCToggleFightClub()
                return true
            end
        end
        GUI.FCFightClubArt = art
        if FCLobby_FightClubEnabled() then art:Show() else art:Hide() end
    end

    local function FCAddAttributionWatermark()
        if not GUI or not GUI.launchGameButton then return end
        local watermark = UIUtil.CreateText(
            GUI,
            'Forked from and compatible with NuggetsLobby by Nuggets. Includes his minigames.',
            12,
            UIUtil.bodyFont
        )
        watermark:SetColor('ffffffff')
        LayoutHelpers.Below(watermark, GUI.launchGameButton, 2)
        LayoutHelpers.AtHorizontalCenterIn(watermark, GUI.launchGameButton)
        LayoutHelpers.DepthOverParent(watermark, GUI, 10)
        GUI.FCAttributionWatermark = watermark
    end

    -- gameInfo.Observers is keyed by observer slot and can contain gaps, while
    -- observerList rows are contiguous. Rebuild the row map after the native
    -- refresh assigns ObserverListIndex to every observer.
    local FCObserverListRows = {}
    local FCOldRefreshObserverList = refreshObserverList
    refreshObserverList = function()
        FCOldRefreshObserverList()
        FCObserverListRows = {}
        for _, observer in gameInfo.Observers:pairs() do
            if observer.ObserverListIndex ~= nil then
                FCObserverListRows[observer.ObserverListIndex] = observer
            end
        end
    end

    local function FCFixObserverKickHandler()
        if not GUI or not GUI.observerList then return end

        -- Seed the map in case CreateUI populated the list without refreshing.
        for _, observer in gameInfo.Observers:pairs() do
            if observer.ObserverListIndex ~= nil then
                FCObserverListRows[observer.ObserverListIndex] = observer
            end
        end

        local oldOnClick = GUI.observerList.OnClick
        GUI.observerList.OnClick = function(self, row, event)
            if lobbyComm:IsHost() and event.Modifiers.Right then
                local target = FCObserverListRows[row]

                -- Team-rating, header, and blank rows have no observer. The
                -- host also cannot kick themselves.
                if not target or target.OwnerID == localPlayerID then return end

                -- Capture the target now because the list can refresh while
                -- the confirmation dialog is open.
                local ownerID = target.OwnerID
                local playerName = target.PlayerName
                UIUtil.QuickDialog(GUI, '<LOC lobui_0166>Are you sure?',
                    '<LOC lobui_0167>Kick Player', function()
                        SendSystemMessage('lobui_0756', playerName)
                        lobbyComm:EjectPeer(ownerID, 'KickedByHost')
                    end,
                    '<LOC _Cancel>', nil,
                    nil, nil,
                    true,
                    { worldCover = false, enterButton = 1, escapeButton = 2 })
                return
            end
            return oldOnClick(self, row, event)
        end
    end

    local oldCreateUI = CreateUI
    if type(oldCreateUI) == 'function' then
        CreateUI = function(maxPlayers)
            oldCreateUI(maxPlayers)
            local observerOK, observerErr = pcall(FCFixObserverKickHandler)
            if not observerOK then
                WARN('FCLobby: could not install the observer kick fix: ' .. tostring(observerErr))
            end
            local ok, err = pcall(FCAddMinigamesButton)
            if not ok then
                WARN('FCLobby: could not add the Minigames button: ' .. tostring(err))
            end
            local randomOK, randomErr = pcall(FCAddRandomFactionsButton)
            if not randomOK then
                WARN('FCLobby: could not add the Random Factions button: ' .. tostring(randomErr))
            end
            local artOK, artErr = pcall(FCAddFightClubArt)
            if not artOK then
                WARN('FCLobby: could not add the Fight Club artwork: ' .. tostring(artErr))
            end
            local attributionOK, attributionErr = pcall(FCAddAttributionWatermark)
            if not attributionOK then
                WARN('FCLobby: could not add the attribution watermark: ' .. tostring(attributionErr))
            end
            local statusOK, statusErr = pcall(function()
                local status = import('/fclobby/fightclubstatus.lua')
                status.Create(GUI)
                status.SetVisible(FCLobby_FightClubEnabled())
            end)
            if not statusOK then
                WARN('FCLobby: could not add the Fight Club status panel: ' .. tostring(statusErr))
            end
            local resetOK, resetErr = pcall(function()
                import('/fclobby/selectiverandom.lua').ResetPreferredSlot()
            end)
            if not resetOK then
                WARN('FCLobby: could not reset the lobby-only preferred slot: ' .. tostring(resetErr))
            end
            FCLobby_SendFightClubPreferences()
            ForkThread(FCDiscover, GUI)
        end
    else
        WARN('FCLobby: CreateUI not found, no minigames in this lobby')
    end
end
