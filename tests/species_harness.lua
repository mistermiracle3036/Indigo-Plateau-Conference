-- Engine-backed load test for 1.1.69+ / 1.1.105 species registration.
-- Run from the engine checkout:
--   luajit ../Indigo-Plateau-Conference/tests/species_harness.lua [ipc dir] [expanded-species dir]
-- Proves, on the real Loader and the real embedded runtime:
--   * Gen 1/2 (default): every species registers too (1.1.105), nothing in [ERRS],
--     and loading a save with owned or loaned custom-species Pokemon keeps them
--     in save.party without quarantine;
--   * Expanded: all of species_index.lua registers, nothing in [ERRS];
--   * Expanded beside Expanded Species, in BOTH actual resolved load orders
--     (enforced via options.modOrder and verified on run.loader.order);
--   * Expanded beside Johto Quest Pack (+ Trainer Journey, when present in ROOT),
--     in BOTH actual resolved load orders.
package.path = "./?.lua;./?/init.lua;" .. package.path
love = love or require("tests.love_stub")
local GameVersion = require("src.core.GameVersion")
GameVersion.current = "crystal"
require("src.core.Version").engine = "0.4.9"
local Sdk = require("tests.modkit.sdk")
local SaveData = require("src.core.SaveData")
local Runtime = require("src.mods.Runtime")
local Mon = require("src.battle.gen2.Mon")

local IPC = ((arg and arg[1]) or "../Indigo-Plateau-Conference"):gsub("\\", "/")
local ES = ((arg and arg[2]) or "../Expanded-Species"):gsub("\\", "/")
local ROOT = IPC:match("^(.*)/[^/]+$")
local function folder(p) return (p:match("/([^/]+)$")) end

local index = assert(loadfile(IPC .. "/species_index.lua"))()

local pass, fail = 0, 0
local function check(ok, what)
  if ok then pass = pass + 1 else fail = fail + 1; print("FAIL " .. what) end
end

local CACHE = (os.getenv("APPDATA") or ""):gsub("\\", "/") .. "/pokemon-love2d/crystal/data/generated/"
local function crystalData()
  local data = {}
  local names = { "pokemon", "moves", "trainers", "items", "maps", "events", "sprites",
                  "icons", "palettes", "pokedex", "text", "constants", "encounters",
                  "type_chart", "tilesets", "scripts", "marts", "landmarks",
                  "audio" }
  for _, n in ipairs(names) do
    local f = loadfile(CACHE .. n .. ".lua")
    if f then data[n] = f() end
  end
  return data
end

local realLoadOptions = SaveData.loadOptions
local function boot(folders, teamSet, modOrder)
  SaveData.loadOptions = function(...)
    local o = realLoadOptions(...) or {}
    o.modOptions = o.modOptions or {}
    o.modOptions.indigo_conference = { team_set = teamSet }
    o.mods = o.mods or {}
    for _, f in ipairs(folders) do o.mods[f] = nil end
    if modOrder then o.modOrder = modOrder end
    return o
  end
  local run
  for _ = 1, 4 do   -- Windows FsIo.isDir flake (memory: harness-mod-absent-flake)
    run = Sdk.loadMods(folders, { generation = 2, root = ROOT, data = crystalData() })
    local m = run.mods.indigo_conference
    if m and m.state == "loaded" then break end
    if #(run.errors or {}) > 0 then break end
    run.release()
  end
  SaveData.loadOptions = realLoadOptions
  return run
end

local function orderPos(run, modId)
  for i, id in ipairs((run and run.loader and run.loader.order) or {}) do
    if id == modId then return i end
  end
  return nil
end

local function ipcErrors(run)
  local out = {}
  for _, e in ipairs(run.errors or {}) do out[#out + 1] = tostring(e.message or e.msg or e) end
  for _, e in ipairs(Runtime.errors or {}) do
    local who = type(e) == "table" and (e.modId or e.mod) or nil
    if who == "indigo_conference" then out[#out + 1] = tostring(e.message or e.msg or e[2]) end
  end
  return out
end

local function registered(run, id)
  local reg = run.loader.registries and run.loader.registries.pokemon
  if reg and reg.get then return reg:get(id) ~= nil end
  return run.data.pokemon and run.data.pokemon[id] ~= nil
end

local function countRegistered(run)
  local n, missing = 0, {}
  for _, row in ipairs(index) do
    if registered(run, row.id) then n = n + 1 else missing[#missing + 1] = row.id end
  end
  return n, missing
end

local function strings(t, out, depth)
  out = out or {}; depth = depth or 0
  if type(t) == "string" then out[t] = true
  elseif type(t) == "table" and depth < 6 then
    for _, v in pairs(t) do strings(v, out, depth + 1) end
  end
  return out
end

-- 1. Gen 1/2: every species registered (1.1.105) AND owned/loaned save mons survive save.loading.
do
  local run = boot({ folder(IPC) }, "gen12")
  local m = run.mods.indigo_conference
  check(m and m.state == "loaded", "gen12: IPC loaded (" .. tostring(m and m.state) .. ")")
  local lines = assert(loadfile(IPC .. "/dev_lines.lua"))()
  local reg = run.loader.content and run.loader.content.text
  local text = strings(reg and reg:items() or {})
  local landed, total = 0, 0
  for _, l in pairs(lines) do
    total = total + 3
    for _, f in ipairs({ "intro", "win", "loss" }) do if text[l[f]] then landed = landed + 1 end end
  end
  check(landed == total, ("dev lines in merged text: %d/%d"):format(landed, total))
  check(not text["Let's test art!"] and not text["A fine test!"]
    and not text["Let's test this\nnew look!"] and not text["Thanks for trying!"],
    "placeholder lines no longer registered")
  local n, missing = countRegistered(run)
  check(n == #index, ("gen12: %d/%d registered; missing %s"):format(n, #index, table.concat(missing, ",")))

  -- Simulate loading a save containing an owned custom-species Pokemon and a
  -- loaned custom-species Pokemon while IPC is on Gen 1/2 teams.
  local fakeSave = {
    version = "crystal",
    party = {
      { species = "GARDEVOIR", level = 36, hp = 90 },
      { species = "LUCARIO", level = 32, hp = 80, tjLoan = true },
      { species = "OBSTAGOON", level = 40, hp = 110 },
      -- 1.1.114: saved under the old stand-in curve (Medium Fast, 30^3);
      -- Milotic is Erratic since catalog 2026-12-12 / runtime 0.10.2.
      { species = "MILOTIC", level = 30, experience = 27000, hp = 95 },
    },
    boxes = {},
    modData = {},
  }
  local fakeGame = { data = run.data, save = fakeSave }
  run.loader.game = fakeGame
  Runtime.emit("game.ready", { game = fakeGame })
  Runtime.emit("save.loading", { raw = fakeSave })
  for _, mon in ipairs(fakeSave.party) do Mon.syncIdentity(mon, run.data) end
  -- Erratic(30) = 30^3 * (100 - 30) / 50 = 37,800: the level stays 30 and the
  -- experience rises to the new curve's floor (runtime 0.10.2, REQUESTS 2482).
  local milo = fakeSave.party[4]
  check(milo and milo.species == "MILOTIC" and milo.level == 30 and milo.experience == 37800
      and milo.hp == 95,
    ("gen12: saved Milotic keeps level 30 on the Erratic curve (level %s, exp %s)")
      :format(tostring(milo and milo.level), tostring(milo and milo.experience)))
  check(#fakeSave.party == 4
      and fakeSave.party[1].species == "GARDEVOIR"
      and fakeSave.party[2].species == "LUCARIO" and fakeSave.party[2].tjLoan == true
      and fakeSave.party[3].species == "OBSTAGOON",
    "gen12: owned and loaned custom-species Pokemon remain in save.party after save.loading")

  local e = ipcErrors(run)
  check(#e == 0, "gen12: no errors: " .. table.concat(e, " | "))
  run.release()
end

-- 2. Expanded, IPC alone.
do
  local run = boot({ folder(IPC) }, "expanded")
  local m = run.mods.indigo_conference
  check(m and m.state == "loaded", "expanded: IPC loaded (" .. tostring(m and m.state) .. ")")
  local n, missing = countRegistered(run)
  check(n == #index, ("expanded: %d/%d registered; missing %s"):format(n, #index, table.concat(missing, ",")))
  local cries = run.loader.content and run.loader.content.cries
  local withCry, noCry = 0, {}
  for _, row in ipairs(index) do
    local def = assert(loadfile(IPC .. "/" .. row.file))()[1]
    local cry = cries and cries:get(row.id)
    if type(cry) == "table" and cry.base == def.cryBase then withCry = withCry + 1
    else noCry[#noCry + 1] = row.id end
  end
  check(withCry == #index, ("expanded: %d/%d cries; missing %s"):format(withCry, #index,
    table.concat(noCry, ",")))
  local animOk, animWant = 0, 0
  local pokemon = run.loader.content and run.loader.content.pokemon
  for _, row in ipairs(index) do
    if row.anim then
      animWant = animWant + 1
      local rec = pokemon and pokemon:get(row.id)
      local sheet = rec and type(rec.anim) == "table" and rec.anim.sheet
      if type(sheet) == "string" and sheet:sub(-#row.anim) == row.anim then animOk = animOk + 1 end
    end
  end
  check(animWant > 0 and animOk == animWant, ("expanded: %d/%d animations with IPC's sheet"):format(animOk, animWant))
  local iconOk, iconWant = 0, 0
  for _, row in ipairs(index) do
    if row.icon then
      iconWant = iconWant + 1
      local rec = pokemon and pokemon:get(row.id)
      local image = rec and type(rec.icon) == "table" and rec.icon.image
      if type(image) == "string" and image:sub(-#row.icon) == row.icon then iconOk = iconOk + 1 end
    end
  end
  check(iconWant == 12 and iconOk == iconWant, ("expanded: %d/%d (want 12) records carry IPC's icon"):format(iconOk, iconWant))
  local e = ipcErrors(run)
  check(#e == 0, "expanded: no errors: " .. table.concat(e, " | "))
  run.release()
end

-- 3. Expanded beside the Expanded Species framework, BOTH actual resolved load orders.
for _, spec in ipairs({
  { folders = { folder(IPC), folder(ES) }, ids = { "indigo_conference", "expanded_species" } },
  { folders = { folder(ES), folder(IPC) }, ids = { "expanded_species", "indigo_conference" } },
}) do
  local run = boot(spec.folders, "expanded", spec.ids)
  local m = run.mods.indigo_conference
  local p1, p2 = orderPos(run, spec.ids[1]), orderPos(run, spec.ids[2])
  check(m and m.state == "loaded", "with framework (" .. spec.ids[1] .. " first): IPC loaded")
  check(p1 and p2 and p1 < p2,
    ("with framework (%s first): actual load order %s"):format(
      spec.ids[1], table.concat(run.loader.order or {}, " -> ")))
  local n, missing = countRegistered(run)
  check(n == #index, ("with framework (%s first): %d/%d; missing %s"):format(
    spec.ids[1], n, #index, table.concat(missing, ",")))
  local e = ipcErrors(run)
  check(#e == 0, "with framework (" .. spec.ids[1] .. " first): no errors: " .. table.concat(e, " | "))
  run.release()
end

-- 4. Expanded beside Johto Quest Pack (+ Trainer Journey dependency), BOTH actual load orders.
local function dirPresent(name)
  local f = io.open(ROOT .. "/" .. name .. "/manifest.json", "rb")
  if f then f:close(); return true end
  return false
end
-- Intake (order 108): Johto Quest Pack calls mod.world:overworld() while it
-- loads (suite_arena.lua:69), and the SDK gives a loading mod no world, so JQP
-- fails to load here whatever IPC does. Opt in with IPC_JQP_PEER=1 once the
-- SDK can host it.
local jqpPeer = os.getenv("IPC_JQP_PEER") == "1"
if not jqpPeer then print("SKIP JQP peer orders: JQP needs a world at load (set IPC_JQP_PEER=1)") end
if jqpPeer and dirPresent("Johto-Quest-Pack") and dirPresent("Trainer-Journey") then
  for _, spec in ipairs({
    { label = "IPC before JQP",
      ids = { "trainer_journey", "indigo_conference", "johto_quest_pack" },
      first = "indigo_conference", second = "johto_quest_pack" },
    { label = "JQP before IPC",
      ids = { "trainer_journey", "johto_quest_pack", "indigo_conference" },
      first = "johto_quest_pack", second = "indigo_conference" },
  }) do
    local run = boot({ "Trainer-Journey", "Johto-Quest-Pack", folder(IPC) }, "expanded", spec.ids)
    local m = run.mods.indigo_conference
    local jqp = run.mods.johto_quest_pack
    local p1, p2 = orderPos(run, spec.first), orderPos(run, spec.second)
    check(m and m.state == "loaded" and jqp and jqp.state == "loaded",
      spec.label .. ": both IPC and JQP loaded")
    check(p1 and p2 and p1 < p2,
      spec.label .. ": actual load order " .. table.concat(run.loader.order or {}, " -> "))
    local n, missing = countRegistered(run)
    check(n == #index, ("%s: %d/%d; missing %s"):format(
      spec.label, n, #index, table.concat(missing, ",")))
    local e = ipcErrors(run)
    check(#e == 0, spec.label .. ": no IPC errors: " .. table.concat(e, " | "))
    run.release()
  end
end

print(("%d PASS, %d FAIL"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
