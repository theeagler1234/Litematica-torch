-- The names torch.fs takes for one part of a path (fs.rs `parts`): 1 to 64
-- bytes of A-Z a-z 0-9 space . _ -, no dot or space at either end, not a
-- name Windows reserves. A name that breaks them makes torch.fs raise.
local names = {}

local RESERVED = { con = true, prn = true, aux = true, nul = true }
for i = 1, 9 do
  RESERVED["com" .. i] = true
  RESERVED["lpt" .. i] = true
end

function names.valid(name)
  return type(name) == "string"
    and #name >= 1 and #name <= 64
    and name:match("^[%w%._%- ]+$") ~= nil
    and not name:match("^[%. ]") and not name:match("[%. ]$")
    and not RESERVED[(name:match("^[^%.]*") or ""):lower()]
end

-- `name` made valid, at most `max` bytes (48 by default) so a suffix fits.
function names.safe(name, max)
  local s = (name or ""):gsub("[^%w%._%- ]", "_"):sub(1, max or 48):gsub("^[%. ]+", ""):gsub("[%. ]+$", "")
  if s == "" then s = "default" end
  if RESERVED[(s:match("^[^%.]*") or ""):lower()] then s = "_" .. s end
  return s
end

return names
