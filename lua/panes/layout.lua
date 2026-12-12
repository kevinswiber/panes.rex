--- Reading a session's view: which blocks it holds, which split a block sits in, and the moves
--- that rotate a split. Nothing here calls Rex, so it runs under any Lua.
local M = {}

---@alias panes.View RexSessionViewResult
---@alias panes.Node RexSessionViewResultWindowsItemLayersItemLayout
---@alias panes.Split RexSessionViewResultWindowsItemLayersItemLayoutSplit
---@alias panes.Side "before"|"after"

---One block of a session, with the window that holds it.
---@class panes.Block
---@field id string
---@field label? string
---@field creator? string The creator that made the block, such as com.superlogical.terminal.
---@field window_id? string
---@field window_label? string
---@field window_index integer The window's position in the session, from 1.

---The arguments of one `session.move_block` call, without the session.
---@alias panes.Move RexSessionMoveBlockArgs

---Every block placed in a window, in window order and then layout order.
---@param view panes.View
---@return panes.Block[]
function M.blocks(view)
  local blocks = {}
  for index, window in ipairs(view.windows or {}) do
    for _, layer in ipairs(window.layers or {}) do
      for _, block in ipairs(layer.blocks or {}) do
        if block.block_id then
          blocks[#blocks + 1] = {
            id = block.block_id,
            label = block.label,
            creator = block.creator_name,
            window_id = window.window_id,
            window_label = window.label,
            window_index = index,
          }
        end
      end
    end
  end
  return blocks
end

---The block that `name` names: by its full ID, or else its label, or else the end of its ID,
---which is how the rex CLI shortens IDs. A label or an ending that fits more than one block
---names none of them.
---@param blocks panes.Block[]
---@param name string
---@return panes.Block? block
---@return string? why Why there is no block, as a sentence for the person who asked.
function M.find(blocks, name)
  local labeled, ending = {}, {}
  for _, block in ipairs(blocks) do
    if block.id == name then
      return block
    end
    if block.label == name then
      labeled[#labeled + 1] = block
    end
    if name ~= "" and block.id:sub(-#name) == name then
      ending[#ending + 1] = block
    end
  end
  if #labeled == 1 then
    return labeled[1]
  end
  if #labeled > 1 then
    return nil, 'More than one pane is labeled "' .. name .. '"; pass its ID'
  end
  if #ending == 1 then
    return ending[1]
  end
  if #ending > 1 then
    return nil, 'More than one pane has an ID that ends with "' .. name .. '"; pass more of it'
  end
  return nil, 'No pane matches "' .. name .. '" in a window of this session'
end

---The block a node starts with: its own, or the first one of its `before` side.
---@param node panes.Node
---@return string
function M.first_block(node)
  while node.split do
    node = node.split.before
  end
  return node.block_id
end

---@param node panes.Node?
---@param block_id string
---@return panes.Split? split
---@return panes.Side? side
local function find_parent(node, block_id)
  local split = node and node.split
  if not split then
    return nil
  end
  if split.before.block_id == block_id then
    return split, "before"
  end
  if split.after.block_id == block_id then
    return split, "after"
  end
  local found, side = find_parent(split.before, block_id)
  if found then
    return found, side
  end
  return find_parent(split.after, block_id)
end

---The split that has the block as one of its two sides, and which side that is. Nil when the
---block fills its layer, or isn't in the view.
---@param view panes.View
---@param block_id string
---@return panes.Split? split
---@return panes.Side? side
function M.parent_split(view, block_id)
  for _, window in ipairs(view.windows or {}) do
    for _, layer in ipairs(window.layers or {}) do
      local split, side = find_parent(layer.layout, block_id)
      if split then
        return split, side
      end
    end
  end
  return nil
end

---@param direction string
---@return "horizontal"|"vertical"
function M.other_direction(direction)
  -- Rex draws a direction it doesn't know as horizontal.
  return direction == "vertical" and "horizontal" or "vertical"
end

---Lay a node's blocks out again inside the space of `anchor`, which is the node's first block
---and already sits where the whole node belongs. Each split is made by moving the first block
---of its `after` side next to the anchor, outermost split first, so that the inner splits
---divide the space the outer ones made.
---@param node panes.Node
---@param anchor string
---@param moves panes.Move[]
local function rebuild(node, anchor, moves)
  local split = node.split
  if not split then
    return
  end
  local after_first = M.first_block(split.after)
  moves[#moves + 1] = {
    block_id = after_first,
    anchor_block_id = anchor,
    direction = split.direction == "vertical" and "vertical" or "horizontal",
    side = "after",
    ratio = split.ratio,
  }
  rebuild(split.before, anchor, moves)
  rebuild(split.after, after_first, moves)
end

---The moves that rotate a split: side by side becomes one above the other, and back. The
---sides keep their order and their share of the space.
---
---`side` names the side that is a single block. `session.move_block` places a block beside one
---other block, never beside a group, so that block stays where it is and the blocks of the
---other side move around it: the first goes to its new place beside the block, and the rest
---are laid out again inside that place. A side that is one block takes one move.
---@param split panes.Split
---@param side panes.Side The side of the split that is a single block.
---@return panes.Move[]
function M.rotate_moves(split, side)
  local anchor = split[side].block_id
  local other = side == "before" and split.after or split.before
  local first = M.first_block(other)
  ---@type panes.Move[]
  local moves = {
    {
      block_id = first,
      anchor_block_id = anchor,
      direction = M.other_direction(split.direction),
      side = side == "before" and "after" or "before",
      ratio = split.ratio,
    },
  }
  rebuild(other, first, moves)
  return moves
end

return M
