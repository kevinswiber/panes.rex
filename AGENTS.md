# AGENTS.md

Notes for anyone, human or agent, changing panes.rex. To use it, read [README.md](README.md).

Everything a change needs is in [CONTRIBUTING.md](CONTRIBUTING.md): the layout, how to run the tests, the checks CI runs, and the rules that are easy to break. In short:

- The code runs in Rex's GopherLua (Lua 5.1), and the specs also run under LuaJIT and Lua 5.4.
- `setup()` must not call the server. Only an action's `run` function may.
- Call block methods with `rex.block.call`, not block handles, so that Rex 1.0.1 keeps working.
- Run `stylua .`, `luacheck .`, `lua-language-server --check . --checklevel=Warning`, and `tests/run.sh` before committing.
- Commits use Conventional Commits without a scope, and must be signed.
- Keep the README and `CHANGELOG.md` in step with the code.
