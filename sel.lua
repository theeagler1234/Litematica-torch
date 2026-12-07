-- An area selection: a name, boxes of two corners each, and which box and
-- which part of it (corner 1, corner 2, or the whole box) moves.
local torch = require("torch")
local sel = {}

local PARTS = { "box", "corner1", "corner2" }

function sel.new(name)
  return { name = name or "Unnamed", boxes = {}, current = 0, part = "corner1" }
end

local function copy(p)
  return { x = p.x, y = p.y, z = p.z }
end

function sel.box(s)
  return s.boxes[s.current]
end

-- Set corner `which` (1 or 2) of the current box, making a box if none.
function sel.set_corner(s, which, p)
  local b = sel.box(s)
  if not b then
    b = { c1 = copy(p), c2 = copy(p) }
    table.insert(s.boxes, b)
    s.current = #s.boxes
  end
  if which == 1 then b.c1 = copy(p) else b.c2 = copy(p) end
end

function sel.add_box(s, p)
  table.insert(s.boxes, { c1 = copy(p), c2 = copy(p) })
  s.current = #s.boxes
end

function sel.remove_box(s, i)
  table.remove(s.boxes, i)
  if i < s.current or s.current > #s.boxes then s.current -= 1 end
end

-- The next part to move; "placement" is one when a schematic is placed.
function sel.cycle_part(s, placed)
  local parts = { table.unpack(PARTS) }
  if placed then table.insert(parts, "placement") end
  for i, p in ipairs(parts) do
    if p == s.part then
      s.part = parts[i % #parts + 1]
      return
    end
  end
  s.part = "box"
end

-- The min and max block of a box, inclusive.
function sel.bounds(b)
  return {
    x = math.min(b.c1.x, b.c2.x), y = math.min(b.c1.y, b.c2.y), z = math.min(b.c1.z, b.c2.z),
  }, {
    x = math.max(b.c1.x, b.c2.x), y = math.max(b.c1.y, b.c2.y), z = math.max(b.c1.z, b.c2.z),
  }
end

function sel.size(b)
  local lo, hi = sel.bounds(b)
  return hi.x - lo.x + 1, hi.y - lo.y + 1, hi.z - lo.z + 1
end

function sel.volume(s)
  local v = 0
  for _, b in ipairs(s.boxes) do
    local x, y, z = sel.size(b)
    v += x * y * z
  end
  return v
end

-- Move the current part `n` blocks along axis `axis` ("x", "y" or "z").
function sel.nudge(s, axis, n)
  local b = sel.box(s)
  if not b or s.part == "placement" then return false end
  if s.part ~= "corner2" then b.c1[axis] += n end
  if s.part ~= "corner1" then b.c2[axis] += n end
  return true
end

-- The axis and sign the player looks along most, as Litematica nudges.
function sel.look_axis()
  local yaw, pitch = math.rad(torch.player.yaw), math.rad(torch.player.pitch)
  if pitch < -math.rad(45) then return "y", 1 end
  if pitch > math.rad(45) then return "y", -1 end
  local dx, dz = -math.sin(yaw), math.cos(yaw)
  if math.abs(dx) > math.abs(dz) then
    return "x", dx > 0 and 1 or -1
  end
  return "z", dz > 0 and 1 or -1
end

function sel.to_json(s)
  local boxes = setmetatable({}, torch.json.array)
  for _, b in ipairs(s.boxes) do
    table.insert(boxes, { c1 = { b.c1.x, b.c1.y, b.c1.z }, c2 = { b.c2.x, b.c2.y, b.c2.z } })
  end
  return { name = s.name, boxes = boxes, current = s.current, part = s.part, version = 1 }
end

local function point(t)
  if type(t) ~= "table" then return nil end
  local x, y, z = t[1], t[2], t[3]
  if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return nil end
  return { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
end

-- A selection from its JSON form, or nil and why.
function sel.from_json(t)
  if type(t) ~= "table" or type(t.boxes) ~= "table" then
    return nil, "not a selection"
  end
  local s = sel.new(type(t.name) == "string" and t.name or "Unnamed")
  for _, b in ipairs(t.boxes) do
    local c1, c2 = point(b.c1), point(b.c2)
    if c1 and c2 then table.insert(s.boxes, { c1 = c1, c2 = c2 }) end
  end
  local current = tonumber(t.current) or #s.boxes
  s.current = math.clamp(math.floor(current), 0, #s.boxes)
  if t.part == "box" or t.part == "corner1" or t.part == "corner2" or t.part == "placement" then s.part = t.part end
  return s
end

return sel
