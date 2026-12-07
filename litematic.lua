-- A .litematic document, as torch.nbt.read gives it, read into regions.
-- Layout: Litematica's LitematicaSchematic and LitematicaBitArray.
local litematic = {}

-- `max(2, ceil(log2(n)))`: LitematicaBlockStateContainer's bit width.
function litematic.bits_for(n)
  local b = 0
  while b < 32 and bit32.lshift(1, b) < n do b += 1 end
  return math.max(2, b)
end

local function vec(t)
  if type(t) ~= "table" then return nil end
  return { x = tonumber(t.x) or 0, y = tonumber(t.y) or 0, z = tonumber(t.z) or 0 }
end

local function sign(n)
  return n > 0 and 1 or (n < 0 and -1 or 0)
end

-- The schematic, or nil and why. Each region's `entries` is the palette as
-- read and `palette` the one ghosts and builds use, the same table until
-- swap.apply makes it again.
function litematic.parse(root)
  if type(root) ~= "table" or type(root.Regions) ~= "table" then
    return nil, "not a .litematic: no Regions"
  end
  local meta = type(root.Metadata) == "table" and root.Metadata or {}
  local s = {
    name = type(meta.Name) == "string" and meta.Name or "Unnamed",
    author = type(meta.Author) == "string" and meta.Author or "",
    version = root.Version,
    data_version = root.MinecraftDataVersion,
    regions = {},
  }
  for name, r in pairs(root.Regions) do
    local pos, size = vec(r.Position), vec(r.Size)
    local states, palette = r.BlockStates, r.BlockStatePalette
    if pos and size and type(states) == "userdata" and type(palette) == "table" then
      -- A negative size grows the region the other way from its position
      -- (PositionUtils.getRelativeEndPositionFromAreaSize).
      local lo, dims = {}, {}
      for _, a in ipairs({ "x", "y", "z" }) do
        local far = pos[a] + size[a] - sign(size[a])
        lo[a] = math.min(pos[a], far)
        dims[a] = math.abs(size[a])
      end
      local region = { name = name, min = lo, size = dims, entries = palette, palette = palette, states = states }
      function region.count(first, n)
        return litematic.region_counts(region, first, n)
      end
      function region.ghost()
        return { blocks = states, bits = litematic.bits_for(#region.palette), spanning = true, palette = region.palette }
      end
      table.insert(s.regions, region)
    end
  end
  if #s.regions == 0 then return nil, "no readable regions" end
  table.sort(s.regions, function(a, b) return a.name < b.name end)
  return s
end

function litematic.volume(r)
  return r.size.x * r.size.y * r.size.z
end

-- Block id -> count for blocks `first` to `first + n - 1` of one region,
-- counted on the Rust side, by the ids as read (no swaps).
function litematic.region_counts(r, first, n)
  local volume = litematic.volume(r)
  if volume == 0 or n <= 0 then return {} end
  local counts = r.states:counts(litematic.bits_for(#r.entries), volume, true, first, n)
  local out = {}
  for index, n in pairs(counts) do
    local entry = r.entries[index + 1]
    local name = type(entry) == "table" and entry.Name
    if type(name) == "string" then out[name] = (out[name] or 0) + n end
  end
  return out
end

return litematic
