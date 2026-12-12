--- Turning what a terminal reports into text for a picker row. Nothing here calls Rex.
local M = {}

---The path in a `file://host/path` URL, as terminals report their working directory. Text that
---isn't such a URL comes back unchanged.
---@param url string?
---@return string?
function M.path_from_url(url)
  if not url or url == "" then
    return nil
  end
  local path = url:match("^file://[^/]*(/.*)$")
  if not path then
    return url
  end
  return (path:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

---The path with the home directory written as `~`.
---@param path string?
---@param home string?
---@return string?
function M.tilde(path, home)
  if not path or not home or home == "" then
    return path
  end
  if path == home then
    return "~"
  end
  if path:sub(1, #home + 1) == home .. "/" then
    return "~" .. path:sub(#home + 1)
  end
  return path
end

---A program's name from the argv0 it was started with: without the directory, and without the
---dash a login shell's starts with (`-fish`).
---@param argv0 string?
---@return string?
function M.program_name(argv0)
  if not argv0 or argv0 == "" then
    return nil
  end
  local name = argv0:match("([^/]+)$") or argv0
  name = name:gsub("^%-", "")
  if name == "" then
    return nil
  end
  return name
end

---The parts that are set, joined with a middle dot.
---@param parts (string|nil)[] May have holes.
---@param count integer How many positions `parts` has.
---@return string?
function M.join(parts, count)
  local present = {}
  for i = 1, count do
    local part = parts[i]
    if part and part ~= "" then
      present[#present + 1] = part
    end
  end
  if #present == 0 then
    return nil
  end
  return table.concat(present, " · ")
end

return M
