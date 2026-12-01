-- Repo-local FClobby test bootstrap.
--
-- The engine sets InitFileDir to .fclobby-test/bin. Stock FAF must initialize as
-- though its init still lived in the real FAF bin, so temporarily point it there.
-- Afterwards restore the isolated directory and load the copied FC init; it
-- consequently mounts .fclobby-test/FClobby and never the installed copy.

local TestInitFileDir = InitFileDir
local StockInitFileDir = 'C:/ProgramData/FAForever/bin'

InitFileDir = StockInitFileDir
dofile(StockInitFileDir .. '/init_faf.lua')

InitFileDir = TestInitFileDir
dofile(TestInitFileDir .. '/init_fclobby.lua')

