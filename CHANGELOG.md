# Changelog

What changed in panes.rex, newest first. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added

- `pane_rotate` (**Rotate Split**): turn the split that holds a pane from side by side to stacked, or back, keeping the panes' sizes. Works when the other side of the split is a group of panes.
- `pane_pull` (**Pull Pane Here…**): move another pane of the session beside the focused one, with `direction` and `size` arguments.
- `pane_jump` (**Go to Pane…**): focus a pane picked from a list that shows its title, window, directory, and program.
- A `block` argument on every action, naming a pane by ID, label, or the end of its ID.
- `keys` option to bind a key to each action.
- `require("panes").list()` for use in your own actions.
