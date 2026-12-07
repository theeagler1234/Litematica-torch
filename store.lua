-- Selections on disk, in mod-data/litematica/: the current one per server
-- under current/, and the ones saved by name under saved/.
local torch = require("torch")
local sel = require("sel")
local place = require("place")
local S = require("state")

local store = {}

local safe = require("names").safe

local function server()
  return safe(torch.server.address or "default")
end

local function write(dir, name, s)
  local ok, err = torch.fs.mkdir(dir)
  if not ok then return nil, err end
  return torch.fs.write(dir .. "/" .. safe(name) .. ".json", torch.json.encode(sel.to_json(s), { pretty = true }))
end

local function read(path)
  local text, err = torch.fs.read(path)
  if not text then return nil, err end
  local ok, t = pcall(torch.json.decode, text)
  if not ok then return nil, "not JSON: " .. tostring(t) end
  return sel.from_json(t)
end

function store.server()
  return server()
end

-- The current selection of the server we are on; `S.server` remembers which,
-- so a save after moving to another server still goes to the right file.
function store.load_current()
  S.server = server()
  local s = read("current/" .. S.server .. ".json")
  S.sel = s or sel.new("Unnamed")
  S.dirty = false
  S.drawn = false
  S.scan = nil
  S.counts = nil
  place.remove()
  S.place_dirty = false
  local text = torch.fs.read("current/" .. S.server .. ".placement.json")
  local ok, t = pcall(torch.json.decode, text or "")
  if text and ok then place.from_json(t) end
  if not S.loading and S.sel.part == "placement" then S.sel.part = "box" end
end

function store.save_placement()
  if not S.place_dirty or not S.server then return true end
  local ok, err = torch.fs.mkdir("current")
  if not ok then return nil, err end
  ok, err = torch.fs.write("current/" .. S.server .. ".placement.json", torch.json.encode(place.to_json()))
  if ok then S.place_dirty = false end
  return ok, err
end

function store.save_current()
  if not S.sel or not S.dirty or not S.server then return true end
  local ok, err = write("current", S.server, S.sel)
  if ok then S.dirty = false end
  return ok, err
end

function store.save_as(name)
  if not S.sel then return nil, "no selection" end
  S.sel.name = name
  S.dirty = true
  return write("saved", name, S.sel)
end

-- The names of the saved selections, newest first.
function store.saved()
  local list = torch.fs.list("saved") or {}
  table.sort(list, function(a, b) return a.mtime > b.mtime end)
  local out = {}
  for _, e in ipairs(list) do
    if e.kind == "file" and e.name:match("%.json$") then
      table.insert(out, (e.name:gsub("%.json$", "")))
    end
  end
  return out
end

function store.load_saved(name)
  local s, err = read("saved/" .. safe(name) .. ".json")
  if not s then return nil, err end
  S.sel = s
  S.dirty = true
  S.drawn = false
  return true
end

function store.delete_saved(name)
  return torch.fs.remove("saved/" .. safe(name) .. ".json")
end

return store
