# Source coverage and privacy checks

All live routes are provisional. Desktop and command-line clients can produce different formats, and some sessions may exist only in a remote history. The tests use constructed fixtures. Verify each interface separately against the original before relying on coverage.

| Source | Direct route | Check on the pilot Mac |
| --- | --- | --- |
| Codex | Select a local JSONL session or a session folder. Read session metadata plus visible user and assistant events. Ignore the response-item stream, subagents, reasoning and tool output. | Find one desktop chat, one CLI chat and a continuation. Compare speaker names and turn order. |
| Claude Code | Select local JSONL transcripts. Accept user and assistant text blocks. Exclude tool, thinking, system, sidechain, summary and metadata records. | Check older turns, a resumed session, desktop and CLI access and a fork with a distinct session ID. |
| Obsidian | Select a Markdown file or vault subfolder. Preserve heading paths and approximate starting lines. Skip hidden folders, front matter, comments and recognized embeds. | Check heading context, a changed paragraph, a deletion and an excluded folder. |
| Apple Notes | Choose **List Notes folders** to request Automation permission. Select one folder by ID. The bridge requests plain text only for eligible notes directly in that folder. Shared folders, shared or locked notes and notes with attachments are skipped. | Start with a local test folder. Verify an older note, an edit, and absence of nested and unselected folders. Use a snapshot if Automation is denied or the script fails. |

## Selection boundaries

- Directories are recursive except for Apple Notes. For filesystem selections, enter comma-separated exclusions before approval. A name excludes that file or folder anywhere below the root. A relative path excludes that exact subtree. Comparisons are case-insensitive. For example, `Private, Research/Drafts` skips every folder named Private and just the Drafts folder under Research.
- Choose a narrow, trusted local folder. Avoid overlapping grants. Removing one grant leaves any independently approved copy accessible. To change the boundary, remove the old selection and add the new one.
- Select downloaded local files. The importer rejects links in selected paths and avoids symlinks, hard-linked files, mount crossings, dataless entries, non-UTF-8 files and files larger than 64 MiB. A malformed JSONL record or file changing during a read can invalidate the whole refresh.
- For chats, group records by session ID within a selection. Repeated turns are deduplicated by record ID or a timestamp and text digest. Distinct session IDs stay separate. Complete timestamps allow chronological ordering. Without timestamps, file and record order are used. Desktop and CLI labels are hints inferred from metadata.
- The exclusion policy checks paths, content and chat metadata for the reserved project name. A match can suppress an entire file or session. Known machine frames and hidden context are excluded. Secret detection covers common credential assignments, bearer tokens, some provider keys, private key blocks, credentials in URLs and JWT-shaped values. Unsupported formats, unmarked instructions and novel secrets can evade detection. If a boundary cannot be verified, skip the source or prepare a reviewed export.
- Direct Notes reads use the macOS Notes app and may launch it. macOS Automation access applies to the app. Retrace enforces folder selection itself. For a strictly local trial prefer an **On My Mac** folder. Independently configured Notes and folder synchronization remain outside Retrace's control.

## Snapshots

Select **Snapshot** for local UTF-8 `.md` or `.txt` files. Each file is one chat or note. Use a meaningful filename for the title. For a chat, begin turns on separate lines with `You:`, `User:` or `Assistant:`. Continuation lines belong to the preceding speaker.

```text
You: Was the delivery cutoff measured before the load test?
Assistant: Yes. We reduced it after measuring the queue again.
```

For a note, use plain text with optional Markdown headings. Include only reviewed visible text. Never supply an unfiltered log, credentials, instructions, tool output or attachments as a snapshot. The reader shows its import date. Replace and reimport a changed export or remove the selection. Removing text from the original app does not update an existing export.

## Failure checks

A missing or unreadable selection is marked stale and hidden. Refresh after restoring access. If direct access fails, record the interface gap and decide whether a smaller trial is useful. A zero-result search does not establish that an unavailable source contains no match. Stop using real material on any privacy failure, remove the affected scope and reproduce with invented data.
