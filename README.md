# Retrace

A native macOS proof of concept for finding a passage you remember from a coding chat or a note. Search Codex, Claude Code, Obsidian and Apple Notes in one window. Inspect the surrounding conversation or note section without opening the original.

Retrace starts in **Sample** with 17 fictional items and an in-memory index. Try `retry window`, `"release checklist"`, `BUILD_7421` or `inexpensive lodging`. The last query can find a note about cheap hotels even though neither search word appears there.

## Build and run

Use macOS 14 or later with a Swift 6 toolchain and a macOS SDK. The build was tested on Apple silicon using the standalone Command Line Tools. From the checkout, run

```sh
scripts/package-app
open dist/Retrace.app
```

The first build downloads the [SQLCipher 4.22.0 framework](https://github.com/sqlcipher/SQLCipher.swift/releases/tag/4.22.0) and verifies the pinned SHA-256 checksum. Subsequent builds can use the same local copy. For an offline build, supply the original archive with `SQLCIPHER_ARCHIVE=/path/to/SQLCipher.xcframework.zip scripts/bootstrap`. Run `scripts/bootstrap` before opening Package.swift in Xcode.

The local build is ad hoc signed and has no notarization. Set `SIGN_IDENTITY` to an installed Apple signing identity for a hardened build. A changed signature can prompt macOS to ask for Keychain or Automation access again. The bundled third-party notice is [here](Resources/SQLCipher-LICENSE.txt).

## Use your own material

1. Select **My library** to create or unlock the encrypted index. No source is selected by default.
2. In **Manage sources**, choose **Add** beside one source. Review a local selection or choose **Snapshot** for a reviewed export. Read the [format and exclusion rules](docs/Sources.md) first.
3. Choose **Approve and index**. Check the indexed count, skipped items, coverage warnings and last successful import.
4. Press **⌘F** to search. Use quotes for required token phrases. Select a source to narrow the list. Choose another search mode in the upper right to compare results. Select a result and use the arrows to move between matches.
5. Refresh manually after changes with **⌘R** or the per-selection button. Use **Remove** to revoke an approval and delete its indexed material. Originals are never edited.

## How search works

- **Keyword** ranks titles, headings and passage text using SQLCipher's SQLite FTS5 and BM25. Punctuation is interpreted by the Unicode tokenizer, so quoted phrases constrain token order and adjacency.
- **Semantic** uses the installed English word embedding through Apple's Natural Language framework. It pools words, compares vectors directly with cosine similarity and drops weak matches. No model download or network service is requested. A label marks matches based on related meaning.
- **Hybrid** gives each document one reciprocal-rank vote per method and returns up to five distinct items. Both rankings honor selected sources and required phrases. If vectors are unavailable, outdated or rebuilding, **Keywords only** stays usable.

The SwiftUI app is in [Sources/Retrace](Sources/Retrace). Import, indexing, retrieval and access checks live in [RetraceCore](Sources/RetraceCore). The [benchmark](Sources/RetraceBench) accepts only built-in fixtures.

## Test and compare

```sh
scripts/bootstrap  # skip if the framework is already installed
scripts/swift test --disable-xctest
scripts/swift build -c release --product RetraceBench
.build/release/RetraceBench
```

The Swift Testing suite uses invented input and temporary databases. It checks structured parsing, exclusions, secret redaction, wrong keys, repeat scans, edits, revocation across restarts, access loss, model changes, phrase constraints and ranking. The Apple Notes test compiles the script and uses synthetic rows. It never requests your notes.

In one local run, hybrid opened all expected passages for **8 of 10** fictional topics. Keyword and semantic search each succeeded on 7. Hybrid recovered the lodging paraphrase and kept both identifier lookups. The two misses found the right item but selected the wrong section or turn. These results establish a baseline on invented material only. See the [evaluation guide](docs/Evaluation.md) for the separate owner trial.

## Privacy and limitations

Retrace has no remote model, telemetry, automatic refresh, agent integration or summary generation. Queries live in memory. The app displays inert text. It never follows a result link, executes content or resumes a session. The system Notes bridge is used for direct Notes access only.

The personal index lives under `~/Library/Application Support/Retrace/` in a user-only directory marked excluded from backup. SQLCipher stores approved locations, redacted text, metadata and vectors together. A random 32-byte key is kept in the local, non-synchronizing Keychain. Missing keys fail closed. Refresh invalidates the selection until a complete replacement commits. A policy version change invalidates old text, and a model change triggers a local vector rebuild.

**Review selections carefully.** This is a single-user prototype with heuristic redaction, not a guarantee that all private content can be recognized. Access checks cover the selected root or Notes folder. Changes inside a folder, edits, newly locked notes and deletions require a manual refresh or removal. Use local, reviewed copies for sensitive trials. The app does not control other apps' sync, third-party backups, system diagnostics, or copies made outside its index. Revocation is database deletion and does not guarantee forensic erasure on SSDs. Never put private exports, queries, index files or screenshots of real results in this repository, issues or agent inputs.
