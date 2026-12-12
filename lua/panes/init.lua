--- panes.rex: Rex actions that rotate a split, pull a pane beside the focused one, and jump to
--- a pane picked from a list.
local Layout = require("panes.layout")
local Text = require("panes.text")

local M = {}

local TERMINAL = "com.superlogical.terminal"

--- Option name to action name, for `opts.keys`.
local ACTIONS = {
  rotate = "pane_rotate",
  pull = "pane_pull",
  jump = "pane_jump",
}

--- Where `pane_pull` puts the pulled pane, as `session.move_block` says it.
local PLACES = {
  right = { direction = "horizontal", side = "after" },
  left = { direction = "horizontal", side = "before" },
  below = { direction = "vertical", side = "after" },
  above = { direction = "vertical", side = "before" },
}

---@class panes.Options
---@field keys? table<string, string|false> Keys to bind, by `rotate`, `pull`, and `jump`. None by default.

---@type panes.Options
M.options = { keys = {} }

---Fail the action with a message for the person who ran it, without a source position.
---@param message string
local function fail(message)
  error(message, 0)
end

---@return panes.View
local function read_view()
  local view, err = rex.session.view({})
  if not view then
    fail("Could not read the session's layout: " .. tostring(err))
  end
  ---@cast view -nil
  return view
end

---The ID of the pane an action works on: the one `name` says (a full ID, a label, or the end
---of an ID), or else the focused one.
---@param ctx RexContext
---@param name string?
---@param view panes.View
---@return string
local function target_block(ctx, name, view)
  local wanted = name or ctx.block_id
  if not wanted then
    fail("No pane is focused; pass block=ID")
  end
  ---@cast wanted -nil
  local block, why = Layout.find(Layout.blocks(view), wanted)
  if not block then
    fail(tostring(why))
  end
  ---@cast block -nil
  return block.id
end

---One pane of a session: its block, and what its terminal says about itself.
---@class panes.Pane: panes.Block
---@field title? string The terminal's title. Absent when it has none.
---@field dir? string The terminal's working directory, with the home directory written as `~`.
---@field program? string The name of the terminal's foreground program.

---Add what a terminal says about itself to its block. A block that isn't a terminal gains
---nothing.
---@param block panes.Block
---@return panes.Pane
local function describe(block)
  -- A pane is its block with the terminal's fields added, all of them optional.
  ---@cast block panes.Pane
  local pane = block
  if block.creator ~= TERMINAL then
    return pane
  end
  -- A call that fails leaves its part of the description out.
  local target = { block_id = block.id }
  local title = rex.block.call(TERMINAL, "title", target)
  local pwd = rex.block.call(TERMINAL, "pwd", target)
  local process = rex.block.call(TERMINAL, "process", target)
  local foreground = process and process.foreground or {}
  -- The directory the shell reported, or else the one the foreground program is in.
  local dir = Text.path_from_url(pwd and pwd.pwd) or foreground.cwd
  pane.title = title and title.title ~= "" and title.title or nil
  pane.dir = Text.tilde(dir, process and process.home)
  pane.program = Text.program_name(foreground.argv0 or foreground.name)
  return pane
end

---Every pane of the session, in window order and then layout order.
---
---Call it from an action's `run` function. It asks the server, which the config load can't
---reach.
---@return panes.Pane[]
function M.list()
  local panes = {}
  for _, block in ipairs(Layout.blocks(read_view())) do
    panes[#panes + 1] = describe(block)
  end
  return panes
end

---The window as a picker row names it: its label, or its number when Rex made the label up.
---@param block panes.Block
---@return string
local function window_name(block)
  local label = block.window_label
  local generated = block.window_id and "Window " .. block.window_id:sub(-8)
  if not label or label == "" or label == generated then
    return "Window " .. block.window_index
  end
  return block.window_index .. ": " .. label
end

---Ask which pane, in the command palette. Every pane but `exclude` is offered.
---@param view panes.View
---@param exclude string? The block to leave out, usually the focused one.
---@param prompt string
---@return string? block_id Nil when the person closed the list without choosing.
local function pick_pane(view, exclude, prompt)
  ---@type RexUIPickItem[]
  local items = {}
  for _, block in ipairs(Layout.blocks(view)) do
    if block.id ~= exclude then
      local pane = describe(block)
      items[#items + 1] = {
        id = pane.id,
        title = pane.title or pane.program or pane.label or pane.id,
        subtitle = Text.join({ window_name(pane), pane.dir }, 2),
        detail = pane.program,
        icon = "terminal",
      }
    end
  end
  if #items == 0 then
    fail("There are no other panes in this session")
  end

  local choice, reason, detail = rex.ui.pick({ title = prompt, placeholder = "Filter panes", items = items })
  if type(choice) == "string" then
    return choice
  end
  if reason == "cancelled" or reason == "timeout" then
    return nil
  end
  if reason == "no_client" then
    fail("No Rex app is connected to show the list of panes; pass block=ID")
  end
  fail("Could not show the list of panes: " .. tostring(detail or reason or "no answer"))
end

---@param ctx RexContext
---@param args { block: string? }
---@return { direction: string }
local function rotate(ctx, args)
  local view = read_view()
  local block_id = target_block(ctx, args.block, view)
  local split, side = Layout.parent_split(view, block_id)
  if not split or not side then
    fail("Nothing to rotate: that pane isn't in a split")
  end
  ---@cast split -nil
  ---@cast side -nil
  for _, move in ipairs(Layout.rotate_moves(split, side)) do
    local _, err = rex.session.move_block(move)
    if err ~= nil then
      fail("Could not rotate the split: " .. tostring(err))
    end
  end
  return { direction = Layout.other_direction(split.direction) }
end

---@param ctx RexContext
---@param args { block: string?, direction: string?, size: number? }
---@return { block_id: string }?
local function pull(ctx, args)
  local place = PLACES[args.direction or "right"]
  if not place then
    fail("direction must be right, left, above, or below")
  end
  local size = args.size or 0.5
  if not (size > 0 and size < 1) then
    fail("size must be more than 0 and less than 1")
  end
  local here = ctx.block_id
  if not here then
    fail("No pane is focused to pull another one beside")
  end
  ---@cast here -nil

  local view = read_view()
  local block_id
  if args.block ~= nil then
    block_id = target_block(ctx, args.block, view)
  else
    block_id = pick_pane(view, here, "Pull Pane Here")
    if not block_id then
      return nil
    end
  end
  if block_id == here then
    fail("That is the pane you are in")
  end

  local _, err = rex.session.move_block({
    block_id = block_id,
    anchor_block_id = here,
    direction = place.direction,
    side = place.side,
    -- `ratio` is the share of the first side, and `size` the share of the pulled pane.
    ratio = place.side == "before" and size or 1 - size,
  })
  if err ~= nil then
    fail("Could not move the pane: " .. tostring(err))
  end
  -- Rex focuses a pane that arrives from another window, but not one moved within its window.
  -- Keep the focus here either way: the pane was brought to where the person is working.
  local _, focus_err = rex.session.focus_block({ block_id = here })
  if focus_err ~= nil then
    rex.log("warn", "panes.rex: could not keep the focus after pulling a pane: " .. tostring(focus_err))
  end
  return { block_id = block_id }
end

---@param ctx RexContext
---@param args { block: string? }
---@return { block_id: string }?
local function jump(ctx, args)
  local view = read_view()
  local block_id
  if args.block ~= nil then
    block_id = target_block(ctx, args.block, view)
  else
    block_id = pick_pane(view, ctx.block_id, "Go to Pane")
    if not block_id then
      return nil
    end
  end
  local _, err = rex.session.focus_block({ block_id = block_id })
  if err ~= nil then
    fail("Could not focus the pane: " .. tostring(err))
  end
  return { block_id = block_id }
end

---Register the actions, and bind the keys that `opts.keys` names.
---@param opts? panes.Options
function M.setup(opts)
  opts = opts or {}

  -- A fresh table each time, so that a key removed from the config is gone after a reload.
  local keys = {}
  for name, key in pairs(opts.keys or {}) do
    if ACTIONS[name] then
      keys[name] = key
    else
      rex.log("warn", 'panes.rex: keys has no action "' .. tostring(name) .. '"; use rotate, pull, or jump')
    end
  end
  M.options = { keys = keys }

  rex.action({
    name = "pane_rotate",
    title = "Rotate Split",
    description = "Turn the split that holds this pane from side by side to stacked, or back",
    category = "Panes",
    keywords = "pane split rotate flip horizontal vertical layout",
    args = { block = "string?" },
    run = rotate,
  })
  rex.action({
    name = "pane_pull",
    title = "Pull Pane Here…",
    description = "Move another pane of this session beside this one",
    category = "Panes",
    keywords = "pane move join bring window",
    args = { block = "string?", direction = "string?", size = "number?" },
    run = pull,
  })
  rex.action({
    name = "pane_jump",
    title = "Go to Pane…",
    description = "Focus a pane of this session, picked by title, directory, or program",
    category = "Panes",
    keywords = "pane focus switch find jump window",
    args = { block = "string?" },
    run = jump,
  })

  for name, key in pairs(keys) do
    if key then
      rex.bind(key, ACTIONS[name])
    end
  end
end

return M
