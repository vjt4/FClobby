-- Repo-local original NuggetsLobby test bootstrap.

local TestInitFileDir = InitFileDir
local StockInitFileDir = 'C:/ProgramData/FAForever/bin'

InitFileDir = StockInitFileDir
dofile(StockInitFileDir .. '/init_faf.lua')

InitFileDir = TestInitFileDir
dofile(TestInitFileDir .. '/init_nuggets.lua')
