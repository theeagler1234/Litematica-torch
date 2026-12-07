-- Builds the placement by hand: the client's AutoBuild module, given the
-- placement's ghost regions through torch.build, places the missing blocks
-- from the inventory and breaks the wrong ones. How it walks, reaches and
-- picks blocks is AutoBuild's own settings in the click GUI.
--
-- Kept apart from build.lua, which plans and sends commands: this file plans
-- nothing, it only starts, holds and stops the Rust builder and reads its
-- status.
local torch = require("torch")
local ghost = require("ghost")
local mats = require("mats")
local S = require("state")

local handbuild = {}

-- The running hand build, or nil: { place, origin, ticks }.
local job = nil

-- A build's status from the one it replaced can show for the tick it
-- starts on; `done` is believed from this many ticks after the start.
local SETTLE = 2

local LABEL = {
  scanning = "Scanning", placing = "Placing", breaking = "Breaking", walking = "Walking",
  paused = "Paused", waiting = "Waiting", done = "Done",
}

-- Whether a hand build can start: true, or false and why. `ghosts_on` is the
-- Ghosts setting: the regions handed to the builder exist only while it is on.
function handbuild.allowed(ghosts_on)
  if not S.place then return false, "no schematic placed" end
  if not ghosts_on then return false, "turn on Ghosts first" end
  if not ghost.handles() then return false, "ghost blocks not made yet" end
  return true
end

-- Start building the current placement. Returns true, or false and why.
function handbuild.start(ghosts_on)
  local ok, why = handbuild.allowed(ghosts_on)
  if not ok then return false, why end
  local list, without = ghost.handles()
  local started, refused = torch.build.start(list)
  if not started then return false, refused end
  local p = S.place
  job = { place = p, origin = { x = p.origin.x, y = p.origin.y, z = p.origin.z }, ticks = 0 }
  torch.chat.print("[Litematica] Hand build started: " .. p.schem.name)
  if without > 0 then
    torch.chat.print(string.format("[Litematica] %d region(s) have no ghost blocks and are left out", without))
  end
  return true
end

function handbuild.cancel(why)
  if not job then return end
  job = nil
  torch.build.stop()
  if why then torch.chat.print("[Litematica] Hand build stopped: " .. why) end
end

function handbuild.pause(on)
  if not job then return end
  if on then torch.build.pause() else torch.build.resume() end
end

function handbuild.running()
  return job ~= nil
end

-- nil with no hand build, else torch.build.status() with `label` and
-- `fraction` (0 to 1) added.
function handbuild.status()
  if not job then return nil end
  local st = torch.build.status()
  if not st then return nil end
  st.label = LABEL[st.state] or st.state
  -- Placed and broken over those plus what is left. `left` counts the cells
  -- found wrong so far and grows while the builder scans, so the denominator
  -- grows with it and the fraction can move back until the scan is over.
  st.done = st.placed + st.broken
  st.all = st.done + st.left
  st.fraction = st.all > 0 and math.clamp(st.done / st.all, 0, 1) or 0
  return st
end

-- The items the inventory lacks, most needed first, at most `n`:
-- { { id, n }, ... }.
function handbuild.missing(st, n)
  local list = {}
  for id, count in pairs(st.missing) do table.insert(list, { id = id, n = count }) end
  table.sort(list, function(a, b) return a.n > b.n or (a.n == b.n and a.id < b.id) end)
  while #list > n do table.remove(list) end
  return list
end

-- One line for the HUD while waiting: the item short for the most cells,
-- else the builder's note, else nil.
function handbuild.waiting_line(st)
  local top = handbuild.missing(st, 1)[1]
  if top then
    local more = 0
    for _ in pairs(st.missing) do more += 1 end
    local rest = more > 1 and string.format(" +%d more", more - 1) or ""
    return string.format("Need %s x%d%s", mats.pretty(top.id), top.n, rest)
  end
  if st.note ~= "" then return st.note end
  return nil
end

-- Run once a tick. Returns true on the tick the hand build ends.
function handbuild.tick()
  if not job then return false end
  job.ticks += 1
  local p = S.place
  if p ~= job.place or p.origin.x ~= job.origin.x or p.origin.y ~= job.origin.y or p.origin.z ~= job.origin.z then
    handbuild.cancel("the placement moved or was removed")
    return true
  end
  local st = torch.build.status()
  if not st then return false end
  if st.state == "done" and job.ticks >= SETTLE then
    job = nil
    torch.build.stop()
    local skipped = st.skipped > 0 and string.format(", %d given up on", st.skipped) or ""
    torch.chat.print(string.format("[Litematica] Hand build done: %d placed, %d broken%s",
      st.placed, st.broken, skipped))
    return true
  end
  if not st.on then
    job = nil
    torch.chat.print("[Litematica] Hand build stopped: AutoBuild is off (switched off, or held back by the profile)")
    return true
  end
  return false
end

return handbuild
