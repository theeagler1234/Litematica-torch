-- The placement's regions as torch.ghost regions: made once per placement,
-- then moved and restyled with it.
local torch = require("torch")
local place = require("place")
local S = require("state")

local ghost = {}
local handles = {}
local made_for = nil
-- The placement origin the handles were last made or moved for.
local made_at = nil

function ghost.clear()
  for _, h in pairs(handles) do h:remove() end
  handles = {}
  made_for = nil
  made_at = nil
end

local function same(a, b)
  return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end

-- The current placement's handles as a list, for torch.build.start, and how
-- many regions have none (they could not be made); nil when there are none
-- or they lag behind the placement (made for another one, or not yet moved
-- to where it is now).
function ghost.handles()
  local p = S.place
  if not p or made_for ~= p or not same(made_at, p.origin) then return nil end
  local list, without = {}, 0
  for i = 1, #p.schem.regions do
    if handles[i] then table.insert(list, handles[i]) else without += 1 end
  end
  if #list == 0 then return nil end
  return list, without
end

local function report(r, unknown)
  if #unknown == 0 then return end
  local more = unknown.more and string.format(" and %d more", unknown.more) or ""
  torch.chat.print(string.format("[Litematica] %s: blocks this client does not know, left out: %s%s",
    r.name, table.concat(unknown, ", "), more))
end

local function make(p, opts)
  for i, r in ipairs(p.schem.regions) do
    local ok, spec = pcall(r.ghost)
    if ok then
      spec.origin = (place.bounds(r))
      spec.size = r.size
      spec.alpha = opts.alpha
      spec.range = opts.range
      local added, h, unknown = pcall(torch.ghost.add, spec)
      if added then
        handles[i] = h
        report(r, unknown)
      else
        torch.chat.print("[Litematica] No ghost blocks for " .. r.name .. ": " .. tostring(h))
      end
    else
      torch.chat.print("[Litematica] No ghost blocks for " .. r.name .. ": " .. tostring(spec))
    end
  end
end

-- Every region's counts joined: { missing = { [block] = n }, wrong, built,
-- inrange, sections }, or nil with no ghost regions.
function ghost.stats()
  local out
  for _, h in pairs(handles) do
    local st = h:stats()
    if st then
      out = out or { missing = {}, wrong = 0, built = 0, inrange = 0, sections = 0 }
      for id, n in pairs(st.missing) do out.missing[id] = (out.missing[id] or 0) + n end
      for _, k in ipairs({ "wrong", "built", "inrange", "sections" }) do out[k] += st[k] end
    end
  end
  return out
end

-- `opts`: { on, alpha (0 to 1), range (chunks) }.
function ghost.sync(opts)
  local p = S.place
  if not p or not opts.on then
    ghost.clear()
    return
  end
  if made_for ~= p then
    ghost.clear()
    made_for = p
    make(p, opts)
    made_at = { x = p.origin.x, y = p.origin.y, z = p.origin.z }
    return
  end
  for i, h in pairs(handles) do
    h:set { origin = (place.bounds(p.schem.regions[i])), alpha = opts.alpha, range = opts.range }
  end
  made_at = { x = p.origin.x, y = p.origin.y, z = p.origin.z }
end

return ghost
