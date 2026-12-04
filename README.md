# Ramal

A native macOS Git client that starts from a catalog of repositories and is
built around branches: see them, and operate on them, in one repository or
across all of them at once.

Ramal reads a *manifest* — a plain text file listing your repositories — and
shows every one of them, cloned or not, grouped by folder. Its home screen is
an overview of the branches that need attention anywhere in the catalog: work
not pushed, branches behind their upstream, uncommitted changes, upstreams
that are gone.

> **Status:** early. Ramal does not stage or commit yet, and it does not
> resolve conflicts; it sits beside your editor and terminal.

## What it does

- **Catalog.** A sidebar tree built from the manifest paths. Repositories that
  are not on disk are one click away from being cloned.
- **Overview.** Every local branch that is ahead, behind, diverged, without an
  upstream, with a deleted upstream, or carrying uncommitted changes. Fetch,
  fast-forward and clean up in bulk; each bulk action lists what it will touch
  before it runs.
- **Repository.** Branch list, commit graph and a read-only view of each
  commit. Check out, create, rename, delete (local and remote), set upstream,
  fetch, pull, push, merge and rebase. Drag one branch onto another to merge
  or rebase.
- **Palette.** `⌘K` jumps to any repository or branch, or runs an action.

Ramal drives your own `git`, so it honours your configuration, SSH setup,
credential helpers and hooks. It never touches the network unless you ask,
it shows git's refusals word for word, and it asks before anything that
loses work: deleting a branch with commits found nowhere else, deleting a
remote branch, force pushing (always `--force-with-lease`).

## The manifest

A delimited text file with a header row, one repository per line:

```
path;url;team
tools/ramal;git@example.com:me/ramal.git;core
tools/_archived/old-thing;git@example.com:me/old-thing.git;core
notes;;
```

- One column holds the repository **path**, relative to a root folder.
  Each path component becomes a group in the sidebar.
- One column holds the **remote URL**, used for cloning. It may be empty.
- Every other column is kept as metadata.

In **Settings** you choose the file, the root folder (by default, the folder
the manifest is in), the delimiter, and which columns hold the path and the
URL (by default, the first and the second). Ramal only reads the manifest and
reloads it when it changes.

You can also set a command to run in each new clone. `{COLUMN}` inserts that
column of the row, quoted for the shell — for example
`git config user.email {email}`.

## Build

Requires macOS 14 or later and a Swift 6 toolchain. No other dependencies.

```sh
swift build                 # debug build
swift run Ramal             # run without bundling
./scripts/bundle.sh         # release build → build/Ramal.app
swift scripts/make-icon.swift   # regenerate Resources/Ramal.icns
```

## Test

```sh
swift test
```

The tests use Swift Testing, which ships with Xcode; the Command Line Tools
alone cannot run them. Tests that exercise git create throwaway repositories
in the temporary directory.

## Layout

- `Sources/RamalCore` — no UI: manifest reading, running git, parsing its
  machine-readable output, graph layout, the rules for what needs attention.
- `Sources/Ramal` — the SwiftUI app.

## License

MIT. See [LICENSE](LICENSE).
