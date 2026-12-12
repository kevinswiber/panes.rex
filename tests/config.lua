-- A Rex config that loads this checkout. tests/integration.sh starts its scratch server with
-- it, and it lets you try an action in your own session without installing anything:
--
--   rex do tests/config.lua --action pane_jump

local script_path = debug.getinfo(1, "S").source:gsub("^@", "")
local root_dir = script_path:match("^(.*)/tests/[^/]+$") or "."
package.path = root_dir .. "/lua/?.lua;" .. root_dir .. "/lua/?/init.lua;" .. package.path

local panes = require("panes")
panes.setup()

-- For tests/integration.sh: what list() says about the session's panes.
rex.action({
  name = "panes_test_list",
  title = "panes.rex: List Panes (test)",
  run = function()
    return panes.list()
  end,
})
