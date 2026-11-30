# Brief: a Messages app of the owner's own, integrable with Oyl

For the Claude Code agent who builds it. You start with no context, so read all of this before you
do anything. Ask the owner for the app's name first; below it's `<app>`, living at `~/<app>`.

## What to build

A standalone Mac app, as toyl is (`~/toyl`: a Swift app with its own repo), that brings the owner's
iMessages to their Mac **and their Windows PC**, organised into **boards**:
- **Boards** are groupings of chats that the owner names and fills ("School", "Family"), shown side by
  side like several pinned boards. Each chat on a board shows whether it has new messages. On the Mac
  the boards can also float beside Apple's Messages window as a panel that follows it.
- **On the PC**, the same boards and chats, read and sent, in a web page the Mac app serves over the
  owner's tailnet. Nothing is installed on the PC.
- **Integrable with Oyl** (the owner's notch app at `~/Oyl`) the way toyl is: a documented surface Oyl
  reads, and numbered change notes so Oyl keeps up (see "Keeping Oyl in step").

The owner's setup: one Mac and one Windows PC, both on Tailscale; the Mac is kept awake. Apple has no
Messages API, so this reads Messages' own database and sends through Messages itself, as BlueBubbles does.

## What to learn from: BlueBubbles

BlueBubbles does this already. Read it to see how the hard parts are solved, then write your own.
- `github.com/BlueBubblesApp/bluebubbles-server`: the Mac side (TypeScript, Apache-2.0). Study how it:
  - reads `~/Library/Messages/chat.db` (SQLite): chats, handles, messages, attachments, read state;
  - decodes message text: since macOS 13 most text is in the `attributedBody` blob, not `text`. macOS's
    own `NSUnarchiver` can decode it in Swift;
  - notices new messages: it watches `chat.db-wal`, then queries what's new;
  - sends: through Messages' scripting (AppleScript to a chat by its id), attachments included, with no
    Private API.
- `github.com/BlueBubblesApp/bluebubbles-app`: its clients (Dart). Its "custom groups and chat filtering"
  are the nearest thing to boards.
- Docs: docs.bluebubbles.app (server REST API, webhooks, permissions).
- Apache-2.0 lets you copy code if you keep its license and copyright notice with what you copy. Say in
  the commit and in your README when you do.
- Don't use their **Private API** (it needs SIP off). Without it there are no reactions, edits, unsending
  or typing indicators. Leave those out and say so.

## Stages (each one working before the next)

1. **Read and boards, on the Mac.**
   - Read chats, contacts' names (Contacts, with permission) and unread state.
   - Let the owner make, rename and fill boards, kept in the app's own store.
   - Show the boards with new-message marks, and open a chat in Messages on a click (`imessage://` or AppleScript).
   - The app needs Full Disk Access for the database. Ask for it with a clear explanation, and work
     (saying why) without it.
2. **The PC's page.**
   - Serve the boards and their chats over the tailnet: listen on the Mac's Tailscale IPv4 only, never
     on all interfaces, and only with a code the app makes.
   - Oyl does exactly this in `~/Oyl/Sources/RemoteUsage.swift` and `PhoneServer.swift`. Read them; the
     owner likes the same approach.
   - Pick a port clear of Oyl's 47640 (phone remote) and 47681 (other computers), and toyl's 47650.
   - New messages reach the page live (server-sent events, or polling every few seconds).
3. **Sending,** from the Mac app and the PC's page: text, then attachments.
4. **The panel beside Messages:** the boards floating by Apple's Messages window, following it.

## Rules

- **Privacy:**
  - Message text, names and numbers never leave the owner's own devices, and go only over the tailnet.
  - Never log them; log ids and counts.
  - Never print or commit the owner's Tailscale IP, MagicDNS name, the code, or their email.
- **Tests run headless:**
  - Run them on a **synthetic** SQLite database built in the test, never the real `chat.db`.
  - Never send a message from a test. The send path gets a dry run that returns the AppleScript it would run.
  - Tests must not trigger permission prompts.
- **Hands off the owner's other things:**
  - Don't edit anything in `~/Oyl` or `~/toyl`.
  - Never launch, relaunch or activate Oyl or toyl.
  - Ask the owner before launching your own app on their screen the first time, and before granting it any permission.
- Don't change macOS security settings. Never turn SIP off.

## The repo and pushing

- `git init` in `~/<app>`, then create its GitHub repo with `gh repo create <app> --private --source . --push`.
  - Make it **private** unless the owner says otherwise: Oyl's and toyl's repos are public, but this one
    is about their messages.
  - Never commit a `chat.db`, an export, contacts, or test data made from real messages.
- Work on a `dev` branch; keep `main` a fast-forward of it.
- After each piece of work that builds and passes its tests:
  - commit to `dev` and push;
  - then `git checkout main && git merge --ff-only dev && git push && git checkout dev`.
- Commit often. Commit messages are **all lower case** and detailed: a first line saying what changed,
  then a bulleted body of what and why.
- Scan each diff for secrets before committing.
- In your replies to the owner, put 📦 after a commit, with its short hash.
- Keep a `README.md` in plain words, one paragraph per feature, saying what it does now, and a
  `CLAUDE.md` with the rules above for whoever works on it next.

## Keeping Oyl in step (how toyl does it, and what to copy)

toyl and Oyl are separate repos, kept in step by notes, not shared code.

- **The integration document** (`~/toyl/docs/oyl-integration.md`): instructions for the agent working on
  Oyl. It covers what toyl is, the file and command Oyl reads, which Oyl features step aside when toyl is
  there, and the rules. Read it as your model; don't edit it.
- **The change notes** (`~/toyl/docs/oyl-changes.md`):
  - Every change that matters to Oyl gets a numbered entry, oldest first, headed `## <n> · <date> · <what>`.
  - Each entry says what changed and what Oyl should do, and ends "When it's taken in, write `<n>` into
    `~/Oyl/.toyl-sync`."
  - Entries are never renumbered or rewritten; a correction is a new entry.
- **The marker:** Oyl keeps the number it has taken in, in `~/Oyl/.toyl-sync`.
- **The script** (`~/toyl/docs/oyl-sync/pending.sh`):
  - prints the entries after that number, and nothing when Oyl's up to date;
  - `--latest` prints the newest number.
- **On Oyl's side:**
  - a session-start hook tells each Claude session in Oyl when toyl has changed;
  - a Stop hook blocks ending a turn until pending entries are taken in;
  - a `/toyl-sync` command does the taking in.

  The owner (or Oyl's agent) adds these. You only provide the files below.

Do the same for `<app>`, in your repo:
- **`docs/oyl-integration.md`:**
  - what `<app>` offers Oyl: at least a read-only snapshot of the boards (each board's name, its chats'
    ids, display names and unread counts, and when each last changed);
  - where to find it: a JSON file in `~/Library/Application Support/<app>/`, written atomically, and a
    command `<app> boards --json` that prints the same;
  - how Oyl should show it: board badges, and a sound when a chosen board gets a message, built for both
    of Oyl's looks;
  - rules for Oyl: keep every field it doesn't know, never write to `<app>`'s files except through
    whatever you document for it.
- **`docs/oyl-changes.md`:** start it with entry `## 1 · <date> · the integration`, pointing at the
  integration document, ending with "write `1` into `~/Oyl/.<app>-sync`".
- **`docs/oyl-sync/pending.sh`:** toyl's script with the paths changed (`~/<app>/docs/oyl-changes.md`
  and `~/Oyl/.<app>-sync`). Also a `docs/oyl-sync/<app>-sync.md` command and a README with the hooks
  for Oyl, as toyl's `docs/oyl-sync/` has.
- From then on, every change to that surface (the file's format, the command's output, ports, the
  code) gets a new numbered entry in the same commit as the change.

## Reporting back

When each stage is done, tell the owner:
- what works and what you checked by hand;
- what isn't tested;
- anything they need to grant or decide;
- 📦 and the commit's short hash.
