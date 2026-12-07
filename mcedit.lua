-- A pre-1.13 MCEdit / old WorldEdit schematic (.schematic), converted on
-- load into what a Sponge .schem gives (block state strings and one palette
-- index a cell) and handed to sponge.region, so counting, ghosts, swaps and
-- building are the .schem code.
--
-- Layout: Width, Height, Length (shorts), Materials ("Alpha"), Blocks and
-- Data (a byte a cell), AddBlocks (optional, a nibble a cell), TileEntities
-- (x, y, z inside the schematic). Cells are x fastest, then z, then y.
--
-- The conversion is vanilla's world upgrade to 1.13 and after:
-- BlockStateData maps `id << 4 | meta` to a state (legacy_blocks.lua, made by
-- tools/gen_legacy_blocks.py), and ChunkPalettedStorageFix.UpgradeChunk fixes
-- the cells whose state the old format kept in a neighbour or a block entity
-- (`fix` below). Shapes vanilla leaves to the first block update (fence and
-- wall sides, stair corners) stay as the table has them; ghosts and the
-- builder already ignore those properties.
local torch = require("torch")
local sponge = require("sponge")
local legacy = require("legacy_blocks")

local mcedit = {}

local AIR = "minecraft:air"
local FILTER_ME = "%%FILTER_ME%%"

-- Seconds of conversion per tick, a fifth of a handler's 20 ms budget, so a
-- slower machine or a huge schematic takes more ticks instead of overrunning.
local SLICE = 0.004
-- Cells between clock reads.
local CHECK_EVERY = 64

-- A short is signed in NBT; a size past 32767 comes back negative.
local function unsigned_short(n)
  n = tonumber(n)
  if not n then return nil end
  return n < 0 and n + 65536 or n
end

local function name_of(state)
  return state:match("^[^%[]+")
end

local function prop(state, key)
  return state:match("[%[,]" .. key .. "=([^,%]]+)")
end

-- BlockStateData.getTag after finalizeMaps: the entry, else the block's first
-- entry, else air; past the 4096 the table covers (an AddBlocks id), air.
local function resolve(v)
  if v >= 4096 then return AIR end
  local s = legacy.states[v]
  if s == nil then
    local d = legacy.defaults[bit32.rshift(v, 4)]
    s = d and legacy.states[d]
  end
  return s or AIR
end

-- MappingConstants.DYE_COLOR_MAP.
local DYE = {
  [0] = "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray",
  "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black",
}

-- MappingConstants.FLOWER_POT_MAP: `Item .. Data` -> potted state.
local POTS = {
  ["minecraft:air0"] = "minecraft:flower_pot",
  ["minecraft:red_flower0"] = "minecraft:potted_poppy",
  ["minecraft:red_flower1"] = "minecraft:potted_blue_orchid",
  ["minecraft:red_flower2"] = "minecraft:potted_allium",
  ["minecraft:red_flower3"] = "minecraft:potted_azure_bluet",
  ["minecraft:red_flower4"] = "minecraft:potted_red_tulip",
  ["minecraft:red_flower5"] = "minecraft:potted_orange_tulip",
  ["minecraft:red_flower6"] = "minecraft:potted_white_tulip",
  ["minecraft:red_flower7"] = "minecraft:potted_pink_tulip",
  ["minecraft:red_flower8"] = "minecraft:potted_oxeye_daisy",
  ["minecraft:yellow_flower0"] = "minecraft:potted_dandelion",
  ["minecraft:sapling0"] = "minecraft:potted_oak_sapling",
  ["minecraft:sapling1"] = "minecraft:potted_spruce_sapling",
  ["minecraft:sapling2"] = "minecraft:potted_birch_sapling",
  ["minecraft:sapling3"] = "minecraft:potted_jungle_sapling",
  ["minecraft:sapling4"] = "minecraft:potted_acacia_sapling",
  ["minecraft:sapling5"] = "minecraft:potted_dark_oak_sapling",
  ["minecraft:red_mushroom0"] = "minecraft:potted_red_mushroom",
  ["minecraft:brown_mushroom0"] = "minecraft:potted_brown_mushroom",
  ["minecraft:deadbush0"] = "minecraft:potted_dead_bush",
  ["minecraft:tallgrass2"] = "minecraft:potted_fern",
  ["minecraft:cactus0"] = "minecraft:potted_cactus",
}

-- MappingConstants.SKULL_MAP's names, by SkullType.
local SKULLS = {
  [0] = { "skeleton", "skull" }, { "wither_skeleton", "skull" }, { "zombie", "head" },
  { "player", "head" }, { "creeper", "head" }, { "dragon", "head" },
}

local HORIZONTAL = { north = true, east = true, south = true, west = true }

-- UpgradeChunk's lower halves of the double plants.
local DOUBLE_PLANTS = {
  ["minecraft:sunflower"] = true, ["minecraft:lilac"] = true, ["minecraft:tall_grass"] = true,
  ["minecraft:large_fern"] = true, ["minecraft:rose_bush"] = true, ["minecraft:peony"] = true,
}

local function bool(v)
  return v == true or (tonumber(v) or 0) ~= 0
end

local function int(v)
  local n = tonumber(v)
  return n and math.floor(n) or 0
end

-- UpgradeChunk's switch, by legacy block id: what cell `p` becomes, or nil
-- to leave it. `at(p, dy, dz, dx)` reads a neighbour's state (air outside the
-- schematic), `state` is the cell's, `be` its block entity, and `take` drops
-- the block entity the way removeBlockEntity does.
local FIX = {}

local function snowy(block, snowy_state)
  return function(state, at)
    if name_of(state) ~= block then return nil end
    local above = name_of(at(1, 0, 0))
    if above == "minecraft:snow" or above == "minecraft:snow_layer" then return snowy_state end
  end
end
FIX[2] = snowy("minecraft:grass_block", "minecraft:grass_block[snowy=true]")
FIX[3] = snowy("minecraft:podzol", "minecraft:podzol[snowy=true]")
FIX[110] = snowy("minecraft:mycelium", "minecraft:mycelium[snowy=true]")

FIX[25] = function(_, _, be)
  if not be then return nil end
  local note = math.min(math.max(int(be.note), 0), 24)
  return "minecraft:note_block[note=" .. note .. ",powered=" .. tostring(bool(be.powered)) .. "]"
end

FIX[26] = function(state, _, be)
  if not be then return nil end
  local color = int(be.color)
  if color == 14 or color < 0 or color > 15 then return nil end
  local part, occupied = prop(state, "part"), prop(state, "occupied")
  -- BED_BLOCK_MAP has no occupied foot.
  if part == "foot" and occupied == "true" then return nil end
  return "minecraft:" .. DYE[color] .. "_bed[facing=" .. prop(state, "facing")
    .. ",occupied=" .. occupied .. ",part=" .. part .. "]"
end

-- Doors: the lower half held facing and open, the upper half hinge and
-- powered; both halves get all four. Returns the lower's state and sets the
-- upper through `set`.
local function door(state, at, _, set)
  local name = name_of(state)
  if not name:match("_door$") or prop(state, "half") ~= "lower" then return nil end
  local upper = at(1, 0, 0)
  if name_of(upper) ~= name then return nil end
  local function half(h)
    return name .. "[facing=" .. prop(state, "facing") .. ",half=" .. h .. ",hinge=" .. prop(upper, "hinge")
      .. ",open=" .. prop(state, "open") .. ",powered=" .. prop(upper, "powered") .. "]"
  end
  set(1, 0, 0, half("upper"))
  return half("lower")
end
for _, id in ipairs({ 64, 71, 193, 194, 195, 196, 197 }) do FIX[id] = door end

FIX[86] = function(state, at)
  if name_of(state) ~= "minecraft:carved_pumpkin" then return nil end
  local below = name_of(at(-1, 0, 0))
  if below == "minecraft:grass_block" or below == "minecraft:dirt" then return "minecraft:pumpkin" end
end

-- Vanilla leaves a pot with no block entity as the table has it, which is
-- potted_cactus; in a world every pot has one, in a schematic often none, so
-- here a pot without one is FLOWER_POT_MAP's own default, the empty pot.
FIX[140] = function(_, _, be, _, take)
  if not be then return "minecraft:flower_pot" end
  take()
  local item = type(be.Item) == "string" and be.Item or ""
  return POTS[item .. int(be.Data)] or POTS["minecraft:air0"]
end

FIX[144] = function(state, _, be)
  if not be then return nil end
  local facing = prop(state, "facing")
  local skull = SKULLS[int(be.SkullType)]
  if skull and HORIZONTAL[facing] then
    return "minecraft:" .. skull[1] .. "_wall_" .. skull[2] .. "[facing=" .. facing .. "]"
  end
  local rot = int(be.Rot)
  if skull and not HORIZONTAL[facing] and rot >= 0 and rot < 16 then
    return "minecraft:" .. skull[1] .. "_" .. skull[2] .. "[rotation=" .. rot .. "]"
  end
  return "minecraft:skeleton_wall_skull[facing=north]"
end

FIX[175] = function(state, at)
  if prop(state, "half") ~= "upper" then return nil end
  local lower = name_of(at(-1, 0, 0))
  if DOUBLE_PLANTS[lower] then return lower .. "[half=upper]" end
end

local function banner(key)
  return function(state, _, be)
    if not be then return nil end
    local base = int(be.Base)
    if base == 15 or base < 0 or base > 15 then return nil end
    local color = DYE[15 - base]
    local v = prop(state, key)
    if key == "rotation" and tonumber(v) then
      return "minecraft:" .. color .. "_banner[rotation=" .. v .. "]"
    elseif key == "facing" and HORIZONTAL[v] then
      return "minecraft:" .. color .. "_wall_banner[facing=" .. v .. "]"
    end
  end
end
FIX[176] = banner("rotation")
FIX[177] = banner("facing")

-- The schematic, or nil and why.
function mcedit.parse(root, file)
  if type(root) ~= "table" then return nil, "not NBT" end
  local blocks, data = root.Blocks, root.Data
  local w, h, l = unsigned_short(root.Width), unsigned_short(root.Height), unsigned_short(root.Length)
  if type(blocks) ~= "userdata" or type(data) ~= "userdata" or not (w and h and l) then
    return nil, "not an MCEdit schematic: no Blocks, Data or size"
  end
  if root.Materials ~= nil and root.Materials ~= "Alpha" then
    return nil, "block ids for " .. tostring(root.Materials) .. ", only Alpha (Java) ids are read"
  end
  local volume = w * h * l
  if #blocks ~= volume then
    return nil, string.format("%d blocks for a %dx%dx%d schematic", #blocks, w, h, l)
  end
  local add = type(root.AddBlocks) == "userdata" and root.AddBlocks or nil
  local raw = blocks:mcedit(data, add)

  -- Block entities by cell, 1-based like the array handles.
  local entities = {}
  if type(root.TileEntities) == "table" then
    for _, be in ipairs(root.TileEntities) do
      if type(be) == "table" then
        local x, y, z = int(be.x), int(be.y), int(be.z)
        if x >= 0 and x < w and y >= 0 and y < h and z >= 0 and z < l then
          entities[(y * l + z) * w + x + 1] = be
        end
      end
    end
  end

  -- The cells to fix: every value whose block id has a FIX entry.
  local used = raw:histogram()
  local wanted = {}
  for v in pairs(used) do
    if FIX[bit32.rshift(v, 4)] then wanted[v] = true end
  end
  local todo = raw:find(wanted)
  local layer = w * l
  -- fixed[p]: the state cell p became; order: those cells, first set first.
  local fixed, order = {}, {}
  local function state_at(p)
    return fixed[p] or resolve(raw:get(p))
  end
  local function put(p, s)
    if not fixed[p] then table.insert(order, p) end
    fixed[p] = s
  end
  local function fix(p)
    local i = p - 1
    local x, z, y = i % w, (i // w) % l, i // layer
    -- The cell `dy, dz, dx` away, or nil outside the schematic.
    local function near(dy, dz, dx)
      local nx, ny, nz = x + dx, y + dy, z + dz
      if nx < 0 or nx >= w or ny < 0 or ny >= h or nz < 0 or nz >= l then return nil end
      return (ny * l + nz) * w + nx + 1
    end
    local function at(dy, dz, dx)
      local q = near(dy, dz, dx)
      return q and state_at(q) or AIR
    end
    local function set(dy, dz, dx, s)
      local q = near(dy, dz, dx)
      if q then put(q, s) end
    end
    local function take() entities[p] = nil end
    local s = FIX[bit32.rshift(raw:get(p), 4)](state_at(p), at, entities[p], set, take)
    if s then put(p, s) end
  end

  -- One palette entry per distinct state, air first; the marker is air.
  local states, index_of = { [0] = AIR }, { [AIR] = 0 }
  local function index(s)
    if name_of(s) == FILTER_ME then s = AIR end
    local n = index_of[s]
    if not n then
      n = #states + 1
      states[n], index_of[s] = s, n
    end
    return n
  end

  local s = { name = file or "Unnamed", author = "", version = "MCEdit", data_version = nil, regions = {} }
  -- The cell-by-cell part, which grows with the schematic's grass, dirt,
  -- doors, plants and banners, runs a slice a tick from place.step: true
  -- once `regions` is filled in.
  local k, cells, written = 1, nil, 1
  function s.prepare()
    local stop = torch.time.now() + SLICE
    while k <= #todo do
      fix(todo[k])
      k += 1
      if k % CHECK_EVERY == 0 and torch.time.now() > stop then return false end
    end
    if not cells then
      local map = {}
      for v in pairs(used) do map[v] = index(resolve(v)) end
      cells = raw:remap(map)
    end
    while written <= #order do
      local p = order[written]
      cells:set(p, index(fixed[p]))
      written += 1
      if written % CHECK_EVERY == 0 and torch.time.now() > stop then return false end
    end
    s.regions = { sponge.region(states, w, h, l, function() return cells end) }
    s.prepare = nil
    return true
  end
  return s
end

return mcedit
