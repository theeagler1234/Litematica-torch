-- Block swaps: the player's edits to the placed schematic, one block id for
-- another, applied to every region's palette in memory. Each region keeps
-- the palette as read (`entries`) and the one ghosts and builds use
-- (`palette`); a swap rewrites the second from the first, so no file is read
-- again and the block counts, taken by the schematic's own ids, still stand.
local torch = require("torch")

local swap = {}

swap.AIR = "minecraft:air"
-- Structure void: both builders keep the world as it is there.
swap.SKIP = "minecraft:structure_void"

-- The three airs are one row in the editor and one swap: build.lua sends
-- all three as plain air.
local AIRS = {
  ["minecraft:air"] = true, ["minecraft:cave_air"] = true, ["minecraft:void_air"] = true,
}

-- A palette entry's block id: Litematica's { Name, Properties } or a Sponge
-- state string.
function swap.id_of(entry)
  if type(entry) == "string" then return entry:match("^[^%[]+") end
  if type(entry) == "table" and type(entry.Name) == "string" then return entry.Name end
  return nil
end

-- The editor row and swap key for a block id.
function swap.key(id)
  return AIRS[id] and swap.AIR or id
end

-- What `id` becomes: the player's swap, else air for a block `drop` names
-- (the Light blocks setting), else Skip for a block in `unknown` (one this
-- client does not know, which ghost.rs reads as structure void too), else nil.
function swap.target(swaps, drop, id, unknown)
  local t = swaps and swaps[swap.key(id)]
  if t then return t end
  if drop and drop[id] then return swap.AIR end
  if unknown and unknown[id] then return swap.SKIP end
  return nil
end

-- The block ids in `schem`'s palettes this client does not know, worked out
-- once and kept on it as `schem.unknown`.
function swap.unknown(schem)
  if schem.unknown then return schem.unknown end
  local out = {}
  for _, r in ipairs(schem.regions) do
    for _, entry in ipairs(r.entries) do
      local id = swap.id_of(entry)
      if id and out[id] == nil then
        local ok, info = pcall(torch.blocks.info, id)
        out[id] = not (ok and info)
      end
    end
  end
  for id, bad in pairs(out) do
    if not bad then out[id] = nil end
  end
  schem.unknown = out
  return out
end

-- "a=b,c=d" as { a = "b", c = "d" }.
local function props_of(text)
  local out = {}
  for k, v in text:gmatch("([^,=]+)=([^,]+)") do out[k] = v end
  return out
end

-- `entry` with its block made `target`, in the same shape (table or string).
-- The source's properties the target also has are kept, so stairs swapped
-- for other stairs keep their facing; torch.blocks.info drops the rest.
function swap.entry(entry, target)
  local table_form = type(entry) == "table"
  local state = target
  if target ~= swap.AIR and target ~= swap.SKIP then
    local spec
    if table_form then
      spec = { Name = target, Properties = type(entry.Properties) == "table" and entry.Properties or nil }
    else
      spec = target .. (type(entry) == "string" and entry:match("%[.*$") or "")
    end
    local ok, info = pcall(torch.blocks.info, spec)
    if ok and info then state = info.state end
  end
  if not table_form then return state end
  local name, inner = state:match("^([^%[]+)%[(.*)%]$")
  if not name then return { Name = state } end
  return { Name = name, Properties = props_of(inner) }
end

-- Every region's `palette` made again from its `entries` with `swaps` and
-- `drop` applied.
function swap.apply(schem, swaps, drop)
  local unknown = swap.unknown(schem)
  for _, r in ipairs(schem.regions) do
    local out = {}
    for i, entry in ipairs(r.entries) do
      local id = swap.id_of(entry)
      local t = id and swap.target(swaps, drop, id, unknown)
      out[i] = (t and t ~= id) and swap.entry(entry, t) or entry
    end
    r.palette = out
  end
end

-- Block id -> count mapped through the swaps: what the placement will hold.
-- `unknown`: swap.unknown's set.
function swap.counts(blocks, swaps, drop, unknown)
  local out = {}
  for id, n in pairs(blocks) do
    local t = swap.target(swaps, drop, id, unknown) or id
    out[t] = (out[t] or 0) + n
  end
  return out
end

-- What the player typed, as a block id: "air", "skip" or "none", or a block
-- this client knows, with or without "minecraft:". Nil and why otherwise.
function swap.parse(text)
  local s = (text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" then return nil, "nothing typed" end
  if s == "air" then return swap.AIR end
  if s == "skip" or s == "none" then return swap.SKIP end
  if s:find("[", 1, true) then return nil, "a block id only, no [properties]" end
  if not s:find(":", 1, true) then s = "minecraft:" .. s end
  local ok, info = pcall(torch.blocks.info, s)
  if not ok or not info then return nil, "no block " .. s end
  return info.id
end

-- How a target reads in the editor.
function swap.label(target)
  if target == swap.AIR then return "Air (cleared)" end
  if target == swap.SKIP then return "Skip (left as is)" end
  local name = target:gsub("^minecraft:", ""):gsub("_", " ")
  return (name:gsub("^%l", string.upper))
end

return swap
