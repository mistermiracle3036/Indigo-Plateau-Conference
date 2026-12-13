-- The host owns run history, progression, and any edits to battle copies.
return function(Cups, byKey, drawTrack, cardBlocked, expandedIds)
  local api = {api_version = 1, supported = Cups.fixedSeats == true}
  local venues = {
    pyrite = {profile = "GOLDENROD_POKECENTER_1F", fixed = {[2]="ROUGHNECK", [3]="LINEBACKER"}},
    phenac = {profile = "VIOLET_POKECENTER_1F", fixed = {[4]="SOCIALITE"}},
  }
  venues.under = {profile="ECRUTEAK_POKECENTER_1F"}
  venues.realgam = {profile="INDIGO_PLATEAU_POKECENTER_1F"}
  venues.deep = {profile="BLACKTHORN_POKECENTER_1F"}
  function api.cap(id,r)
    local venue = venues[id]
    if venue then return Cups.cap(venue.profile,r) end
  end
  local held = {WES=true, MICHAEL=true, GONZAP=true, EVICE=true, LOOKER=true}
  local function allowed(key)
    local guest = byKey[key]
    return guest and not held[key] and not guest.devOnly and not guest.retired
  end

  function api.snagGuard(species)
    if expandedIds[species] then return "indigo_conference" end
  end

  -- Old draw functions silently ignore extra arguments. Never let one
  -- generate an ordinary field in place of a story card.
  if not api.supported then
    local function unsupported() return nil, "unsupported" end
    api.draw, api.validate, api.full, api.guest = unsupported, unsupported, unsupported, unsupported
    return api
  end

  function api.guest(key)
    if not allowed(key) then return nil, "invalid" end
    local foe, out = byKey[key], {}
    for _, field in ipairs({"key","name","sprite","palette","tier","battleName",
                             "class","member","fallbackMember","classIx","memberIx"}) do
      out[field] = Cups.clone(foe[field])
    end
    return out
  end

  local gen12 = Cups.teams("gen12")
  function api.full(key)
    if not allowed(key) or not gen12[key] then return nil, "invalid" end
    return {key=key, strength="Full", fixed=true, legendary=false,
            party=Cups.clone(gen12[key].variants.Full[3])}
  end

  local function reserved(fixed, key)
    for _, k in pairs(fixed) do if k == key then return true end end
    return false
  end

  -- IPC's ordinary validator assumes one track per card. Here a pinned
  -- opponent always uses the original Gen 1/2 Full three, even on Expanded.
  local function valid(card)
    if type(card) ~= "table" or card.schema ~= Cups.schema
        or type(card.story) ~= "boolean" or type(card.rounds) ~= "table"
        or #card.rounds ~= 4 or type(card.keys) ~= "table" or #card.keys ~= 4 then return false end
    local venue, track = venues[card.id], Cups.teams(card.track)
    if not venue or card.venue ~= venue.profile or not track
        or (card.track ~= "gen12" and card.track ~= "expanded") then return false end
    -- Open draws use IPC validation, including its single rare Indigo team.
    if not card.story then
      for r = 1, 4 do
        local row = card.rounds[r]
        if type(row) ~= "table" or not allowed(row.key) or row.fixed ~= false then return false end
      end
      return Cups.valid(card, byKey)
    end
    if not venue.fixed then return false end
    local fixed = venue.fixed
    for r = 1, 4 do
      local row, pin = card.rounds[r], fixed[r]
      if type(row) ~= "table" or not allowed(row.key) or card.keys[r] ~= row.key
          or row.legendary or row.fixed ~= (pin ~= nil) then return false end
      if pin then
        if row.key ~= pin or row.strength ~= "Full" then return false end
      elseif reserved(fixed, row.key) then return false end
      local team = (pin and gen12 or track)[row.key]
      local ref = team and team.variants[row.strength]
      if not ref or type(row.party) ~= "table" or #row.party ~= 3 then return false end
      for i = 1, 3 do
        local mon, expected = row.party[i], ref[3][i]
        if type(mon) ~= "table" or mon.species ~= expected.species
            or mon.delta ~= expected.delta then return false end
      end
    end
    return true
  end

  function api.validate(card)
    if not valid(card) then return nil, "invalid" end
    local blocked = cardBlocked(card)
    if blocked then return nil, blocked end -- "setting" or "missing", never a redraw
    return true
  end

  -- History is a newest-first list of encountered key arrays, as in IPC.
  function api.draw(id, story, history, rng)
    local venue = venues[id]
    if not venue or type(story) ~= "boolean" or (story and not venue.fixed) then return nil, "invalid" end
    local fixed, pool = story and venue.fixed or {}, {}
    for key, foe in pairs(byKey) do
      if allowed(key) and not reserved(fixed, key) then pool[key] = foe end
    end
    local ok, card = pcall(Cups.draw, venue.profile, pool, history, rng, nil, drawTrack(), fixed)
    if not ok then return nil, "invalid" end
    card.id, card.story = id, story
    for r, row in ipairs(card.rounds) do row.fixed = fixed[r] ~= nil end
    local ready, err = api.validate(card)
    if not ready then return nil, err end
    return card
  end
  return api
end
