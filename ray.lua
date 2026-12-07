-- The first non-air block along the player's look, by stepping block to block
-- (Amanatides and Woo) and asking torch.world.block for each.
local torch = require("torch")

local AIR = { ["minecraft:air"] = true, ["minecraft:cave_air"] = true, ["minecraft:void_air"] = true }
-- Passed through as vanilla's pick does (`ClipContext.Fluid.NONE`).
local FLUID = { ["minecraft:water"] = true, ["minecraft:lava"] = true, ["minecraft:bubble_column"] = true }

local ray = {}

function ray.is_air(id)
  return id == nil or AIR[id] == true
end

-- The block hit within `range`, and the empty block in front of it (the one
-- the ray passed through last), or nil. `sneaking` lowers the eye to 1.27.
function ray.cast(range, sneaking)
  local p = torch.player
  local eye = { p.x, p.y + (sneaking and 1.27 or 1.62), p.z }
  local yaw, pitch = math.rad(p.yaw), math.rad(p.pitch)
  local d = { -math.sin(yaw) * math.cos(pitch), -math.sin(pitch), math.cos(yaw) * math.cos(pitch) }
  local cell, step, t_max, t_delta = {}, {}, {}, {}
  for i = 1, 3 do
    cell[i] = math.floor(eye[i])
    if d[i] > 0 then
      step[i] = 1
      t_max[i] = (cell[i] + 1 - eye[i]) / d[i]
    elseif d[i] < 0 then
      step[i] = -1
      t_max[i] = (eye[i] - cell[i]) / -d[i]
    else
      step[i] = 0
      t_max[i] = math.huge
    end
    t_delta[i] = d[i] ~= 0 and math.abs(1 / d[i]) or math.huge
  end
  local before = { x = cell[1], y = cell[2], z = cell[3] }
  local t = 0
  while t <= range do
    local id = torch.world.block(cell[1], cell[2], cell[3])
    if not ray.is_air(id) and not FLUID[id] then
      return { x = cell[1], y = cell[2], z = cell[3], id = id }, before
    end
    before = { x = cell[1], y = cell[2], z = cell[3] }
    local a = 1
    if t_max[2] < t_max[a] then a = 2 end
    if t_max[3] < t_max[a] then a = 3 end
    t = t_max[a]
    t_max[a] += t_delta[a]
    cell[a] += step[a]
  end
  return nil
end

return ray
