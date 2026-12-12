Compatible with Nuggets Lobby minigames

# FClobby

Additions to the Forged Alliance Forever game lobby (the screen when you host or join a game), running on top of FAF's own lobby. Players on the normal lobby need nothing and notice nothing: the changes only affect what your lobby shows, and the game itself is identical for everyone.

Development status: the current code includes an incomplete backend for preferring teammates in Optimal Balance (Mirrored). It is not a finished or user-facing feature yet.

- **Lobby options of inactive mods are hidden.** FAF lists the options of every installed mod; this shows only those of the sim mods the host enabled and your own UI mods.
- **Fight Club Features** provides shared lobby preferences for hosts and clients running FClobby:
  - Open it with the **FClobby** button or by clicking the Fight Club artwork.
  - Choose and save a preferred color. Fight Club preferences take priority over native lobby color selections and are enforced again when the host launches the game.
  - Choose a preferred mirrored slot pair for the current lobby. Slot choices are never saved between games. Reservations are first come, first served and only affect **Optimal balance mirrored (Revealed)**; they never move players around while the lobby is open.
  - Preferred slots preserve the matchups produced by FAF's optimal mirrored balance. A matched pair moves together, so when both matched players requested different pairs, the earlier reservation takes priority.
  - Select and share which factions are included in your personal Random pool. When your native lobby faction is Random, the host resolves it from that pool at launch. The faction pool and preferred color are saved for later lobbies.
  - An always-visible, dynamically sized status panel lists every Fight Club player, their preferred-color swatch, reserved mirrored slot pair and Random faction initials (`U`, `C`, `A`, `S`).
  - A Fight Club client joining a normal host has all Fight Club controls hidden. Normal clients can join a Fight Club host and continue using the stock lobby.
- **Minigames window** (button left of Settings), standalone, no mod needed:
  - **Liar's Dice** for 2 to 8 players at tables anyone here can host, join or watch. The rules are the Traditional and Basic modes of Liar's Bar: stars (ones) are wild, Spot on, lives or dice, turn timer, and bots.
  - **Challenges:** Chess and Battleship against a player you pick.
  - **Solo games:** Snake, Sudoku, Minesweeper, Dragonsweeper, Lag Clicker, Battleship against the bot.

## Download

**[FCLobby.zip](https://github.com/vjt4/FClobby/releases/latest/download/FCLobby.zip)**: the latest release, ready to install with `FClobby.exe` included (see [Releases](https://github.com/vjt4/FClobby/releases)). `FClobby.exe` is built from [`FClobby/source`](FClobby/source); each release lists its SHA-256.

## How it works

FAF's files are never modified, so the client's file check still passes and nothing is overwritten by updates.

1. The client starts `FClobby.exe` instead of the game (the client's launch wrapper / executable decorator setting).
2. The wrapper finds the client's `/init <file>` argument and writes `bin\init_fclobby_launch.lua`. That file runs the client's init file first, then `init_fclobby.lua`. The wrapper then starts the game with it; every other argument is passed through unchanged.
3. `init_fclobby.lua` adds `FClobby\hook` to the engine's hook folders, the same mechanism mods use for their `hook/` folders, and mounts `FClobby\games` at `/fclobby`.
4. When the engine loads `/lua/ui/lobby/lobby.lua`, it appends `hook/lua/ui/lobby/lobby.lua` to it in memory.

Every entry point is guarded and falls back to FAF's normal behaviour on error. The lobby is not part of the simulation, so these changes cannot desync a game.

Lobby players find each other with the original Nuggets Lobby protocol: `NuggetsLobbyHello`, `NuggetsMinigames` and `NuggetsLiarsDice`. A player on the normal lobby drops the hello and logs at most two "Unknown message type" warnings per player who runs this lobby. Fight Club preferences and status updates only go to players who advertise FClobby's Fight Club protocol. The host is authoritative for Fight Club color resolution and mirrored-slot reservations.

## Building FClobby.exe

The wrapper is in [`FClobby/source`](FClobby/source) (Go, standard library only). With Go installed:

```
cd FClobby\source
set GOOS=windows& go build -trimpath -ldflags "-s -w -H=windowsgui" -o ..\FClobby.exe .
```

`go test ./...` runs the tests for the argument handling.

## Installing

Download the zip above, then (details in [`FClobby/README.txt`](FClobby/README.txt)):

1. Copy `init_fclobby.lua` into `C:\ProgramData\FAForever\bin\`.
2. Copy the `FClobby` folder (with `FClobby.exe`) into `C:\ProgramData\FAForever\`.
3. Tell the client to start the game through the wrapper:
   - Rust client: `"launchWrapper": "C:\\ProgramData\\FAForever\\FClobby\\FClobby.exe"` in `%APPDATA%\FAForever\FAForever Client\config\settings.json`.
   - Java client: executable decorator `"C:\ProgramData\FAForever\FClobby\FClobby.exe" %s`.

![Java FAF client executable decorator configured for Fclobby](docs/fclobby-executable-decorator.png)

To undo, clear that setting again.

## Layout

```
init_fclobby.lua                 goes into FAForever\bin
FClobby/
  README.txt                     install and usage
  source/                        FClobby.exe (Go)
  hook/lua/ui/lobby/lobby.lua    appended to FAF's lobby.lua
  hook/lua/ui/dialogs/mapselect.lua
  games/
    hub.lua                      the Minigames window
    selectiverandom.lua          Fight Club preference window
    fightclubstatus.lua          shared Fight Club status panel
    ui.lua                       shared look of the windows; art/ has the icons
    liarsdice/                   rules, bots, tables and networking, the table window, art
    snake.lua, sudoku.lua, window.lua
    minigames.lua                runs the bundled games below
    minigames/                   copy of the Minigames mod's games (see its CREDITS.txt)
```
