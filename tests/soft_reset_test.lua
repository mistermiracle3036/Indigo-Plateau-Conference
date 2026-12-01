-- Regression test for 1.1.104: a soft reset must not carry
-- IPC's "this battle is ours" flag into the next battle.
-- Run from the engine checkout:
--   luajit ../Indigo-Plateau-Conference/tests/soft_reset_test.lua
-- Engine fact (v0.4.8, src/core/Game2.lua softReset): A+B+START+SELECT drops
-- the world with no battle.ended and no mod reload; CONTINUE then emits
-- save.loading. So: arm IPC's flag via world.trainer_engaged, then show
--   (control) a battle started before any reload still goes through the
--             tournament wrapper -- proves the flag is armed and the test
--             can fail;
--   (fix)     after save.loading, the next battle reaches the engine's
--             startBattle untouched (same opts.party, no heal).
package.path = "./?.lua;./?/init.lua;" .. package.path
love = love or require("tests.love_stub")
local GameVersion = require("src.core.GameVersion")
GameVersion.current = "crystal"
require("src.core.Version").engine = "0.3.51"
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
  return data
end

-- The engine original IPC stashes is replaced by a spy BEFORE load, so the
-- wrapper IPC installs forwards to it.
local World = require("src.world.gen2.World")
local engineOriginal = World._ipcOriginals and World._ipcOriginals.startBattle or World.startBattle
local spyCalls = {}
World._ipcOriginals = { startBattle = function(self, opts, onDone)
  spyCalls[#spyCalls + 1] = { self = self, opts = opts }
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

local function fakeWorld(healed)
  local mons = { { species = 1, hp = 1 }, { species = 2, hp = 1 }, { species = 3, hp = 1 },
                 { species = 4, hp = 1 } }
  local game = { save = { party = mons }, stack = { pop = function() end } }
  return { game = game, healParty = function() healed[1] = true end }, mons
end

if m and m.state == "loaded" then
  -- arm: the player engages IPC's challenger
  Runtime.emit("world.trainer_engaged", { npc = { def = { name = "IPC_FOE" } } })

  -- control: no reload yet, so the wrapper must claim this battle
  local healed = {}
  local self1 = fakeWorld(healed)
  local opts1 = { trainer = { name = "X" } }
  spyCalls = {}
  pcall(World.startBattle, self1, opts1, function() end)
  check(#spyCalls == 0 or spyCalls[1].opts.party ~= nil or healed[1],
    "control: armed flag is claimed by the tournament wrapper (test can fail)")

  -- soft reset, then CONTINUE: the engine emits save.loading
  Runtime.emit("save.loading", { raw = {} })

  healed = {}
  local self2 = fakeWorld(healed)
  local opts2 = { trainer = { name = "Camper" } }
  spyCalls = {}
  local ok, res = pcall(World.startBattle, self2, opts2, function() end)
  check(ok, "after save.loading: startBattle does not error (" .. tostring(res) .. ")")
  check(#spyCalls == 1, "after save.loading: engine startBattle reached once (" .. #spyCalls .. ")")
  check(spyCalls[1] and spyCalls[1].opts == opts2 and opts2.party == nil,
    "after save.loading: opts.party untouched")
  check(not healed[1], "after save.loading: no tournament heal")
  check(opts2.trainer.name == "Camper", "after save.loading: trainer name untouched")

  -- same for a new game
  Runtime.emit("world.trainer_engaged", { npc = { def = { name = "IPC_FOE" } } })
  Runtime.emit("save.created", { save = {} })
  healed = {}
  local self3 = fakeWorld(healed)
  local opts3 = { trainer = { name = "Youngster" } }
  spyCalls = {}
  pcall(World.startBattle, self3, opts3, function() end)
  check(#spyCalls == 1 and opts3.party == nil and not healed[1],
    "after save.created: next battle untouched")
end

run.release()
World._ipcOriginals = { startBattle = engineOriginal }
print(("%d PASS, %d FAIL"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
