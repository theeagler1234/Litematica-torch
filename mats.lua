-- The material list: every block in the selection counted, a few thousand
-- blocks a tick, then compared with the player's inventory.
local torch = require("torch")
local sel = require("sel")
local ray = require("ray")
local S = require("state")

local mats = {}

-- The most blocks a scan takes on; past it the player is told to shrink it.
mats.MAX_VOLUME = 4000000

-- Blocks whose item has another name. Without full block states
-- (torch.world.block gives the id alone) the two halves of a door or a bed
-- both count; HALVES divides them back.
local ITEM = {
  ["minecraft:wall_torch"] = "minecraft:torch",
  ["minecraft:soul_wall_torch"] = "minecraft:soul_torch",
  ["minecraft:redstone_wall_torch"] = "minecraft:redstone_torch",
  ["minecraft:redstone_wire"] = "minecraft:redstone",
  ["minecraft:tripwire"] = "minecraft:string",
  ["minecraft:cave_vines"] = "minecraft:glow_berries",
  ["minecraft:cave_vines_plant"] = "minecraft:glow_berries",
  ["minecraft:sweet_berry_bush"] = "minecraft:sweet_berries",
  ["minecraft:carrots"] = "minecraft:carrot",
  ["minecraft:potatoes"] = "minecraft:potato",
  ["minecraft:beetroots"] = "minecraft:beetroot_seeds",
  ["minecraft:wheat"] = "minecraft:wheat_seeds",
  ["minecraft:cocoa"] = "minecraft:cocoa_beans",
  ["minecraft:farmland"] = "minecraft:dirt",
  ["minecraft:dirt_path"] = "minecraft:dirt",
  ["minecraft:kelp_plant"] = "minecraft:kelp",
  ["minecraft:bamboo_sapling"] = "minecraft:bamboo",
  ["minecraft:big_dripleaf_stem"] = "minecraft:big_dripleaf",
  ["minecraft:twisting_vines_plant"] = "minecraft:twisting_vines",
  ["minecraft:weeping_vines_plant"] = "minecraft:weeping_vines",
}

local SKIP = {
  ["minecraft:water"] = true, ["minecraft:lava"] = true, ["minecraft:fire"] = true,
  ["minecraft:soul_fire"] = true, ["minecraft:bubble_column"] = true,
  ["minecraft:nether_portal"] = true, ["minecraft:end_portal"] = true,
  ["minecraft:end_gateway"] = true, ["minecraft:piston_head"] = true,
  ["minecraft:moving_piston"] = true, ["minecraft:frosted_ice"] = true,
  -- What a swap to Skip becomes: no block, so no item.
  ["minecraft:structure_void"] = true,
}

local HALVES = {
  ["minecraft:tall_grass"] = true, ["minecraft:large_fern"] = true, ["minecraft:sunflower"] = true,
  ["minecraft:lilac"] = true, ["minecraft:rose_bush"] = true, ["minecraft:peony"] = true,
  ["minecraft:tall_seagrass"] = true, ["minecraft:pitcher_plant"] = true,
}

local function item_of(id)
  if ITEM[id] then return ITEM[id] end
  local wall = id:gsub("_wall_sign$", "_sign"):gsub("_wall_hanging_sign$", "_hanging_sign")
    :gsub("_wall_banner$", "_banner"):gsub("_wall_head$", "_head"):gsub("_wall_skull$", "_skull")
    :gsub("_wall_fan$", "_fan")
  if wall:match("^minecraft:potted_") then return "minecraft:flower_pot" end
  return wall
end

local function halved(id)
  return HALVES[id] or id:match("_door$") ~= nil or id:match("_bed$") ~= nil
end

-- Start counting the selection. False and why when it is too big or empty.
function mats.start(per_tick)
  local s = S.sel
  if not s or #s.boxes == 0 then return false, "no selection" end
  local volume = sel.volume(s)
  if volume > mats.MAX_VOLUME then
    return false, string.format("%d blocks; at most %d", volume, mats.MAX_VOLUME)
  end
  local boxes = {}
  for _, b in ipairs(s.boxes) do table.insert(boxes, b) end
  S.scan = {
    done = 0, total = volume, counts = {}, missing = 0,
    co = coroutine.create(function(counts, scan)
      local n = 0
      for _, b in ipairs(boxes) do
        local lo, hi = sel.bounds(b)
        for y = lo.y, hi.y do
          for z = lo.z, hi.z do
            for x = lo.x, hi.x do
              local id = torch.world.block(x, y, z)
              if id == nil then
                scan.missing += 1
              elseif not ray.is_air(id) and not SKIP[id] then
                counts[id] = (counts[id] or 0) + 1
              end
              scan.done += 1
              n += 1
              if n >= per_tick then
                n = 0
                coroutine.yield()
              end
            end
          end
        end
      end
    end),
  }
  return true
end

-- Block id -> count as item id -> count, air and the blocks with no item left out.
function mats.items(blocks)
  local items = {}
  for id, n in pairs(blocks) do
    if not ray.is_air(id) and not SKIP[id] then
      local item = item_of(id)
      if halved(id) then n = math.ceil(n / 2) end
      items[item] = (items[item] or 0) + n
    end
  end
  return items
end

-- One tick of the scan; true when it has just finished.
function mats.step()
  local scan = S.scan
  if not scan then return false end
  local ok, err = coroutine.resume(scan.co, scan.counts, scan)
  if not ok then
    S.scan = nil
    error(err)
  end
  if coroutine.status(scan.co) == "dead" then
    S.counts = { items = mats.items(scan.counts), missing = scan.missing, total = scan.total, source = "selection" }
    S.scan = nil
    return true
  end
  return false
end

function mats.progress()
  local scan = S.scan
  return scan and math.floor(scan.done * 100 / math.max(scan.total, 1)) or nil
end

local function have()
  local out = {}
  local function add(it)
    if it then out[it.id] = (out[it.id] or 0) + it.count end
  end
  for i = 1, 36 do add(torch.inventory.slot(i)) end
  add(torch.inventory.offhand())
  return out
end

local function pretty(id)
  local name = id:gsub("^minecraft:", ""):gsub("_", " ")
  return (name:gsub("^%l", string.upper))
end

-- The rows of the material list screen for counts `c`, most needed first.
function mats.rows(c, icons)
  if not c then return {} end
  local inv = have()
  local list = {}
  for id, n in pairs(c.items) do table.insert(list, { id = id, n = n }) end
  table.sort(list, function(a, b) return a.n > b.n or (a.n == b.n and a.id < b.id) end)
  local rows = {}
  for _, e in ipairs(list) do
    local got = inv[e.id] or 0
    table.insert(rows, {
      text = pretty(e.id),
      detail = string.format("%d / %d", math.min(got, e.n), e.n),
      color = got >= e.n and 0x55FF55 or 0xFF6666,
      item = icons and e.id or nil,
      id = e.id,
    })
  end
  return rows
end

mats.have = have
mats.pretty = pretty

return mats
