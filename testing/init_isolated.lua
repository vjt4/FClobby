-- Repo-local Nuggets lobby test bootstrap.
--
-- The engine sets InitFileDir to .nuggets-test/bin. Stock FAF must initialize as
-- though its init still lived in the real FAF bin, so temporarily point it there.
-- Afterwards restore the isolated directory and load the copied Nuggets init; it
-- consequently mounts .nuggets-test/nuggets-lobby and never the installed copy.

local TestInitFileDir = InitFileDir
local StockInitFileDir = 'C:/ProgramData/FAForever/bin'

InitFileDir = StockInitFileDir
dofile(StockInitFileDir .. '/init_faf.lua')

InitFileDir = TestInitFileDir
dofile(TestInitFileDir .. '/init_nuggets.lua')

