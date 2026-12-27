# Glimwell

Glimwell is a personal fork of [Mole](https://github.com/tw93/Mole) by tw93, modified since October 2026. Mole and Glimwell are licensed under GPL-3.0 (see `LICENSE`); Glimwell is not affiliated with or endorsed by the Mole project. It was called MoreMole until 2026-11-07. It keeps everything Mole does and changes these things:

- **Everything you see says Glimwell.** The banner spells Glimwell and points to this repository, on the menu and the help screen; its tagline is "Deep clean and optimize your Mac." and "Manage, update and remove apps." Every message, usage line and hint says Glimwell, and `glimwell <command>` where Mole says `mo <command>`; the password dialog is titled Glimwell. The version screen (V) names the Glimwell release or commit that is running, then credits Mole and the Mole version it includes. Mole's code names stay, so Mole's changes keep merging: the `mole` script, `MOLE_` settings, and the folders `~/.config/mole`, `~/.cache/mole` and `~/Library/Logs/mole`. `scripts/glimwell_brand_audit.py` (run by `tests/glimwell_brand.bats`) fails when a message with Mole's name comes back, for example in a merge from Mole.
- **Glimwell's own colors, Patina.** The accent is verdigris (xterm-256 color 30) for the banner, titles, section headings and the selected row; the second color is copper (166) for the repository link, help headings, dividers and spinners. Both read on light and dark windows. Green, yellow and red are your terminal's own, in Status too, which used Mole's pastels that were hard to read on a white window. Mole's purple is gone. The palette, with the shades the Mac app will use, is at https://claude.ai/artifact/LHwMYGasy3FrsTNQojCfUJ.
- **No mascot, and Glimwell's own mark.** Mole's cat no longer runs across the top of Status, and its K key is gone. Glimwell's mark is a white G on a verdigris tile, the flat bar at the end of the G in copper: `assets/glimwell/mark.svg` is the master, `assets/glimwell/mark-1024.png` a large copy, and `plugins/glimwell/.claude-plugin/icon.png` the plugin's icon. It shows as a small badge in front of the title of Status, Analyze, every command run from the menu, and Clean, Optimize, Purge and Software updates when run from a terminal (`lib/glimwell/badge.sh`). The Mac app's icon will be made from it.
- **The main menu lists every command** from Mole's More screen (M), not just the first five. Each command has its own row, with its preview (dry-run) and other variants beside it, and a bar at the bottom of the window describes the highlighted item and lists the keys.
- **You can add your own commands to the menu,** and edit or remove them, right in the menu. They get a section of their own.
- **Commands run inside a Glimwell screen:** the title and the command's summary stay at the top and a bar at the bottom says it's running, while its output scrolls between them, like the menu. When it finishes, the bar says so and shows the keys; you scroll back through everything it printed, search it with /, and open Clean's file list with F. A cancelled command returns to the menu straight away.
- **Analyze and Status fill the window.** Analyze lists as many rows as fit instead of 30, keeps its keys on the bottom row, and widens its bars and names in a wide window. Status's bars stretch with the window, its keys sit on the bottom row, it has a GPU card, and R changes how often it refreshes.
- **Software updates** finds updates for Homebrew apps and tools, App Store apps, macOS, apps with their own updater and your Ollama models, and installs the ones you pick. `u` runs it from any terminal.
- **Ollama models** (AI models in earlier versions) checks your Ollama models for updates (**Ollama model updates**), downloads new ones from Ollama's library in two steps (models, then their versions, with MLX versions flagged), adds MLX models from Hugging Face (**Add Hugging Face MLX**), and removes the ones you pick (**Ollama model removal**). If Ollama is off, it offers to turn it on, and turns it off again when done.
- **Pick lists have a search line and open A–Z:** type to narrow the list, and sort by name, size or date. Installer files uses the same list, so it gains both.
- **Optimize names what it applied,** or in a preview what it would apply, in the summary at the top.
- **Anyone can install it with one line, and Update Glimwell keeps it current.** People get the Glimwell releases you publish; your own folder brings in Mole's latest changes and keeps Glimwell's. Mole's own update never runs: it would install the official Mole over Glimwell.

The Glimwell changes live in their own files, so Mole's updates merge cleanly:

| File | What it is |
|---|---|
| `lib/glimwell/menu.sh` | The menu, your commands, and Update |
| `cmd/status/glimwell.go` | Status: stretching bars, the GPU card and the Glimwell badge in the title |
| `cmd/analyze/glimwell.go` | Analyze: the list fills the window, with longer bars and names in a wide one |
| `bin/glimwell-updates.sh`, `cmd/glimwell-updates/` | Software updates: the screen, and the Go helper that finds updates |
| `bin/glimwell-models.sh`, `cmd/glimwell-models/` | Ollama models: the screens, and the Go helper that asks Ollama, its registry, its library and Hugging Face, and downloads from Hugging Face |
| `lib/glimwell/details.sh` | Shared by Software updates and Ollama models: the lines of a details screen |
| `lib/glimwell/runs.sh` | Shared by Software updates and Ollama models: runs a tool with its output on screen and keeps its error line |
| `lib/glimwell/commands.sh` | Adds `updates` and `models` to help and Tab completion |
| `lib/glimwell/badge.sh` | The Glimwell badge in front of command titles, on a color terminal; the Glimwell screen's own title carries it inside the menu |
| `lib/glimwell/cancel.sh` | Lets a cancelled command tell the menu to come straight back |
| `lib/glimwell/lists.sh` | Puts Installer files on the shared pick list |
| `cmd/glimwell-view/` | The command screen: runs a command inside the fixed frame, then shows its results |
| `scripts/glimwell-sync.sh` | Brings in Mole's latest changes, keeping Glimwell's side of the Mole files Glimwell removed or rewrote |
| `scripts/glimwell_brand_audit.py`, `tests/glimwell_brand.bats` | Fail when text users see names Mole or `mo`, or the colors aren't Glimwell's |
| `skills/glimwell/`, `plugins/glimwell/`, `.claude-plugin/marketplace.json`, `.agents/plugins/marketplace.json`, `llms.txt` | The agent skill for Glimwell (macOS only) and its Claude Code and Codex plugin, in place of Mole's `skills/mole` and `plugins/mole`: `npx skills add RosBradley/glimwell-cli`, or `/plugin marketplace add RosBradley/glimwell-cli` then `/plugin install glimwell@glimwell`. `scripts/audit_skill_commands.py` checks its commands and that the plugin copy matches |
| `glimwell-get.sh` | The installer: installs the newest Glimwell release, and updates a copy it installed |
| `scripts/glimwell-release.sh`, `scripts/glimwell-release-build.sh`, `.github/workflows/glimwell-release.yml` | Publishing a release: you tag it, GitHub tests, builds and publishes it |
| `.github/README.md` | The front page on GitHub, shown instead of Mole's README |
| `assets/glimwell/`, `plugins/glimwell/.claude-plugin/icon.png` | Glimwell's mark: the master SVG, a 1024-pixel PNG, and the plugin icon |
| `tests/glimwell_*.bats`, `cmd/status/glimwell_test.go`, `cmd/analyze/glimwell_test.go`, `cmd/glimwell-updates/*_test.go`, `cmd/glimwell-models/*_test.go`, `cmd/glimwell-view/*_test.go` | Tests for the above |
| `mole`, `Makefile`, `lib/core/commands.sh`, `lib/core/common.sh`, `cmd/status/*.go`, `cmd/analyze/view.go`, `cmd/analyze/format.go` | A few marked lines (`glimwell`) that hook the above in |
| `lib/core/base.sh`, `cmd/analyze/constants.go`, `cmd/status/view.go`, `cmd/glimwell-view/view.go` | The Patina colors (marked `Glimwell`); `cmd/status/main.go` and `cmd/status/glimwell.go` keep the cat hidden and drop its key |
| Messages across Mole's `bin/`, `lib/` and `cmd/` files | Say Glimwell and `glimwell <command>`; the tests that check those messages say so too |
| `SECURITY.md`, `CONTRIBUTING.md`, `.github/ISSUE_TEMPLATE/` | Rewritten for Glimwell: private reports go through GitHub's vulnerability reporting on this repository. Mole's READMEs, images, contributor picture, trademark notice, sponsor and owner files and Mac app issue forms are removed |
| `lib/ui/menu_paginated.sh`, `lib/ui/app_selector.sh`, `bin/slim.sh`, `bin/installer.sh`, `bin/optimize.sh`, `lib/clean/project.sh` | Marked lines (`Glimwell`) for the search line, A–Z first, Optimize's names, and Purge's find showing what you type and starting with nothing selected; `tests/slim.bats`, `tests/uninstall_menu.bats`, `tests/purge.bats` and `tests/purge_menu_pty.py` have the tests that relied on the old behavior changed to match |
| `tests/update.bats` | One marked line in its setup, so Mole's tests of its own updater keep running it; Glimwell never runs Mole's updater, which would install the official Mole over Glimwell |
| Mole's commands: `bin/clean.sh`, `bin/completion.sh`, `bin/installer.sh`, `bin/purge.sh`, `bin/slim.sh`, `bin/touchid.sh`, `bin/uninstall.sh`, `lib/uninstall/batch.sh`, `lib/manage/whitelist.sh` | One `glimwell_note_cancel` line at each place the user cancels (`tests/glimwell_cancel.bats` checks they're all there) |

Mole's engineering documents (`SYNC.md`, `AGENTS.md`, `SECURITY_AUDIT.md`, `docs/SECURITY_DESIGN.md` and `.claude/rules/`) are kept as Mole writes them (apart from one Glimwell line about the agent skill in `AGENTS.md`), so Mole's updates to them merge without conflicts. Where they say Mole or `mo`, read Glimwell or `glimwell`. Glimwell's own changes are listed above.

## Running it

Glimwell runs straight from its folder. This section is for your git folder; everyone else installs with one line (see Installing for everyone else), which runs the same setup. Set up the `glimwell` command, with `gw` as a short name for it, once:

```sh
cd ~/Developer/glimwell-cli
bash scripts/glimwell-install.sh
```

Then open a new Terminal window and type `glimwell` or `gw`.

The installer:

- links `glimwell` and `gw` in `~/.local/bin` to this folder, so updates take effect straight away, and adds `~/.local/bin` to `PATH` in `~/.zshrc` if it isn't there;
- replaces an older `alias mm=` line in `~/.zshrc`;
- removes the `moremole` and `mm` links MoreMole made, and moves what MoreMole kept under its old name (the Hugging Face model list in `~/.config/mole/moremole-hf-models` and the cache in `~/Library/Caches/moremole`); Glimwell itself also does this the first time it runs;
- builds Analyze, Status, Software updates, Ollama models and the command screen, which are written in Go, if one of them was never built (install Go first with `brew install go`); after that, the update rebuilds them whenever they change;
- offers Tab completion for `glimwell` and `gw`, asking before it changes `~/.zshrc` (later: `glimwell completion`);
- offers to remove the official Mole if Homebrew installed it, with `brew uninstall mole`, which keeps `~/.config/mole`. Don't use Mole's own `mo remove` for this: it also moves `~/.config/mole`, including your Glimwell commands, to the Trash;
- removes the `mo` and `mole` links earlier versions of Glimwell made in `~/.local/bin`; Glimwell answers only to `glimwell` and `gw`. A `mo` or `mole` that runs an official Mole stays as it is.

It's safe to run again. To undo it, delete `glimwell` and `gw` from `~/.local/bin`.

## Scripts and the command line

Every command works from the command line and in scripts as in Mole: same commands, options and exit codes, and `glimwell status --json` is unchanged. Messages say Glimwell where Mole's say Mole. The menu's additions (the command screen, cancel) only happen when a command runs from the menu. The differences:

- `glimwell update` updates Glimwell the way it was installed (see Updating), instead of installing a Mole release; the help screen leaves out Mole's `--force` and `--nightly`, which Glimwell's update does not use.
- `glimwell updates` (Software updates) and `glimwell models` (Ollama models) are new.
- The help screen, usage lines and hints inside commands name commands `glimwell ...`.
- `glimwell remove` doesn't run Mole's remover, which would leave Glimwell in place and move `~/.config/mole`, with your menu commands and protected lists, to the Trash. It changes nothing: it lists the links and folder to delete, notes that your settings stay, and records the refusal in History. It is not in the menu.

## The menu

```
➤ Status
  Clean                   Preview            Protected caches
  Optimize                Preview            Protected items
  Analyze                 External drives
  History                 Export
  Purge                   Preview            Choose folders
  Installer files         Preview
  Slim Intel code         Preview
  Touch ID                Preview
  Shell completion        Preview
  Software updates        Preview
  Software removal        Preview
  Ollama model updates    Preview
  Add Ollama models       Preview
  Add Hugging Face MLX    Preview
  Ollama model removal    Preview
  Update Glimwell
───────────────────────── My commands ─────────────────────────
  Add a command
  Flush DNS              Edit               Remove

  Monitor system health
```

- Status is the first row, so the menu opens on it.
- Move with the arrow keys and press Enter. Preview shows what a command would do without doing it.
- A bar at the bottom of the window, under a divider, describes the highlighted item and lists the keys, as on the command screen.
- The menu has a screen of its own, the terminal's alternate screen, as full-screen apps such as `vim` and `htop` do. Q returns you to the terminal as it was before `gw`, history included, and terminal marks such as iTerm2's prompt marks don't show on the menu. Commands return to the menu's screen when they end. Update Glimwell and T (Touch ID) leave it first, so what they print stays on the terminal.
- Software removal is Mole's Uninstall, next to Software updates.
- 1 to 5 still start Clean, Software removal (Uninstall), Optimize, Analyze and Status directly. M (help) and V (version) show their screen and come back to the menu on Enter or Q; T, U and Q work as before.
- The help screen and update notices name commands `glimwell ...` instead of `mo ...`.
- Each command runs on the command screen, named after the menu item (for example "Clean · Preview"). The title and the command's summary stay at the top, a bar stays at the bottom, and the command's output scrolls between them; the terminal itself never scrolls.
- While the command works, the bar at the bottom shows a spinner and "Running"; when it has printed nothing of its own for a second, as when a pick list waits for a key, the spinner stops and the bar says "Waiting for you". A list redrawing just after a key doesn't count as work. Clean also shows its summary's labels at the top with the spinner where the numbers will go (Potential space, Items and Categories for Preview; Tracked cleanup and Items cleaned for a real Clean). Other commands' summaries are sentences, so only the bar shows.
- Keys go to the running command: its prompts, passwords and pick lists work as usual, and Ctrl-C stops it.
- When it finishes, the bar says so where your eyes are: ✓ and the summary's heading (for example "✓ Updates installed"), or "✓ Done"; "!" when it ended with an error and "■ Stopped" after Ctrl-C. The rest of the bar lists the keys. The summary (the block Mole prints between two rows of `=`) moves to the top, and the rest of the output scrolls below, opened at the end. Scroll with the arrow keys, PgUp and PgDn, or Home and End; in most terminals the trackpad scrolls it too. Enter, Q or ESC returns to the menu.
- **/** searches the output, the same way as the pick lists: it narrows to the matching lines as you type, upper or lower case alike, with the matches marked, and the bar counts them. Enter or an arrow key finishes typing, and ESC or Q clears the search and goes back to where you were. History, every Preview and every command's results can be searched this way.
- History from the menu shows the last 200 entries (`glimwell history` alone shows 20).
- After Clean's Preview, **F** shows the list of files Clean would remove (`~/.config/mole/clean-list.txt`, which stays where Mole puts it), long paths wrapped in full; the summary's "Detailed file list" line says "(F to view)". Q goes back to the results.
- The results keep the colors and drop what was only on screen for a moment: progress spinners, pick lists, and screens a command cleared.
- Analyze and Status are full-screen already and run on their own; they come back as soon as you quit them. Both fill the window: Analyze lists as many rows as fit, and both keep their keys on the bottom row.
- If the command screen is not built yet, commands run on a clear screen and the menu asks for Enter afterwards, as before.
- If you cancel instead (Q or ESC in a pick list, or at the final "Enter confirm, ESC cancel" step), the menu comes back straight away, with nothing to dismiss. This covers Clean's password step, Software removal, Purge, Installer files, Slim, Touch ID, Shell completion, Software updates, Ollama models and the Protected caches and Protected items lists.
- Update Glimwell is the exception: it ends the menu, because it may have changed Glimwell's files. Type `gw` to start the new version. How it updates depends on how Glimwell was installed (see Updating).
- A window too short for every row scrolls with the arrow keys, and says so under the list.

## Pick lists

The lists you choose items from (Software removal, Slim Intel code, Installer files, Software updates, Ollama models, and Software removal's personal data) work the same way:

- A search line sits under the title. Press **/** and type: the list narrows as you type, matching anywhere in the name, upper or lower case.
- The arrow keys take you from the search line into the narrowed list, so Space selects and Enter saves. Enter on the search line just finishes the search.
- **Esc** or **Q** clears an applied search; Q again goes back. Selections stay when the search changes, and Enter never saves a selection the search is hiding: it clears the search first, so you see everything you picked.
- **↑ on the first row goes to the last**, and ↓ on the last row back to the first, so either end of a long list is one key away.
- Lists open A–Z. In the lists without a heading line (Installer files, Software removal, Slim), **S** switches to largest first, then oldest first, then back to A–Z, and **O** flips the order: Installer files sorts by file name, size and date modified, Software removal by name, size and last used.
- Software updates' and Ollama models' lists have a heading line under the search line that names each column, lined up with the rows. The column the list is sorted by shows in white, with ▲ (smallest, earliest or A first) or ▼ after it.
- **Sorting and filtering by a heading**, like a spreadsheet: in a list with a heading line, **S** moves onto the headings (the keys line says "S Sort/filter" and "F All filters", which wrap onto a second line rather than drop off a narrow window, and until you first use it the heading line ends with "S: sort by a column" when the window has room), ← and → pick a column, and **Enter** opens its menu. ↓ goes back to the list. The menu offers:
  - its two sorts ("Sort: most first", "Sort: fewest first"), and "Then sort" by it second, for rows the first sort leaves equal (Pulls, then Updated). The sorted headings show ▲ or ▼, the second sort's with ², in white.
  - its choices, each with how many rows of the list as it stands have it: **Space** ticks them and **Enter** shows only the rows with any ticked choice, or, with none ticked, just the choice under the cursor; "Show all" clears the column's filter. A filtered heading shows ●, and the title says what is filtered and how many rows are left.
  - Filters on several columns all apply together: fits, MLX and updated in 2026, say. **X** clears every filter, and **F** lists every field to sort or filter by, including the ones without a column.
- What each column offers: Status (installed, update available, up to date, made on this Mac, latest, added, fits, too big...); MLX (Apple silicon: MLX or not); Size ("fits this Mac", then under 1GB up to 32GB or more); Sizes, the versions a library model comes in ("up to 3b" to "over 70b", meaning it has a version of that size, and it sorts by its smallest); Pulls and Downloads in ranges; Updated and Published by month, newest first, each year a group that ticks all its months; Bits, Memory, Context and Input by their values; Source and Name in Software updates. From **F** only: what a library model can do (tools, vision, thinking, embedding), who makes it and the country (from Glimwell's list; others are "Not on Glimwell's list"), a Hugging Face model's family, and a model's versions' parts: Parameters (8b, 35b-a3b; sorts by size), Variant (instruct, text, coding, it...; "standard" for none) and Quantization (q4_K_M, q8_0, bf16, mlx...; "default" for none). Name and Version only sort. A column's menu longer than the window scrolls with the cursor, and a year's months sit indented under it. These lists sort only from their headings, so O does nothing there.
- A row too long for the window is cut at its edge with "...", so no row wraps onto a second line (which pushed the rows below it down and scrambled the list while scrolling).
- Software updates' list and Ollama model updates and removal have a details screen: **Enter** opens everything about the row under the cursor; the up and down arrows show the next or previous row's, **Space** selects it there too, and Enter or ESC goes back to the list, at the row last shown. In those lists **D** goes on instead of Enter, and its key says what it does: Update or Remove. Each row starts with its status (update, up to date, installed, added) and whether it fits in memory, so the part that matters stays in view when a row is cut.
- Add Ollama models and Add Hugging Face MLX are lists to browse instead: no checkboxes, and **Enter** opens the model's own screen, where it's downloaded (below).
- Nothing starts selected: you pick, or press **A** to select everything. Mole's Purge selected the artifacts older than 7 days for you; in Glimwell its list starts empty too, and the age column still shows which are old. Two lists keep their ticks, because they show what is already protected rather than a suggestion: Clean's Protected caches and Optimize's Protected items. Software removal ticks personal data only when you ask for it with `--with-data`.
- Purge keeps its own list, grouped by project with the biggest first. **/** asks for a project or folder name; type it and press Enter to jump to the first match, then **n** for the next one.

## Your own commands

They're at the bottom of the menu:

- **Add a command** asks for the name the menu shows, then the command to run. Leave the name empty to cancel.
- **Enter on a command's name** runs it.
- **Edit**, beside it, changes the name or the command. Press Enter to keep what's shown in brackets.
- **Remove** takes it off the menu, after you confirm.

Each runs with your shell (`$SHELL -c`), in the folder you started Glimwell from. Aliases from `~/.zshrc` aren't loaded there, so use the full command. Commands that use `sudo` ask for your password as usual.

They're saved in `~/.config/mole/my_commands`, one per line as name, a Tab, then the command. You can edit that file directly; lines starting with `#` are ignored, and the menu keeps them.

## Status

- The bars stretch to fill the window; make the window wider for longer bars.
- **R** changes how often Status refreshes: 0.5, 1, 2, 5 or 10 seconds, starting at 1. It remembers your choice. The bottom of the window, under a divider as on the command screen, shows the current setting and the keys: R Refresh, C CPU cores and Q Quit.
- **C** (Mole's own key) cycles through 2, 4, 8 and all CPU cores and remembers your choice; a window too short for all of them shows fewer.
- The GPU card shows total GPU use, updated with every refresh like CPU use, plus the chip and its GPU core count. macOS reports GPU use for the GPU as a whole, not for each GPU core.

If you pull changes with `git pull`, the next update rebuilds the Go parts if needed, or run `make build` yourself.

## Software updates

Choose **Software updates** in the menu, or run `glimwell updates`, or just `u` (`~/.local/bin/u`, which runs `glimwell updates`; `u -n` previews). **Preview** (`glimwell updates --dry-run`) only lists what's available.

It checks Homebrew, the App Store, macOS, your other apps and your Ollama models, then shows one A–Z list, each row starting with its source, under a heading line. Nothing starts selected: pick with the arrow keys and Space (A selects all, / searches), and press D to update the ones you picked. Enter shows an update's details: its source, versions, its Homebrew name, App Store ID or app, and what updating it does (the command it runs, whether the app quits or asks for a password).

| Source (as the list shows it) | Installs with |
|---|---|
| Homebrew: Homebrew apps; "updates itself" marks apps that also update on their own | `brew upgrade --cask --greedy` |
| Move to Homebrew: apps you installed yourself that Homebrew has a newer version of | `brew install --cask --force`, which replaces your copy; settings stay |
| Own updater: apps you installed yourself whose own updater (Sparkle) lists a newer version | opens the app, whose updater installs it |
| App Store | `mas upgrade`, which may ask for your password |
| Command-line tool (Homebrew formulae) | `brew upgrade --formula` |
| macOS | `softwareupdate --install`, after your password |
| macOS, "needs a restart" | opens Software Update in System Settings |
| Ollama: models you have whose registry has a newer download, or that you added from Hugging Face and that have newer files there | `ollama pull`, or for Hugging Face the same download, trial start and rename as Add Hugging Face MLX |

- A confirm screen lists your picks and warns about what they do (apps quit, your copy is replaced, a password is needed). Enter installs; any other key cancels.
- **The app Glimwell is running in is never updated from Glimwell.** Updating your terminal (iTerm2, for one) from inside it can end the run: Homebrew may quit the app midway, which stops Glimwell and the update with it, and an app's own updater restarts it. Glimwell recognizes that app (from the app that started your shell, `TERM_PROGRAM`, the variables Ghostty, WezTerm, Warp, Hyper, Tabby, kitty and Alacritty set, and the parent processes), marks its row "runs Glimwell", and if you pick it, leaves it out. The confirm screen and the summary say how to update it from where its update comes from: for Homebrew, quit the app and run the command Glimwell would have run (shown on a line of its own) in Terminal, which macOS updates itself so it is never the one left out; for an app with its own updater, its Check for Updates; for the App Store, its Updates page. History records it as skipped.
- Each update runs with its own output on screen, then a summary says what updated and what didn't, and why. Each one is recorded in History. When an update fails, the summary and History give the tool's own error line (Homebrew's or mas's "Error: ..."), not just which tool failed.
- Homebrew sometimes stops an upgrade because a copy of the item's own file is still in Homebrew's folder for it, left by an earlier upgrade that stopped partway: "It seems there is already a Font at '/opt/homebrew/Caskroom/<name>/<version>/<file>'". Software updates then tries once more with `--force`, which lets Homebrew replace that copy, and the summary names what was updated this way. When the file named is anywhere outside that item's own Homebrew folder, nothing is retried and the error is shown.
- Ollama models are checked the way Ollama model updates checks them (each model's saved manifest against its registry's, Hugging Face models against their newest commit), and only models with an update join the list. Only Ollama's service can list the models, so with Ollama off a note above the list says they weren't checked; open the Ollama app and check again. (Its models folder can't stand in: Ollama 0.40 moved manifests to `manifests-v2` and left stale copies in `manifests`, which read as updates that aren't there.) Picked models update after the other updates, in one run of Ollama model updates; if Ollama went off in between, it is turned on without asking, since you already confirmed, and off again after. Models that couldn't be checked are counted in a note above the list.
- Checking can take a minute: Homebrew refreshes its version list first, and macOS is slowest to answer.
- No Homebrew: Homebrew apps and tools are skipped, with a note. No `mas` (the App Store tool): it offers to install it with Homebrew.
- Pinned formulae (`brew pin`) are left out. Apps that report no version number (`latest`) are marked "always reinstalls".
- "older version, Homebrew's choice" marks an update to a lower version number: Homebrew moved that formula to another line on purpose (openssl@3 went from 3.6 to its long-term 3.5 line).
- "Own updater" reads the update feed the app names in its Info.plist (`SUFeedURL`), skipping beta channels and versions that need a newer macOS. Installing stays with the app, which checks the download's signature: the apps open after the other updates, and the summary names them. If an app doesn't offer the update, choose Check for Updates in its menu. Apps Homebrew manages, App Store and Apple apps, and apps offered for Move to Homebrew aren't checked this way.
- An app joins "Move to Homebrew" only when all of these hold:
  - exactly one Homebrew app matches its name, and that Homebrew app doesn't update itself;
  - your copy is the only one, at the place Homebrew would put it (`/Applications/<name>.app`);
  - its bundle ID is one the Homebrew app names;
  - Homebrew's version is clearly newer.

  App Store and Apple apps never qualify. Most Homebrew apps name a different install location for their app, so these apps can't qualify either, and the offer is rare.
- Software updates is a Glimwell addition. Mole leaves package management out on purpose, so this part won't be offered to Mole.

## Ollama models

For [Ollama](https://ollama.com) models. Choose **Ollama model updates**, **Add Ollama models**, **Add Hugging Face MLX** or **Ollama model removal** in the menu, or run `glimwell models`:

| Menu | Command | What it does |
|---|---|---|
| Ollama model updates | `glimwell models` | Checks each model for an update, including models added from Hugging Face, and installs the ones you pick |
| Preview | `glimwell models --dry-run` | Lists your models with size, update status and which are in use, changing nothing |
| Add Ollama models | `glimwell models --download` | Browse Ollama's library; a model's screen downloads its versions |
| Preview | `glimwell models --download --dry-run` | Lists the models in Ollama's library, downloading nothing |
| Add Hugging Face MLX | `glimwell models --huggingface` | Browse MLX models on Hugging Face; a model's screen adds it to Ollama, checked to work (Apple silicon) |
| Preview | `glimwell models --huggingface --dry-run` | Lists the MLX models on Hugging Face that Ollama runs, downloading nothing |
| Ollama model removal | `glimwell models --remove` | Removes the models you pick |
| Preview | `glimwell models --remove --dry-run` | Lists your models and their sizes, removing nothing |

- **Ollama off:** the models are only reachable while Ollama runs. If it's off, Ollama models asks first (Enter turns it on, ESC goes back), opens the Ollama app in the background (or runs `ollama serve` when there's only the command), and turns it off again when it's done, so Ollama ends as it was found. The summary says so. If Ollama isn't installed, it says where to get it. From a script, or in a Preview, it doesn't turn Ollama on; it says to open the app.
- **Update check:** for each model, it asks the model's registry (Ollama's, or another such as hf.co) for the model's current manifest and compares it with the one Ollama saved when it downloaded the model. A model added with Add Hugging Face MLX is checked on Hugging Face instead (below). A model that changed shows "update available"; one built on this Mac (`ollama create`) shows "made on this Mac"; one it couldn't reach shows "couldn't check", and the list ends with how many couldn't be checked instead of "No updates". The list shows only models with an update, none selected. On Apple silicon, your models' lists (updates, Preview, removal) mark **MLX** on the models Ollama runs on its MLX engine, as Ollama itself reports it, and a model's details say which engine runs it. Updating runs `ollama pull`, which downloads only the parts that changed.
- **Better versions for this Mac:** Ollama model updates also lists, as "better" rows under the updates, replacements for your models: the **MLX** version of a model at the same size, for one that runs on Ollama's standard engine (Ollama says which engine runs each model), and a **newer generation** of a model by its name (qwen3.5 to qwen3.8, qwen2.5-coder to qwen3-coder) in a version of about the same size, half to twice the parameters, that fits this Mac's memory, its MLX version first. A generation only in other sizes is no replacement (llama3.3 comes only in 70b, so it doesn't replace llama3.2:3b), and one you already have at about the size isn't offered. A model added from Hugging Face is matched by its name (Qwen3.5-9B-4bit is qwen3.5 at 9b) and offered only MLX versions. Picking one downloads the replacement, starts it once to check that it works, and only then removes the old model; one that doesn't start is removed again and the old one stays. The Preview lists them too.
- **Add Ollama models** is Ollama's library to browse. Ollama has no list of its models for programs, so the list comes from its web page, ollama.com/library: one row per model, with "installed" when you have a version of it, the download size of what `ollama pull <model>` gets (its latest version), the sizes it comes in, how often it's pulled (in K, M or B, one decimal), and when Ollama last updated it; Ollama's page gives no publish date. Models that only run on Ollama's servers are left out. Search finds a model by name, what it can do, or its description. On Apple silicon the list also marks **MLX** on the models that have MLX versions, and the MLX heading's menu shows only those; a model opened from the library shown that way shows only its MLX versions too. The sizes and MLX marks come from each model's tags page, so the first look reads all of them (a few seconds), and later looks read a page again only when the library shows the model changed, or after a week (kept in `~/Library/Caches/glimwell/models`).
- **A model's screen** (Enter on it) shows who makes it and the country, from a list Glimwell keeps of the families in Ollama's library (a model not on it shows none), its pulls and date, its description, what it can do in short words (tools, vision, think, embed...) and its page; then its versions, from its tags page (ollama.com/library/<model>/tags), one row each: "installed", or "latest" on the version the model's name alone downloads (Ollama's `latest` tag; the screen says so); whether it fits this Mac's memory ("fits" up to half the memory, "tight" up to three quarters, "too big" beyond); download size; context window; what it reads (Text, Image); **MLX** on the versions Ollama built for Apple's MLX engine, which run on Apple silicon (an Intel Mac isn't offered them). Versions that only run on Ollama's servers are left out. The versions open smallest first, and search finds `mlx`, `latest` or `installed` too. If a tags page can't be read, the model's sizes are listed without the details.
- **Downloading:** **Enter** downloads the version under the cursor, or the ones selected with Space, after one line that gives the download size and whether it fits; you come back to the same screen with it marked installed. Q goes back to the list where you left it, and Q there ends with a summary of what was downloaded. If the library page can't be read (offline, or redesigned), it asks for a name as the library shows it and checks it with the registry first.
- **The MLX version instead:** on Apple silicon, picking a version that isn't MLX, where the same size has an MLX version, asks first: Enter downloads the MLX one instead (its size and memory fit shown), N the one picked, ESC cancels. A model's screen also says when the library has a newer generation of it.
- **Updated:** a model's versions show how long ago each changed, as its tags page says ("3 weeks", "5 months"), sort by it, and filter by the last week, month, three months or year. A narrow window drops the Context and Input columns before cutting the names; F still filters by them.
- **Add Hugging Face MLX** (Apple silicon). It only adds models; Ollama model updates keeps them up to date. Ollama's library has MLX versions of only a few dozen models (38 of 251 on 2026-11-05); Hugging Face has hundreds more. `ollama pull hf.co/...` takes only GGUF files and refuses MLX ones, but `ollama create` adds a folder of MLX files as a model that runs on Ollama's MLX engine, when Ollama knows the model's family. For a family it doesn't, the model is added and then fails to start, or has no chat template and answers with nonsense (both seen with an MLX Llama 3.2). So:
  - The list holds the most downloaded MLX models on Hugging Face (`filter=mlx`, top 2,000) that are open to download without signing in, are chat models, and belong to a family of Ollama's own MLX models (Qwen 3.5, Gemma 4, Nemotron H, LFM3 and others), read from the `config.json` in those models' registry manifests, so the list grows as Ollama adds families. Each row: "added" when you have it, or else whether it fits this Mac's memory; name; quantization (4-bit, bf16...); about how big (an estimate from Hugging Face's parameter counts, exact unless the model mixes bits across layers); "vision" when it reads images; downloads in the last month; and the date it was published. The family is on the model's screen, and search finds it. Names get the room the window leaves. It opens A–Z; search finds a name, family, quantization or `added`.
  - **A model's screen** (Enter on it) shows who made it and the country (the original maker, such as Qwen's Alibaba Cloud, not the account that converted it), its family, quantization, exact size read from its file list, whether it fits, what it reads, downloads, dates, its name in Ollama (`hf.co/<owner>/<model>`, lowercased, as Ollama names Hugging Face models) and its page. **Enter** adds it, after one line that says adding needs twice the size free for a while: the download, then Ollama's copy. Q goes back to the list.
  - Each model's files (not its readme, pictures or other formats' weights, and only the weight files its `model.safetensors.index.json` names, since some models hold two whole sets) download from that exact commit and are checked against Hugging Face's size and SHA-256; a file that doesn't match is deleted. A download that stops keeps what it got, and trying again continues; the summary says where it is. A `config.json` that leaves out the quantization mode gets MLX's default, `affine`, which older conversions omit and Ollama's MLX engine otherwise fails on.
  - `ollama create` adds it under a trial name; Glimwell then checks it has a chat template and starts it once (one word, then out of memory). Only then does it get its name, so a model that fails is removed again and never replaces a working one. The download is deleted once Ollama has its copy.
  - Each model added is recorded in `~/.config/mole/glimwell-hf-models` with its commit. The update check compares the model's files with Hugging Face's newest commit (a readme edit is no update), and updating downloads it again in full, with the same trial first.
- **Removal:** the list shows every model, A–Z. A model in use is unloaded first (`ollama stop`), then `ollama rm` deletes it: Ollama's models don't go to the Trash, and the confirm screen says so. Models share some files, so the space freed can be less than the sizes shown; the summary counts only models that were removed.
- While models download, each gets a heading, with "2 of 3" when there are several, then Ollama's own progress bar (each part's share, speed and time left); a Hugging Face model shows one line with the file, how much of the model is here, the speed and the time left. The summary at the end says what finished and why anything didn't.
- Downloads, updates and removals are recorded in History, with Ollama's own error line when one fails.
- It talks to Ollama where the `ollama` command does: `OLLAMA_HOST`, else this Mac.
- The library and tags pages were checked live on 2026-11-04, and Hugging Face MLX on 2026-11-05 (an MLX Qwen 3.5 was added and answered; an MLX Llama 3.2 was refused for having no chat template); the tests use cut-down copies of the pages saved those days. A redesign of either page can break these lists.
- Ollama models is a Glimwell addition, like Software updates.

## Updating

Choose **Update Glimwell** in the menu, press U when an update notice shows, or run `glimwell update`. What it does depends on how this copy was installed:

| Copy | Update Glimwell |
|---|---|
| Installed with the one-line installer (`~/.local/share/glimwell`) | Installs the newest Glimwell release: downloads it, checks it against its checksums, and puts it in place of the old copy. Your commands and settings in `~/.config/mole` stay. History records it. |
| Your git folder, which has Mole as its `upstream` remote | Brings in Mole's latest changes (below) |
| Another git copy (a clone without `upstream`) | Says to run `git pull`, then `make build` |
| Anything else (a downloaded zip, say) | Says to install with the one-line installer |

The menu's update notice works the same way: a copy from the installer is told when a newer Glimwell release is out (checked once a day, in the background); your git folder is told when Mole has a new release to bring in.

### Bringing in Mole's changes (your git folder)

```sh
bash scripts/glimwell-sync.sh
```

It first brings down any Glimwell changes already on GitHub, then copies Mole's latest changes into `main`, merges them into the `glimwell` branch, and pushes both to GitHub. When one of the Go parts (Analyze, Status, Software updates, Ollama models, the command screen) is older than its code, including after a `git pull`, it rebuilds them (`make build`). It stops and says what to do if you have uncommitted changes, are on another branch, can't reach GitHub or Mole, or if Mole changed the same lines as Glimwell. When Mole changes a file Glimwell removed (its READMEs and images, for example) or rewrote (`SECURITY.md`, `CONTRIBUTING.md`, the issue forms), Glimwell's side is kept and the merge carries on; the list is at the top of the script. When it stops on uncommitted changes or a missing connection, it still rebuilds the Go parts if they're older than the code in your folder, so Glimwell runs that code; after a conflict it doesn't, since the code is half merged.

People who installed Glimwell get these changes with the next release you publish.

## Installing for everyone else

The front page (`.github/README.md`) gives this line to paste into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/RosBradley/glimwell-cli/glimwell/glimwell-get.sh | bash
```

`glimwell-get.sh` asks GitHub for the newest Glimwell release, downloads its files and the Go parts built for that Mac (Apple silicon or Intel), and checks each against the release's `SHA256SUMS`; a mismatch stops it with nothing changed. It installs to `~/.local/share/glimwell` and runs `scripts/glimwell-install.sh` from there to set up the commands, so it needs no Go, no git and no password. Running it again repairs the commands. It refuses to replace a `~/.local/share/glimwell` it didn't put there.

## Publishing a release

People only get what you publish, so a release is your "this version is ready". When the `glimwell` branch is pushed and you've tried it:

```sh
bash scripts/glimwell-release.sh
```

It checks that you're on `glimwell` with everything committed and pushed, shows the version (today's date, such as `2026.10.26`; a second release that day is `2026.10.26.2`), and asks before publishing (Enter publishes, ESC cancels). Then it pushes the tag `glimwell-2026.10.26`. GitHub takes it from there (`.github/workflows/glimwell-release.yml`, about 10 minutes):

1. checks that the tag is on the `glimwell` branch;
2. runs the Go tests and Glimwell's tests (`tests/glimwell_*.bats`) on a Mac;
3. builds the release files (`scripts/glimwell-release-build.sh`): the files of that commit, the Go parts for Apple silicon and for Intel, and their checksums;
4. records that GitHub built them (an attestation anyone can check with `gh attestation verify`);
5. publishes the release, with notes listing the changes since the last one.

If a step fails, nothing is published: fix it, push, and run the script again. GitHub sometimes has no Apple-silicon Mac free: the job then waits 15 minutes and is cancelled before any step runs. `.github/workflows/glimwell-release-retry.yml` notices that and starts the release again by itself, up to 20 tries (about five hours); a release that ran and failed, or that you cancelled, isn't started again. A commit whose tag never became a release can be tagged again after removing the tag; the script says how.

You can add it to the menu under My commands, as `bash ~/Developer/glimwell-cli/scripts/glimwell-release.sh`.

One-time setup on GitHub:

- **Actions** must be on for the fork (the Actions tab offers to turn them on). Mole's own workflows then run on pushes to `main` too; turn them off one by one in the Actions tab if you don't want them. Mole's Release only answers to `V` tags and its contributors robot only runs in tw93's repository, so neither touches Glimwell.
- **Default branch:** set it to `glimwell` (Settings, General), so the repository's page shows Glimwell's front page and files instead of Mole's.
