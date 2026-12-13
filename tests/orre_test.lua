-- tests/orre_test.lua -- 1.1.117 Orre arenas (REQUESTS 2595): the draw API
-- Orre Towns reads (conferenceApi.orre, orre_draw.lua).
-- Run from the repo root:  luajit tests/orre_test.lua   (needs git on PATH)
-- Save safety: a card drawn by 1.1.116's orre_draw (the one shipped) is kept
-- in Orre Towns' save; after a save round trip it must still validate here.
-- New courts: draws on both tracks, round caps per court, at most one
-- legendary and only at Realgam (Indigo profile), no story seat outside
-- Pyrite/Phenac, held guests never drawn, tampering refused.
local function readFile(p)
  local f = assert(io.open(p, "rb")); local s = f:read("*a"); f:close(); return s
end
local function gitShow(spec)
  local h = assert(io.popen('git show "' .. spec .. '"', "r"))
  local s = h:read("*a"); h:close()
  assert(#s > 0, "git show " .. spec .. " returned nothing")
  return s
end
local function chunk(src, name) return assert(loadstring(src, name))() end

local gen12 = chunk(readFile("weighted_teams.lua"), "teams")
local expanded = chunk(readFile("expanded_teams.lua"), "expanded")
local Cups = chunk(readFile("weighted_cups.lua"), "cups")({ gen12 = gen12, expanded = expanded })

local byKey = {}
for k in pairs(gen12) do byKey[k] = { key = k, name = k } end
local track = "gen12"
local function drawTrack() return track end
local function cardBlocked() return nil end

local New = chunk(readFile("orre_draw.lua"), "orre-new")(Cups, byKey, drawTrack, cardBlocked, {})
local Old = chunk(gitShow("9a6a8c9:orre_draw.lua"), "orre-1.1.116")(Cups, byKey, drawTrack, cardBlocked, {})

local function lcg(seed)
  local s = seed
  return function()
    s = (s * 1103515245 + 12345) % 2147483648
    return s / 2147483648
  end
end
-- The save keeps plain data only: copy through a serialise-shaped walk.
local function saved(t)
  if type(t) ~= "table" then return t end
  local o = {}
  for k, v in pairs(t) do
    if type(v) ~= "function" then o[k] = saved(v) end
  end
  return o
end

local pass, fail = 0, 0
local function check(name, cond)
  if cond then pass = pass + 1 else fail = fail + 1; print("FAIL " .. name) end
end

local HELD = { WES = true, MICHAEL = true, GONZAP = true, EVICE = true, LOOKER = true }
local CAPS = {
  phenac = { 3, 3, 3, 3 }, pyrite = { 3, 3, 3, 3 }, under = { 3, 3, 3, 6 },
  realgam = { 3, 3, 6, 6 }, deep = { 6, 6, 6, 6 },
}

-- 1. Saved 1.1.116 cards still validate (story and open, both tracks).
for _, t in ipairs({ "gen12", "expanded" }) do
  track = t
  for seed = 1, 60 do
    for _, v in ipairs({ { "pyrite", true }, { "pyrite", false }, { "phenac", true }, { "phenac", false } }) do
      local card = Old.draw(v[1], v[2], {}, lcg(seed))
      if card then
        local ok = New.validate(saved(card))
        check(("1.1.116 %s %s %s seed %d validates"):format(t, v[1], tostring(v[2]), seed), ok == true)
      else
        check(("1.1.116 drew %s %s"):format(v[1], tostring(v[2])), false)
      end
    end
  end
end

-- 2. Every court, both tracks: caps, legendaries, held guests, round trip.
local legendSeen = false
for _, t in ipairs({ "gen12", "expanded" }) do
  track = t
  for id, caps in pairs(CAPS) do
    for r = 1, 4 do check(("cap %s %d"):format(id, r), New.cap(id, r) == caps[r]) end
    for seed = 1, 200 do
      local card, err = New.draw(id, false, {}, lcg(seed * 7 + #id))
      local name = ("%s %s seed %d"):format(t, id, seed)
      if not card then
        check(name .. " drew (" .. tostring(err) .. ")", false)
      else
        local legends, okRows = 0, true
        for r, row in ipairs(card.rounds) do
          if #row.party ~= caps[r] or HELD[row.key] or row.fixed ~= false then okRows = false end
          if row.legendary then legends = legends + 1 end
        end
        if legends > 0 then legendSeen = true end
        check(name .. " rows", okRows and card.track == t and card.story == false)
        check(name .. " legendaries", legends <= 1 and (legends == 0 or id == "realgam"))
        check(name .. " survives the save", New.validate(saved(card)) == true)
      end
    end
  end
end
-- Legendaries are rare by design (legendRate .25%-2% a round): search for one.
track = "gen12"
local legendCard
for seed = 1, 20000 do
  local c = New.draw("realgam", false, {}, lcg(seed))
  for _, row in ipairs(c and c.rounds or {}) do if row.legendary then legendCard = c end end
  if legendCard then break end
end
check("a Realgam legendary card is drawn and survives the save",
  legendCard ~= nil and New.validate(saved(legendCard)) == true)

-- 3. Story seats only where they exist.
track = "gen12"
for _, id in ipairs({ "under", "realgam", "deep" }) do
  check(id .. " has no story draw", New.draw(id, true, {}, lcg(3)) == nil)
end
local story = New.draw("pyrite", true, {}, lcg(11))
check("pyrite story keeps Rocco and Ray", story and story.rounds[2].key == "ROUGHNECK"
  and story.rounds[3].key == "LINEBACKER")

-- 4. Tampering is refused.
local function tampered(fn)
  local c = saved(New.draw("deep", false, {}, lcg(5)))
  fn(c)
  return New.validate(c) == nil
end
check("tamper: a party member", tampered(function(c) c.rounds[1].party[1].species = "MEWTWO" end))
check("tamper: a short party", tampered(function(c) table.remove(c.rounds[2].party) end))
check("tamper: a held guest", tampered(function(c) c.rounds[1].key = "WES"; c.keys[1] = "WES" end))
check("tamper: open row marked fixed", tampered(function(c) c.rounds[3].fixed = true end))
check("tamper: court swapped", tampered(function(c) c.id = "phenac" end))
check("tamper: unknown court", tampered(function(c) c.id = "nowhere" end))

print(("orre_test: %d PASS %d FAIL"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
