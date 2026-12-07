-- A Sponge schematic (.schem, WorldEdit's format), versions 1 to 3, as
-- torch.nbt.read gives it, read into the same shape litematic.lua makes:
-- one region with its corner at the placement's origin.
--
-- v1 and v2: Width, Height, Length, Palette { state = index }, BlockData
-- (varints). v3: the same sizes, with Palette and Data under Blocks, and the
-- whole of it under a Schematic compound. Blocks are x fastest, then z, then y.
local sponge = {}

-- A short is signed in NBT; a size past 32767 comes back negative.
local function unsigned_short(n)
  n = tonumber(n)
  if not n then return nil end
  return n < 0 and n + 65536 or n
end

local function block_id(state)
  return state:match("^[^%[]+")
end

-- The schematic, or nil and why. The region's `entries` is the palette as
-- read, in index order with air in any gap, and `palette` the one ghosts and
-- builds use, the same table until swap.apply makes it again.
function sponge.parse(root, file)
  if type(root) ~= "table" then return nil, "not NBT" end
  local s = type(root.Schematic) == "table" and root.Schematic or root
  local version = tonumber(s.Version)
  if not version then return nil, "not a Sponge schematic: no Version" end
  local blocks = version >= 3 and s.Blocks or s
  if type(blocks) ~= "table" then return nil, "no Blocks" end
  local palette = blocks.Palette
  local data = version >= 3 and blocks.Data or s.BlockData
  local w, h, l = unsigned_short(s.Width), unsigned_short(s.Height), unsigned_short(s.Length)
  if type(palette) ~= "table" or type(data) ~= "userdata" or not (w and h and l) then
    return nil, "not a Sponge schematic: no Palette, block data or size"
  end
  local states = {}
  for state, index in pairs(palette) do
    if type(state) == "string" and type(index) == "number" then states[index] = state end
  end
  local meta = type(s.Metadata) == "table" and s.Metadata or {}
  local volume = w * h * l
  return {
    name = type(meta.Name) == "string" and meta.Name or (file or "Unnamed"),
    author = type(meta.Author) == "string" and meta.Author or "",
    version = version,
    data_version = s.DataVersion,
    regions = { sponge.region(states, w, h, l, function() return data:varints(volume) end) },
  }
end

-- One region of `w` x `h` x `l` blocks, x fastest, then z, then y, with its
-- corner at the origin. `states[index]` is the block state string for
-- palette index `index` (0-based; a gap is air), and `decode()` gives the
-- cells' indices as an array handle, called once, when they are first needed.
-- mcedit.lua builds its region here too, from what it converted.
function sponge.region(states, w, h, l, decode)
  local names, top = {}, -1
  for index, state in pairs(states) do
    names[index] = block_id(state)
    top = math.max(top, index)
  end
  local volume = w * h * l
  -- Past 65535 the index cannot be a ghost palette index; the entries stay
  -- empty and ghost() says why.
  local entries = {}
  if top < 65536 then
    for i = 0, top do entries[i + 1] = states[i] or "minecraft:air" end
  end
  local region = {
    name = "main", min = { x = 0, y = 0, z = 0 }, size = { x = w, y = h, z = l },
    entries = entries, palette = entries,
  }
  local values = nil
  function region.count(first, n)
    if volume == 0 or n <= 0 then return {} end
    values = values or decode()
    local out = {}
    for index, c in pairs(values:histogram(first, n)) do
      local id = names[index]
      if id then out[id] = (out[id] or 0) + c end
    end
    return out
  end
  -- What torch.ghost.add needs: the decoded indices and the palette.
  function region.ghost()
    if top >= 65536 then error("palette index " .. top .. " is past 65535") end
    values = values or decode()
    return { blocks = values, palette = region.palette }
  end
  return region
end

return sponge
