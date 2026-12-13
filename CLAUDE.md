# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A Wails (Go backend + Vue3/TS frontend) desktop app for creating Chinese-learning
Anki flashcards from books. Backend does segmentation, dictionary lookups, known-word
tracking, image/TTS lookups (Azure), and Anki integration; frontend is the UI for
browsing a book library and walking through the flashcard-creation workflow.

## Dev Practices

This is a codebase I know well. Lets keep changes focused, and require approval before commiting

## Dev environment

`flake.nix` provides the whole toolchain: `go`, `wails`, `nodejs_20`/`yarn` (pinned
together — nixpkgs' `yarn` otherwise shebangs to the default `nodejs`, not `_20`),
`webkitgtk_4_1`, `pkg-config`, `gcc` (for the `gojieba` cgo segmentation library),
and `calibre` (the app shells out to `calibredb` — see `backend/calibre.go`).
Enter it with `nix develop` (or `direnv allow`, since `.envrc` does `use flake`).

nixpkgs only ships the `webkit2gtk-4.1` pkg-config name, but Wails' `dev`/`build`
default to looking for `webkit2gtk-4.0`. The devShell's `shellHook` wraps `wails`
so `dev`/`build` always pass `-tags webkit2_41` — just run `wails dev`/`wails
build` normally, no flag needed. If you ever invoke the real `wails` binary
outside that shell function, you'll hit a `pkg-config` error and need to add the
tag yourself.

### Common commands

```sh
# first-time / after dependency changes
cd frontend && yarn install

# run in dev mode (hot reload for frontend, from repo root)
wails dev

# production build
wails build

# frontend only, from frontend/
yarn dev                # vite dev server
yarn lint                # eslint --fix
yarn type-check          # vue-tsc --noEmit
yarn test                # vitest run
yarn build               # type-check + vite build

# backend (Go), from repo root — requires `go` on PATH
go test ./...
go test ./backend -run TestName   # single test
go vet ./...
```

Wails bindings in `frontend/wailsjs/` (`go/backend/*.d.ts`, `runtime/*`) are
generated from the Go `Bind` list in `main.go` — regenerate via `wails dev` or
`wails build`, don't hand-edit them.

## Backend architecture (`backend/`)

Everything is wired together in `backend.Backend` (`backend/database.go`), built
once in `NewBackend()` and exposed to the frontend via the `Bind` list in
`main.go`. Construction order matters — later libraries depend on earlier ones:

1. **DB** — SQLite via `sqlx`, path under the user's config dir. Migrations are
   embedded (`backend/migrations/*.sql`, golang-migrate, `up`/`down` pairs) and
   run automatically in `RunMigrateScripts` on every startup.
2. **UserSettings** — loaded from a JSON metadata file (api keys, config, dict
   list, etc); constructed with a reference back to `Backend` since later
   libraries need settings.
3. **Independent libraries** — `KnownWords`, `ImageClient`, `TextToSpeech`,
   `AiGenerator`, `Dictionaries`, `AnkiInterface`: depend only on DB/settings.
4. **Dependent libraries** — `BookLibrary`, `Segmentation`, `Generator`,
   `Calibre`, `WordLists`: depend on the libraries above (e.g. segmentation
   needs dictionaries + known words to classify word frequency/familiarity).

Each `backend/<feature>.go` file is a self-contained module exposing a struct
that's bound directly to the frontend (Wails auto-generates JS bindings for
every exported method). `backend/<feature>_test.go` files share one running
`Backend` instance built against `backend/testdata/` (see `init_test.go`
`TestMain`) rather than mocking — book ID 1 is always the seeded test book.

Key subsystems:
- **Segmentation** (`segmentation.go`) wraps `gojieba` (cgo) for Chinese word
  segmentation, used to compute word/character frequency per book and
  known/unknown-word stats.
- **Calibre** (`calibre.go`) shells out to the `calibre` CLI to sync/convert
  books into the library.
- **AnkiInterface** (`ankiInterface.go`) talks to AnkiConnect to push generated
  cards into the user's Anki collection.
- **Dictionaries** (`dictionaries.go`, `dictionary.go`) load/query installed
  dictionary files (assets under `backend/assets/dict`, `backend/assets/HSK`).
- **Generator / generateSentences.go** assembles flashcard candidates (T1
  sentences mined from the book library, dictionary definitions, images).

## Frontend architecture (`frontend/src/`)

Vue 3 + TypeScript + Vite + Pinia + vue-router + Tailwind/daisyUI. Talks to the
Go backend exclusively through the generated bindings in `wailsjs/go/backend/*`
(import via the `@wailsjs` alias) — there is no separate HTTP API.

- `views/` — route-level pages (book library, book stats, flashcard creation
  flow, settings).
- `components/CardCreatorSteps/` — the multi-step flashcard creation wizard
  (sentence picking → definition picking → image picking → submit to Anki).
- `stores/` — Pinia stores; `CardManager.ts`/`CardQueue.ts` hold in-progress
  flashcard creation state across wizard steps.
- `lib/` — thin wrappers around generated bindings plus shared utilities
  (`userSettings.ts`, `infiniteScroll.ts`, `messages.ts`, `types.ts`).

Vue/TS tests live alongside source as `*.test.ts`, run with `vitest`.
