-- Tests for the actions in panes/init.lua, against a stand-in for Rex's Lua API. The real API
-- is covered by tests/integration.sh, which runs the actions in a scratch Rex server.
--
--   luajit tests/actions_spec.lua
--   lua5.4 tests/actions_spec.lua
--   rex do tests/actions_spec.lua

local script_path = debug.getinfo(1, "S").source:gsub("^@", "")
local root_dir = script_path:match("^(.*)/tests/[^/]+$") or "."
package.path = root_dir .. "/?.lua;" .. root_dir .. "/lua/?.lua;" .. root_dir .. "/lua/?/init.lua;" .. package.path

local check = require("tests.helpers.check")

local TERMINAL = "com.superlogical.terminal"

-- The stand-in. Each test sets `world` to describe the session, and reads what the actions did
-- from `calls`.

local world, calls

local function leaf(id)
  return { block_id = id }
end

local function reset()
  calls = { actions = {}, binds = {}, logs = {}, moves = {}, focus = {}, picks = {}, asked = {} }
  world = {
    -- Window 1 holds a | b side by side, window 2 holds c. Blocks a, b, and c are terminals.
    view = {
      windows = {
        {
          window_id = "window:00000000-0000-0000-0000-0000aaaa1111",
          label = "Window aaaa1111",
          layers = {
            {
              kind = "tiled",
              layout = {
                split = { direction = "horizontal", ratio = 0.7, before = leaf("block:a"), after = leaf("block:b") },
              },
              blocks = {
                { block_id = "block:a", label = "shell", creator_name = TERMINAL },
                { block_id = "block:b", label = "tests", creator_name = TERMINAL },
              },
            },
          },
        },
        {
          window_id = "window:00000000-0000-0000-0000-0000bbbb2222",
          label = "logs",
          layers = {
            {
              kind = "tiled",
              layout = leaf("block:c"),
              blocks = { { block_id = "block:c", label = "shell", creator_name = TERMINAL } },
            },
          },
        },
      },
    },
    terminals = {
      ["block:a"] = {
        title = "editor",
        pwd = "file://host/Users/me/src/app",
        argv0 = "nvim",
        cwd = "/Users/me/src/app",
      },
      ["block:b"] = { title = "", pwd = "", argv0 = "-fish", cwd = "/Users/me" },
      ["block:c"] = { title = "tail app.log", pwd = "file://host/var/log", argv0 = "/usr/bin/tail", cwd = "/var/log" },
    },
    -- What rex.ui.pick returns: the choice, or nil and why there is none.
    answer = { nil, "cancelled" },
  }
end

local saved_rex = rawget(_G, "rex")
---@diagnostic disable-next-line: missing-fields
_G.rex = {
  action = function(def)
    calls.actions[def.name] = def
  end,
  bind = function(key, action)
    calls.binds[key] = action
  end,
  log = function(level, message)
    calls.logs[#calls.logs + 1] = level .. ": " .. message
  end,
  ---@diagnostic disable-next-line: missing-fields
  block = {
    call = function(creator, method, args)
      local terminal = world.terminals[args.block_id]
      if creator ~= TERMINAL or not terminal then
        return nil, "no such method"
      end
      calls.asked[#calls.asked + 1] = method
      if method == "title" then
        return { title = terminal.title }
      elseif method == "pwd" then
        return { pwd = terminal.pwd }
      elseif method == "process" then
        return { foreground = { argv0 = terminal.argv0, cwd = terminal.cwd }, home = "/Users/me" }
      end
      return nil, "no such method"
    end,
  },
  ---@diagnostic disable-next-line: missing-fields
  session = {
    view = function()
      if world.view_error then
        return nil, world.view_error
      end
      return world.view
    end,
    move_block = function(args)
      calls.moves[#calls.moves + 1] = args
      if world.move_error then
        return nil, world.move_error
      end
      return { revision = 1 }
    end,
    focus_block = function(args)
      calls.focus[#calls.focus + 1] = args.block_id
      return { revision = 1 }
    end,
  },
  ---@diagnostic disable-next-line: missing-fields
  ui = {
    pick = function(opts)
      calls.picks[#calls.picks + 1] = opts
      return world.answer[1], world.answer[2], world.answer[3]
    end,
  },
}

local panes = require("panes")

---Run an action the way Rex does, focused on block a unless `ctx` says otherwise.
local function run(name, args, ctx)
  return calls.actions[name].run(ctx or { block_id = "block:a", origin = "api" }, args or {})
end

local function setup(opts)
  reset()
  panes.setup(opts)
end

check.test("setup registers the three actions and binds no keys", function()
  setup()
  local names = {}
  for name in pairs(calls.actions) do
    names[#names + 1] = name
  end
  table.sort(names)
  check.eq(names, { "pane_jump", "pane_pull", "pane_rotate" })
  check.eq(calls.binds, {})
  for _, action in pairs(calls.actions) do
    assert(action.title ~= "" and action.category == "Panes" and type(action.run) == "function")
  end
end)

check.test("setup binds the keys that opts.keys names", function()
  setup({ keys = { rotate = "cmd+shift+r", jump = "cmd+shift+j", pull = false } })
  check.eq(calls.binds, { ["cmd+shift+r"] = "pane_rotate", ["cmd+shift+j"] = "pane_jump" })
  check.eq(calls.logs, {})

  setup({ keys = { flip = "cmd+shift+f" } })
  check.eq(calls.binds, {})
  assert(calls.logs[1]:find('no action "flip"', 1, true), "an unknown name is reported")

  setup()
  check.eq(panes.options.keys, {}, "a key that is no longer configured is gone after a reload")
end)

check.test("pane_rotate turns the focused pane's split", function()
  setup()
  check.eq(run("pane_rotate"), { direction = "vertical" })
  check.eq(calls.moves, {
    { block_id = "block:b", anchor_block_id = "block:a", direction = "vertical", side = "after", ratio = 0.7 },
  })
end)

check.test("pane_rotate takes a block by ID or by label", function()
  setup()
  run("pane_rotate", { block = "block:b" })
  run("pane_rotate", { block = "tests" })
  local expected =
    { block_id = "block:a", anchor_block_id = "block:b", direction = "vertical", side = "before", ratio = 0.7 }
  check.eq(calls.moves, { expected, expected })
end)

check.test("pane_rotate says why it can't rotate", function()
  setup()
  check.raises(function()
    run("pane_rotate", {}, { block_id = "block:c" })
  end, "isn't in a split")
  check.raises(function()
    run("pane_rotate", {}, {})
  end, "No pane is focused")
  check.raises(function()
    run("pane_rotate", { block = "nope" })
  end, 'No pane matches "nope"')
  check.raises(function()
    run("pane_rotate", { block = "block:zzz" })
  end, 'No pane matches "block:zzz" in a window of this session')
  check.eq(calls.moves, {})

  world.move_error = "the layout changed"
  check.raises(function()
    run("pane_rotate")
  end, "Could not rotate the split: the layout changed")

  world.view_error = "no such session"
  check.raises(function()
    run("pane_rotate")
  end, "Could not read the session's layout: no such session")
end)

check.test("pane_pull moves the named pane beside the focused one", function()
  setup()
  check.eq(run("pane_pull", { block = "block:c" }), { block_id = "block:c" })
  run("pane_pull", { block = "block:c", direction = "left", size = 0.25 })
  run("pane_pull", { block = "block:c", direction = "below", size = 0.25 })
  run("pane_pull", { block = "block:c", direction = "above" })
  check.eq(calls.moves, {
    { block_id = "block:c", anchor_block_id = "block:a", direction = "horizontal", side = "after", ratio = 0.5 },
    { block_id = "block:c", anchor_block_id = "block:a", direction = "horizontal", side = "before", ratio = 0.25 },
    { block_id = "block:c", anchor_block_id = "block:a", direction = "vertical", side = "after", ratio = 0.75 },
    { block_id = "block:c", anchor_block_id = "block:a", direction = "vertical", side = "before", ratio = 0.5 },
  })
  check.eq(calls.picks, {}, "a named pane needs no list")
  check.eq(calls.focus, { "block:a", "block:a", "block:a", "block:a" }, "focus stays on the pane pulled into")
end)

check.test("pane_pull checks its arguments", function()
  setup()
  check.raises(function()
    run("pane_pull", { block = "block:c", direction = "up" })
  end, "direction must be right, left, above, or below")
  for _, size in ipairs({ 0, 1, -0.5, 30 }) do
    check.raises(function()
      run("pane_pull", { block = "block:c", size = size })
    end, "size must be more than 0 and less than 1")
  end
  check.raises(function()
    run("pane_pull", { block = "block:a" })
  end, "That is the pane you are in")
  check.raises(function()
    run("pane_pull", { block = "block:c" }, {})
  end, "No pane is focused")
  check.eq(calls.moves, {})
end)

check.test("pane_pull asks which pane when none is named", function()
  setup()
  world.answer = { "block:c" }
  check.eq(run("pane_pull", { direction = "below" }), { block_id = "block:c" })
  check.eq(calls.moves, {
    { block_id = "block:c", anchor_block_id = "block:a", direction = "vertical", side = "after", ratio = 0.5 },
  })

  local asked = calls.picks[1]
  check.eq(asked.title, "Pull Pane Here")
  check.eq(asked.items, {
    -- No title: the program stands in. A label Rex made up: the window's number.
    { id = "block:b", title = "fish", subtitle = "Window 1 · ~", detail = "fish", icon = "terminal" },
    { id = "block:c", title = "tail app.log", subtitle = "2: logs · /var/log", detail = "tail", icon = "terminal" },
  }, "every pane but the focused one")
end)

check.test("a list closed without a choice changes nothing", function()
  setup()
  check.eq(run("pane_pull"), nil)
  check.eq(run("pane_jump"), nil)
  world.answer = { nil, "timeout" }
  check.eq(run("pane_jump"), nil)
  check.eq(calls.moves, {})
  check.eq(calls.focus, {})
end)

check.test("a list that can't be shown is an error", function()
  setup()
  world.answer = { nil, "no_client" }
  check.raises(function()
    run("pane_jump")
  end, "No Rex app is connected")
  world.answer = { nil, "failed", "the palette is closed" }
  check.raises(function()
    run("pane_pull")
  end, "Could not show the list of panes: the palette is closed")
  world.answer = { nil, "busy" }
  check.raises(function()
    run("pane_jump")
  end, "Could not show the list of panes: busy")
end)

check.test("the list needs another pane to offer", function()
  setup()
  world.view.windows = {
    { window_id = "window:1", layers = { { layout = leaf("block:a"), blocks = { { block_id = "block:a" } } } } },
  }
  check.raises(function()
    run("pane_jump")
  end, "There are no other panes")
  check.eq(calls.picks, {})
end)

check.test("pane_jump focuses the chosen or named pane", function()
  setup()
  world.answer = { "block:c" }
  check.eq(run("pane_jump"), { block_id = "block:c" })
  check.eq(calls.picks[1].title, "Go to Pane")
  check.eq(#calls.picks[1].items, 2, "every pane but the focused one")

  run("pane_jump", { block = "tests" })
  check.eq(calls.focus, { "block:c", "block:b" })

  -- Without a focused pane, as from a shell outside Rex, every pane is offered.
  run("pane_jump", {}, {})
  check.eq(#calls.picks[2].items, 3)
  check.eq(calls.picks[2].items[1], {
    id = "block:a",
    title = "editor",
    subtitle = "Window 1 · ~/src/app",
    detail = "nvim",
    icon = "terminal",
  })
end)

check.test("a block that isn't a terminal is listed by its label", function()
  setup()
  world.view.windows[2].layers[1].blocks[1] =
    { block_id = "block:c", label = "notes", creator_name = "com.example.notes" }
  run("pane_jump")
  check.eq(calls.picks[1].items[2], { id = "block:c", title = "notes", subtitle = "2: logs", icon = "terminal" })
end)

_G.rex = saved_rex
check.finish("actions_spec")
