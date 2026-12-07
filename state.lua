-- Shared by every file of the mod: require caches it, so all see one table.
return {
  sel = nil,              -- the current selection, see sel.lua
  dirty = false,          -- the selection changed since it was last saved
  drawn = false,          -- the render nodes match the selection and placement
  scan = nil,             -- the selection's material scan in progress, see mats.lua
  counts = nil,           -- the last finished selection scan
  place = nil,            -- the placed schematic, see place.lua
  place_dirty = false,    -- the placement changed since it was last saved
  loading = nil,          -- the torch.nbt.read in flight: { id, file, origin, swaps }
  server = nil,           -- the server the current files belong to
  screen = nil,           -- which list is open: "menu", "selection", "build", "build_cmd", "build_hand", "swaps", "load", "materials", "prompt", "request"
  materials_source = nil, -- what the material list shows: "selection" or "schematic"
  materials_back = nil,   -- the screen the material list's Back returns to
  prompt = nil,           -- what the open prompt is for: "rename", "saveas", "swap"
  swap_key = nil,         -- the block id the swap prompt is for
  swap_place = nil,       -- the placement the swap prompt was opened for
}
