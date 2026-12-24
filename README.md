# Ramal

<p align="center">
  <img src="Resources/Ramal.png" alt="Ramal icon: a branch line leaving the main line" width="128">
</p>

A native macOS Git client that starts from a catalog of repositories and is
built around branches: see them, and operate on them, in one repository or
across all of them at once.

Point Ramal at the folder that holds your repositories, or give it a
*manifest* — a plain text file listing them — and it shows every one, grouped
by folder; with a manifest, also the ones not cloned yet. Its home screen is
an overview of the branches that need attention anywhere in the catalog: work
not pushed, branches behind their upstream, uncommitted changes, upstreams
that are gone.

> **Status:** early. Ramal stages and commits whole files; staging part of a
> file, stashing and editing history are still for your terminal.

## What it does

- **Catalog.** A sidebar tree of your repositories, grouped by folder. With a
  manifest, the ones not on disk are one click away from being cloned.
- **Overview.** Every local branch that is ahead, behind, diverged, without an
  upstream, with a deleted upstream, or carrying uncommitted changes. Fetch,
  fast-forward and clean up in bulk; each bulk action lists what it will touch
  before it runs. Repositories in groups whose name starts with `_` can be
  left out: see [Groups set aside](#groups-set-aside).
- **Repository.** Branch and tag list, commit graph labelled with both, and,
  in a column on the right, each commit with its message and its patch file by
  file. Check out, create, rename, delete (local and remote), set upstream,
  fetch, pull, push, merge and rebase. Drag one branch onto another to merge
  or rebase.
- **Committing.** What is not committed is the first row of the history. Pick
  it to stage, unstage or discard each file, or all of them, read their
  patches, write a message and commit with `⌘↩`; **Amend last commit**
  replaces the last one, and with nothing changed it rewords it. A file
  staged in part is listed on both sides. Discarding always asks first, keeps
  what is staged, and moves the files git holds no copy of to the Trash. If
  git or a hook refuses the commit, the message stays.
- **Conflicts.** When a merge, rebase, cherry-pick or revert stops, the files
  in conflict are listed. Resolve each one whole, with one side or the other,
  or block by block: both sides are shown next to each other, to keep one, the
  other or both. A file resolved by mistake can be put back in conflict.
  Editing the merged text by hand is left to your editor.
- **Palette.** `⌘K` jumps to any repository or branch, or runs an action:
  type a branch name to merge, rebase, rename, force push or delete it.

Ramal drives your own `git`, so it honours your configuration, SSH setup,
credential helpers and hooks. It never touches the network unless you ask,
it shows git's refusals word for word, and it asks before anything that
loses work: deleting a branch with commits found nowhere else, deleting a
remote branch, force pushing (always `--force-with-lease`, pinned to the
remote commit you confirmed).

Nothing can hang it for good: every git command can be stopped from the
window, local ones give up on their own after a few minutes, and network ones
are cut off when a transfer stalls. Unless you configured ssh for git
yourself (`core.sshCommand` or `GIT_SSH_COMMAND`), ssh runs in batch mode, so
it fails instead of waiting on a passphrase or an unknown host key.

## Install

With Homebrew:

```sh
brew install --cask bglezseoane/tap/ramal
```

Ramal is not notarized by Apple, so macOS blocks its first launch. To allow
it, either open System Settings > Privacy & Security and click "Open Anyway"
after trying to launch it, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Ramal.app
```

Or build it from source (see below) with `./scripts/bundle.sh --install`.

## From the terminal

The app carries a `ramal` command. Link it from a folder in your `PATH`:

```sh
ln -s /Applications/Ramal.app/Contents/Resources/ramal /usr/local/bin/ramal
```

```sh
ramal            # the repository of the current folder
ramal ~/code/x   # the repository that holds that folder or file
```

A repository of the catalog is selected there. Any other one is added to an
**Opened** section of the sidebar, where it stays until you remove it.
Dropping a folder on the app's icon does the same.

## The catalog

In **Settings**, choose a root folder, a manifest, or both.

**A folder only.** Ramal lists the Git repositories it finds in it, up to four
folders down. It does not look inside a repository or into hidden folders, and
it looks again whenever you come back to the app.

**A manifest.** A CSV or other delimited text file with a header row, one
repository per line:

```
path,url,team
tools/ramal,git@example.com:me/ramal.git,core
tools/_archived/old-thing,git@example.com:me/old-thing.git,core
notes,,
```

- One column holds the repository **path**, relative to a root folder.
  Each path component becomes a group in the sidebar.
- One column holds the **remote URL**, used for cloning. It may be empty.
- Every other column is kept as metadata.

Fields may be quoted as in CSV (`"a, b"`, with `""` for a quote). The
delimiter — comma, semicolon, tab or vertical bar — is detected from the
header unless you pick one. You also choose the root folder (by default, the
folder the manifest is in) and which columns hold the path and the URL (by
default, the first and the second). Ramal only reads the manifest and reloads
it when it changes.

You can also set a command to run in each new clone. `{COLUMN}` inserts that
column of the row — for example `git config user.email {email}`. The value
reaches the shell through an environment variable, so it is never run as
code, even inside quotes. If the command fails, the repository view says so.

Rows whose path has an empty, `.` or `..` component are ignored, so nothing
is cloned or run outside the root folder.

### Groups set aside

A group whose name starts with `_`, such as `tools/_archived` above, is for
repositories you keep but no longer work on. It needs no setting: the name is
the mark, in a folder as in a manifest path, at any depth.

- In the sidebar, these groups start collapsed and dimmed. **Settings →
  Interface** turns that off.
- In the overview, **Hide “_” groups** leaves their branches out of the table
  and of the counts above it. The choice is remembered, and the checkbox only
  shows when there is something to hide. The number next to "Overview" in the
  sidebar and **Fetch All** still cover every repository.

Only groups count: a repository whose own name starts with `_` is not set
aside.

## Build

Requires macOS 14 or later and a Swift 6 toolchain. No other dependencies.

```sh
swift build                 # debug build
swift run Ramal             # run without bundling
./scripts/bundle.sh         # universal release build → build/Ramal.app
./scripts/bundle.sh --install   # … and copy it to /Applications
VERSION=1.2.3 ./scripts/bundle.sh --zip   # … and zip it for a release
swift scripts/make-icon.swift   # regenerate Resources/Ramal.icns and Ramal.png
```

## Test

```sh
swift test
```

The tests use Swift Testing, which ships with Xcode; the Command Line Tools
alone cannot run them. Tests that exercise git create throwaway repositories
in the temporary directory; one signs a commit with a throwaway SSH key, so
it needs `ssh-keygen` (part of macOS).

To look at the interface without a screen, a debug build can draw its window
into a PNG and quit:

```sh
swift run Ramal -manifestPath path/to/repos.csv -snapshot out.png \
    [-select group/repo] [-open folder] [-commit YES] [-change YES [-message text [-write YES]]] \
    [-palette YES [-paletteQuery text]] [-resolve ours|theirs|both [-write YES]] [-snapshotDelay 6]
```

`-manifestPath` and the other settings given this way apply to that run only.
`-change` opens the commit panel and `-message` fills its message. `-resolve`
picks that side in every block of the conflict shown. `-write` then acts: it
commits what is staged, or writes and stages the resolved file, so use it on
a throwaway repository.

## Layout

- `Sources/RamalCore` — no UI: manifest reading, running git, parsing its
  machine-readable output, graph layout, the rules for what needs attention.
- `Sources/Ramal` — the SwiftUI app.

## License

MIT. See [LICENSE](LICENSE).
