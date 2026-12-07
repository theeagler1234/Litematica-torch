-- Builds the placement with /fill and /setblock, as the player, at a set
-- number of commands a second spread over the 20 ticks.
--
-- Planning is a greedy box merge per region: from each block not yet
-- covered, in y, z, x order, the box grows along x while the block repeats,
-- then along z while whole rows repeat, then along y while whole layers
-- repeat. One pass over the region, no search: an estimate of where /fill
-- pays, not the fewest commands. A box of one block is a /setblock.
--
-- Commands go out while planning is still running, a few thousand blocks of
-- planning a tick, so a large schematic starts building at once.
local torch = require("torch")
local place = require("place")
local S = require("state")

local build = {}

-- Vanilla's `max_block_modifications` gamerule default (GameRules.java,
-- `MAX_BLOCK_MODIFICATIONS`, 32768): the most blocks one /fill may change.
local FILL_MAX = 32768
local SLICE = 0.008
local CHECK = 256
-- The longest command torch.game.command takes, slash included.
local COMMAND_MAX = 256
-- The engine sends at most 8 commands a tick, so 160 a second.
build.RATE_MAX = 160
-- Volumes past this are refused: the planner keeps two bytes a block in
-- Lua's 64 MiB.
local VOLUME_MAX = 8 * 1024 * 1024
-- Marks a block as nothing to place: air, or already covered by a box.
local SKIP = 0xFFFF

-- Blocks a command never places: structure void, which in a structure means
-- "leave the world as it is". Air is placed like any block, so the build
-- clears what stands where the schematic is empty.
local NOTHING = {
  ["minecraft:structure_void"] = true,
}

-- The air variants, all sent as plain air: one state, so they merge into
-- the same boxes.
local AIR = {
  ["minecraft:cave_air"] = true,
  ["minecraft:void_air"] = true,
}

-- The job, or nil: { place, origin, co, queue, head, tail, sent, planned,
-- skipped, acc, paused, region, regions }. `queue[head..tail]` waits to be
-- sent; sent lines are set to nil, so the length operator is never used on it.
local job = nil

-- A palette entry (a state string, or Litematica's { Name, Properties }) as
-- the state string /setblock takes, properties sorted.
local function state_string(entry)
  if type(entry) == "string" then return entry end
  if type(entry) ~= "table" or type(entry.Name) ~= "string" then return nil end
  local props = entry.Properties
  if type(props) ~= "table" then return entry.Name end
  local keys = {}
  for k in pairs(props) do table.insert(keys, k) end
  if #keys == 0 then return entry.Name end
  table.sort(keys)
  local parts = {}
  for _, k in ipairs(keys) do table.insert(parts, k .. "=" .. tostring(props[k])) end
  return entry.Name .. "[" .. table.concat(parts, ",") .. "]"
end

-- Whether commands can be sent: true, or false and why. torch.game.command
-- sends in every game mode, and the op level is never a block, only
-- `build.op_warning`: the server checks it for every command. Kept as the
-- one place a build is held, so a future condition needs no new call sites.
function build.allowed()
  return true
end

-- A short line when the client does not see op level 2 or higher, else nil.
function build.op_warning()
  local level = torch.player.oplevel
  if level == nil then return "op level unknown" end
  if level < 2 then return string.format("op level %d: server may refuse", level) end
  return nil
end

local function pace()
  local now = torch.time.now()
  if now - job.slice >= SLICE or now < job.slice then
    coroutine.yield()
  end
end

-- Plan one region into `job.queue`.
local function plan_region(r)
  local spec = r.ghost()
  local sx, sy, sz = r.size.x, r.size.y, r.size.z
  local volume = sx * sy * sz
  if volume == 0 then return end
  if volume > VOLUME_MAX then
    torch.chat.print(string.format("[Litematica] Build: region %s has %d blocks, past %d; skipped",
      r.name, volume, VOLUME_MAX))
    job.total -= volume
    return
  end

  -- The palette as command states, SKIP for structure void and what cannot
  -- be read. Every air variant shares one palette index, the first seen, so
  -- cave air and air next to each other merge into one box.
  local states, palette = {}, spec.palette
  if #palette > SKIP then
    torch.chat.print("[Litematica] Build: region " .. r.name .. " has too many states; skipped")
    job.total -= volume
    return
  end
  local remap, air_index = {}, nil
  for i, entry in ipairs(palette) do
    local s = state_string(entry)
    local id = s and s:match("^[^%[]+")
    if id and AIR[id] then s, id = "minecraft:air", "minecraft:air" end
    if s and not NOTHING[id] then
      if id == "minecraft:air" then
        air_index = air_index or (i - 1)
        remap[i - 1] = air_index
        states[air_index] = "minecraft:air"
      else
        remap[i - 1] = i - 1
        states[i - 1] = s
      end
    end
  end

  -- One palette index a block, two bytes each, SKIP where nothing goes.
  local idx = spec.bits and spec.blocks:unpack(spec.bits, volume, spec.spanning ~= false) or spec.blocks
  local cells = buffer.create(volume * 2)
  local work, voids = 0, 0
  local function step(n)
    work += n
    if work >= CHECK then
      work = 0
      pace()
    end
  end
  for i = 0, volume - 1 do
    local v = remap[idx:get(i + 1) or 0]
    buffer.writeu16(cells, i * 2, v or SKIP)
    -- Structure void (or a state that cannot be read) is never sent, so it
    -- is not part of the total the progress bar fills towards.
    if not v then
      job.total -= 1
      voids += 1
    end
    step(1)
  end

  local o = (place.bounds(r))
  local layer = sx * sz
  local function at(x, y, z) return (x + z * sx + y * layer) * 2 end
  local function get(x, y, z) return buffer.readu16(cells, at(x, y, z)) end

  -- Queue one box, `weight` blocks towards the progress bar.
  local function emit(x, y, z, x2, y2, z2, state, weight)
    local line
    if x2 == x and y2 == y and z2 == z then
      line = string.format("setblock %d %d %d %s", o.x + x, o.y + y, o.z + z, state)
    else
      line = string.format("fill %d %d %d %d %d %d %s",
        o.x + x, o.y + y, o.z + z, o.x + x2, o.y + y2, o.z + z2, state)
    end
    if #line + 1 > COMMAND_MAX then
      -- Never sent: out of the total, so the bar can still reach 100%.
      job.skipped += 1
      job.total -= weight
    else
      job.tail += 1
      job.queue[job.tail] = line
      job.sizes[job.tail] = weight
      job.planned += weight
    end
  end

  -- The greedy merge over every cell not yet SKIP, starting boxes only on
  -- `only` when it is given. Each box found is marked SKIP and handed to
  -- `found(x, y, z, x2, y2, z2, v)`.
  local function greedy(only, found)
    for y = 0, sy - 1 do
      for z = 0, sz - 1 do
        for x = 0, sx - 1 do
          local v = get(x, y, z)
          step(1)
          if v ~= SKIP and (only == nil or v == only) then
            -- Along x.
            local x2 = x
            while x2 + 1 < sx and x2 - x + 2 <= FILL_MAX and get(x2 + 1, y, z) == v do x2 += 1 end
            local w = x2 - x + 1
            step(w)
            -- Along z, a whole row at a time.
            local z2 = z
            while z2 + 1 < sz and w * (z2 - z + 2) <= FILL_MAX do
              local row = true
              for xi = x, x2 do
                if get(xi, y, z2 + 1) ~= v then row = false break end
              end
              step(w)
              if not row then break end
              z2 += 1
            end
            local area = w * (z2 - z + 1)
            -- Along y, a whole layer at a time.
            local y2 = y
            while y2 + 1 < sy and area * (y2 - y + 2) <= FILL_MAX do
              local full = true
              for zi = z, z2 do
                for xi = x, x2 do
                  if get(xi, y2 + 1, zi) ~= v then full = false break end
                end
                step(w)
                if not full then break end
              end
              if not full then break end
              y2 += 1
            end
            -- Covered: nothing else starts or grows into these.
            for yi = y, y2 do
              for zi = z, z2 do
                for xi = x, x2 do buffer.writeu16(cells, at(xi, yi, zi), SKIP) end
                step(w)
              end
            end
            found(x, y, z, x2, y2, z2, v)
          end
        end
      end
    end
  end

  -- Air first, by whichever costs fewer commands: the greedy air boxes, or
  -- clearing the whole region in the largest boxes /fill allows. The air
  -- boxes are counted, not sent, until the cheaper one is known, and
  -- counting stops once they pass the clear's cost, since clearing has won.
  if air_index then
    -- The clear's boxes: as wide, then as deep, then as tall as the limit lets.
    local bx = math.min(sx, FILL_MAX)
    local bz = math.min(sz, math.max(1, FILL_MAX // bx))
    local by = math.min(sy, math.max(1, FILL_MAX // (bx * bz)))
    local nx, nz, ny = math.ceil(sx / bx), math.ceil(sz / bz), math.ceil(sy / by)
    local clear_cost = nx * nz * ny
    -- A clear would wipe the structure void too, which must keep the world
    -- as it is: with any in the region, only the air boxes will do.
    if voids > 0 then clear_cost = math.huge end

    local boxes, air_cells, over = {}, 0, false
    greedy(air_index, function(x, y, z, x2, y2, z2)
      air_cells += (x2 - x + 1) * (y2 - y + 1) * (z2 - z + 1)
      if not over then
        table.insert(boxes, { x, y, z, x2, y2, z2 })
        if #boxes > clear_cost then
          over = true
          boxes = nil
        end
      end
    end)

    -- Top down, so terrain cleared above cannot fall into space cleared below.
    if over then
      local weight = air_cells / clear_cost
      for iy = ny - 1, 0, -1 do
        for iz = 0, nz - 1 do
          for ix = 0, nx - 1 do
            local x, y, z = ix * bx, iy * by, iz * bz
            emit(x, y, z, math.min(x + bx, sx) - 1, math.min(y + by, sy) - 1, math.min(z + bz, sz) - 1,
              "minecraft:air", weight)
          end
        end
      end
      job.cleared += 1
    else
      for i = #boxes, 1, -1 do
        local b = boxes[i]
        emit(b[1], b[2], b[3], b[4], b[5], b[6], "minecraft:air",
          (b[4] - b[1] + 1) * (b[5] - b[2] + 1) * (b[6] - b[3] + 1))
      end
    end
  end

  -- Then every other block, bottom up, so sand and gravel have their support.
  greedy(nil, function(x, y, z, x2, y2, z2, v)
    emit(x, y, z, x2, y2, z2, states[v], (x2 - x + 1) * (y2 - y + 1) * (z2 - z + 1))
  end)
end

-- Start building the current placement. Returns true, or false and why.
function build.start()
  local p = S.place
  if not p then return false, "no schematic placed" end
  local ok, why = build.allowed()
  if not ok then return false, why end
  -- Every block of every region, less what planning finds it will never
  -- send: what the progress bar fills towards, known before planning ends.
  local total = 0
  for _, r in ipairs(p.schem.regions) do total += r.size.x * r.size.y * r.size.z end
  job = {
    place = p,
    origin = { x = p.origin.x, y = p.origin.y, z = p.origin.z },
    queue = {}, sizes = {}, head = 1, tail = 0, sent = 0, planned = 0, skipped = 0, acc = 0,
    total = total, done_blocks = 0, cleared = 0, blocked = nil,
    paused = false, regions = #p.schem.regions, region = 0, slice = 0,
  }
  job.co = coroutine.create(function()
    for i, r in ipairs(p.schem.regions) do
      job.region = i
      plan_region(r)
    end
  end)
  torch.chat.print("[Litematica] Build started: " .. p.schem.name)
  return true
end

function build.cancel(why)
  if not job then return end
  if why then torch.chat.print("[Litematica] Build stopped: " .. why) end
  job = nil
end

function build.pause(on)
  if job then job.paused = on end
end

-- `nil` with no job, else { planning, paused, sent, queued, total, skipped,
-- region, regions, fraction }. `total` is the command count once planning
-- has finished, nil before. `fraction` (0 to 1) is blocks sent over blocks
-- to send, which is known from the start, so it never jumps back.
function build.status()
  if not job then return nil end
  local queued = job.tail - job.head + 1
  return {
    planning = job.co ~= nil,
    paused = job.paused,
    -- Why it is waiting by itself (out of creative), or nil.
    blocked = job.blocked,
    sent = job.sent,
    queued = queued,
    total = job.co == nil and (job.sent + queued) or nil,
    skipped = job.skipped,
    region = job.region,
    regions = job.regions,
    fraction = job.total > 0 and math.clamp(job.done_blocks / job.total, 0, 1) or 0,
  }
end

-- Run once a tick: plan a slice, then send `rate / 20` commands, the
-- fraction carried to the next tick so `rate` a second is kept exactly.
-- Returns true on the tick the job ends.
function build.tick(rate)
  if not job then return false end
  local p = S.place
  if p ~= job.place or p.origin.x ~= job.origin.x or p.origin.y ~= job.origin.y or p.origin.z ~= job.origin.z then
    build.cancel("the placement moved or was removed")
    return true
  end
  if job.paused then return false end
  -- Blocked (out of creative) is not the player's Pause: it lifts by itself
  -- on the first tick it no longer holds.
  local ok, why = build.allowed()
  if not ok then
    if job.blocked ~= why then
      job.blocked = why
      torch.chat.print("[Litematica] Build waiting: " .. why)
    end
    return false
  end
  if job.blocked then
    job.blocked = nil
    torch.chat.print("[Litematica] Build resumed")
  end

  if job.co then
    if coroutine.status(job.co) == "dead" then
      build.cancel("planning ran past the mod time limit; see the mod log")
      return true
    end
    job.slice = torch.time.now()
    local resumed, err = coroutine.resume(job.co)
    if not resumed then
      build.cancel("planning failed: " .. tostring(err))
      return true
    end
    if coroutine.status(job.co) == "dead" then job.co = nil end
  end

  job.acc += math.clamp(rate, 1, build.RATE_MAX) / 20
  local n = math.floor(job.acc)
  job.acc -= n
  while n > 0 and job.head <= job.tail do
    -- `false` is the engine's queue being full: try the same line next
    -- tick.
    if not torch.game.command(job.queue[job.head]) then
      job.acc = 0
      break
    end
    job.done_blocks += job.sizes[job.head]
    job.queue[job.head] = nil
    job.sizes[job.head] = nil
    job.head += 1
    job.sent += 1
    n -= 1
  end

  if not job.co and job.head > job.tail then
    local more = job.skipped > 0 and string.format(" (%d too long to send, skipped)", job.skipped) or ""
    local clear = job.cleared > 0 and string.format(", %d region(s) cleared in bulk", job.cleared) or ""
    -- A bulk clear's weight is a share of its air, not a whole number.
    torch.chat.print(string.format("[Litematica] Build done: %d commands, %d blocks%s%s",
      job.sent, math.floor(job.planned + 0.5), clear, more))
    job = nil
    return true
  end
  return false
end

return build
