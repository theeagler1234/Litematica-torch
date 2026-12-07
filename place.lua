-- One placed schematic: the file, where its origin is, its regions, and its
-- material counts, taken one region a tick after it loads.
local torch = require("torch")
local litematic = require("litematic")
local sponge = require("sponge")
local mcedit = require("mcedit")
local mats = require("mats")
local names = require("names")
local swap = require("swap")
local S = require("state")

-- Blocks counted per tick, on the Rust side, so a huge region is spread out.
local COUNT_PER_TICK = 1000000

local place = {}

local DIR = "schematics"

-- Block ids read as air unless the player swapped them for something else;
-- set by init.lua from the Light blocks setting, which calls place.reswap
-- when it changes.
place.drop = {}

-- Which reader a file name goes to, or nil for neither.
function place.format(name)
  local lower = name:lower()
  if lower:match("%.litematic$") then return litematic end
  if lower:match("%.schem$") then return sponge end
  if lower:match("%.schematic$") then return mcedit end
  return nil
end

-- The schematic files in mod-data/litematica/schematics/, and whether each
-- name is one torch.fs can open.
-- Returns nil and the reason when the folder cannot be listed, such as the
-- player not having allowed files, which the menu shows as "Files are blocked".
function place.files()
  local list, err = torch.fs.list(DIR)
  if not list then return nil, err end
  local out = {}
  for _, e in ipairs(list) do
    if e.kind == "file" and place.format(e.name) then
      table.insert(out, { name = e.name, readable = names.valid(e.name), size = e.size })
    end
  end
  return out
end

-- Ask the player for a schematic. The client copies the one they pick (or
-- drop) into schematics/ and answers with onfilerequest. Nil and why when
-- files are blocked.
function place.request()
  return torch.fs.request { title = "Add schematic", accept = { ".litematic", ".schem", ".schematic" }, into = DIR }
end

-- Start reading `file`, to be placed with its origin at `origin`, with the
-- block swaps `swaps` (block id -> block id), or none.
function place.load(file, origin, swaps)
  if not names.valid(file) then return nil, "not a name torch.fs can open" end
  if not place.format(file) then return nil, "not a .litematic, .schem or .schematic file" end
  local ok, id, err = pcall(torch.nbt.read, DIR .. "/" .. file)
  if not ok then return nil, tostring(id) end
  if not id then return nil, err end
  S.loading = { id = id, file = file, origin = { x = origin.x, y = origin.y, z = origin.z }, swaps = swaps or {} }
  return true
end

-- An onjob: true and a line for chat when it was the read `load` started.
function place.on_job(e)
  local l = S.loading
  if not l or e.id ~= l.id then return false end
  S.loading = nil
  if not e.ok then return true, "could not read " .. l.file .. ": " .. tostring(e.error) end
  local s, why = place.format(l.file).parse(e.result, l.file)
  if not s then return true, l.file .. ": " .. why end
  -- A reader with more to do (mcedit.lua's conversion) finishes in
  -- place.step, a slice a tick; the menu shows Loading until then.
  if s.prepare then
    l.id, l.schem = nil, s
    S.loading = l
    return true, "converting " .. l.file
  end
  return true, place.finish(l, s)
end

-- Place the parsed schematic `s` for the load `l`: swaps applied, counting
-- queued. The line for chat.
function place.finish(l, s)
  swap.apply(s, l.swaps, place.drop)
  local pending = {}
  for i = 1, #s.regions do pending[i] = { region = i, at = 1 } end
  S.place = {
    file = l.file, schem = s, origin = l.origin, pending = pending, blocks = {}, counts = nil, swaps = l.swaps,
  }
  S.place_dirty = true
  S.drawn = false
  return string.format("loaded %s by %s, %d region(s)", s.name, s.author ~= "" and s.author or "?", #s.regions)
end

-- A slice of a load's conversion, else up to COUNT_PER_TICK blocks counted;
-- true when the conversion or the last region is done, and a line for chat
-- (the load's result, or a region that could not be counted).
function place.step()
  local l = S.loading
  if l and l.schem then
    local ok, done = pcall(l.schem.prepare)
    if not ok then
      S.loading = nil
      return true, l.file .. ": " .. tostring(done)
    end
    if not done then return false end
    S.loading = nil
    return true, place.finish(l, l.schem)
  end
  local p = S.place
  if not p or #p.pending == 0 then return false end
  local job = p.pending[1]
  local r = p.schem.regions[job.region]
  local volume = litematic.volume(r)
  local n = math.min(COUNT_PER_TICK, volume - job.at + 1)
  local ok, counts = pcall(r.count, job.at, n)
  local problem
  if ok then
    for id, c in pairs(counts) do
      p.blocks[id] = (p.blocks[id] or 0) + c
    end
    job.at += n
  else
    problem = string.format("region %s could not be counted: %s", r.name, tostring(counts))
    p.skipped = (p.skipped or 0) + 1
    job.at = volume + 1
  end
  if job.at > volume then table.remove(p.pending, 1) end
  if #p.pending > 0 then return false, problem end
  place.recount()
  return true, problem
end

-- The material list from the block counts, which are by the schematic's own
-- ids, mapped through the swaps.
function place.recount()
  local p = S.place
  if not p or #p.pending > 0 then return end
  local total = 0
  for _, region in ipairs(p.schem.regions) do total += litematic.volume(region) end
  local blocks = swap.counts(p.blocks, p.swaps, place.drop, swap.unknown(p.schem))
  p.counts = { items = mats.items(blocks), missing = 0, total = total, source = "schematic" }
end

-- Apply the swaps and the Light blocks setting again: every palette and the
-- material list. The caller stops any build and remakes the ghost regions.
function place.reswap()
  local p = S.place
  if not p then return end
  swap.apply(p.schem, p.swaps, place.drop)
  place.recount()
  S.drawn = false
end

-- Swap block id `key` (an editor row) for `target`, or take its swap away
-- with nil; a block swapped for itself is no swap. False when nothing changed.
function place.set_swap(key, target)
  local p = S.place
  if target == key then target = nil end
  if not p or p.swaps[key] == target then return false end
  p.swaps[key] = target
  S.place_dirty = true
  place.reswap()
  return true
end

function place.clear_swaps()
  local p = S.place
  if not p or not next(p.swaps) then return false end
  p.swaps = {}
  S.place_dirty = true
  place.reswap()
  return true
end

-- The editor's rows: each block id in the schematic's palettes, the three
-- airs as one, with its count, most first. Rows counted to none are left out
-- once counting is over; while it runs the counts are partial.
function place.swap_rows()
  local p = S.place
  if not p then return {}, false end
  local by, rows = {}, {}
  for _, r in ipairs(p.schem.regions) do
    for _, entry in ipairs(r.entries) do
      local id = swap.id_of(entry)
      if id then
        local key = swap.key(id)
        if not by[key] then
          by[key] = { key = key, n = 0 }
          table.insert(rows, by[key])
        end
      end
    end
  end
  for id, n in pairs(p.blocks) do
    local row = by[swap.key(id)]
    if row then row.n += n end
  end
  local counted = #p.pending == 0
  local out = {}
  for _, row in ipairs(rows) do
    if not counted or row.n > 0 then table.insert(out, row) end
  end
  table.sort(out, function(a, b) return a.n > b.n or (a.n == b.n and a.key < b.key) end)
  return out, counted
end

-- A region's world corners, min inclusive and max exclusive.
function place.bounds(r)
  local o = S.place.origin
  local lo = { x = o.x + r.min.x, y = o.y + r.min.y, z = o.z + r.min.z }
  return lo, { x = lo.x + r.size.x, y = lo.y + r.size.y, z = lo.z + r.size.z }
end

function place.move(axis, n)
  if not S.place then return false end
  S.place.origin[axis] += n
  S.place_dirty = true
  S.drawn = false
  return true
end

function place.move_to(p)
  if not S.place then return false end
  S.place.origin = { x = p.x, y = p.y, z = p.z }
  S.place_dirty = true
  S.drawn = false
  return true
end

function place.remove()
  S.place = nil
  S.loading = nil
  S.place_dirty = true
  S.drawn = false
  if S.sel and S.sel.part == "placement" then S.sel.part = "box" end
end

-- What to save of it: the file, the origin and the swaps, as a list of
-- { from, to } so an empty set saves the same as a full one.
function place.to_json()
  local p = S.place
  if not p then return { version = 1 } end
  local list = {}
  for from, to in pairs(p.swaps) do table.insert(list, { from, to }) end
  table.sort(list, function(a, b) return a[1] < b[1] end)
  return { version = 1, file = p.file, origin = { p.origin.x, p.origin.y, p.origin.z }, swaps = list }
end

-- Put a saved placement back, reading its file again.
function place.from_json(t)
  if type(t) ~= "table" or type(t.file) ~= "string" or type(t.origin) ~= "table" then return end
  local o = t.origin
  if type(o[1]) ~= "number" or type(o[2]) ~= "number" or type(o[3]) ~= "number" then return end
  local swaps = {}
  if type(t.swaps) == "table" then
    for _, pair in ipairs(t.swaps) do
      if type(pair) == "table" and type(pair[1]) == "string" and type(pair[2]) == "string" then
        swaps[pair[1]] = pair[2]
      end
    end
  end
  local ok, err = place.load(t.file, { x = math.floor(o[1]), y = math.floor(o[2]), z = math.floor(o[3]) }, swaps)
  if not ok then torch.log("could not read the saved placement " .. t.file .. ": " .. tostring(err)) end
end

return place
