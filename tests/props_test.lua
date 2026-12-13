-- tests/props_test.lua -- 1.1.113 Route 23 props (REQUESTS 2516).
-- Run from the repo: luajit tests/props_test.lua
-- Stubs love.graphics/love.timer and a World/Map pair; checks where the
-- cauldron and torch are drawn, that they are drawn once per people pass
-- (including the pixel-scale re-entry), never on another map or under
-- TILT's billboard, and that exactly the 15 base cells turn solid.

local pass, fail = 0, 0
local function check(name, cond)
  if cond then pass = pass + 1 else fail = fail + 1; print("FAIL " .. name) end
end

local t = 100
local draws = {}
love = {
  timer = { getTime = function() return t end },
  graphics = {
    push = function() end, pop = function() end, setColor = function() end,
    newQuad = function(x, y, w, h) return { x = x, y = y, w = w, h = h } end,
    draw = function(img, q, x, y, r, sx) draws[#draws + 1] = { img = img.name, q = q, x = x, y = y, s = sx } end,
  },
}

local loaded = {}
local mod = {
  assets = { image = function(_, p)
    loaded[#loaded + 1] = p
    return { name = p, setFilter = function() end, getDimensions = function() return 448, 336 end }
  end },
}
local f = assert(io.open("props.lua", "rb")); local src = f:read("*a"); f:close()
local reports = {}
local Props = assert(load(src, "props"))()(mod, function(m) reports[#reports + 1] = m end)

local Map = {}; Map.__index = Map
function Map:cellCollision() return 0 end
local route = setmetatable({ id = "ROUTE_23", widthCells = 20, heightCells = 18 }, Map)
local World = {}; World.__index = World
local reentries = 0
function World:drawPeople(s, billboard)
  if not self.pixelDrawing then -- mimic the engine's pixel-scale re-entry
    self.pixelDrawing = true; reentries = reentries + 1
    self:drawPeople(s * 2, billboard)
    self.pixelDrawing = false
  end
end
local world = setmetatable({ map = route, camera = { x = 0, y = 0 }, daytime = "DAY" }, World)

check("enter other map is a no-op", Props.enter(world, "ROUTE_22") == false)
check("enter route", Props.enter(world, "ROUTE_23") == true)

-- collision: exactly the base
local solid = 0
for y = 0, 17 do for x = 0, 19 do
  if route:cellCollision(x, y) == 7 then solid = solid + 1 end
end end
check("15 solid cells", solid == 15)
check("base corner solid", route:cellCollision(1, 8) == 7 and route:cellCollision(5, 10) == 7)
check("lawn above bowl walkable", route:cellCollision(3, 7) == 0)
check("torch cell walkable", route:cellCollision(8, 9) == 0)

-- draw once, at pixel scale, in the right place
draws = {}; t = 100
world:drawPeople(1)
check("two draws per pass", #draws == 2)
check("cauldron at (0,64) scale 2", draws[1] and draws[1].x == 0 and draws[1].y == 128 and draws[1].s == 2)
check("cauldron ignite frame 1", draws[1] and draws[1].q.x == 112 and draws[1].q.y == 0)
check("torch at (128,144) scale 2", draws[2] and draws[2].x == 256 and draws[2].y == 288)
check("day sheets", draws[1] and draws[1].img:find("/day/ceremony.png", 1, true) ~= nil)

-- flame loop after ignition
draws = {}; t = 100 + 0.365 -- step 3 -> frame 4
world:drawPeople(1)
check("loop starts at 4", draws[1] and draws[1].q.x == 0 and draws[1].q.y == 112)
draws = {}; t = 100 + 0.12 * 11 + 0.005 -- step 11 -> 4 + 8%8 = 4
world:drawPeople(1)
check("loop wraps 11 -> 4", draws[1] and draws[1].q.x == 0 and draws[1].q.y == 112)

-- night sheet
draws = {}; world.daytime = "NITE"; world:drawPeople(1)
check("nite sheet", draws[1] and draws[1].img:find("/nite/", 1, true) ~= nil)
world.daytime = "MORN"; draws = {}; world:drawPeople(1)
check("morn sheet", draws[1] and draws[1].img:find("/morn/", 1, true) ~= nil)

-- billboard: nothing
draws = {}; world:drawPeople(1, function() end)
check("no draw under billboard", #draws == 0)

-- other map: nothing, collision of the other map untouched
local other = setmetatable({ id = "ROUTE_22", widthCells = 20, heightCells = 18 }, Map)
world.map = other; draws = {}; world:drawPeople(1)
check("no draw on other map", #draws == 0)
check("other map not solid", other:cellCollision(1, 8) == 0)
world.map = route

-- reload: re-entering does not stack wrappers
Props.enter(world, "ROUTE_23"); Props.enter(world, "ROUTE_23")
draws = {}; world:drawPeople(1)
check("still two draws after re-entry", #draws == 2)
check("still 15 solid", (function()
  local n = 0
  for y = 0, 17 do for x = 0, 19 do if route:cellCollision(x, y) == 7 then n = n + 1 end end end
  return n
end)() == 15)

-- a fresh module instance (mod reload) replaces, not stacks
local Props2 = assert(load(src, "props"))()(mod, function() end)
Props2.enter(world, "ROUTE_23")
draws = {}; world:drawPeople(1)
check("two draws after reload", #draws == 2)
check("no reports", #reports == 0)

print(("props_test: %d PASS %d FAIL"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
