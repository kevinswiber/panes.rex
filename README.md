# panes.rex

A [Rex](https://www.superlogical.com/rex/docs) plugin with three actions for rearranging and finding panes:

- **Rotate Split** turns the split that holds the focused pane from side by side to stacked, or back. The panes keep their sizes.
- **Pull Pane Here…** moves another pane of the session, from any window, beside the focused one.
- **Go to Pane…** focuses a pane you pick from a list that shows each pane's title, window, directory, and program.

They are ordinary Rex actions, so they work from the command palette, from a key (whatever program is running in the pane), and from any shell with `rex do`.

## Requirements

- [Rex](https://www.superlogical.com/rex/docs) 1.0.1 or later
- [clutch.rex](https://github.com/kevinswiber/clutch.rex), or a `require` in your own `init.lua`

Tested with the Rex server and CLI 1.0.1, 1.0.2-preview.3, and 1.0.2-snapshot.3148 on 2026-12-11.

## Installation

### With clutch.rex

1. Set up [clutch.rex](https://github.com/kevinswiber/clutch.rex#installation) if you haven't.
2. Add a plugin spec in `~/.config/rex/plugins/panes.lua`:

   ```lua
   return {
     {
       "kevinswiber/panes.rex",
       opts = {},
     },
   }
   ```

3. Reload your Rex config (`rex config reload`) and run **Plugins: Sync** from the command palette, or `rex do clutch_sync reload=true`.

### Without a plugin manager

Clone the repository and call `setup()` from `~/.config/rex/init.lua`:

```lua
local dir = os.getenv("HOME") .. "/src/panes.rex"
package.path = dir .. "/lua/?.lua;" .. dir .. "/lua/?/init.lua;" .. package.path

require("panes").setup()
```

## Actions

| Action | Palette title | What it does |
| --- | --- | --- |
| `pane_rotate` | **Rotate Split** | Rotates the split that holds the pane. |
| `pane_pull` | **Pull Pane Here…** | Moves a pane beside the focused one. |
| `pane_jump` | **Go to Pane…** | Focuses a pane. |

Every action takes an optional `block` argument that names a pane by its ID, its label, or the end of its ID (the short ID that `rex block ls` prints). Without it, `pane_rotate` works on the focused pane, and `pane_pull` and `pane_jump` ask which pane in the command palette.

```sh
rex do pane_rotate
rex do pane_pull block=logs direction=below size=0.3
rex do pane_jump block=c2a9f3
```

### Rotate Split

The split that has the pane as one of its two sides changes direction: left and right become top and bottom, and top and bottom become left and right. The two sides keep their order and their share of the space, and the focus stays where it was.

The other side of the split can be a group of panes. Rex moves a pane beside one other pane, not beside a group, so the plugin rotates such a split by moving the group's panes one at a time and laying them out again in their new place. The result is the same layout, turned.

A pane that fills its window isn't in a split, and the action says so.

### Pull Pane Here…

| Argument | Default | Description |
| --- | --- | --- |
| `block` | asks | The pane to pull. |
| `direction` | `right` | Where it goes relative to the focused pane: `right`, `left`, `above`, or `below`. |
| `size` | `0.5` | The share of the space the pulled pane gets, more than 0 and less than 1. |

The focus stays on the pane you pulled it beside. A window whose last pane is pulled away closes.

### Go to Pane…

Focuses the pane, and switches to its window if it is in another one.

## Keys

No keys are bound by default. Name the ones you want in `opts.keys`:

```lua
return {
  {
    "kevinswiber/panes.rex",
    opts = {
      keys = {
        rotate = "ctrl+cmd+r",
        pull = "ctrl+cmd+p",
        jump = "ctrl+cmd+j",
      },
    },
  },
}
```

`rex keymap` shows which keys are already taken. To bind a key with arguments, bind the action yourself in `init.lua`:

```lua
rex.bind("ctrl+cmd+b", "pane_pull", { direction = "below", size = 0.3 })
```

## Lua API

`require("panes").list()` returns every pane of the session, in window order and then layout order, for use in your own actions. Call it from an action's `run` function: it asks the server, which the config load can't reach.

```lua
rex.action({
  name = "panes_running",
  title = "List Running Programs",
  run = function()
    local programs = {}
    for _, pane in ipairs(require("panes").list()) do
      programs[#programs + 1] = (pane.program or "?") .. " in " .. (pane.dir or "?")
    end
    return programs
  end,
})
```

Each pane has `id`, `label`, `creator`, `window_id`, `window_label`, and `window_index` (the window's position, from 1). A terminal also has `title`, `dir` (its working directory, with the home directory written as `~`), and `program` (its foreground program), each left out when the terminal doesn't report it.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to run the tests and what a change needs. Changes are listed in [CHANGELOG.md](CHANGELOG.md).

## License

MIT License. See [LICENSE](LICENSE).
