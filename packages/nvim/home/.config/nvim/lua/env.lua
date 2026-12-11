-- Settings from the environment, then ~/.config/nvim/nvim.local.env, then nvim.env (see nvim.env).
local M = {}

local function read(file)
  local values = {}
  local f = io.open(file, "r")
  if not f then return values end
  for line in f:lines() do
    local name, value = line:match("^%s*export%s+([%w_]+)=(.*)$")
    if not name then name, value = line:match("^%s*([%w_]+)=(.*)$") end
    if name then values[name] = value:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1") end
  end
  f:close()
  return values
end

local dir = vim.fn.stdpath("config")
local files = { read(dir .. "/nvim.local.env"), read(dir .. "/nvim.env") }

-- The value of +name+, or +default+ when nothing sets it.
function M.get(name, default)
  local value = vim.env[name]
  if value and value ~= "" then return value end
  for _, values in ipairs(files) do
    if values[name] and values[name] ~= "" then return values[name] end
  end
  return default
end

return M
