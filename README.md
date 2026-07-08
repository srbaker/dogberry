# Dogberry

A searchable package index for [Rowan](https://github.com/GemTalk/Rowan)
packages (Smalltalk / GemStone) — think Swift Package Index or Packagist, for
the Rowan world. It's a static site served from GitHub Pages, built by a small
Ruby toolchain. The name is the Atlantic-Canadian vernacular for the rowan berry.

Metadata is served as **STON** (Smalltalk Object Notation — the canonical,
source-of-truth format) and as **JSON** alongside it, so browsers and a future
GemStone/S application can each read the shape they prefer.

## How it works — the Homebrew model

1. **Source of truth:** [`packages.ston`](packages.ston) — a STON array of
   package git URLs, edited by pull request.
2. **Build:** [`bin/build`](bin/build) clones each repo (via
   [rugged](https://github.com/libgit2/rugged)/libgit2), reads its Rowan load
   spec, extracts index metadata, and resolves the version from the latest git
   tag.
3. **Output:** committed into [`docs/`](docs/) on `master` and served by GitHub
   Pages. No server, no database, no branch juggling.

## Package metadata

Each package declares its index metadata in its own Rowan load spec
(`rowan/specs/<Project>.ston`), under `platformProperties` → `'packageIndex'`.
Rowan's loader ignores unknown keys, so this is invisible to normal loading:

```ston
'packageIndex' : {
  #description : 'A concise description',       "required"
  #author : 'Jane Smith <jane@example.com>',    "required; email optional"
  #license : 'MIT',                             "required; SPDX id"
  #keywords : [ 'networking', 'http' ],         "optional"
  #homepage : 'https://example.com',            "optional"
  #documentation : 'https://docs.example.com',  "optional"
  #iconUrl : 'https://example.com/icon.png',    "optional"
  #deprecated : false                           "optional"
}
```

`version` comes from the latest git tag, not from metadata. Packages missing a
`packageIndex` block still appear (with whatever can be derived) — the build
warns rather than fails.

## Data shape (the contract)

Shared by the build, the UI, and any future Phase-2 app — don't rename casually.

- **Index** (`docs/index.ston` / `.json`, and `docs/data.js`):
  `name`, `version`, `description`, `author`, `license`, `keywords`, `gitUrl`.
- **Per-package** (`docs/packages/<Name>.ston` / `.json`): the above plus
  `authorEmail`, `homepage`, `documentation`, `iconUrl`, `deprecated`, `repository`.

## Adding a package

Open a PR that inserts your repo's HTTPS `.git` URL into `packages.ston` in
alphabetical order. CI validates it (HTTPS only, `.git` suffix, sorted, unique,
reachable). On merge, the index rebuilds automatically.

## Local development

Requires [mise](https://mise.jdx.dev) (pins Ruby via `mise.toml`) and a C
toolchain for rugged's native extension.

```sh
mise install          # install the pinned Ruby
bundle install        # install rugged, rake, webrick
rake test             # run the STON + metadata test suites
rake validate         # lint packages.ston (add no_reachable=1 to skip network)
rake build            # regenerate docs/ from packages.ston
rake serve            # serve docs/ at http://localhost:8000
```

## Layout

```
packages.ston            source of truth (STON array of git URLs)
lib/ston.rb              standalone STON reader + writer (pure stdlib)
lib/dogberry/            metadata extraction, build, validate
bin/build, bin/validate  entry points
test/                    minitest suites
docs/                    GitHub Pages root (static site + generated data)
.github/workflows/       validate (on PR) + build (on merge to master)
```

## License

MIT — see [LICENSE](LICENSE).
