-- Tests for panes.layout and panes.text, which never call Rex.
--
--   luajit tests/layout_spec.lua
--   lua5.4 tests/layout_spec.lua
--   rex do tests/layout_spec.lua

local script_path = debug.getinfo(1, "S").source:gsub("^@", "")
local root_dir = script_path:match("^(.*)/tests/[^/]+$") or "."
package.path = root_dir .. "/?.lua;" .. root_dir .. "/lua/?.lua;" .. root_dir .. "/lua/?/init.lua;" .. package.path

local check = require("tests.helpers.check")
local Layout = require("panes.layout")
local Text = require("panes.text")

-- Layout trees, as session.view gives them.

local function leaf(id)
  return { block_id = id }
end

local function split(direction, ratio, before, after)
  return { split = { direction = direction, ratio = ratio, before = before, after = after } }
end

local function h(ratio, before, after)
  return split("horizontal", ratio, before, after)
end

local function v(ratio, before, after)
  return split("vertical", ratio, before, after)
end

---A view written by hand. The layout functions read only some of a view's fields, so the
---tests leave the rest out.
---@param view table
---@return panes.View
local function as_view(view)
  return view
end

---A view with one window whose tiled layer has this layout.
local function view_of(root)
  return as_view({ windows = { { window_id = "window:1", layers = { { kind = "tiled", layout = root } } } } })
end

---A layout as text, such as `h0.5(a,v0.3(b,c))`.
local function show(node)
  if node.block_id then
    return node.block_id
  end
  local s = node.split
  return s.direction:sub(1, 1) .. s.ratio .. "(" .. show(s.before) .. "," .. show(s.after) .. ")"
end

local function leaves(node, into)
  into = into or {}
  if node.block_id then
    into[#into + 1] = node.block_id
  else
    leaves(node.split.before, into)
    leaves(node.split.after, into)
  end
  return into
end

-- What session.move_block does to a layout: the block leaves its place, the split it was in
-- closes around the other side, and the anchor's space is divided between the two.

local function without(node, id)
  if node.block_id then
    return node.block_id ~= id and node or nil
  end
  local s = node.split
  local before, after = without(s.before, id), without(s.after, id)
  if not before then
    return after
  end
  if not after then
    return before
  end
  return split(s.direction, s.ratio, before, after)
end

local function beside(node, move)
  if node.block_id then
    if node.block_id ~= move.anchor_block_id then
      return node
    end
    local moved = leaf(move.block_id)
    if move.side == "before" then
      return split(move.direction, move.ratio, moved, node)
    end
    return split(move.direction, move.ratio, node, moved)
  end
  local s = node.split
  return split(s.direction, s.ratio, beside(s.before, move), beside(s.after, move))
end

local function apply(root, moves)
  for _, move in ipairs(moves) do
    assert(move.block_id ~= move.anchor_block_id, "a block can't move beside itself")
    root = beside(without(root, move.block_id), move)
  end
  return root
end

---The layout with the split that holds `id` turned the other way.
local function rotated(node, id)
  if node.block_id then
    return node
  end
  local s = node.split
  if s.before.block_id == id or s.after.block_id == id then
    return split(Layout.other_direction(s.direction), s.ratio, s.before, s.after)
  end
  return split(s.direction, s.ratio, rotated(s.before, id), rotated(s.after, id))
end

---Rotate the split that holds `id` with the moves from Layout.rotate_moves.
local function rotate(root, id)
  local found, side = Layout.parent_split(view_of(root), id)
  assert(found and side, "no split holds " .. id)
  local moves = Layout.rotate_moves(found, side)
  return apply(root, moves), moves
end

check.test("blocks lists every block with its window", function()
  local view = {
    windows = {
      {
        window_id = "window:1",
        label = "one",
        layers = {
          { blocks = { { block_id = "a", label = "shell", creator_name = "term" }, { block_id = "b" } } },
          { blocks = { { block_id = "c" } } },
        },
      },
      { window_id = "window:2", layers = { { blocks = { { block_id = "d" } } } } },
      { window_id = "window:3" },
    },
  }
  check.eq(Layout.blocks(view), {
    { id = "a", label = "shell", creator = "term", window_id = "window:1", window_label = "one", window_index = 1 },
    { id = "b", window_id = "window:1", window_label = "one", window_index = 1 },
    { id = "c", window_id = "window:1", window_label = "one", window_index = 1 },
    { id = "d", window_id = "window:2", window_index = 2 },
  })
  check.eq(Layout.blocks(as_view({})), {})
end)

check.test("find names a block by ID, then label, then the end of its ID", function()
  local blocks = {
    { id = "block:0001-aa11", label = "editor", window_index = 1 },
    { id = "block:0002-bb22", label = "shell", window_index = 1 },
    { id = "block:0003-cc22", label = "shell", window_index = 2 },
    { id = "block:0004-dd33", label = "bb22", window_index = 2 },
  }
  check.eq(Layout.find(blocks, "block:0002-bb22"), blocks[2])
  check.eq(Layout.find(blocks, "editor"), blocks[1])
  check.eq(Layout.find(blocks, "aa11"), blocks[1])
  check.eq(Layout.find(blocks, "bb22"), blocks[4], "a label wins over the end of an ID")

  local block, why = Layout.find(blocks, "shell")
  check.eq(block, nil)
  check.eq(why, 'More than one pane is labeled "shell"; pass its ID')
  block, why = Layout.find(blocks, "22")
  check.eq(block, nil)
  check.eq(why, 'More than one pane has an ID that ends with "22"; pass more of it')
  block, why = Layout.find(blocks, "nope")
  check.eq(block, nil)
  check.eq(why, 'No pane matches "nope" in a window of this session')
  block, why = Layout.find(blocks, "")
  check.eq(block, nil)
  check.eq(why, 'No pane matches "" in a window of this session')
  check.eq(Layout.find({}, "editor"), nil)
end)

check.test("first_block follows the before sides", function()
  check.eq(Layout.first_block(leaf("a")), "a")
  check.eq(Layout.first_block(h(0.5, v(0.5, leaf("a"), leaf("b")), leaf("c"))), "a")
end)

check.test("parent_split finds the split a block is a side of", function()
  local inner = v(0.4, leaf("b"), leaf("c"))
  local root = h(0.7, leaf("a"), inner)
  local found, side = Layout.parent_split(view_of(root), "a")
  check.eq(found, root.split)
  check.eq(side, "before")
  found, side = Layout.parent_split(view_of(root), "c")
  check.eq(found, inner.split)
  check.eq(side, "after")
end)

check.test("parent_split is nil for a block alone in its layer or missing", function()
  check.eq(Layout.parent_split(view_of(leaf("a")), "a"), nil)
  check.eq(Layout.parent_split(view_of(h(0.5, leaf("a"), leaf("b"))), "z"), nil)
  check.eq(Layout.parent_split(as_view({ windows = { { layers = { {} } } } }), "a"), nil)
  check.eq(Layout.parent_split(as_view({}), "a"), nil)
end)

check.test("parent_split looks in every window and layer", function()
  local floating = h(0.5, leaf("x"), leaf("y"))
  local view = {
    windows = {
      { layers = { { layout = leaf("a") } } },
      { layers = { { layout = leaf("b") }, { layout = floating } } },
    },
  }
  local found, side = Layout.parent_split(view, "y")
  check.eq(found, floating.split)
  check.eq(side, "after")
end)

check.test("other_direction treats an unknown direction as horizontal", function()
  check.eq(Layout.other_direction("horizontal"), "vertical")
  check.eq(Layout.other_direction("vertical"), "horizontal")
  check.eq(Layout.other_direction("diagonal"), "vertical")
end)

check.test("rotating two panes takes one move and keeps the sizes", function()
  local root = h(0.7, leaf("a"), leaf("b"))
  local result, moves = rotate(root, "a")
  check.eq(moves, { { block_id = "b", anchor_block_id = "a", direction = "vertical", side = "after", ratio = 0.7 } })
  check.eq(show(result), "v0.7(a,b)")

  result, moves = rotate(root, "b")
  check.eq(moves, { { block_id = "a", anchor_block_id = "b", direction = "vertical", side = "before", ratio = 0.7 } })
  check.eq(show(result), "v0.7(a,b)")

  check.eq(show(rotate(result, "a")), "h0.7(a,b)")
end)

check.test("rotating beside a group lays the group out again", function()
  local root = h(0.6, leaf("a"), v(0.3, leaf("b"), h(0.8, leaf("c"), leaf("d"))))
  local result, moves = rotate(root, "a")
  check.eq(show(result), "v0.6(a,v0.3(b,h0.8(c,d)))")
  check.eq(#moves, 3, "one move for each block of the group")

  root = v(0.25, h(0.5, leaf("b"), leaf("c")), leaf("a"))
  check.eq(show(rotate(root, "a")), "h0.25(h0.5(b,c),a)")
end)

check.test("rotating an inner split leaves the rest of the layout alone", function()
  local root = h(0.5, leaf("a"), v(0.5, leaf("b"), h(0.5, leaf("c"), leaf("d"))))
  check.eq(show(rotate(root, "c")), "h0.5(a,v0.5(b,v0.5(c,d)))")
  check.eq(show(rotate(root, "b")), "h0.5(a,h0.5(b,h0.5(c,d)))")
end)

check.test("rotating works from every block of generated layouts", function()
  -- A fixed sequence, so that every runtime builds the same layouts.
  local seed = 42
  local function random(n)
    seed = (seed * 1103515245 + 12345) % 2147483648
    return seed % n
  end
  local next_id = 0
  local function build(depth)
    if depth == 0 or random(3) == 0 then
      next_id = next_id + 1
      return leaf("b" .. next_id)
    end
    local direction = random(2) == 0 and "horizontal" or "vertical"
    return split(direction, (random(8) + 1) / 10, build(depth - 1), build(depth - 1))
  end

  local rotations = 0
  for _ = 1, 60 do
    local root = build(4)
    for _, id in ipairs(leaves(root)) do
      if Layout.parent_split(view_of(root), id) then
        local result, moves = rotate(root, id)
        check.eq(show(result), show(rotated(root, id)), "rotating at " .. id .. " in " .. show(root))
        check.eq(#leaves(result), #leaves(root))
        local _, side = Layout.parent_split(view_of(root), id)
        local found = Layout.parent_split(view_of(root), id)
        ---@cast found -nil
        local other = side == "before" and found.after or found.before
        check.eq(#moves, #leaves(other), "one move for each block of the other side")
        rotations = rotations + 1
      end
    end
  end
  assert(rotations > 100, "the generated layouts should have many splits to rotate")
end)

check.test("path_from_url reads the path of a file URL", function()
  check.eq(Text.path_from_url("file://host.local/Users/me/src"), "/Users/me/src")
  check.eq(Text.path_from_url("file:///tmp/a%20b/c%2Fd"), "/tmp/a b/c/d")
  check.eq(Text.path_from_url("/already/a/path"), "/already/a/path")
  check.eq(Text.path_from_url(""), nil)
  check.eq(Text.path_from_url(nil), nil)
end)

check.test("tilde shortens the home directory", function()
  check.eq(Text.tilde("/Users/me/src", "/Users/me"), "~/src")
  check.eq(Text.tilde("/Users/me", "/Users/me"), "~")
  check.eq(Text.tilde("/Users/meow/src", "/Users/me"), "/Users/meow/src")
  check.eq(Text.tilde("/tmp", nil), "/tmp")
  check.eq(Text.tilde("/tmp", ""), "/tmp")
  check.eq(Text.tilde(nil, "/Users/me"), nil)
end)

check.test("program_name drops the directory and a login shell's dash", function()
  check.eq(Text.program_name("/Users/me/.local/bin/claude"), "claude")
  check.eq(Text.program_name("-fish"), "fish")
  check.eq(Text.program_name("vim"), "vim")
  check.eq(Text.program_name(""), nil)
  check.eq(Text.program_name("-"), nil)
  check.eq(Text.program_name(nil), nil)
end)

check.test("join skips the parts that are missing", function()
  check.eq(Text.join({ "Window 1", "~/src" }, 2), "Window 1 · ~/src")
  check.eq(Text.join({ "Window 1", nil }, 2), "Window 1")
  check.eq(Text.join({ nil, "~/src" }, 2), "~/src")
  check.eq(Text.join({ "", nil }, 2), nil)
end)

check.finish("layout_spec")
