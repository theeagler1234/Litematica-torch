-- The selection in the world, as torch.render nodes rebuilt when it changes.
local torch = require("torch")
local sel = require("sel")
local place = require("place")
local S = require("state")

local view = {}
local nodes = {}

local BOX = 0x18FFFFFF
local CURRENT = 0x283399FF
local CORNER1 = 0x60FF3333
local CORNER2 = 0x603366FF
local MOVING = 0x80FFFF00
local PLACEMENT = 0x1433FF66
local PLACEMENT_MOVING = 0x30FFFF00
local ORIGIN = 0x80FF33FF

local function block_box(p, color, through)
  return torch.render.box {
    min = { p.x, p.y, p.z }, max = { p.x + 1, p.y + 1, p.z + 1 },
    color = color, outline = true, through = through,
  }
end

function view.clear()
  for _, n in ipairs(nodes) do n:remove() end
  nodes = {}
end

local function draw_placement(through)
  local p = S.place
  if not p then return end
  local moving = S.sel and S.sel.part == "placement"
  for _, r in ipairs(p.schem.regions) do
    local lo, hi = place.bounds(r)
    table.insert(nodes, torch.render.box {
      min = { lo.x, lo.y, lo.z }, max = { hi.x, hi.y, hi.z },
      color = moving and PLACEMENT_MOVING or PLACEMENT, outline = true, through = through,
    })
  end
  table.insert(nodes, block_box(p.origin, ORIGIN, through))
end

function view.draw(through)
  view.clear()
  draw_placement(through)
  local s = S.sel
  if not s then return end
  for i, b in ipairs(s.boxes) do
    local lo, hi = sel.bounds(b)
    local current = i == s.current
    table.insert(nodes, torch.render.box {
      min = { lo.x, lo.y, lo.z }, max = { hi.x + 1, hi.y + 1, hi.z + 1 },
      color = current and CURRENT or BOX, outline = true, through = through,
    })
    if current then
      local c1 = (s.part == "corner1") and MOVING or CORNER1
      local c2 = (s.part == "corner2") and MOVING or CORNER2
      table.insert(nodes, block_box(b.c1, c1, through))
      table.insert(nodes, block_box(b.c2, c2, through))
    end
  end
end

return view
