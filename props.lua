-- props.lua -- 1.1.113: League props on ROUTE_23, as TEST placements
-- (REQUESTS 2516; ChatGPT order 127, returns/props-127-placement,
-- placements.json cards "cauldron" option A and "torch" option A).
-- Standing answer from the Orchestrator 2026-12-12: a new prop goes in at
-- site A until the developer picks. Torch option B is NOT placed.
--
-- Art: byte copies of returns/johto-six-landmarks/art/ceremony/<light>/,
-- drawn by ChatGPT for this project. Geometry and timing from that
-- return's frames.json: the cauldron is 112x112, 12 frames in 4 columns
-- (0 unlit, 1-3 ignite, 4-11 flame loop); the torch is 16x24, 4 frames;
-- 120 ms a frame.
--
-- The engine has no prop API (v0.4.10), so the art is drawn by a
-- per-World wrapper on drawPeople, AFTER the people: the player walking
-- the lawn north of the bowl passes behind the flame, and nobody can stand
-- south of the art inside it. The cauldron's base cells are made solid
-- through a per-Map wrapper on cellCollision (src/world/gen2/Map.lua:55).
-- Both wrappers keep the original in an instance field and are
-- re-installed with fresh closures on every entry, so a mod reload never
-- leaves old code live. Nothing is spawned, saved or put in map data.
-- Roads: the cut cells are the return's blockedCells for the cauldron,
-- checked by its path check (2 pairs, none lost).
-- passability: ROUTE_23 1,8 2,8 3,8 4,8 5,8 1,9 2,9 3,9 4,9 5,9 1,10 2,10 3,10 4,10 5,10
-- TODO/CONFIRM: TILT's billboard pass draws people without this layer, so
-- the props are not drawn with TILT on (the base stays solid).

local MAP = "ROUTE_23"
local WIDTH, HEIGHT = 20, 18 -- vanilla Crystal ROUTE_23 cells
local FRAME_MS = 120

local SOLID = {}
for y = 8, 10 do
  for x = 1, 5 do SOLID[y * 64 + x] = true end
end

return function(mod, report)
  local reported = false
  local images = {}
  local function sheet(light, name)
    local key = light .. "/" .. name
    local img = images[key]
    if not img then
      img = mod.assets:image("assets/props/ceremony/" .. key .. ".png")
      img:setFilter("nearest", "nearest")
      images[key] = img
    end
    return img
  end

  local quads = {}
  local function quad(img, key, x, y, w, h)
    local q = quads[key]
    if not q then
      local iw, ih = img:getDimensions()
      q = love.graphics.newQuad(x, y, w, h, iw, ih)
      quads[key] = q
    end
    return q
  end

  local enteredAt = 0
  local function now() return love.timer.getTime() end

  local function light(world)
    local dt = world.daytime
    if dt == "NITE" then return "nite" end
    if dt == "MORN" then return "morn" end
    return "day"
  end

  local function cauldronFrame(ms)
    local step = math.floor(ms / FRAME_MS)
    if step < 3 then return 1 + step end -- ignite 1-3 on arrival
    return 4 + (step - 3) % 8 -- flame 4-11
  end

  local function onRoute(world)
    local m = world and world.map
    return m and m.id == MAP and m.widthCells == WIDTH and m.heightCells == HEIGHT
  end

  local function drawProps(world, s)
    if not onRoute(world) or not world.camera then return end
    local G = love.graphics
    local cam = world.camera
    local lt = light(world)
    local ms = (now() - enteredAt) * 1000
    G.push("all")
    G.setColor(1, 1, 1, 1)
    -- League cauldron, option A: cell (0,4), 7x7 cells.
    local cs = sheet(lt, "ceremony")
    local f = cauldronFrame(ms)
    local cq = quad(cs, lt .. "c" .. f, (f % 4) * 112, math.floor(f / 4) * 112, 112, 112)
    G.draw(cs, cq, math.floor((0 * 16 - cam.x) * s), math.floor((4 * 16 - cam.y) * s), 0, s, s)
    -- Relay torch, option A: cell (8,9), drawn alone (no runner yet).
    local ts = sheet(lt, "ceremony_torch")
    local tf = math.floor(ms / FRAME_MS) % 4
    local tq = quad(ts, lt .. "t" .. tf, tf * 16, 0, 16, 24)
    G.draw(ts, tq, math.floor((8 * 16 - cam.x) * s), math.floor((9 * 16 - cam.y) * s), 0, s, s)
    G.pop()
  end

  local function hookWorld(world)
    local base = rawget(world, "_ipcPropsDrawBase") or world.drawPeople
    world._ipcPropsDrawBase = base
    local depth, drew = 0, false
    world.drawPeople = function(self, s, billboard, ...)
      depth = depth + 1
      if depth == 1 then drew = false end
      local ok, err = pcall(base, self, s, billboard, ...)
      depth = depth - 1
      if not ok then error(err, 0) end
      -- drawPeople re-enters itself once at pixel scale (World.lua:12468);
      -- draw on the innermost pass only.
      if not drew and not billboard then
        drew = true
        local okDraw, drawErr = pcall(drawProps, self, s)
        if not okDraw and not reported then
          reported = true
          if report then report("props draw\n" .. tostring(drawErr)) end
        end
      end
    end
  end

  local function hookMap(map)
    local base = rawget(map, "_ipcPropsCollBase") or map.cellCollision
    map._ipcPropsCollBase = base
    map.cellCollision = function(self, cx, cy)
      if SOLID[cy * 64 + cx] then return 0x07 end -- COLL_WALL
      return base(self, cx, cy)
    end
  end

  local P = {}
  function P.enter(world, mapId)
    if mapId ~= MAP or not world then return false end
    enteredAt = now()
    hookWorld(world)
    if onRoute(world) then hookMap(world.map) end
    return true
  end
  return P
end
