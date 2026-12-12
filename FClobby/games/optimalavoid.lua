-- Pure selection engine for NuggetsLobby's Optimal Avoid balancer.
-- This file intentionally knows nothing about lobby controls or preferences.

local M = {}

local function copyArray(source)
    local result = {}
    for i = 1, table.getn(source) do result[i] = source[i] end
    return result
end

local function teamBefore(a, b)
    if a.difference ~= b.difference then return a.difference < b.difference end
    for i = 1, table.getn(a.hostTeam) do
        if a.hostTeam[i] ~= b.hostTeam[i] then return a.hostTeam[i] < b.hostTeam[i] end
    end
    return false
end

local function insertBounded(buckets, candidate, limit)
    local bucket = buckets[candidate.violations]
    if not bucket then bucket = {}; buckets[candidate.violations] = bucket end
    local at = table.getn(bucket) + 1
    for i = 1, table.getn(bucket) do
        if teamBefore(candidate, bucket[i]) then at = i; break end
    end
    table.insert(bucket, at, candidate)
    if table.getn(bucket) > limit then table.remove(bucket) end
end

local function makeNameSet(names)
    local result = {}
    for _, name in pairs(names or {}) do
        if type(name) == 'string' and name ~= '' then result[string.lower(name)] = true end
    end
    return result
end

function M.MakePlayers(playerOptions, hostOwnerID, avoidedByOwnerID)
    local players = {}
    local nextPlayer, playerState, playerKey
    if type(playerOptions.pairs) == 'function' then
        nextPlayer, playerState, playerKey = playerOptions:pairs()
    else
        nextPlayer, playerState, playerKey = pairs(playerOptions)
    end
    for slot, info in nextPlayer, playerState, playerKey do
        local name = info.PlayerName or ''
        table.insert(players, {
            slot = slot,
            name = name,
            lowerName = string.lower(name),
            rating = (info.MEAN or 1500) - 3 * (info.DEV or 500),
            host = info.OwnerID == hostOwnerID,
            ownerID = info.OwnerID,
            avoids = info.Human == true and makeNameSet(avoidedByOwnerID and avoidedByOwnerID[info.OwnerID]) or {},
        })
    end
    table.sort(players, function(a, b) return a.slot < b.slot end)
    return players
end

local function violationPairs(players, hostTeam, countOnly)
    local onHostTeam = {}
    for _, index in pairs(hostTeam) do onHostTeam[index] = true end
    local violations = countOnly and 0 or {}
    for first = 1, table.getn(players) - 1 do
        for second = first + 1, table.getn(players) do
            if onHostTeam[first] == onHostTeam[second] then
                local a = players[first]
                local b = players[second]
                local aAvoidsB = a.avoids[b.lowerName] == true
                local bAvoidsA = b.avoids[a.lowerName] == true
                if aAvoidsB or bAvoidsA then
                    if countOnly then
                        violations = violations + 1
                    else
                        table.insert(violations, {
                            a = a.name,
                            b = b.name,
                            aAvoidsB = aAvoidsB,
                            bAvoidsA = bAvoidsA,
                        })
                    end
                end
            end
        end
    end
    return violations
end

-- Enumerate host-team combinations and retain only the cheapest candidates in
-- each violation count. At 8v8 this examines 6435 combinations and retains at
-- most 8 * limit candidates for expensive TrueSkill scoring.
function M.Shortlist(players, teamSize, limit)
    limit = limit or 50
    local hostIndex
    local total = 0
    for i = 1, table.getn(players) do
        total = total + players[i].rating
        if players[i].host then
            if hostIndex then return nil, 'multiple-hosts' end
            hostIndex = i
        end
    end
    if not hostIndex then return nil, 'host-not-found' end
    if teamSize < 1 or teamSize * 2 ~= table.getn(players) then return nil, 'unequal-two-team-game' end

    local choices = {}
    for i = 1, table.getn(players) do if i ~= hostIndex then table.insert(choices, i) end end
    local selected = { hostIndex }
    local buckets = {}
    local examined = 0

    local function emit()
        local rating = 0
        for i = 1, table.getn(selected) do
            local player = players[selected[i]]
            rating = rating + player.rating
        end
        local violations = violationPairs(players, selected, true)
        insertBounded(buckets, {
            hostTeam = copyArray(selected),
            violations = violations,
            difference = math.abs(rating - (total - rating)),
        }, limit)
        examined = examined + 1
    end

    local function choose(first, remaining)
        if remaining == 0 then emit(); return end
        for i = first, table.getn(choices) - remaining + 1 do
            table.insert(selected, choices[i])
            choose(i + 1, remaining - 1)
            table.remove(selected)
        end
    end
    choose(1, teamSize - 1)
    return buckets, nil, examined
end

function M.ToSetup(players, hostTeam, teamSlots)
    local onHostTeam = {}
    for _, index in pairs(hostTeam) do onHostTeam[index] = true end
    local teamIDs = {}
    for team in pairs(teamSlots) do table.insert(teamIDs, team) end
    table.sort(teamIDs)
    if table.getn(teamIDs) ~= 2 then return nil end

    local members = { {}, {} }
    for i = 1, table.getn(players) do
        table.insert(members[onHostTeam[i] and 1 or 2], players[i])
    end
    local setup = {}
    for side = 1, 2 do
        table.sort(members[side], function(a, b)
            if a.rating ~= b.rating then return a.rating > b.rating end
            return a.slot < b.slot
        end)
        local slots = copyArray(teamSlots[teamIDs[side]])
        table.sort(slots)
        for i = 1, table.getn(members[side]) do
            table.insert(setup, {
                player = members[side][i].slot,
                rating = members[side][i].rating,
                team = teamIDs[side],
                slot = slots[i],
            })
        end
    end
    return setup
end

function M.Select(players, teamSlots, baselineQuality, qualityFunction, limit)
    local teamSize
    local count = 0
    for _, slots in pairs(teamSlots) do
        count = count + 1
        if teamSize and teamSize ~= table.getn(slots) then return nil, 'unequal-team-sizes' end
        teamSize = table.getn(slots)
    end
    if count ~= 2 then return nil, 'requires-two-teams' end
    local buckets, reason, examined = M.Shortlist(players, teamSize, limit)
    if not buckets then return nil, reason end

    local floor = math.max(0, baselineQuality - 5)
    local best
    for violations, bucket in pairs(buckets) do
        for _, candidate in pairs(bucket) do
            local setup = M.ToSetup(players, candidate.hostTeam, teamSlots)
            local quality = qualityFunction(setup)
            if quality >= floor and (not best
                or violations < best.violations
                or (violations == best.violations and quality > best.quality)
                or (violations == best.violations and quality == best.quality and teamBefore(candidate, best)))
            then
                best = {
                    setup = setup, quality = quality, violations = violations,
                    difference = candidate.difference, hostTeam = candidate.hostTeam,
                    examined = examined, floor = floor,
                    violationPairs = violationPairs(players, candidate.hostTeam),
                }
            end
        end
    end
    if not best then return nil, 'no-candidate-above-quality-floor' end
    return best
end

-- FAF's import() exposes globals created in the module environment rather
-- than Lua's returned value. Keep the returned table for standalone tests and
-- export the same API for the game.
MakePlayers = M.MakePlayers
Shortlist = M.Shortlist
ToSetup = M.ToSetup
Select = M.Select

return M

