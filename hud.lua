-- The materials panel: what the placement still needs, from the ghost
-- regions' counts, against the inventory. Right side, below the effect icons.
local torch = require("torch")
local mats = require("mats")
local ghost = require("ghost")
local S = require("state")

local hud = {}

local ROWS = 8
local W = 170
local ROW_H = 18
local TOP = 40
local LINE = 10
local BG = 0x90000000
local DIM = 0xAAAAAA
local DONE = 0x55FF55
local SHORT = 0xFF6666

local data = nil

local function cut(s, n)
  return #s > n and s:sub(1, n - 1) .. "." or s
end

-- The Minecraft font's widths, near enough for numbers and spaces.
local function width(s)
  local _, spaces = s:gsub(" ", "")
  return #s * 6 - spaces * 2
end

function hud.update(ghosts_on)
  local p = S.place
  if not p then
    data = nil
    return
  end
  local name = p.schem.name
  if not ghosts_on then
    data = { name = name, note = "Turn on Ghost blocks to count" }
    return
  end
  local st = ghost.stats()
  if not st then
    data = { name = name, note = "Loading..." }
    return
  end
  local inv = mats.have()
  local list, left = {}, 0
  for id, n in pairs(mats.items(st.missing)) do
    local got = inv[id] or 0
    left += n
    table.insert(list, { id = id, n = n, got = got, done = got >= n })
  end
  table.sort(list, function(a, b)
    if a.done ~= b.done then return not a.done end
    if a.n ~= b.n then return a.n > b.n end
    return a.id < b.id
  end)
  local note
  if st.built < st.inrange then
    note = "Counting..."
  elseif st.inrange < st.sections then
    note = "Nearby chunks only"
  end
  data = { name = name, left = left, wrong = st.wrong, list = list, note = note }
end

local function right(x, y, s, color)
  torch.hud.text(x - width(s), y, s, color, true)
end

-- The panel init.lua declares: where it starts until moved in Edit HUD.
hud.PANEL = { label = "Materials", w = W, h = 96, anchor = "top_right", x = 4, y = TOP }

local function paint()
  local x, y = 0, 0
  local list = data.list or {}
  local shown = math.min(#list, ROWS)
  local lines = {}
  if #list > ROWS then table.insert(lines, { string.format("...and %d more", #list - ROWS), DIM }) end
  if data.left == 0 and data.wrong == 0 then table.insert(lines, { "All placed", DONE }) end
  if data.wrong and data.wrong > 0 then table.insert(lines, { string.format("%d wrong (red boxes)", data.wrong), SHORT }) end
  if data.note then table.insert(lines, { data.note, DIM }) end

  torch.hud.rect(x, y, W, 24 + shown * ROW_H + #lines * LINE, BG)
  torch.hud.text(x + 4, y + 3, cut(data.name, 16), 0xFFFFFF, true)
  if data.left then right(x + W - 4, y + 3, string.format("%d left", data.left), 0xFFFFFF) end
  right(x + W - 4, y + 13, "have / need", DIM)
  local ry = y + 22
  for i = 1, shown do
    local e = list[i]
    pcall(torch.hud.item, x + 3, ry + 1, e.id)
    local color = e.done and DONE or SHORT
    torch.hud.text(x + 22, ry + 5, cut(mats.pretty(e.id), 15), e.done and DONE or 0xFFFFFF, true)
    right(x + W - 4, ry + 5, string.format("%d / %d", math.min(e.got, e.n), e.n), color)
    ry += ROW_H
  end
  for _, l in ipairs(lines) do
    torch.hud.text(x + 4, ry + 1, l[1], l[2], true)
    ry += LINE
  end
end

-- Drawn from the panel's own top left; Edit HUD moves, scales and hides it.
function hud.draw()
  if not data then return end
  torch.hud.panel("materials", paint)
end

return hud
