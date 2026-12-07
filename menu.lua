-- The list screens: a short main menu, and one screen per section under it.
local torch = require("torch")
local sel = require("sel")
local mats = require("mats")
local store = require("store")
local place = require("place")
local build = require("build")
local handbuild = require("handbuild")
local ghost = require("ghost")
local swap = require("swap")
local S = require("state")

local menu = {}

-- The module's settings, set by init.lua.
menu.settings = nil

local BACK = { text = "< Back", id = "back", color = 0xAAAAAA }

local function size_text(b)
  local x, y, z = sel.size(b)
  return string.format("%d x %d x %d", x, y, z)
end

local function open(screen, spec)
  S.screen = screen
  torch.ui.list(spec)
end

local HEAD = 0x888888
local BAD = 0xFF5555

local function header(text)
  return { text = text, color = HEAD }
end

-- The one-screen menu: the schematic, the selection, and the HUD switch.
function menu.main()
  local s, p = S.sel, S.place
  local hud_on = menu.settings.mat_hud
  local files, why = place.files()
  local blocked = files == nil
  local rows = {}
  if blocked then
    table.insert(rows, { text = "Files are blocked", detail = "see below", color = BAD })
  end

  table.insert(rows, header("Schematic"))
  if p then
    table.insert(rows, {
      text = p.schem.name .. (#p.pending > 0 and " (counting)" or ""),
      detail = string.format("%d, %d, %d", p.origin.x, p.origin.y, p.origin.z),
      color = 0x66FF99,
      id = "placement",
      buttons = { "Here", "Remove" },
    })
  elseif S.loading then
    table.insert(rows, { text = "Loading " .. S.loading.file .. "...", color = 0xAAAAAA })
  else
    table.insert(rows, { text = "None placed", color = 0xAAAAAA })
  end
  table.insert(rows, { text = "Load...", detail = blocked and "blocked" or "choose a file", id = "files" })
  if p then
    table.insert(rows, { text = "Materials", id = "materials_schematic" })
    local swaps = 0
    for _ in pairs(p.swaps) do swaps += 1 end
    table.insert(rows, {
      text = "Swap blocks...", detail = swaps > 0 and string.format("%d swapped", swaps) or "", id = "swaps",
    })
    local st, hand = build.status(), handbuild.status()
    local detail = ""
    if st then
      detail = st.paused and "paused" or string.format("%d sent", st.sent)
    elseif hand then
      detail = string.format("by hand, %s", hand.state)
    end
    table.insert(rows, { text = "Build...", detail = detail, id = "build" })
  end

  table.insert(rows, header("Selection"))
  table.insert(rows, {
    text = "Boxes",
    detail = string.format("%d, %d blocks", #s.boxes, sel.volume(s)),
    id = "selection",
  })
  table.insert(rows, { text = "Saved...", id = "load" })

  table.insert(rows, header("Display"))
  table.insert(rows, {
    text = "HUD", detail = hud_on and "on" or "off", id = "mathud", color = hud_on and 0x55FF55 or 0xAAAAAA,
  })

  local footer
  if blocked then
    footer = why and why:find("not allowed", 1, true) and "Allow files: Mods tab, Litematica" or tostring(why)
  elseif p then
    footer = "Move it: Here, or Nudge + scroll on part placement"
  end
  open("menu", { title = "Litematica", footer = footer, rows = rows })
end

function menu.selection()
  local s = S.sel
  local rows = { BACK }
  for i, b in ipairs(s.boxes) do
    table.insert(rows, {
      text = string.format("%sBox %d", i == s.current and "> " or "  ", i),
      detail = size_text(b),
      color = i == s.current and 0x55FFFF or 0xFFFFFF,
      id = "box:" .. i,
      buttons = { "Select", "Remove" },
    })
  end
  table.insert(rows, { text = "Add box", detail = "here", id = "add" })
  table.insert(rows, { text = "Scroll moves", detail = s.part, id = "part", buttons = { "Cycle" } })
  table.insert(rows, { text = "Name", detail = s.name, id = "rename" })
  table.insert(rows, { text = "Save as...", id = "saveas" })
  local progress = mats.progress()
  table.insert(rows, {
    text = "Count",
    detail = progress and string.format("%d%%", progress) or (S.counts and "done" or ""),
    id = "materials",
  })
  table.insert(rows, { text = "Clear", color = 0xFF6666, id = "clear" })
  open("selection", {
    title = "Selection",
    footer = string.format("%d box%s, %d blocks", #s.boxes, #s.boxes == 1 and "" or "es", sel.volume(s)),
    rows = rows,
  })
end

-- `source` is "selection" (the last count) or "schematic" (the whole placement).
function menu.materials(source)
  source = source or S.materials_source or "selection"
  S.materials_source = source
  local c, counting
  if source == "schematic" then
    c = S.place and S.place.counts
    counting = S.place and #S.place.pending > 0
  else
    c = S.counts
    counting = S.scan ~= nil
  end
  local footer
  if counting then
    footer = source == "selection" and string.format("Counting... %d%%", mats.progress() or 0) or "Counting..."
  elseif not c then
    footer = "Not counted yet"
  else
    footer = string.format("%d blocks%s, have / need", c.total,
      c.missing > 0 and string.format(", %d in unloaded chunks", c.missing) or "")
  end
  local title = source == "schematic" and "Materials: schematic" or "Materials: selection"
  local rows = { BACK }
  for _, r in ipairs(mats.rows(c, true)) do table.insert(rows, r) end
  S.screen = "materials"
  if not pcall(torch.ui.list, { title = title, footer = footer, rows = rows }) then
    rows = { BACK }
    for _, r in ipairs(mats.rows(c, false)) do table.insert(rows, r) end
    torch.ui.list { title = title, footer = footer, rows = rows }
  end
end

-- Load...: the client's file card, for a .litematic or .schem. The answer is
-- `menu.file_added`. Files blocked goes back to the menu, which says why.
function menu.request()
  local ok, why = place.request()
  if ok then
    S.screen = "request"
  else
    torch.chat.print("[Litematica] Load: " .. tostring(why))
    menu.main()
  end
end

-- The two ways to build: with commands, or by hand with AutoBuild.
function menu.build()
  local rows = { BACK }
  local st, hand = build.status(), handbuild.status()
  table.insert(rows, {
    text = "With commands (op)",
    detail = st and (st.paused and "paused" or string.format("%d sent", st.sent)) or "/fill and /setblock",
    id = "commands",
  })
  table.insert(rows, {
    text = "By hand",
    detail = hand and string.format("%s %d%%", hand.label, math.floor(hand.fraction * 100)) or "from your inventory",
    id = "hand",
  })
  open("build", { title = "Build", footer = S.place and S.place.schem.name or "", rows = rows })
end

-- The command builder: a warning, what it will do, and Start, or the
-- running job's progress with Pause and Cancel.
function menu.build_commands()
  local rows = { BACK }
  local warn = 0xFFFF55
  table.insert(rows, { text = "Only run this if you are op", color = warn })
  table.insert(rows, { text = "Sends /fill and /setblock", color = 0xAAAAAA })
  local rate = math.floor(menu.settings.rate)
  table.insert(rows, { text = "Rate", detail = rate .. "/s", color = 0xAAAAAA })

  local st = build.status()
  local ok, why = build.allowed()
  if ok and handbuild.running() then ok, why = false, "a hand build is running" end
  if st then
    local what = st.planning and string.format("planning %d of %d", st.region, st.regions) or "sending"
    table.insert(rows, {
      text = st.paused and "Paused" or (st.blocked and "Waiting" or "Building"),
      detail = st.blocked and not st.paused and st.blocked or string.format("%d sent", st.sent),
      color = (st.paused or st.blocked) and warn or 0x55FF55,
    })
    table.insert(rows, { text = "Queued", detail = string.format("%d, %s", st.queued, what), color = 0xAAAAAA })
    table.insert(rows, { text = st.paused and "Resume" or "Pause", id = st.paused and "resume" or "pause" })
    table.insert(rows, { text = "Cancel", id = "cancel", color = BAD })
  elseif ok then
    table.insert(rows, { text = "Start", id = "start", color = 0x55FF55 })
  else
    table.insert(rows, { text = "Start", detail = why, color = 0x666666 })
  end
  open("build_cmd", {
    title = "Build with commands",
    footer = build.op_warning() or "Clears the area to match, air too",
    rows = rows,
  })
end

-- Items short shown on the hand build screen, most needed first.
local MISSING_ROWS = 5

-- The hand builder: what it does, and Start (greyed with the reason when it
-- cannot), or the running build's progress, what it lacks, Pause and Stop.
function menu.build_hand()
  local rows = { BACK }
  local warn, dim = 0xFFFF55, 0xAAAAAA
  table.insert(rows, { text = "Places blocks from your inventory", color = dim })
  table.insert(rows, { text = "Breaks blocks that do not match", color = dim })

  local st = handbuild.status()
  if st then
    local held = st.state == "paused" or st.state == "waiting"
    table.insert(rows, {
      text = st.label,
      detail = st.note ~= "" and st.note or string.format("%d%%", math.floor(st.fraction * 100)),
      color = held and warn or 0x55FF55,
    })
    table.insert(rows, { text = "Placed", detail = string.format("%d, %d broken", st.placed, st.broken), color = dim })
    table.insert(rows, { text = "Left", detail = string.format("%d, %d given up", st.left, st.skipped), color = dim })
    for _, e in ipairs(handbuild.missing(st, MISSING_ROWS)) do
      table.insert(rows, { text = mats.pretty(e.id), detail = string.format("%d short", e.n), color = BAD })
    end
    local paused = st.state == "paused"
    table.insert(rows, { text = paused and "Resume" or "Pause", id = paused and "resume" or "pause" })
    table.insert(rows, { text = "Stop", id = "stop", color = BAD })
  else
    local ok, why = handbuild.allowed(menu.settings.ghosts)
    if ok and build.status() then ok, why = false, "a command build is running" end
    if ok then
      table.insert(rows, { text = "Start", id = "start", color = 0x55FF55 })
    else
      table.insert(rows, { text = "Start", detail = why, color = 0x666666 })
    end
  end
  open("build_hand", {
    title = "Build by hand",
    footer = "More settings: click GUI, AutoBuild",
    rows = rows,
  })
end

-- After the palettes changed (a swap, or Light blocks): a build running
-- follows the old ones, so it stops, and the ghost regions are made again.
function menu.swapped(why)
  build.cancel(why)
  handbuild.cancel(why)
  ghost.clear()
  S.drawn = false
end

-- Swap blocks: each block in the schematic with its count, what it is
-- swapped for, and Swap (type a block), Air, Skip and Reset.
function menu.swaps()
  local p = S.place
  if not p then
    menu.main()
    return
  end
  local rows = { BACK }
  local list, counted = place.swap_rows()
  for _, e in ipairs(list) do
    local mine = p.swaps[e.key]
    local unknown = swap.unknown(p.schem)
    local t = swap.target(p.swaps, place.drop, e.key, unknown)
    local count = counted and tostring(e.n) or string.format("%d+", e.n)
    local detail = count
    if t then
      local why = unknown[e.key] and ", unknown block" or ", Light blocks off"
      detail = count .. " -> " .. swap.label(t) .. (mine and "" or why)
    end
    local buttons = { "Swap", "Air", "Skip" }
    if mine then table.insert(buttons, "Reset") end
    table.insert(rows, {
      text = mats.pretty(e.key),
      detail = detail,
      color = mine and 0x55FFFF or 0xFFFFFF,
      id = "swap:" .. e.key,
      buttons = buttons,
    })
  end
  if next(p.swaps) then table.insert(rows, { text = "Reset all", id = "swap_reset", color = BAD }) end
  open("swaps", {
    title = "Swap blocks",
    footer = counted and "Air: cleared. Skip: the world is kept there" or "Counting...",
    rows = rows,
  })
end

local function click_swap(id, action)
  local key = id:match("^swap:(.+)$")
  local changed = false
  if id == "swap_reset" then
    changed = place.clear_swaps()
  elseif key and action == "Swap" and S.place then
    S.prompt = "swap"
    S.swap_key = key
    S.swap_place = S.place
    S.screen = "prompt"
    local now = S.place.swaps[key]
    torch.ui.prompt {
      title = "Swap " .. mats.pretty(key) .. " for (block id, air or skip)",
      default = now and now:gsub("^minecraft:", "") or "",
    }
    return
  elseif key and action == "Air" then
    changed = place.set_swap(key, swap.AIR)
  elseif key and action == "Skip" then
    changed = place.set_swap(key, swap.SKIP)
  elseif key and action == "Reset" then
    changed = place.set_swap(key, nil)
  end
  if changed then menu.swapped("blocks were swapped") end
  menu.swaps()
end

function menu.load()
  local rows = { BACK }
  for _, name in ipairs(store.saved()) do
    table.insert(rows, { text = name, id = "saved:" .. name, buttons = { "Load", "Delete" } })
  end
  open("load", { title = "Saved", footer = #rows == 1 and "None yet; Boxes, Save as..." or "", rows = rows })
end

local SCREENS = {
  menu = menu.main, selection = menu.selection,
  materials = function() menu.materials() end, load = menu.load,
  build = menu.build, build_cmd = menu.build_commands, build_hand = menu.build_hand,
  swaps = menu.swaps,
}

-- Where Back goes from each screen.
local PARENT = {
  selection = "menu", load = "menu", build = "menu", build_cmd = "build", build_hand = "build", swaps = "menu",
}

function menu.refresh()
  if not torch.ui.isopen() then return end
  local f = SCREENS[S.screen]
  if f then f() end
end

local function here()
  local p = torch.player
  return { x = math.floor(p.x), y = math.floor(p.y), z = math.floor(p.z) }
end

local function changed()
  S.dirty = true
  S.drawn = false
end

local function click_selection(id, action, per_tick)
  local s = S.sel
  local i = tonumber(id:match("^box:(%d+)$"))
  if i then
    if action == "Remove" then sel.remove_box(s, i) else s.current = i end
    changed()
  elseif id == "add" then
    sel.add_box(s, here())
    changed()
  elseif id == "part" then
    sel.cycle_part(s, S.place ~= nil)
    changed()
  elseif id == "rename" or id == "saveas" then
    S.prompt = id
    S.screen = "prompt"
    torch.ui.prompt { title = id == "rename" and "Selection name" or "Save selection as", default = s.name }
    return
  elseif id == "materials" then
    if not S.scan then
      local ok, why = mats.start(per_tick)
      if not ok then torch.chat.print("[Litematica] Count: " .. why) end
    end
    S.materials_back = "selection"
    menu.materials("selection")
    return
  elseif id == "clear" then
    S.sel = sel.new(s.name)
    changed()
  end
  menu.selection()
end

local function click_main(id, action)
  if id == "placement" then
    if action == "Remove" then
      place.remove()
    elseif action == "Here" then
      place.move_to(here())
    end
  elseif id == "files" then
    menu.request()
    return
  elseif id == "materials_schematic" then
    S.materials_back = "menu"
    menu.materials("schematic")
    return
  elseif id == "build" then
    menu.build()
    return
  elseif id == "swaps" then
    menu.swaps()
    return
  elseif id == "selection" then
    menu.selection()
    return
  elseif id == "load" then
    menu.load()
    return
  elseif id == "mathud" then
    menu.settings.mat_hud = not menu.settings.mat_hud
  end
  menu.main()
end

function menu.click(e)
  local id, action = e.id or "", e.action
  local screen = S.screen
  if id == "back" then
    local to = screen == "materials" and (S.materials_back or "menu") or PARENT[screen] or "menu"
    SCREENS[to]()
    return
  end
  if screen == "menu" then
    if id ~= "" then click_main(id, action) end
  elseif screen == "selection" then
    click_selection(id, action, menu.settings.scan)
  elseif screen == "swaps" then
    click_swap(id, action)
  elseif screen == "build" then
    if id == "commands" then
      menu.build_commands()
    elseif id == "hand" then
      menu.build_hand()
    else
      menu.build()
    end
  elseif screen == "build_cmd" then
    if id == "start" then
      local ok, why = false, "a hand build is running; stop it first"
      if not handbuild.running() then ok, why = build.start() end
      if not ok then torch.chat.print("[Litematica] Build: " .. why) end
    elseif id == "pause" then
      build.pause(true)
    elseif id == "resume" then
      build.pause(false)
    elseif id == "cancel" then
      build.cancel("cancelled")
    end
    menu.build_commands()
  elseif screen == "build_hand" then
    if id == "start" then
      local ok, why = false, "a command build is running; cancel it first"
      if not build.status() then ok, why = handbuild.start(menu.settings.ghosts) end
      if not ok then torch.chat.print("[Litematica] Hand build: " .. tostring(why)) end
    elseif id == "pause" then
      handbuild.pause(true)
    elseif id == "resume" then
      handbuild.pause(false)
    elseif id == "stop" then
      handbuild.cancel("stopped")
    end
    menu.build_hand()
  elseif screen == "load" then
    local name = id:match("^saved:(.+)$")
    if name and action == "Delete" then
      store.delete_saved(name)
      menu.load()
    elseif name then
      local ok, err = store.load_saved(name)
      if not ok then torch.chat.print("[Litematica] Could not load " .. name .. ": " .. tostring(err)) end
      menu.selection()
    end
  end
end

-- The answer to Swap's prompt: the block typed, checked, then back to the
-- swap screen.
local function swap_prompt(e)
  local key, for_place = S.swap_key, S.swap_place
  S.swap_key, S.swap_place = nil, nil
  if not e.cancelled and key and S.place then
    local target, why = swap.parse(e.text)
    if S.place ~= for_place then
      torch.chat.print("[Litematica] Swap: the placement changed; not swapped")
    elseif not target then
      torch.chat.print("[Litematica] Swap: " .. why)
    elseif place.set_swap(key, target) then
      menu.swapped("blocks were swapped")
    end
  end
  menu.swaps()
end

function menu.prompt(e)
  local what = S.prompt
  S.prompt = nil
  if what == "swap" then
    swap_prompt(e)
    return
  end
  if not e.cancelled and e.text and e.text ~= "" then
    if what == "rename" then
      S.sel.name = e.text
      S.dirty = true
    elseif what == "saveas" then
      local ok, err = store.save_as(e.text)
      torch.chat.print(ok and ("[Litematica] Saved " .. e.text) or ("[Litematica] Could not save: " .. tostring(err)))
    end
  end
  menu.selection()
end

-- The answer to Load...: the copied schematic is placed at your feet;
-- Cancel goes back to the menu.
function menu.file_added(e)
  if e.cancelled then
    menu.main()
    return
  end
  torch.chat.print(string.format("[Litematica] Added %s (%d KiB)", e.name, math.max(1, e.size // 1024)))
  local ok, err = place.load(e.name, here())
  if not ok then torch.chat.print("[Litematica] Could not read " .. e.name .. ": " .. tostring(err)) end
  menu.main()
end

return menu
