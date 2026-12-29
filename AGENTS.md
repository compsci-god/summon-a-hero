## This repo

**T3 Code:** If `render_game` or `list_roblox_studios` is missing from tool discovery, or the user requests T3 setup or repair, run `node tools/t3-setup.mjs`. Match `workspaceRoot` in `t3_project_list`, apply missing project actions and servers with `t3_project_update` and `t3_mcp_server_update`, then verify both. Preserve personal actions and existing servers. Report any gaps and continue the task.

### How to complete a task

- **Tests:** Don't run tests locally. Test command: `tools\test.ps1`.
- **Seeing the game:** Use `render_game` on the `roblox-game` MCP server to render the game without Studio.
- **Place and code split:** Git and `default.project.json` hold only scripts and remotes (`$ignoreUnknownInstances: true`). The map, lighting, and 3D models live in the Roblox cloud place `Automatoes Simulator` (place `87749426853974`, universe `10791399709`).
- **Team Create and parallel agents:** Connecting Rojo to the shared cloud place writes scripts into everyone's live Team Create session, and concurrent agents will overwrite each other's scripts or map edits. Keep unmerged branch playtests on a local copy of the place (using this worktree's own `tools\serve.ps1` port), and edit the shared cloud place only when asked. Every merge to `main` is synced and published automatically.
- **Group assets:** Upload new images, meshes, and models to the Automatoes group (`976939411`) so every teammate can load them. Assets uploaded to a personal account are not owned by the group.
