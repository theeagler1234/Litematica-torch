local torch = require("torch")
local sel = require("sel")
local ray = require("ray")
local view = require("view")
local mats = require("mats")
local menu = require("menu")
local store = require("store")
local place = require("place")
local ghost = require("ghost")
local hud = require("hud")
local build = require("build")
local handbuild = require("handbuild")
local S = require("state")

local SAVE_EVERY = 200
local REFRESH_EVERY = 10
-- The screens that show a build's progress, refreshed while one runs.
local BUILD_SCREENS = { build = true, build_cmd = true, build_hand = true }

local m = torch.module {
  name = "Litematica",
  category = "world",
  description = "Area selections and .litematic placements, saved per server, with material lists.",
  panels = {
    materials = hud.PANEL,
    selection = { label = "Selection", w = 200, h = 30, anchor = "bottom_left", x = 4, y = 4 },
    build = { label = "Build", w = 182, h = 32, anchor = "top", x = 0, y = 22 },
  },
  settings = {
    open = torch.setting.button {
      label = "Menu", text = "Open",
      tip = "Opens the Litematica menu; greyed while this module is off",
    },
    menu = torch.setting.key {
      default = "key.keyboard.m", label = "Menu key",
      tip = "Opens the Litematica menu while this module is on",
    },
    tool = torch.setting.text {
      default = "minecraft:stick", maxlength = 64, label = "Tool",
      tip = "Holding this item, right click sets corner 1 and sneak right click sets corner 2",
    },
    nudge = torch.setting.key {
      default = "key.keyboard.left.alt", label = "Nudge",
      tip = "Held, the mouse wheel moves the selected part along where you look",
    },
    range = torch.setting.slider {
      min = 5, max = 256, default = 128, decimals = 0, label = "Reach",
      tip = "How far the tool item reaches, in blocks",
    },
    through = torch.setting.toggle {
      default = false, label = "X-ray",
      tip = "The tool item reaches through walls",
    },
    ghosts = torch.setting.toggle {
      default = true, label = "Ghosts",
      tip = "The placement's blocks, see-through where they are missing, red where another block stands",
    },
    light = torch.setting.toggle {
      default = false, label = "Light blocks",
      tip = "Keep the schematic's light blocks; off reads them as air for ghosts, materials and Build",
    },
    opacity = torch.setting.slider {
      min = 10, max = 100, default = 50, decimals = 0, label = "Opacity",
      tip = "How solid the ghost blocks look, in percent",
    },
    ghost_range = torch.setting.slider {
      min = 1, max = 32, default = 8, decimals = 0, label = "Chunks",
      tip = "Chunks around you that show ghost blocks",
    },
    mat_hud = torch.setting.toggle {
      default = true, label = "HUD",
      tip = "What the placement still needs, against your inventory",
    },
    scan = torch.setting.slider {
      min = 250, max = 5000, default = 2000, decimals = 0, label = "Scan",
      tip = "Blocks counted per tick for the material list",
    },
    rate = torch.setting.slider {
      min = 1, max = 160, default = 10, decimals = 0, label = "Rate",
      tip = "Commands a second the builder sends, spread over the 20 ticks",
    },
  },
}

menu.settings = m.settings

local function claim()
  torch.input.claimscroll(m.settings.nudge)
  m.claimed = m.settings.nudge
end

local function holding_tool()
  local it = torch.inventory.slot(torch.inventory.selected)
  if not it then return false end
  local want = m.settings.tool
  if not want:find(":") then want = "minecraft:" .. want end
  return it.id == want
end

local function changed()
  S.dirty = true
  S.drawn = false
end

local function ghost_opts()
  local s = m.settings
  return { on = s.ghosts, alpha = math.floor(s.opacity) / 100, range = math.floor(s.ghost_range) }
end

local function ghost_key(o)
  return string.format("%s %s %s", tostring(o.on), o.alpha, o.range)
end

-- place.drop from the Light blocks setting; true when it changed.
local function sync_drop()
  if m.light == m.settings.light then return false end
  m.light = m.settings.light
  place.drop = m.light and {} or { ["minecraft:light"] = true }
  return true
end

function m:onenable()
  sync_drop()
  store.load_current()
  claim()
  m.through = m.settings.through
end

function m:ondisable()
  build.cancel("Litematica was switched off")
  handbuild.cancel("Litematica was switched off")
  store.save_current()
  store.save_placement()
  view.clear()
  ghost.clear()
  S.drawn = false
  S.scan = nil
end

function m:onjoin()
  build.cancel("you joined another world")
  handbuild.cancel("you joined another world")
  -- A leave took down every node and ghost region.
  view.clear()
  ghost.clear()
  S.drawn = false
  if store.server() ~= S.server then
    store.save_current()
    store.save_placement()
    store.load_current()
  end
end

function m:onkeydown(e)
  if e.key == m.settings.menu then menu.main() end
end

function m:onbutton(e)
  if e.id == "open" then menu.main() end
end

function m:ontick()
  if m.claimed ~= m.settings.nudge then claim() end
  -- The palettes are made again in memory, as for a block swap.
  if sync_drop() and S.place then
    place.reswap()
    menu.swapped("Light blocks changed")
  end
  if m.through ~= m.settings.through then
    m.through = m.settings.through
    S.drawn = false
  end
  local opts = ghost_opts()
  local key = ghost_key(opts)
  if m.ghost_key ~= key then
    m.ghost_key = key
    S.drawn = false
  end
  if not S.drawn then
    view.draw(m.settings.through)
    ghost.sync(opts)
    S.drawn = true
  end
  if S.scan then
    if mats.step() then
      torch.chat.print("[Litematica] Material list ready")
      menu.refresh()
    elseif m.ticks % REFRESH_EVERY == 0 and S.screen == "materials" then
      menu.refresh()
    end
  end
  local building = BUILD_SCREENS[S.screen] and m.ticks % REFRESH_EVERY == 0
  if build.tick(m.settings.rate) then menu.refresh()
  elseif build.status() and building then menu.refresh() end
  if handbuild.tick() then menu.refresh()
  elseif handbuild.running() and building then menu.refresh() end
  local done, problem = place.step()
  if problem then torch.chat.print("[Litematica] " .. problem) end
  if done then menu.refresh() end
  if m.settings.mat_hud and m.ticks % REFRESH_EVERY == 0 then
    hud.update(m.settings.ghosts)
  end
  if m.ticks % SAVE_EVERY == 0 then
    local ok, err = store.save_current()
    if not ok then torch.log("could not save the selection: " .. tostring(err)) end
    ok, err = store.save_placement()
    if not ok then torch.log("could not save the placement: " .. tostring(err)) end
  end
end

function m:onjob(e)
  local handled, line = place.on_job(e)
  if handled and not S.place and S.sel.part == "placement" then S.sel.part = "box" end
  if handled then
    torch.chat.print("[Litematica] " .. line)
    menu.refresh()
  end
end

function m:onuse(e)
  if not holding_tool() then return end
  e:preventDefault()
  local sneaking = torch.input.down("key.keyboard.left.shift")
  local hit = ray.cast(m.settings.range, sneaking)
  if not hit then return end
  local which = sneaking and 2 or 1
  sel.set_corner(S.sel, which, hit)
  changed()
  menu.refresh()
end

function m:onscroll(e)
  if not e.claimed then return end
  local axis, sign = sel.look_axis()
  local n = e.delta > 0 and sign or -sign
  if S.sel.part == "placement" then
    if place.move(axis, n) then menu.refresh() end
  elseif sel.nudge(S.sel, axis, n) then
    changed()
    menu.refresh()
  end
end

function m:onuiclick(e)
  menu.click(e)
end

function m:onuiclose()
  S.screen = nil
end

function m:onuiprompt(e)
  menu.prompt(e)
end

function m:onfilerequest(e)
  menu.file_added(e)
end

local BAR_W = 182

-- A hand build's progress: a line of text and a bar, and while it waits a
-- line saying what for (the item short for the most cells, or the note).
local function draw_hand(st)
  torch.hud.panel("build", function()
    local held = st.state == "paused" or st.state == "waiting"
    local rgb = held and 0xFFFF55 or 0x55FF55
    local why = st.state == "waiting" and handbuild.waiting_line(st)
    torch.hud.rect(0, 0, BAR_W, why and 32 or 22, 0x90000000)
    torch.hud.text(3, 2, string.format("%s %d%%  %d / %d", st.label, math.floor(st.fraction * 100), st.done, st.all),
      rgb, true)
    torch.hud.rect(3, 13, BAR_W - 6, 6, 0xFF303030)
    torch.hud.rect(3, 13, math.floor((BAR_W - 6) * st.fraction), 6, 0xFF000000 + rgb)
    if why then torch.hud.text(3, 22, why, 0xFF6666, true) end
  end)
end

-- The command build's progress: a line of text and a bar, while a build
-- runs; else a hand build's.
local function draw_build()
  local st = build.status()
  if not st then
    local hand = handbuild.status()
    if hand then draw_hand(hand) end
    return
  end
  torch.hud.panel("build", function()
    local waiting = st.paused or st.blocked
    local rgb = waiting and 0xFFFF55 or 0x55FF55
    local count = st.total and string.format("%d / %d", st.sent, st.total)
      or string.format("%d / %d+", st.sent, st.sent + st.queued)
    local label = st.paused and "Paused" or (st.blocked and "Waiting" or (st.planning and "Planning" or "Building"))
    torch.hud.rect(0, 0, BAR_W, 22, 0x90000000)
    torch.hud.text(3, 2, string.format("%s %d%%  %s", label, math.floor(st.fraction * 100), count), rgb, true)
    torch.hud.rect(3, 13, BAR_W - 6, 6, 0xFF303030)
    torch.hud.rect(3, 13, math.floor((BAR_W - 6) * st.fraction), 6, 0xFF000000 + rgb)
  end)
end

function m:onrender2d()
  draw_build()
  if m.settings.mat_hud then hud.draw() end
  local s = S.sel
  if not s or #s.boxes == 0 then return end
  local b = sel.box(s)
  local lines = { string.format("%s: box %d of %d, moving %s", s.name, s.current, #s.boxes, s.part) }
  if b then
    local x, y, z = sel.size(b)
    table.insert(lines, string.format("%d x %d x %d, %d blocks in all", x, y, z, sel.volume(s)))
  end
  local progress = mats.progress()
  if progress then table.insert(lines, string.format("Counting materials: %d%%", progress)) end
  torch.hud.panel("selection", function()
    for i, line in ipairs(lines) do
      torch.hud.text(0, (i - 1) * 10, line, 0xFFFFFF, true)
    end
  end)
end
