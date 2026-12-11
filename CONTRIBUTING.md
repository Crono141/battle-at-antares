# Contributing to Battle at Antares

Battle at Antares is Master of Orion II with a new interface: the original game's rules, races and AI, played through a native interface (the Godot frontend under `frontend/godot/project/` and the queries and commands it uses in `src/antares/`). Contributions may include bug fixes, interface work, tests, documentation, portability improvements and other focused changes.

Battle at Antares is a hard fork of [Orion2 Redone](https://github.com/orion2re/orion2re) (orion2re), the restoration of the Master of Orion II engine. It keeps pulling in Redone's main branch for as long as that's viable, and code may one day go back to Redone or the two may merge again. So every rule Redone sets for its code is kept in this file and applies here, and Battle at Antares adds its own on top. Exceptions approved here (see [How the rules work](#how-the-rules-work)) apply to Battle at Antares only: a change offered to Redone has to meet Redone's own rules there.

Contents:

- [How the rules work](#how-the-rules-work)
- [Reporting a bug](#reporting-a-bug)
- [Talk first](#talk-first)
- [Battle at Antares: rules for the native interface](#battle-at-antares-rules-for-the-native-interface)
- [Preserve game behavior](#preserve-game-behavior)
- [Changes to Redone's code](#changes-to-redones-code)
- [Take responsibility for submitted work](#take-responsibility-for-submitted-work)
- [Prepare reviewable changes](#prepare-reviewable-changes)
- [Copyright and licensing](#copyright-and-licensing)
- [Preparing a change](#preparing-a-change)
- [Pull requests](#pull-requests)
- [Review and merging](#review-and-merging)
- [Maintainers](#maintainers)

## How the rules work

The rules in this file are of three kinds. They differ in who can set them aside.

- **Fixed rules** can't be set aside by anyone. They are [Copyright and licensing](#copyright-and-licensing) and [Take responsibility for submitted work](#take-responsibility-for-submitted-work), including disclosing AI assistance.
- **Project rules** are the two [rules for the native interface](#battle-at-antares-rules-for-the-native-interface), [Preserve game behavior](#preserve-game-behavior), [Changes to Redone's code](#changes-to-redones-code), [Talk first](#talk-first), the [pull request template](#pull-requests) and the two reviews in [Review and merging](#review-and-merging). A maintainer may approve an exception to one of them, in the pull request's discussion, giving the reason, so the decision can be found later. This includes a maintainer's own pull request. If the maintainers disagree, the owner decides.
- **Guidelines** are the [style guide](STYLEGUIDE.md), the advice on scope and size in [Prepare reviewable changes](#prepare-reviewable-changes), the steps in [Preparing a change](#preparing-a-change), and [Reporting a bug](#reporting-a-bug). The reviewer judges these case by case. If a pull request departs from one, say why in the pull request.

Maintainers follow the same rules as everyone else, for their own pull requests too.

Code already on main that breaks a rule isn't held against a pull request that only works near it. A pull request mustn't spread it, though: code it copies or moves counts as new, and has to follow the rules. Reviews list such problems separately, as pre-existing, so they can be fixed in their own pull request.

## Reporting a bug

Open an [issue](https://github.com/Crono141/battle-at-antares/issues/new/choose) with the bug report template. A report is easiest to act on when it has:

- the version shown in the launcher's title or, if you built the game yourself rather than using a release, the commit you built from (`git rev-parse --short HEAD`); the system (Windows, Linux or macOS) and how it was installed (installer, archive, AppImage, Flatpak);
- the interface (the native one or the classic screens), the rules or mods in use, and whether it was a single-player, hotseat or network game;
- what happened, what was expected, and the steps that lead to it;
- the save from just before it happens, zipped, and screenshots where they help;
- the latest log from the `logs` folder (see [Where your files live](README.md#where-your-files-live)) and, if the classic game crashed on Windows, the crash dump from the `crashes` folder beside `logs`;
- for a problem in the new interface, also `godot.log`, which has the interface's own errors. It is in Godot's folder for the game: `%APPDATA%\Godot\app_userdata\Battle at Antares\logs\` on Windows, `~/.local/share/godot/app_userdata/Battle at Antares/logs/` on Linux, and `~/Library/Application Support/Godot/app_userdata/Battle at Antares/logs/` on macOS.

If the same thing happens in the original game or in Redone, say so. It may be the original's behavior rather than a bug here (see [Preserve game behavior](#preserve-game-behavior)), but it's still worth reporting.

## Talk first

Questions, ideas and play-test reports are welcome in #battle-at-antares on the [Master of Orion II Discord](https://discord.gg/J75f8DNUUq). Decisions, though, are recorded on GitHub. If something is agreed on Discord, summarise it, with a link to the messages where you can, in the issue or pull request it affects. Then the reasoning can still be found later.

For anything that isn't small, open an issue before writing the code, with the change proposal template. The issue holds the discussion and the decision, and the pull request then links it ("Closes #N").

- For an interface change, include a mockup (a sketch, a screenshot or an ASCII layout is enough), say what it shows, and say why it passes [rule 1](#1-show-players-only-what-they-could-find-out-in-the-original-game).
- For a change to gameplay, saves, multiplayer or Redone's code, describe the intended behavior, the evidence from the original game, and the effect on compatibility.
- For a new or changed dependency, say what it is, its license, and why it's needed (see [Check licenses and provenance](#check-licenses-and-provenance)).

Small changes can go straight to a pull request:

- a bug fix that restores the intended behavior: the original game's, or this project's where it deliberately differs. A change that makes gameplay, saves, multiplayer or determinism differ from that isn't a bug fix here, and needs an issue (see [Preserve game behavior](#preserve-game-behavior));
- a typo or wording fix;
- a change within one panel that shows no new information, adds no new controls and raises no question under the rules.

A change isn't small if it shows the player something the interface or the original didn't show before. That includes a value worked out from values already on screen, and a message the original doesn't post. This holds for bug fixes too: a fix that also adds a message or a value isn't small. A change to [Redone's code](#changes-to-redones-code) is small only if it is a bug fix.

If you aren't sure whether a change is small, open the issue.

## Battle at Antares: rules for the native interface

Changes to the native interface (the Godot frontend under `frontend/godot/project/` and the queries and commands it uses in `src/antares/`) also follow these two rules. Reviewers check every pull request against them.

### 1. Show players only what they could find out in the original game

The interface must not give players information they couldn't find out for themselves in the original game or in Redone. This applies most of all to other empires: their technology, ship designs and parts, combat values, leaders and plans. An enemy ship's details may appear only where an original screen shows them, for example after a Scan in battle, and only to the same extent.

The exception is unnecessary obfuscation of the player's own information. If the original game knows something about the player's own empire but makes it hard to see, the interface may show it plainly. Examples are what a building would change at a colony before it is built, or a leader's level. Values shown this way must be the ones the game's rules actually use. They must not be estimates that can disagree with what happens next turn.

Sometimes a value the player could find out appears nowhere in the original as such: the player had to work it out by hand, from the rules, the help or several screens. The interface may then work it out for the player, inside the game. It shows the value the rules use, even where an original screen shows a different or simplified one, because the point is to spare the player the arithmetic. A combination of rules and settings can stop the player from knowing a value at all: for example `disable_scan`, `diplomacy noreport`, or an empire not yet met. In those combinations, don't show it. If that's hard to get right for every combination, don't show it in any.

In practice:

- A query sends player-only fields only for the player's own colonies, ships and leaders, and leaves them out for everyone else. Don't send them and then hide them in the view: the multiplayer and live-control clients see what a query returns.
- If a rule such as `disable_scan` hides information, the views show nothing in its place, not zeros or placeholders.
- If you aren't sure whether the original reveals something, say so in the pull request and cite the original screen's code (for example `CMBTDRW1` for the battle scan box).

### 2. Keep the interface themeable and moddable

The look comes from the active theme, and the content comes from the game's data and mods. Views don't hard-code either of them.

- Colours, fonts, font sizes, styleboxes and spacing come from the theme: the type variations and theme names in [UI packages](docs/content/authoring-mods/ui-packages.md#themes). Don't put colour constants in a view. For example, a progress bar's fill colours belong in the theme, not in the panel's script. If a view needs a look the theme doesn't name yet, add a theme entry. Give it a sensible fallback so that themes that don't define it, including other people's themes, still work. Then style it in the themes that ship with the game.
- Pictures come from the game's own art (LBX sprites, through the art and HD-pack pipeline) or from the theme. Don't replace the game's art or swap the theme to fix one complaint.
- Text the game takes from its data files (names, help, messages) should still come from there, so that string overrides in mods keep working. If a view has to word something differently, say so in the pull request.
- Rules, costs and limits come from the game and its configuration (CFG and mods), not from numbers copied into the interface.

## Preserve game behavior

Treat compatibility and established game behavior as project requirements. They take priority over cleanup, redesign, balance changes, and personal preference.

A bug fix that restores the original game's behavior doesn't need these steps (see [Talk first](#talk-first)). Before changing gameplay, saved games, multiplayer behavior, network protocols, deterministic execution, data formats, mod compatibility, or compatibility with original game data:

- Open an issue. Describe the intended behavior and compatibility impact.
- Distinguish original game behavior from a defect in this project.
- Provide evidence for the proposed behavior where practical.
- Keep compatibility changes separate from unrelated refactoring.
- Include focused tests or a reproducible manual test plan.

Discuss and obtain approval before implementing a change that could cause crashes, data loss, save corruption, incompatible multiplayer sessions, or irreversible format changes. Include a migration or rollback plan where applicable. Battle at Antares plays network games with Redone, so a change to the network protocol or to what both sides compute must keep that working, or be agreed as a break first.

Maintainers may decline a technically sound change when its compatibility risk, maintenance cost, or departure from the project's goals is too high. Discuss and obtain approval for any required compatibility break before implementation.

## Changes to Redone's code

Redone's code is the code Battle at Antares shares with Redone: the files and functions that came from Redone, in the restored game in `src/game/`, configuration, Lua, networking, the launcher, the build, the tests and the documentation portal. If a file or function exists on Redone's main branch, it's Redone's. Every change to it makes the next pull from Redone harder.

Battle at Antares's own code includes the tests and test fakes it added, and functions added for the native interface, even where they sit in one of Redone's files or folders. A test or fake that exists on Redone's main is Redone's, like any other file. Adding a function or a test of Battle at Antares's own to one of Redone's files doesn't count as changing Redone's code, but say so in the pull request. Adding to one of Redone's files still makes pulls harder, though, so prefer `src/antares/` and Battle at Antares's own files.

- Keep changes to Redone's code small. Put them in commits of their own, not in a commit that also changes Battle at Antares's code. Follow the [style guide](STYLEGUIDE.md).
- Prefer adding a query or hook in `src/antares/` to changing the game's code, when that does the job.
- Say in the pull request that it changes Redone's code, and where.
- If the change could go to Redone and isn't urgent, offer it to [Redone](https://github.com/orion2re/orion2re) too, ideally as a pull request opened at the same time, and link it from ours. Once Redone takes it, the next pull brings it back unchanged.
- Battle at Antares doesn't wait for Redone. Sending a change upstream first can slow things down, especially where Battle at Antares has drifted from Redone's main and the change would have to be reworked for it. The pull request here can be merged on its own schedule. If Redone later lands its own version, the next pull takes Redone's.
- Urgent fixes, and changes that only make sense for Battle at Antares, needn't be offered. Say why in the pull request.

## Take responsibility for submitted work

Take responsibility for every change submitted under your name. This applies to work written by hand, produced by a script or generator, adapted from another source, or created with AI assistance.

For every submitted change:

- Understand and be able to explain the change.
- Review generated or assisted output as carefully as handwritten work.
- Verify correctness, security, compatibility, provenance, and licensing.
- Run appropriate tests and report the results accurately.
- Address review feedback and defects introduced by the change.

Do not submit speculative bulk changes or generated output that you have not personally reviewed. Disclose generation or AI assistance when it produced or materially rewrote non-trivial content included in the contribution. Code completion, spelling, and grammar suggestions do not need separate disclosure when they do not produce or rewrite non-trivial content.

## Prepare reviewable changes

Keep changes focused, readable, tested, and consistent with the surrounding code. Follow the [project style guide](STYLEGUIDE.md). Avoid unrelated cleanup. Explain non-obvious design decisions.

Maintainer time is limited. Review and acceptance are not guaranteed. Response times vary. Keep the same quality and scope while waiting for review. Small, self-contained changes with clear motivation and evidence are easier to review.

Maintainers may ask for a change to be split, revised, or withdrawn when it is too broad to review safely. Inactive or out-of-scope submissions may be closed. Do not repeatedly request a review. Add a concise update when new information is available.

## Copyright and licensing

### Do not submit proprietary or unlicensed material

Do not add material copied or extracted from Master of Orion II or another proprietary source. This includes executables, art, music, sound, video, fonts, substantial text, game assets, proprietary source code, and data extracted from the original game.

Where the material was obtained does not change this restriction. Do not submit such material from an official release, unofficial distribution, modification, or online source. Submit original assets or third-party assets intended for this project only after maintainers agree to include them. Document their authorship, provenance, and compatible license.

This repository does not distribute the original game data. Users must provide files from a legitimate copy of the game. Code that interoperates with user-supplied game data should keep that data outside the repository and build artifacts.

### Check licenses and provenance

Submit only work that you have the legal right to contribute. The work must be your own, or its source and terms must allow you to provide it under the applicable project license.

Original project code and documentation use the GNU General Public License, version 3 or any later version. See [LICENSE](LICENSE). Contributions to project-owned files must be distributable under that license.

Files under `vendors/` retain their existing licenses and notices. Other identified third-party components retain their own licenses and notices. Changes to third-party files must follow the upstream license and should normally be submitted upstream first.

When adapting third-party material or adding a dependency:

- Identify its source, author, version, and license.
- Confirm that the license is compatible with this repository and the intended distribution.
- Preserve required copyright and license notices.
- Review transitive dependencies and target-platform constraints.
- Explain why the dependency is necessary.

Do not copy code merely because it is publicly visible. Code without a clear compatible license is not acceptable. Do not remove or alter existing license notices unless the change is legally justified and approved.

Stop and ask before submitting material with uncertain provenance or licensing.

## Preparing a change

1. Search existing issues and pull requests for related work.
2. Open an issue first unless the change is small: see [Talk first](#talk-first).
3. Keep each change narrowly scoped. Separate behavior changes from refactoring and formatting, and changes to Redone's code from the rest.
   Where possible, send a bug fix in a pull request of its own, apart from features and other changes, so the fix can be reviewed and merged without waiting for the rest. If a feature needs the fix, say so and stack it on the fix's branch.
4. Follow existing architecture and the [project style guide](STYLEGUIDE.md).
5. Add or update tests when behavior changes or a defect is fixed.
6. Regenerate generated files from their canonical inputs; do not edit generated output by hand.
7. Build the affected targets and run the relevant tests.

Commit messages start with the area and what changed, in plain words, for example "Fleets panel: a filter steps through the fleets that have such ships". The body says why. The story of a bug and how it was found belongs in the commit message or the pull request, not in code comments: comments say what the code does and why.

Initialize vendored submodules before building:

```sh
git submodule update --init --recursive
```

The standard unit-test command is:

```sh
tools/run-tests.sh
```

For changes to the Godot frontend, also run the script check with a Godot 4 editor binary. It needs the GDExtension built for your platform first (on Linux, `cmake --preset linux-godot` and `cmake --build --preset linux-godot`):

```sh
tools/ci/check_godot_project.sh <path-to-godot>
```

Test relevant platform presets or configurations when a change affects platform-specific code. See [README.md](README.md) and `CMakePresets.json` for available presets and build instructions.

CI runs the C++ tests with ASan + UBSan on Linux x64 and macOS ARM64, and with
ASan on Windows x64 using native MSVC (which does not support UBSan).
It uses `linux-debug-asan-tests`, `osx-debug-asan-tests`, and
`win64-debug-asan-tests`, respectively, for configure, build, and CTest.
The Windows preset requires an x64 Visual Studio developer environment with
the MSVC AddressSanitizer component, CMake, Ninja, and Python installed.
All three test jobs must pass before CI builds release packages.

When changing unit-test production dependencies, audit the built Ninja targets on
Linux or macOS without dead-code stripping:

```sh
python3 tools/audit_test_links.py out/build/Darwin/osx-debug-asan-tests
```

Use the corresponding `out/build/Linux/linux-debug-asan-tests` directory on Linux.
The audit preserves sanitizer options and the normal test executables, writes a
`test-link-audit.json` report in the build directory, and returns failure for any
incomplete link. `--target test_name` can be repeated to audit a specific batch.
MSVC already rejects these incomplete links during the normal Windows build.
CI runs the audit after the Linux and macOS tests.
Fix missing test dependencies or use cohesive production units; do not suppress
undefined symbols or add unrelated no-op stubs to make the audit pass.
Prefer existing subsystem boundaries over one-function production files.
Split larger units into cohesive files within their existing namespaces rather
than combining different namespace owners in one file.
Tests of real game data or configuration bindings can use `orion2re_add_game_test`
with scoped state fixtures rather than duplicate globals. Tests that observe
mocked calls should retain their deliberate seams and cover newly supplied
fixture behavior with assertions.

Build-tool regression tests run with:

```sh
python3 -m unittest discover -s tests/build_tools -v
```

## Pull requests

New pull requests start from the [template](.github/pull_request_template.md). Fill in:

- **Motivation**: the problem, and why the change is right for the project.
- **Summary**: a concise description of the implementation, and whether AI assistance produced or rewrote any of it.
- **Testing**: the tests run, with commands, and what was checked by hand or in game. Say plainly if something wasn't tested, and explain any test that fails.
- **Checklist**: tick only the lines that are true for your change, and add a few words under each one you tick. Each line is something reviewers need to look at: a divergence from a rule, or a change that needs extra care. A list with nothing ticked means none of them applies.
- **References**: "Closes #N" for the issue, any Discord discussion (summarised), and a Redone pull request if there is one.

Opening a pull request confirms that you understand every change in it, can explain it, and reviewed any AI-assisted work as carefully as your own (see [Take responsibility for submitted work](#take-responsibility-for-submitted-work)).

Also cover, where relevant:

- Impact on gameplay, saves, multiplayer, protocols, determinism, mods, or platform compatibility.
- Known limitations or follow-up work.
- Provenance and license information for adapted code, dependencies, and other third-party material.

Before submitting, confirm that:

- The change is focused and contains no unrelated formatting or cleanup.
- Tests pass, or each test limitation is explained.
- No proprietary game assets or source material are included.
- All contributed material has clear, compatible licensing and provenance.
- Native interface changes follow both rules in "Battle at Antares: rules for the native interface". The interface shows players nothing they couldn't find out in the original game, apart from the player's own information. Views take their colours, fonts and styles from the theme, with nothing hard-coded.

## Review and merging

Every pull request gets two reviews before it is merged, including a maintainer's own:

1. **An AI review against this file, posted as a comment on the pull request** by a maintainer, for the commit being merged. When the pull request is a maintainer's own, either maintainer can post it. The point is to have the check on record, not to replace judgment. Use a prompt like this, with the pull request's diff and description:

   > Review this pull request at commit `<sha>` against CONTRIBUTING.md, for its discussion. Keep it short (about 30 lines, more only when there are several bugs) and impersonal: the comment is posted under the maintainer's name, so write "the code", not "I".
   > 1. The commit reviewed.
   > 2. Bugs, most severe first: file and line, what goes wrong and when, and how sure the review is.
   > 3. Rules that diverge or need a decision (the two native interface rules, preserve game behavior, changes to Redone's code, talk first, take responsibility, copyright and licensing), each with evidence (file and line, or the original game's code) and what would settle it. Then one line saying the other rules hold or don't apply.
   > 4. Checklist lines that apply but aren't ticked or explained, and anything in the description that no longer matches the code.
   > 5. Pre-existing problems in the code it touches, listed separately and not held against it.
   >
   > End with a line saying the review was written by AI (name the tool) and is posted with the maintainer's review.

   A rule *holds* (a gap that doesn't break it, such as tests not yet reported for the latest commit, goes under point 4), *diverges*, *needs a decision* (a question for the maintainers, such as which of two values to show), or *doesn't apply*. Review the commit the pull request will be merged at, and review again when it changes. Pull requests opened before the template existed are reviewed the same way; the review says which checklist lines apply to them rather than counting the missing sections against them.

2. **A review by a maintainer**, who reads the change and the AI review and checks the template's checklist.

A divergence from a rule is discussed and settled in the pull request's discussion, not elsewhere. If an exception is approved, the approval and the reason go there too: see [How the rules work](#how-the-rules-work).

A maintainer may merge their own pull request once both reviews are done and nothing raised in them is still open. Any exception they approve for it is explained in the pull request like any other.

## Maintainers

- [Crono141](https://github.com/Crono141) (owner)
- [dafugg](https://github.com/dafugg)
