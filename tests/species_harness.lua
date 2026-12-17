-- Engine-backed load test for 1.1.118 (REQUESTS 2968, "one species mod").
-- Since 1.1.118 IPC REGISTERS NO SPECIES: Expanded Species does. IPC only
-- uses the 76 catalog species its teams name, by the same ids, and fields one
-- only when the loaded game has it.
--
-- Run from the engine checkout:
--   luajit ../Indigo-Plateau-Conference/tests/species_harness.lua <root> [ipc] [es] [old-ipc]
-- <root> holds the mod folders; defaults: Indigo-Plateau-Conference,
-- Expanded-Species, and (optional) a 1.1.117 tree for the record comparison.
-- Proves, on the real Loader:
--   1. IPC alone, Gen 1/2 and Expanded: loads, registers none of the 76,
--      nothing in [ERRS] at load; an Expanded draw falls back to Gen 1/2 and
--      every Pokemon it fields exists in the game.
--   2. IPC beside Expanded Species in BOTH load orders: all 76 exist, IPC
--      reports nothing, an Expanded draw uses the expanded teams, and a save
--      holding IPC's species keeps them through save.loading.
--   3. (with old-ipc) every one of the 76 records Expanded Species registers
--      equals the record IPC 1.1.117 registered itself, art paths aside --
--      so every trainer's Pokemon are built from the same data as before.
package.path = "./?.lua;./?/init.lua;" .. package.path
love = love or require("tests.love_stub")
local GameVersion = require("src.core.GameVersion")
GameVersion.current = "crystal"
require("src.core.Version").engine = "0.4.10"
local Sdk = require("tests.modkit.sdk")
local SaveData = require("src.core.SaveData")
local Runtime = require("src.mods.Runtime")
local Mon = require("src.battle.gen2.Mon")

local ROOT = ((arg and arg[1]) or ".."):gsub("\\", "/")
local IPC = (arg and arg[2]) or "Indigo-Plateau-Conference"
local ES = (arg and arg[3]) or "Expanded-Species"
local OLD = arg and arg[4]

local index = assert(loadfile(ROOT .. "/" .. IPC .. "/species_index.lua"))()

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

-- IPC's own reports. Another mod's (Expanded Species') are printed, not
-- counted: they are that mod's to fix.
local function ipcErrors(run)
  local out = {}
  for _, e in ipairs(run.errors or {}) do
    local msg = tostring(type(e) == "table" and (e.message or e.msg) or e)
    local who = type(e) == "table" and (e.modId or e.mod) or msg:match("^([%w_]+):")
    if who == "indigo_conference" or who == nil then out[#out + 1] = msg
    else print("NOTE other mod: " .. msg:gsub("\n", " ")) end
  end
  for _, e in ipairs(Runtime.errors or {}) do
    local who = type(e) == "table" and (e.modId or e.mod) or nil
    if who == "indigo_conference" then out[#out + 1] = tostring(e.message or e.msg or e[2]) end
  end
  return out
end

local function record(run, id)
  local reg = run.loader.content and run.loader.content.pokemon
  if reg and reg.get then
    local r = reg:get(id)
    if r ~= nil then return r end
  end
  return run.data.pokemon and run.data.pokemon[id]
end

local function countRegistered(run)
  local n, missing = 0, {}
  for _, row in ipairs(index) do
    if record(run, row.id) ~= nil then n = n + 1 else missing[#missing + 1] = row.id end
  end
  return n, missing
end

-- Who registered each record (provider field when the registry keeps one).
local function ownerOf(run, id)
  local reg = run.loader.content and run.loader.content.pokemon
  local meta = reg and reg.owner and reg:owner(id)
  return meta
end

local function strings(t, out, depth)
  out = out or {}; depth = depth or 0
  if type(t) == "string" then out[t] = true
  elseif type(t) == "table" and depth < 6 then
    for _, v in pairs(t) do strings(v, out, depth + 1) end
  end
  return out
end

-- Give the mods a game whose data is the merged data, so mod.game.data.pokemon
-- answers "does this species exist?" the way it does in a real run.
local function attachGame(run, save)
  local game = { data = run.data, save = save or { version = "crystal", party = {}, boxes = {}, modData = {} } }
  run.loader.game = game
  Runtime.emit("game.ready", { game = game })
  return game
end

local function seq(n)
  local i = 0
  return function(a, b)
    i = i + 1
    local x = ((i * 7919 + n * 104729) % 1000003) / 1000003
    if a and b then return a + math.floor(x * (b - a + 1)) end
    if a then return 1 + math.floor(x * a) end
    return x
  end
end

-- Draw several Orre open cards through the Conference's own API: their
-- track is IPC's drawTrack(), their teams IPC's tables.
local function drawCards(run, n)
  local ex = run.loader.exports and run.loader.exports.indigo_conference
  local api = ex and ex.indigo_conference and ex.indigo_conference.orre
  local cards, errs = {}, {}
  if not api then return cards, { "no orre api" } end
  for i = 1, n do
    local card, err = api.draw("deep", false, {}, seq(i))
    if card then cards[#cards + 1] = card else errs[#errs + 1] = tostring(err) end
  end
  return cards, errs
end

local function cardSpecies(card)
  local out = {}
  for _, row in ipairs(card.rounds or {}) do
    for _, mon in ipairs(row.party or {}) do out[#out + 1] = mon.species end
  end
  return out
end

local EXP = {}
for _, row in ipairs(index) do EXP[row.id] = true end

-- 1. IPC alone.
for _, set in ipairs({ "gen12", "expanded" }) do
  local run = boot({ IPC }, set)
  local m = run.mods.indigo_conference
  check(m and m.state == "loaded", set .. " alone: IPC loaded (" .. tostring(m and m.state) .. ")")
  local n, missing = countRegistered(run)
  check(n == 0, ("%s alone: IPC registers none of the %d (found %d)"):format(set, #index, n))
  if set == "gen12" then
    local lines = assert(loadfile(ROOT .. "/" .. IPC .. "/dev_lines.lua"))()
    local reg = run.loader.content and run.loader.content.text
    local text = strings(reg and reg:items() or {})
    local landed, total = 0, 0
    for _, l in pairs(lines) do
      total = total + 3
      for _, f in ipairs({ "intro", "win", "loss" }) do if text[l[f]] then landed = landed + 1 end end
    end
    check(landed == total, ("dev lines in merged text: %d/%d"):format(landed, total))
  end
  local e = ipcErrors(run)
  check(#e == 0, set .. " alone: no errors at load: " .. table.concat(e, " | "))
  attachGame(run)
  local cards, derrs = drawCards(run, 6)
  check(#cards == 6, ("%s alone: 6 cards drawn (%s)"):format(set, table.concat(derrs, ",")))
  local bad = {}
  for _, c in ipairs(cards) do
    if c.track ~= "gen12" then bad[#bad + 1] = "track " .. tostring(c.track) end
    for _, s in ipairs(cardSpecies(c)) do
      if not (run.data.pokemon and run.data.pokemon[s]) then bad[#bad + 1] = s end
    end
  end
  check(#bad == 0, set .. " alone: draws are Gen 1/2 and field only existing Pokemon: " .. table.concat(bad, ","))
  if set == "expanded" then
    local e2 = ipcErrors(run)
    local saidOff = false
    for _, line in ipairs(e2) do if line:find("EXPANDED OFF", 1, true) then saidOff = true end end
    check(saidOff, "expanded alone: [ERRS] says the expanded teams are off")
  end
  run.release()
end

-- 2. Beside Expanded Species, both actual load orders.
for _, spec in ipairs({
  { folders = { IPC, ES }, ids = { "indigo_conference", "expanded_species" } },
  { folders = { ES, IPC }, ids = { "expanded_species", "indigo_conference" } },
}) do
  local label = "with ES (" .. spec.ids[1] .. " first)"
  local run = boot(spec.folders, "expanded", spec.ids)
  local m = run.mods.indigo_conference
  local es = run.mods.expanded_species
  check(m and m.state == "loaded" and es and es.state == "loaded", label .. ": both loaded")
  local p1, p2 = orderPos(run, spec.ids[1]), orderPos(run, spec.ids[2])
  check(p1 and p2 and p1 < p2, label .. ": load order " .. table.concat(run.loader.order or {}, " -> "))
  local n, missing = countRegistered(run)
  check(n == #index, ("%s: %d/%d exist; missing %s"):format(label, n, #index, table.concat(missing, ",")))
  local e = ipcErrors(run)
  check(#e == 0, label .. ": IPC reports nothing: " .. table.concat(e, " | "))

  local fakeSave = {
    version = "crystal",
    party = {
      { species = "GARDEVOIR", level = 36, hp = 90, nickname = "GARDY" },
      { species = "LUCARIO", level = 32, hp = 80, tjLoan = true },
      { species = "OBSTAGOON", level = 40, hp = 110 },
      { species = "MILOTIC", level = 30, experience = 37800, hp = 95 },
    },
    boxes = {},
    modData = {},
  }
  attachGame(run, fakeSave)
  Runtime.emit("save.loading", { raw = fakeSave })
  for _, mon in ipairs(fakeSave.party) do Mon.syncIdentity(mon, run.data) end
  check(#fakeSave.party == 4
      and fakeSave.party[1].species == "GARDEVOIR" and fakeSave.party[1].nickname == "GARDY"
      and fakeSave.party[2].species == "LUCARIO" and fakeSave.party[2].tjLoan == true
      and fakeSave.party[3].species == "OBSTAGOON"
      and fakeSave.party[4].species == "MILOTIC" and fakeSave.party[4].level == 30,
    label .. ": a save holding IPC's species keeps them through save.loading")

  local cards, derrs = drawCards(run, 6)
  check(#cards == 6, ("%s: 6 cards drawn (%s)"):format(label, table.concat(derrs, ",")))
  local wrong, usesAdded = {}, false
  for _, c in ipairs(cards) do
    if c.track ~= "expanded" then wrong[#wrong + 1] = "track " .. tostring(c.track) end
    for _, s in ipairs(cardSpecies(c)) do
      if EXP[s] then usesAdded = true end
      if not record(run, s) then wrong[#wrong + 1] = s end
    end
  end
  check(#wrong == 0 and usesAdded, label .. ": expanded draws, every Pokemon exists, added species fielded: "
    .. table.concat(wrong, ","))
  check(#ipcErrors(run) == 0, label .. ": still nothing in [ERRS] after drawing")
  run.release()
end

-- 3. Records: Expanded Species' == what IPC 1.1.117 registered itself.
local function same(a, b, path, diffs)
  if type(a) ~= type(b) then diffs[#diffs + 1] = path; return end
  if type(a) ~= "table" then
    if a ~= b then diffs[#diffs + 1] = path end
    return
  end
  for k, v in pairs(a) do same(v, b[k], path .. "." .. tostring(k), diffs) end
  for k in pairs(b) do if a[k] == nil then diffs[#diffs + 1] = path .. "." .. tostring(k) end end
end
-- Left out: art paths (provider-local) and `index`, the runtime Dex number
-- each provider allocates at boot. Saves store the species id, never the
-- index (exchange/outbox/species-one-mod-2967/COSTING.md section 2).
local ART = { spriteFront = true, spriteBack = true, sheet = true, image = true,
              provider = true, modId = true, source = true, index = true }
local function strip(t, depth)
  depth = depth or 0
  if type(t) ~= "table" or depth > 8 then return t end
  local out = {}
  for k, v in pairs(t) do
    if not ART[k] and type(v) ~= "function" then out[k] = strip(v, depth + 1) end
  end
  return out
end
-- Every team that names an added species, built by the engine's own trainer
-- builder (what main.lua's buildParty calls), at level 30 + delta.
local Trainers = require("src.world.gen2.Trainers")
local function teamsWithAdded(dir)
  local out = {}
  local exp = assert(loadfile(ROOT .. "/" .. dir .. "/expanded_teams.lua"))()
  local dev = assert(loadfile(ROOT .. "/" .. dir .. "/dev_teams.lua"))()
  local function add(label, variants)
    for strength, sizes in pairs(variants or {}) do
      for size, party in pairs(sizes) do
        local any = false
        for _, m in ipairs(party) do if EXP[m.species] then any = true end end
        if any then out[#out + 1] = { label = ("%s %s %s"):format(label, strength, size), party = party } end
      end
    end
  end
  for key, t in pairs(exp) do add(key, t.variants) end
  for key, t in pairs(dev) do add("DEV " .. key, t.expanded) end
  table.sort(out, function(a, b) return a.label < b.label end)
  return out
end
local function buildAll(run, teams)
  local built = {}
  for i, t in ipairs(teams) do
    local rows = {}
    for j, m in ipairs(t.party) do rows[j] = { species = m.species, level = 30 + (m.delta or 0) } end
    local ok, party = pcall(Trainers.party, run.data, { roster = rows })
    built[i] = ok and party and strip(party) or false
  end
  return built
end

if OLD then
  local teams = teamsWithAdded(IPC)
  check(#teams > 100, ("teams naming an added species: %d"):format(#teams))
  local runOld = boot({ OLD }, "expanded")
  local old = {}
  for _, row in ipairs(index) do old[row.id] = strip(record(runOld, row.id)) end
  local oldBuilt = buildAll(runOld, teams)
  runOld.release()
  local runNew = boot({ IPC, ES }, "expanded")
  local newBuilt = buildAll(runNew, teams)
  local teamDiff = {}
  for i, t in ipairs(teams) do
    local diffs = {}
    if not oldBuilt[i] or not newBuilt[i] or #oldBuilt[i] ~= #t.party then
      diffs[1] = "not built"
    else
      same(oldBuilt[i], newBuilt[i], "", diffs)
    end
    if #diffs > 0 then teamDiff[#teamDiff + 1] = t.label .. ":" .. diffs[1] end
  end
  check(#teamDiff == 0, ("teams: %d/%d build identical battle parties to 1.1.117; differ: %s"):format(
    #teams - #teamDiff, #teams, table.concat(teamDiff, " | ", 1, math.min(#teamDiff, 8))))
  local differ, missing = {}, {}
  for _, row in ipairs(index) do
    local new = strip(record(runNew, row.id))
    if old[row.id] == nil or new == nil then missing[#missing + 1] = row.id
    else
      local diffs = {}
      same(old[row.id], new, row.id, diffs)
      if #diffs > 0 then differ[#differ + 1] = table.concat(diffs, " ", 1, math.min(#diffs, 4)) end
    end
  end
  check(#missing == 0, "records: present in both: missing " .. table.concat(missing, ","))
  check(#differ == 0, ("records: %d/%d identical to 1.1.117's; differ: %s"):format(
    #index - #differ - #missing, #index, table.concat(differ, " | ")))
  runNew.release()
else
  print("SKIP record comparison (no 1.1.117 tree given)")
end

print(("%d PASS, %d FAIL"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
