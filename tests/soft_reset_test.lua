-- Regression tests for Indigo Plateau Conference soft-reset & tournament state:
--   1. Control + soft-reset clearing ourBattle (1.1.104, ChatGPT finding 4):
--      proves World.startBattle succeeds without throwing on a valid venue,
--      heals + passes chosen party to the engine spy, and leaves subsequent
--      battles untouched after save.loading / save.created.
--   2. Duplicate armed challenger across soft-reset + Continue (ChatGPT finding 2):
--      Game2:softReset drops the World while reusing game.data.gen2Maps;
--      re-entering COLOSSEUM after Continue must remove the old runtime
--      objects (and any armed trainer struct), preserve saved party loan
--      markers, spawn exactly one unarmed challenger, and advance from the
--      saved round on victory.
--   3. Title & winning-party preservation before send-off (ChatGPT findings 1 & 3):
--      winning Round 4 records conferenceWins on the actual winning party
--      immediately, so boxing a winner / withdrawing a replacement or visiting
--      another venue's host before the send-off neither transfers nor erases
--      the completed title.
--
-- Run from the engine checkout:
--   luajit ../Indigo-Plateau-Conference/tests/soft_reset_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
love = love or require("tests.love_stub")
local GameVersion = require("src.core.GameVersion")
GameVersion.current = "crystal"
require("src.core.Version").engine = "0.4.9"
local Sdk = require("tests.modkit.sdk")
local Runtime = require("src.mods.Runtime")

local IPC = ((arg and arg[1]) or "../Indigo-Plateau-Conference"):gsub("\\", "/")
local ROOT = IPC:match("^(.*)/[^/]+$")

local pass, fail = 0, 0
local function check(ok, what)
  if ok then pass = pass + 1 else fail = fail + 1; print("FAIL " .. what) end
end

local CACHE = (os.getenv("APPDATA") or ""):gsub("\\", "/") .. "/pokemon-love2d/crystal/data/generated/"
local function crystalData()
  local data = {}
  for _, n in ipairs({ "pokemon", "moves", "trainers", "items", "maps", "events", "sprites",
                       "icons", "palettes", "pokedex", "text", "constants", "encounters",
                       "type_chart", "tilesets", "scripts", "marts", "landmarks", "audio" }) do
    local f = loadfile(CACHE .. n .. ".lua")
    if f then data[n] = f() end
  end
  data.gen2Maps = data.gen2Maps or data.maps
  data.gen2Trainers = data.gen2Trainers or data.trainers
  data.gen2Text = data.gen2Text or data.text
  data.gen2Sprites = data.gen2Sprites or data.sprites
  return data
end

-- Replace the engine original IPC stashes BEFORE load, so IPC's wrapper forwards to our spy.
local World = require("src.world.gen2.World")
local engineOriginal = World._ipcOriginals and World._ipcOriginals.startBattle or World.startBattle
local spyCalls = {}
World._ipcOriginals = { startBattle = function(self, opts, onDone)
  spyCalls[#spyCalls + 1] = { self = self, opts = opts, onDone = onDone }
  return "engine"
end }

local run
for _ = 1, 4 do   -- Windows FsIo.isDir flake (memory: harness-mod-absent-flake)
  run = Sdk.loadMods({ "Indigo-Plateau-Conference" }, { generation = 2, root = ROOT, data = crystalData() })
  local m = run.mods.indigo_conference
  if m and m.state == "loaded" then break end
  if #(run.errors or {}) > 0 then break end
  run.release()
end
local m = run.mods.indigo_conference
check(m and m.state == "loaded", "IPC loaded (" .. tostring(m and m.state) .. ")")

local function cloneTable(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do out[cloneTable(k)] = cloneTable(v) end
  return out
end

-- Minimal Gen 2 World stub sharing game.data.gen2Maps the way engine World:load does.
local function makeWorld(game, mapId, healed)
  local maps = game.data.gen2Maps
  maps.COLOSSEUM = maps.COLOSSEUM or { width = 5, height = 4, objects = {} }
  maps.COLOSSEUM.objects = maps.COLOSSEUM.objects or {}
  maps.POKECENTER_2F = maps.POKECENTER_2F or { width = 8, height = 4, objects = {} }
  maps.POKECENTER_2F.objects = maps.POKECENTER_2F.objects or {}

  local def = maps[mapId] or { width = 5, height = 4, objects = {} }
  local world = {
    game = game,
    maps = maps,
    npcs = {},
    npcPool = {},
    mapScenes = {},
    scriptVars = {},
    player = { cellX = 4, cellY = 6, facing = "up" },
    queuedScripts = {},
    healParty = function() if healed then healed[1] = true end end,
  }
  world.map = {
    id = mapId,
    width = def.width or 5,
    height = def.height or 4,
    def = def,
    isWalkableCell = function(_, x, y)
      return x >= 1 and y >= 1 and x <= 8 and y <= 6
    end,
    warpAtCell = function(_, x, y)
      if mapId == "COLOSSEUM" and (x == 4 or x == 5) and y == 7 then return { destMap = "POKECENTER_2F" } end
      if mapId == "POKECENTER_2F" and x == 9 and y == 0 then return { destMap = "COLOSSEUM" } end
      return nil
    end,
  }
  function world:npcAt(cx, cy)
    for _, o in ipairs((self.maps[self.map.id] or {}).objects or {}) do
      if o.x == cx and o.y == cy then return o end
    end
    return nil
  end
  function world:addRuntimeObject(targetMapId, objDef, owner)
    local mdef = self.maps[targetMapId]
    if not mdef then return nil, "unknown map" end
    mdef.objects = mdef.objects or {}
    local idx = 0
    for _, obj in ipairs(mdef.objects) do
      if (obj.index or 0) > idx then idx = obj.index end
    end
    objDef.index = idx + 1
    objDef.runtime = true
    objDef.owner = owner
    mdef.objects[#mdef.objects + 1] = objDef
    return targetMapId .. "_obj_" .. tostring(objDef.index)
  end
  function world:removeRuntimeObject(npcId, owner)
    for mId, mdef in pairs(self.maps) do
      for i, obj in ipairs(mdef.objects or {}) do
        if obj.runtime and (mId .. "_obj_" .. tostring(obj.index)) == npcId then
          if owner ~= nil and obj.owner ~= owner then return nil, "wrong owner" end
          table.remove(mdef.objects, i)
          return true
        end
      end
    end
    return nil, "no such runtime object"
  end
  function world:enqueueApiScript(rows, opts)
    self.queuedScripts[#self.queuedScripts + 1] = rows
    if opts and opts.onDone then opts.onDone() end
    return true
  end
  return world
end

local function countObjectsNamed(maps, mapId, name)
  local n, last = 0, nil
  for _, obj in ipairs((maps[mapId] and maps[mapId].objects) or {}) do
    if obj.name == name then n = n + 1; last = obj end
  end
  return n, last
end

if m and m.state == "loaded" then
  local game = {
    data = run.data,
    save = {
      player = { name = "GOLD", badges = { ZEPHYR = true, HIVE = true, PLAIN = true,
        FOG = true, STORM = true, MINERAL = true, GLACIER = true, RISING = true } },
      party = {
        { species = "TYPHLOSION", level = 45, hp = 1 },
        { species = "AMPHAROS", level = 44, hp = 1, tjLoan = true },
        { species = "HERACROSS", level = 44, hp = 1 },
        { species = "LAPRAS", level = 45, hp = 1 },
      },
      boxes = { [1] = { { species = "SENTRET", level = 5, hp = 20 } } },
    },
    stack = { pop = function() end },
  }
  run.loader.game = game

  -- 1. Valid armed control (Blackthorn R1 has 6-mon cap, so startBattle reaches
  --    begin(eligible) directly without crashing on missing venue).
  run.loader.modSave.indigo_conference = {
    lastCentre = "BLACKTHORN_POKECENTER_1F",
    runVenue = "BLACKTHORN_POKECENTER_1F",
    round = 1,
  }
  local healed1 = {}
  game.world = makeWorld(game, "COLOSSEUM", healed1)
  Runtime.emit("world.trainer_engaged", { npc = { def = { name = "IPC_FOE" } } })

  local opts1 = { trainer = { name = "X" } }
  spyCalls = {}
  local okCtrl, resCtrl = pcall(World.startBattle, game.world, opts1, function() end)
  check(okCtrl and resCtrl == "engine",
    "control: World.startBattle succeeds without error (" .. tostring(resCtrl) .. ")")
  check(healed1[1] == true, "control: tournament wrapper healed party")
  check(#spyCalls == 1 and type(spyCalls[1].opts.party) == "table" and #spyCalls[1].opts.party == 4,
    "control: engine spy received the 4-mon eligible party")

  -- After save.loading, subsequent non-Conference battle reaches engine untouched.
  Runtime.emit("save.loading", { raw = game.save })
  local healed2 = {}
  game.world = makeWorld(game, "ROUTE_34", healed2)
  local opts2 = { trainer = { name = "Camper" } }
  spyCalls = {}
  local ok2, res2 = pcall(World.startBattle, game.world, opts2, function() end)
  check(ok2 and res2 == "engine", "after save.loading: startBattle succeeds (" .. tostring(res2) .. ")")
  check(#spyCalls == 1 and spyCalls[1].opts == opts2 and opts2.party == nil,
    "after save.loading: opts.party untouched")
  check(not healed2[1], "after save.loading: no tournament heal")
  check(opts2.trainer.name == "Camper", "after save.loading: trainer name untouched")

  -- Same for save.created (New Game).
  Runtime.emit("world.trainer_engaged", { npc = { def = { name = "IPC_FOE" } } })
  Runtime.emit("save.created", { save = game.save })
  local healed3 = {}
  game.world = makeWorld(game, "ROUTE_29", healed3)
  local opts3 = { trainer = { name = "Youngster" } }
  spyCalls = {}
  local ok3 = pcall(World.startBattle, game.world, opts3, function() end)
  check(ok3 and #spyCalls == 1 and opts3.party == nil and not healed3[1],
    "after save.created: next battle untouched")

  -- 2. Arena challenger soft-reset + Continue on shared game.data.gen2Maps.
  run.loader.modSave.indigo_conference = {
    lastCentre = "BLACKTHORN_POKECENTER_1F",
    runVenue = "BLACKTHORN_POKECENTER_1F",
    round = 2,
  }
  game.world = makeWorld(game, "COLOSSEUM", {})
  Runtime.emit("map.entered", { mapId = "COLOSSEUM", map = game.world.map })
  local foeCountBefore, foeBefore = countObjectsNamed(game.data.gen2Maps, "COLOSSEUM", "IPC_FOE")
  local _, mcBefore = countObjectsNamed(game.data.gen2Maps, "COLOSSEUM", "IPC_MC")
  check(foeCountBefore == 1 and foeBefore and foeBefore.trainer == nil,
    "arena setup: one unarmed IPC_FOE spawned")
  check(mcBefore ~= nil, "arena setup: IPC_MC spawned")

  -- Checkpoint the saved state BEFORE the announcer arms & starts the fight.
  local savedModBucket = cloneTable(run.loader.modSave.indigo_conference)
  local savedParty = cloneTable(game.save.party)

  -- Announcer arms IPC_FOE, player engages and starts battle, then soft-resets!
  if mcBefore then
    Runtime.emit("world.interacted", { mapId = "COLOSSEUM", kind = "none", x = mcBefore.x, y = mcBefore.y })
  end
  check(foeBefore and foeBefore.trainer ~= nil, "arena setup: announcer armed IPC_FOE")
  Runtime.emit("world.trainer_engaged", { npc = { def = foeBefore } })
  Runtime.call("trainer.party", function() return {} end, foeBefore.class or "CHAMPION", 1, {})

  -- Simulate Game2:softReset() -> discardWorld -> Game2:continueGame(saved).
  game.world = nil
  game.save.party = cloneTable(savedParty)
  run.loader.modSave.indigo_conference = cloneTable(savedModBucket)
  Runtime.emit("save.loading", { raw = game.save })

  -- Re-enter COLOSSEUM on a brand-new World that reuses game.data.gen2Maps.
  game.world = makeWorld(game, "COLOSSEUM", {})
  Runtime.emit("map.entered", { mapId = "COLOSSEUM", map = game.world.map })
  local foeCountAfter, foeAfter = countObjectsNamed(game.data.gen2Maps, "COLOSSEUM", "IPC_FOE")
  local mcCountAfter, mcAfter = countObjectsNamed(game.data.gen2Maps, "COLOSSEUM", "IPC_MC")
  check(foeCountAfter == 1, "after soft-reset Continue: exactly 1 IPC_FOE in COLOSSEUM (got " .. foeCountAfter .. ")")
  check(mcCountAfter == 1, "after soft-reset Continue: exactly 1 IPC_MC in COLOSSEUM (got " .. mcCountAfter .. ")")
  check(foeAfter and foeAfter.trainer == nil,
    "after soft-reset Continue: IPC_FOE is unarmed until announcer calls the round")
  check(game.save.party[2] and game.save.party[2].tjLoan == true,
    "after soft-reset Continue: saved party loan marker preserved")

  -- Arm Round 2 again and win it: round must advance from saved 2 -> 3.
  if mcAfter then
    Runtime.emit("world.interacted", { mapId = "COLOSSEUM", kind = "none", x = mcAfter.x, y = mcAfter.y })
  end
  check(foeAfter and foeAfter.trainer ~= nil, "after soft-reset Continue: announcer arms the sole IPC_FOE")
  Runtime.emit("world.trainer_engaged", { npc = { def = foeAfter } })
  run.loader.modSave.indigo_conference.pending = true
  Runtime.emit("battle.ended", { result = "win" })
  check(run.loader.modSave.indigo_conference.round == 3,
    "after soft-reset Continue: winning Round 2 advances round to 3 (got "
      .. tostring(run.loader.modSave.indigo_conference.round) .. ")")

  -- 3. Findings 1 & 3: Winning Round 4 credits winning party immediately;
  --    boxing a winner / swapping in a replacement or speaking to another
  --    venue's host before Violet's send-off neither transfers nor erases it.
  run.loader.modSave.indigo_conference = {
    lastCentre = "VIOLET_POKECENTER_1F",
    runVenue = "VIOLET_POKECENTER_1F",
    round = 4,
    pending = true,
  }
  for _, mon in ipairs(game.save.party) do mon.conferenceWins = nil end
  game.save.boxes[1][1].conferenceWins = nil
  Runtime.emit("battle.ended", { result = "win" })
  check(run.loader.modSave.indigo_conference.round == 5, "round 4 win sets round = 5")

  -- Box party[1] (winner) and withdraw boxes[1][1] (replacement) BEFORE talking to any host.
  local boxedWinner = game.save.party[1]
  local replacement = game.save.boxes[1][1]
  game.save.boxes[1][1] = boxedWinner
  game.save.party[1] = replacement

  check(boxedWinner.conferenceWins and boxedWinner.conferenceWins.VIOLET_POKECENTER_1F == 1,
    "finding 3: boxed winning mon keeps its VIOLET_POKECENTER_1F conferenceWins")
  check(replacement.conferenceWins == nil,
    "finding 3: replacement withdrawn after final gets no unearned conferenceWins")

  -- Walk to Goldenrod Pokecenter and talk to Goldenrod's host BEFORE Violet's send-off.
  game.world = makeWorld(game, "GOLDENROD_POKECENTER_1F", {})
  Runtime.emit("map.entered", { mapId = "GOLDENROD_POKECENTER_1F", map = game.world.map })
  game.world = makeWorld(game, "POKECENTER_2F", {})
  Runtime.emit("map.entered", { mapId = "POKECENTER_2F", map = game.world.map })
  local _, hostObj = countObjectsNamed(game.data.gen2Maps, "POKECENTER_2F", "IPC_HOST")
  check(hostObj ~= nil, "Goldenrod 2F host spawned")
  if hostObj then
    game.world.queuedScripts = {}
    Runtime.emit("world.interacted", { mapId = "POKECENTER_2F", kind = "none", x = hostObj.x, y = hostObj.y })
    local hostText = ""
    for _, rows in ipairs(game.world.queuedScripts) do
      for _, row in ipairs(rows) do
        if row[1] == "text" then hostText = hostText .. "\n" .. tostring(row[2]) end
      end
    end
    check(not hostText:find("forfeit", 1, true),
      "finding 1: completed Violet cup is not called forfeit at Goldenrod")
  end
  check(boxedWinner.conferenceWins and boxedWinner.conferenceWins.VIOLET_POKECENTER_1F == 1,
    "finding 1: Violet title remains recorded after visiting Goldenrod host")
  check(replacement.conferenceWins == nil,
    "finding 1/3: replacement still has no unearned win after host interaction")

  -- 4. REQUESTS 2359 (contract champion-wins-ipc): beating WALLACE in a
  --    Conference round adds 1 to mon.championWins.HOENN on every party mon;
  --    a loss and a non-Champion win write nothing; the field survives the
  --    engine's save round trip. Fails on 1.1.107 (no championWins writer).
  local Serial = require("src.core.SaveSerializer")
  for _, mon in ipairs(game.save.party) do mon.championWins = nil end
  local function stageRound2(draw)
    run.loader.modSave.indigo_conference = {
      lastCentre = "BLACKTHORN_POKECENTER_1F",
      runVenue = "BLACKTHORN_POKECENTER_1F",
      round = 2,
      draw = draw,   -- legacy draw: Cups.draw keeps these four keys in order
    }
    game.data.gen2Maps.COLOSSEUM.objects = {}
    game.world = makeWorld(game, "COLOSSEUM", {})
    Runtime.emit("map.entered", { mapId = "COLOSSEUM", map = game.world.map })
    local _, mc = countObjectsNamed(game.data.gen2Maps, "COLOSSEUM", "IPC_MC")
    local _, foe = countObjectsNamed(game.data.gen2Maps, "COLOSSEUM", "IPC_FOE")
    if mc then
      Runtime.emit("world.interacted", { mapId = "COLOSSEUM", kind = "none", x = mc.x, y = mc.y })
    end
    if foe then Runtime.emit("world.trainer_engaged", { npc = { def = foe } }) end
    run.loader.modSave.indigo_conference.pending = true
    return foe
  end

  -- A loss to WALLACE writes nothing.
  local foeW = stageRound2("BROCK,WALLACE,MISTY,LANCE")
  check(foeW ~= nil, "2359: WALLACE spawned for round 2")
  Runtime.emit("battle.ended", { result = "lose" })
  check(game.save.party[1].championWins == nil, "2359: a loss to WALLACE writes no championWins")

  -- A win over a non-Champion (BROCK in round 2) writes nothing.
  stageRound2("MISTY,BROCK,WALLACE,LANCE")
  Runtime.emit("battle.ended", { result = "win" })
  check(game.save.party[1].championWins == nil, "2359: beating BROCK writes no championWins")

  -- A win over WALLACE credits every party mon with HOENN = 1.
  stageRound2("BROCK,WALLACE,MISTY,LANCE")
  Runtime.emit("battle.ended", { result = "win" })
  local all = true
  for _, mon in ipairs(game.save.party) do
    if not (type(mon.championWins) == "table" and mon.championWins.HOENN == 1) then all = false end
  end
  check(all, "2359: beating WALLACE writes championWins.HOENN = 1 on every party mon")

  -- A second WALLACE win adds, never resets.
  stageRound2("BROCK,WALLACE,MISTY,LANCE")
  Runtime.emit("battle.ended", { result = "win" })
  check((game.save.party[1].championWins or {}).HOENN == 2, "2359: a second WALLACE win adds (HOENN = 2)")

  -- Save-and-reload round trip through the engine serializer.
  local back = Serial.decode(Serial.encode(game.save))
  check(back and back.party and back.party[3].championWins
    and back.party[3].championWins.HOENN == 2, "2359: championWins survives the save round trip")
end

run.release()
World._ipcOriginals = { startBattle = engineOriginal }
print(("%d PASS, %d FAIL"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
