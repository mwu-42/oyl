# Oyl

**Own your life.** Oyl is a macOS notch app, and Oyl is also the little imp who lives in it, keeping an eye on everything going on for you (your agents at work, your music, your timers, your Mac) so you don't have to.

Every feature comes in two looks: **Oyl's own** (black, rounded, like the notch) and **Midnight Oyl** (a Victorian star atlas; see [Midnight Oyl](#midnight-oyl)). Every feature can be turned off in [Settings](#settings).

## Contents

- [The notch](#the-notch): music, timers, keep-awake, stats, inbox, mirror
- [The menu bar](#the-menu-bar): the Oyls, the desktop's name, Claude's 5 hours
- [Agents](#agents): the agent radar, Claude Code, sounds when Claude's done
- [Claude's limits](#claudes-limits): 5-hour windows, the weekly limit, morning starts, two accounts
- [Desktops](#desktops): the desktops list, groups, Mission Control, snapping, picture in picture
- [Oyl's Dock](#oyls-dock): the Dock, the shelf, screenshots, AirDrop
- [Keys and gestures](#keys-and-gestures)
- [Other computers](#other-computers): your PC over Tailscale
- [Phone remote](#phone-remote)
- [Midnight Oyl](#midnight-oyl)
- [toyl and tod](#toyl-and-tod)
- [Settings](#settings) · [Permissions](#permissions) · [Building](#building) · [Tests](#tests) · [Claude Code hooks](#claude-code-hooks)

---

## The notch

Hover the notch and it pops; rest on it a moment and it opens. Its pages' tabs run along the top. Closing runs the opening back: the page blurs away at once and the black shape shrinks back into the notch.

### Music

- **Controls and cover.** Play, pause and skip over the song's cover. A song Spotify has switched to its music video still shows the song's own cover.
- **The song's name** opens Spotify or Music. Everyone it's by is listed under it (Spotify's scripting names only the first artist, so Oyl reads the rest off the song's Spotify embed page, sending only its ID).
- **Visualizer.** Oyl surfs a wave drawn from the music as it plays; drag Oyl along it to scrub.
- **Spotify on another device** (your phone, say) is followed, so its lyrics keep time.

**Lyrics** (synced, from [LRCLIB](https://lrclib.net), a free database people add to) stay on from song to song until you turn them off.
- A song not found is tried again an hour later. Titles with "(feat. …)" or "- Remastered" are also looked up without them.
- **Lyrics on the bar** puts them on the menu bar too. In Oyl's look the music Oyl sings each line in a bubble (with lyrics off, it DJs). In Midnight, the lines sparkle in word by word beside the closed notch, alternating sides, and a break in the song is a constellation flaring to the beat.

### Up next

**Up next** (Settings › Notch › Music, off to begin with) shows what Spotify plays next. Hold the pointer at the screen's right edge, just above where screenshots are held, and it comes out of the edge: the song playing now at the top and the next two in Spotify's queue under it, each smaller than the last, covers at the edge and names right-aligned against them (a long title scrolls). The music's spectrum runs down the edge beside it, drawn as the notch's is (a curve in the cover's colors with its bright line and fainter held line), mirrored about the list and quieted toward the ends, to about halfway up the screen. Press and drag up or down along the edge (or two fingers up or down over it) for Spotify's own volume, not the Mac's, which the notch turns: the spectrum's as tall as Spotify's loud, growing as it's turned up and shrinking as it's turned down, with a small up or down arrow where it's dragged. Two fingers across the songs skip to the next or back, as on the notch. In Oyl's look the songs spring out of the edge with nothing behind them but their shadows; in Midnight the night blooms out of the edge as the band does from the notch. Click the song playing now to pause or play it, or a later one to skip to it (Spotify's own next, so the rest of the queue stays as it is). Till the queue's been read, or while it's behind a skip, the song now shows on its own. It goes once the pointer leaves it.

Spotify's own scripting has no queue, so Oyl reads it from Spotify's Web API with your sign-in, once:

1. On [Spotify's developer dashboard](https://developer.spotify.com/dashboard), create an app (any name) with the Web API ticked and this redirect URI: `http://127.0.0.1:47690/spotify`.
2. In Oyl's settings, **connect Spotify…**, paste the app's client ID, and connect.
3. Sign in to Spotify in the browser and allow it.

Spotify requires the app's owner to have Premium. The sign-in is PKCE (no secret): the browser comes back to Oyl on this Mac alone (127.0.0.1), where it listens only for those few minutes. The refresh token is kept in a file only you can read, in Oyl's own folder (not the Keychain, which asked again with every new build of Oyl), and nothing is logged.

### Timers and reminders

- Type a time and a name ("25m essay"). Click one to change its time or name, or **+** to give it more.
- **Pin** one to hold it on the closed notch, its ring and name left of the notch and its time right. Or type "/pin" anywhere on its line ("25m essay /pin").
- One that's gone off offers **+1 min**, **+5 min** and **Stop**. Clicking it anywhere else stops it and opens the Timers tab.
- Timers that went off in the past day rest on the Oyls page, a click from running again.
- With [toyl](#toyl-and-tod), toyl's timers are Oyl's: one timer system for both.

### Keep-awake

An Amphetamine-style keep-awake (much of it after Insomnia's way of doing it).

- **How long:** 1 hour, until you stop it, a typed length ("2h"; "+30m" for more), or while an app is open.
- **Screen off**, at the top of the page, puts the screen to sleep now, keep-awake or not.
- **With the lid closed** (and no other screen on), once it's stayed down two seconds:
  - the screen goes off, and comes back as you last set it;
  - **Keyboard light off when shut** (on to begin with) keeps the keyboard's light off, its auto-brightness too, which the dark under the lid would otherwise turn up; both come back as they were when the lid opens;
  - **Mute speakers when shut** quiets the Mac's own speakers (not headphones);
  - **Low Power Mode when shut**, on battery, turns it on while the lid's down, below 40%, or while the Mac's running hot (asks for your password once);
  - Oyl stops drawing and listening to the music till the lid opens;
  - Claude's sounds still play, even with the speakers muted (they're let through, then muted again).
- **Safety:** it stops by itself at 20% battery (or if the battery can't be read twice), and always if the Mac gets critically hot, saying why. Its hold on sleep lets go at a set time's end even if Oyl has hung. If Oyl crashes or is force-quit, a watchdog turns lid sleep back on (and Low Power Mode off) a minute later.

### Stats

Four tabs, grouped in an outline of their own along the tab row.

| Tab | What's on it |
|---|---|
| **MacBook** (pink) | Processor, memory, network, battery, and the Mac's temperature (its chip's dies and its battery, from Apple silicon's own sensors, no permission needed, in the unit your Mac uses). |
| **Claude** (the sparkle) | Claude Code's tokens, each account's 5-hour window and weekly limit, the morning starts, and a year's grid of tokens. See below. |
| **GitHub** (the code tab, green) | Your commits and GitHub's contribution grid. |
| **PC** | Your PC's stats, over Tailscale. See [Other computers](#other-computers). |

**Claude's page**
- **The graph:** Claude Code's tokens, both accounts' stacked in their colors (a chat copied from one account to the other counted once), or what they'd cost at Anthropic's API prices.
  - Spans: the past 24 hours by the hour, or the last week or month by the day.
  - Swipe across it with two fingers, or click ‹ › at its sides, to go back a span at a time, as far as Claude Code keeps chats (30 days). Every page is drawn to the same scale.
  - At its top left, all of what's showing, every account's together ("22.8M total"). Under it, a line per account: tokens, output and cost. Each reply is priced by its model, with cache reads and writes, fast mode and web searches (November 2026 prices). A subscription doesn't charge by the token, so this is what the same use would cost on the API.
  - **Point at a bar** (on the bar itself, not the space over a short one) for its own: when it was and all of it at the top left (with what of it was without you), and each account's line under the graph switches to that bar's tokens, output, cost and PC share. Only that bar stays bright.
  - **Without you, outlined in purple:** the share of each bar Claude used with no one at it is outlined in purple at its top, and the top left adds "· 1.2M without you". Without you means a run no one was at (`claude -p`, anything scheduled, Oyl's morning prompts) or replies more than 30 minutes after your last prompt in that chat (an agent left working overnight). It's read from the transcripts, so the past 30 days show it too; the PC's usage counts as yours.
  - **Only school's or only personal's:** click an account's line to see just its usage (the bars, the total, which then says "personal", and the year's grid); the other's line dims. Click it again for both. It's remembered.
- **The 5-hour windows and weekly limit:** see [Claude's limits](#claudes-limits).
- **The year's grid of tokens:** a day to a square, brighter the more, in the accounts' colors mixed as each day's were shared. Oyl keeps the days itself, so it starts with the month Claude Code keeps and fills out over the year.

**GitHub's page**
- **Its name**, GitHub at the top, clicked: your profile on GitHub.
- **The grid:** your contributions over the past year, as on your profile (private ones too), read with GitHub's own `gh` tool as it's signed in, so Oyl keeps no sign-in of its own. Point at a day for its count; click it to see that day on GitHub.
- **Commits:** a timeline of your commits from the repositories Claude Code has worked in (yours only, on local branches, unpushed ones too; git is only read).
- A switch over them picks the past week, month or year. In Midnight the grid is a star chart, each day a star, a busy week joined into a constellation.

### Inbox

The inbox page (the tray tab) puts a task straight into your inbox: toyl's when [toyl](#toyl-and-tod) is installed, otherwise tod's.

- With toyl, it's read by toyl's own quick add, so "essay fri 5pm #cs ~30m" means just what it does in toyl. TickTick's shorthand for days works too ("td", "tmro", "nw", "eow", "in 3d").
- With toyl, a slash word first makes something else, as in toyl: "/list groceries", "/project final essay #cs", "/group school", "/filter #cs due:week", "/timer 25m". What it made is said under the field; if toyl says no, its words are said instead and the line is kept to fix.
- Return adds it and keeps the field for the next; Escape clears it.
- **Under the field:** the inbox, newest first, each with a ring to check it off and its due date (late ones in red). Under that, toyl's **All**: each of your lists as a dropdown with its color and open-task count, all closed each time the page opens. Click one for its tasks.

### Mirror

The camera, for a look at yourself before a call (Oyl's look only).

---

## The menu bar

### The Oyls

An Oyl turns up on the menu bar for each thing going on, and waves goodbye when it's over (in a puff of smoke; one whose work is done jumps for joy first). No two ever walk in step.

- **Agents:** each Claude Code agent at work (orange hat), each Cowork task, the Claude app's chat, and every other agent on the [radar](#agents), each in its own hat color.
- **Note takers:** Granola in a meeting, scribbling on a notepad while it has the microphone.
- **The song:** in headphones, dragging its cover along and bopping to the beat; singing the lyrics with Lyrics on the bar on. For an audiobook, sat reading.
- **Timers and reminders**, with a countdown beside each (or only in its last three minutes, with Countdowns off).
- **Staying awake**, a **low battery**, a **late night** (Bedtime: up past midnight, then off to bed), a **fresh selfie**, and one **hanging out** when nothing else is.
- **Dim the bar** darkens the menu bar behind them.

In Midnight they're moyls: small planets in their Oyls' colors that drift down into the open band's sky instead of walking the bar.

### The desktop's name

At the top left of the menu bar: the desktop you're on, "desktop 2" as Mission Control numbers them, or a fullscreen app's name (with apps side by side in one fullscreen Space, theirs left to right: "google + claude"), until you rename it. The desktops list and Mission Control's names use the same.

- It shows for 3 seconds as you arrive on a desktop, then fades (it stays while the pointer is on it).
- **Click it to rename** (Return keeps it, Escape doesn't; empty puts its own name back). A fullscreen app's name stays with its window, and with the app itself while it's in just one fullscreen Space. Apps side by side (Split View, or two of one app's windows) keep a name given them only while they're together: one of them alone, or opened again, has its own.
- On a desktop it sits over the Apple menu, and a right-click opens whichever menu is under it. In a fullscreen app it's in the black strip beside the notch, and the menu bar slides down over it as usual.

### Claude's 5 hours

**5 hours on the bar** shows what's left of Claude's 5-hour window just right of the notch: "5h 81% left", amber under 20% and coral under 5%. With two accounts: "5h S 95%  P 98% left", each initial in its account's color. In Midnight, a moon per account that wanes as the window is used. It never takes the pointer, and hides while the notch is open.

---

## Agents

Oyl watches for agents on any Mac with its **agent radar**: a list of the agents it knows and how each gives itself away, since there's no one sign on a Mac that an AI is at work. Everything is read on the Mac; nothing is sent anywhere.

| Kind | Agents | How Oyl tells |
|---|---|---|
| Claude | Claude Code, the Claude app's chats, Cowork tasks | Claude Code's hooks; the app's window (even on another Space); Cowork's transcripts |
| In a browser tab | Muse, ChatGPT, Claude, Gemini, Perplexity, Grok, Copilot, DeepSeek, Le Chat, Manus, Lovable, v0, Bolt, Replit | The page offering to stop while it works, or asking you to approve something (an Allow, Approve or Confirm with a Deny or Cancel beside it, as a prompt has; not a lone or past-tense one, or a cookie banner) |
| Apps | ChatGPT, Codex, Perplexity | Their windows, the same way |
| In a terminal or editor | Codex, Gemini CLI, Aider, OpenCode, Goose, Amp, Cursor Agent, Crush, Qwen Code, Copilot CLI | How busy the program is (one streaming a reply uses a steady few percent of a core) |
| Note takers | Granola | The microphone (macOS tells any app which app has it) |

- **Watch anything else:** bring up the app or site and right-click the notch, **Watch it as an Agent**. **Stop Watching** takes it off.
- **Finding new ones:** every half minute Oyl checks which apps hold a connection open to an AI service (OpenAI, Anthropic, Mistral, Groq, OpenRouter, Deepgram…). One that keeps doing so is offered once at the foot of the Oyls page: "Notion seems to use AI. Watch it as an agent?"
- An agent's Oyl goes when its session ends, or after ten minutes idle, and comes back as soon as it's at work again (Cowork's after a quarter of an hour).
- **Working or done, for Claude Code:** a Claude whose turn is over but whose agents are still at work in the background shows as working on them ("2 agents at work in the background"), and is done (with its sound) only once they are. One of its agents finishing doesn't change it. A Claude marked working that's gone quiet for 15 seconds is checked in its transcript: if its turn's over there (stopped with Esc, one of its own commands, an event lost), it's no longer shown at work.

### Sounds when Claude's done

**🔔 Sound when Claude's done** (off to begin with) plays a sound as a Claude finishes its turn, and another as it starts waiting for you (a permission or a question).

- **The sounds:** Oyl's own low, round tones (three notes rising for done, two soft taps for waiting), never more than one every 1.5 s.
- **Only when it's really done:** done sounds once it's stayed done 8 seconds (a chat whose writing flickers off for a moment isn't done), not again for the same chat within 90 seconds, and one app (the Claude app and Cowork count as one) makes one sound in 20 seconds.
- **Mute, quickly:** right-click the notch for **Claude's sounds** (all of them, on or off) and **mute Claude on** the desktop you're on.
- **Not for one you're looking at** (its app in front), unless the lid's shut with the Mac kept awake.
- **Volume:** ‹ › a tenth quieter or louder, 10% to 150% of the Mac's volume; click it to hear one.
- **Per place:** each place a Claude runs (VS Code, Terminal, the Claude app, Cowork…) gets its own row once seen, plus Everywhere else. ‹ › picks from Oyl's eight tones (Ember, Hearth, Driftwood, Lantern, Moonrise, Pebble, Low Tide, Ripple), any sound file in Oyl's sounds folder (`~/Library/Application Support/nott/sounds`), macOS's own, or none.
- **Per desktop:** in the [desktops list](#the-desktops-list), point at a desktop and click **mute** (its row then says "muted"), or its sound button to give it its own.
- **Marks in the desktops list:** the desktop a sound came from is marked for a quarter of an hour, or until you go there: amber with a bell for one waiting on you, mint with a check for one that's done. A desktop with agents at work shows a breathing orange dot, with a count if more than one.

---

## Claude's limits

Claude's usage limits run in 5-hour windows, each starting with your first prompt. Oyl reads Claude Code's own `/usage` every few minutes (it answers without a prompt, so it costs nothing).

### On Claude's page

- **5-hour row, per account:** a bar filling (a waxing moon in Midnight), the percentage, and when it resets. With no window going (no prompt since the last one ended), it says so, and the bar on the menu bar hides.
- **Weekly meter:** on the right of the row, for an account whose plan has a weekly limit (`/usage`'s "Current week"; personal's has one, school's doesn't): how much is used and when it resets ("77% · Tue 1 PM").
- Right-click the row to show it on the menu bar, start it each morning, or hide it.

### Two accounts

With more than one Claude account signed in to Claude Code, each gets its own row and color:

| Account | Where it lives | Color |
|---|---|---|
| school | `~/.claude` (Claude Code's own) | Stanford cardinal |
| personal | `~/.claude-personal`, run with `CLAUDE_CONFIG_DIR` | blue |
| any more | their own folders | mint, then lavender |

### Morning starts

A window resets five hours after it starts, so starting it early makes it reset sooner in the day.

- **☀ at a time** (off to begin with): each morning Oyl sends Claude a one-word prompt through Claude Code, answered by Haiku so it takes as little of the limit as anything can. It runs with no tools, MCP servers or hooks, and saves nothing. ‹ › moves the time a quarter hour.
- **↻ As each one ends** (off to begin with): half a minute after a window ends, if none has started (you're not using Claude), the same prompt starts the next, until 2 AM. From 7:00 that's 7, 12, 5 and 10.
- **Each account has its own** ☀ and ↻, run as that account.
- **⇄ Kept 2½ h apart** (on to begin with): moving one account's time moves the other's to stay 2½ hours away, so one window is always fresh while the other's used.
- **⇅ Personal first** (off: school's first): swaps which account starts first, and swaps their times.
- **The Starts row** on Claude's page has each account's ☀ and time, ⇄ and ⇅. Point at an account's time for a dropdown of when its later windows will start.
- The Mac has to be awake. A start missed while it sleeps is sent when it wakes, within four hours, and retried a few times if it fails.

---

## Desktops

### The desktops list

**Four fingers up** (or the right Shift key twice) shows your desktops and fullscreen apps in a list, in order, each by its name with the icons of the apps on it.

- **Go there:** click one (or ↑ ↓ and Return). You're there at once, with no slide through the desktops between.
- **Rename:** right-click a desktop (the same names the menu bar shows).
- **Quit an app:** Option-click its icon; while Option's held, the icons that can be quit are marked with ×. A plain click goes to its desktop.
- **Put it away:** four or three fingers down, right Shift twice again, Escape, or a click off it.
- **The time and day** show over it, since a fullscreen app hides the menu bar's clock.
- **Swipes:** while it's up, three fingers up don't open Mission Control over it, and a swipe across still goes to the next desktop.

**Groups**
- **Make one:** drag one desktop onto another, or shift-click one and then another to group everything between.
- **Change one:** drag a desktop onto a group's heading to add it, or off the list to take it out. Right-click a heading to rename it; click it to fold the group away.
- A group whose desktops are all put together into one fullscreen Space is done away with.
- The groups are only the list's: macOS keeps the desktops' order, and only dragging them in Mission Control changes it.

**Setting up four fingers:** Oyl reads the trackpad's fingers itself (as BetterTouchTool does), so macOS's own four-finger swipe has to be off. With Mission Control on three fingers, **Free four fingers** (Settings › Keys) turns macOS's four-finger swipe off. Otherwise set Mission Control to three fingers in System Settings › Trackpad › More Gestures.

### In Mission Control

While macOS's Mission Control is open, Oyl reads its row of desktops through Accessibility (only reads: nothing is pressed, and every click goes through).

- **Names in Mission Control:** each desktop shows the name Oyl's list gives it, in place of macOS's "Desktop 2". It sits under each picture, in white, on one long bar of Mission Control's own grey that runs under the whole row, so none of macOS's names show between or round them. **Right-click a name to rename it** right there (a click still goes to the desktop, as macOS's own name does): Return keeps it (in Oyl's list and on the menu bar too), Escape doesn't, and leaving Mission Control keeps what's typed.
- **Groups in Mission Control:** each group's run of desktops is marked under the row with its name. A group whose desktops aren't next to each other is marked split, in dashed amber, its parts linked, so you can drag them back together.
- Both go the instant you leave: a click on a desktop or window, Escape, the Mission Control key, Control-arrow, or three fingers down.
- While Mission Control, App Exposé or Show Desktop is up, the notch, the Oyls and the Dock keep out of the way.

### Snapping windows

Drag a window up toward the notch and three drop targets come up under it: **left half**, **middle** (as big as it is) and **right half**. Over one, where the window will go is shown. They sit under the menu bar, so macOS's own tiling at the screen's edges is untouched.

### Picture in picture

**⌃⌥P** puts the window in front into picture in picture, over every desktop and fullscreen app, and again puts it away. Or right-click an app in Oyl's Dock.

- It's a live copy of the window wherever that is: on another desktop, in its own fullscreen Space, under other windows. It needs Screen Recording.
- Drag it anywhere; drag a corner to resize, or an edge to change its shape.
- **Zoom:** pinch, or ⌘-scroll, to zoom in on part of the window (a video on a page), scroll to move about, and **Fit** to reset.
- Double-click it to go to the window; × puts it away. It goes when the window closes or its app quits.

---

## Oyl's Dock

Oyl's own Dock along the bottom of the screen, in the notch's look (in Midnight, a band of night blooming up from the screen's foot, each icon redrawn as its glyph in silver).

- **What's in it:** what the macOS Dock has (Finder, kept apps, open apps, folders), read from its settings.
- **Bringing it up:** it comes up when the pointer rests at the bottom edge under where its icons are, and goes when the pointer leaves. It comes up mid-drag too, to drop files on an app.
- **Click** an app to open or switch to it. **Right-click** to hide, quit or show it in Finder. **⌘-click** for a new window. **⌥-click** to quit (after confirming over its icon).
- **Drag** an icon along to reorder it (the order is Oyl's own; the macOS Dock's is left alone).
- **Keep the macOS Dock down:** while Oyl's Dock is on, the macOS Dock never comes up (your own setting comes back once Oyl's is off or Oyl quits).
- **Apps asking for you:** instead of bouncing, an app wanting attention (a message, a finished download) gets a mark at the bottom edge under its icon, its icon on it, until you go to it. Click the mark to go there.

### The shelf

The shelf (Recent, the tray button in the Dock) keeps what's new in one row, newest first, each marked with a dot for where it came from:

| Dot | What |
|---|---|
| Light green | Your latest screenshots and screen recordings |
| Blue | What's just been downloaded, AirDropped, or saved out of a message (in Downloads, on the Desktop, or into Photos) |
| Orange | Files Claude Code just wrote or edited (the latest eight, through its hooks) |

- **Drag** a tile into a chat, an email, a folder or onto an app in the Dock. Drop any file on the shelf (or use its +) to keep it there too.
- **Double-click** a tile (or right-click, Quick Look) for a look in Quick Look; right-click, Open, opens it in its app.
- **On each tile:** × takes it off the shelf (the file stays); the bin moves the file to the Trash; AirDrop; and **convert**, saved beside the original:
  - pictures ↔ PNG, JPEG, HEIC, TIFF, GIF, BMP, PDF
  - PDF → pictures, or its text → Word, RTF, HTML, plain text
  - Markdown, Word, RTF, HTML, text → PDF and each other
  - movies → MP4, MOV, animated GIF (first 30 s), or just the sound
  - sound → M4A, WAV, AIFF, FLAC
  - JSON, CSV and property lists ↔ each other; folders ↔ zip; anything → zip
- **Search:** press the magnifying glass at the top left (the only thing up there, with the colors' legend and + on the right) and it opens into a search bar; or press / while the shelf's up (with Accessibility allowed, it's taken before the app you're in gets it). Type to find anything in Downloads (and the folders in it, two deep), what's come onto the Desktop, your screenshots, or on the shelf, by its name, its label, or the words in it (Spotlight's reading, which has a screenshot's text too). Every word typed has to match; the latest 40 show, newest first, in place of the row, taken off the shelf or not. Escape or the glass again clears and closes it, as does clicking away with nothing typed; it's cleared when the shelf goes.
- **Select several:** click, shift-click or ⌘-click; they drag out and convert together.
- **⌘-drag to use once:** the file goes where it's dropped, then into the Trash.
- **Screenshots in Pictures › Screenshots** (Settings › Dock, off to begin with): new screenshots are saved into that one folder, not loose on the Desktop. It's macOS's own setting, so Oyl keeps where they went before and puts it back once this is off; move it yourself in the Screenshot app's Options and it's left where you put it. The shelf, held screenshots and labels follow wherever it is.
- **Screenshot labels:** each screenshot is labeled with what's in it, read on the Mac (Vision reads its text; Apple's on-device model sums it up where Apple Intelligence is on). Thirty seconds on, the file is renamed to the label, unless it's been dragged somewhere meanwhile.
- **Texted photos into Downloads:** a photo or video you save from Messages into Photos is copied into Downloads too (Settings › Dock, the shelf), from when it's turned on, and is then on the shelf once, from Downloads. Photos doesn't say publicly which app saved a photo, so this goes by its being one of Shared with You's (what Messages was sent) saved to the library.
- **AirDrop shows up on the shelf**, not in a Finder window (which, over a fullscreen app, would take you to a desktop): the Dock comes up, the shelf opens, and what came is picked out on it. Every other app's Show in Finder is still Finder's.

### Quick Look

A held screenshot, or a shelf tile double-clicked, opens in Quick Look, shown by Oyl itself as the Finder's spacebar shows a file, so no app opens for a look (and no Preview icon comes up in the Dock). It has zoom, Markup, and Open with Preview for when that's wanted. Escape or the spacebar closes it and puts you back in the app you were in; a click elsewhere puts it away.

### Screenshots held 10 s

(Off to begin with.) Keeps a screenshot's thumbnail up in the bottom right for ten seconds, not macOS's five (macOS's own thumbnail is turned off meanwhile and put back afterwards).

- Drag it where it's wanted, click it for a look in Quick Look, or × to close it. Pointed at, it waits.
- **Pin** (top right) stops its time, so it stays until you drag it somewhere or close it.

---

## Keys and gestures

| Keys | What it does |
|---|---|
| ⌘ ⌘ (tap Command twice) | Screenshot of part of the screen, as ⇧⌘4 |
| ⌃ ⌃ ⌃ (tap Control three times) | Switch Oyl off without quitting (the camera and microphone too), or back on |
| ⌃, then ⌃ held | Swap between Oyl's look and Midnight Oyl, with its sound (moonrise or daybreak) |
| ⌃⌥ → / ⌃⌥ ← | Next song / previous song, from any app (only while a song is on) |
| ⌘ . | The emoji picker, from any app, as on Windows |
| ⌃⌥P | [Picture in picture](#picture-in-picture) |
| Right ⇧ ⇧ | The [desktops list](#the-desktops-list) |
| Right ⇧ held | The camera on for hand gestures while held; the closed notch shows what it sees |
| Right ⌥ held | Straight to the Claude that last finished or began waiting for you, with no slide through the desktops between |
| ⌃⌥ tapped together | The camera on for 3 s, anywhere; twice, on until twice again |
| Four fingers up / down | The desktops list / put it away |
| Tap the trackpad's right edge, then touch it again and slide up / down | The keyboard's light, a sixteenth a step, with a tick of the trackpad each step and a bump at either end; the pointer stays put while it slides. The first slide turns off macOS's "adjust keyboard brightness in low light" (System Settings › Keyboard), which would otherwise pull the light back to the room's level |

Each can be turned off in Settings › Keys. The taps and keys need Accessibility.

### Hand gestures

With the camera on (while the notch is open, or by the keys above), over the open notch:

| Gesture | What it does |
|---|---|
| ✋ Raised hand | Play or pause (and stops a ringing timer) |
| 👉 Point left or right | Previous or next song |
| 🤏 Pinch and twist | Volume; with the pinky up, drag to scrub |
| ✌️ Peace | A selfie, saved in `~/Pictures/Oyl` beside a screenshot of your screen |
| 🤟 Horns | Keep the Mac awake, or stop |
| Pinky out | Show the lyrics |
| Thumb on ring finger | Every Oyl says what it's doing; tip it left to line them up, right to send them off |
| Flick of the wrist | Up for the desktops list, down to put it away |
| 🤘 Rock sign (Midnight) | Manus mode: your hands become the pointer (see [Midnight Oyl](#midnight-oyl)) |

The camera tracks at 640×480, reads fewer frames when the Mac is busy or hot, and has Center Stage off for Oyl only, so it holds still.

---

## Other computers

**Other computers** (Settings › Notch, off to begin with) puts Claude Code's usage on your PC onto Claude's graph, over [Tailscale](https://tailscale.com).

- **The PC side:** a small script, `pc/oyl-usage.ps1` (set up once with `-Install`; see `pc/README.txt`), reads Claude Code's chats every five minutes and sends just the numbers of each reply: when, which model, how many tokens. Never a word of what was said, nor a folder's name.
- **The Mac side:** Oyl listens only on its own tailnet address (port 47681), and only with the code it makes, so nothing on the Wi-Fi or the internet can reach it.
- **On Claude's graph**, the PC's share is in its account's color, boxed in dark green, and named in green on the account's line ("PC 1.2M"). Each account a PC sends is kept apart, so its school chats would go on school's bars. (For now the script sends all its chats as personal's.)
- **The PC page** (last of the stats tabs) shows its processor, memory, battery and NVIDIA card, whether it's online, **Screen off**, and **Open**, which opens it in RustDesk. Nothing Oyl sends wakes the PC or its screen.
- **Taildrop:** a shelf item can go to the PC (the PC button beside AirDrop), landing in its Downloads.

---

## Phone remote

The notch on your phone, in its browser: your agents, the song with its controls, timers, and keep-awake, in whichever look Oyl is in. Add it to the Home Screen and it opens like an app.

- **Turn it on** in Settings › Oyl, then **Pair a phone**: scan the QR code (or type its six digits). It's good for five minutes.
- **Same Wi-Fi only**, or from anywhere with [Tailscale](https://tailscale.com) on both the Mac and the phone. Campus and café networks often block devices from reaching each other, so Tailscale is the way there.
- **Security:** a paired phone keeps a long random key (Oyl keeps only its hash). It's plain HTTP, so on its own it's for your own Wi-Fi. **Forget phones** unpairs them all.

---

## Midnight Oyl

A second look, made more to be looked at than used: a Victorian celestial atlas plate seen through TouchDesigner's glass. Switch it at the open notch's top right, with ⌃ then ⌃ held, or on the notch's right-click.

- **The band:** opening the notch runs a line of night along the menu bar, then lets it fall into a band across the top of the screen, engraved in silver-white: a star chart round the notch, a planisphere and an orrery, constellations, drifting star dust. Closing folds it back into the notch.
- **The moon tells the time:** new at midnight, full at noon, with a dial of the day round it. Click it to keep the band open as a display.
- **Type and color:** every word is in a High Victorian face, colors paled toward white.
- **Moyls:** the Oyls are small planets (an agent's a banded gas giant, the song's a ringed one, a timer's an ice giant), drifting in the band's sky.
- **Your hands** are constellations in the sky while gestures are on; the camera itself is never shown.

**Manus mode:** hold up the rock sign (🤘) and your hands become the pointer, each a small constellation at its index fingertip.
- **Click:** pinch index and thumb (hold to drag, twice to double-click), or rest on something a moment. **Right-click:** thumb to middle fingertip.
- **Scroll:** two fingers together. **Swipe** between Spaces, up or down: three together. A flick of the wrist scrolls or swipes too.
- **Zoom:** both hands pinching, drawn apart or together.
- **Put it down:** make the sign again, or rest on the little sundial in the top bar. It needs Accessibility.

---

## toyl and tod

**toyl** (`~/toyl`), tod's successor, is a Mac app of its own. Once it's installed, Oyl works on toyl's list instead of tod's (**toyl in Oyl**, in Settings, turns that off).

- **The inbox page** adds through toyl's own quick add.
- **Timers:** toyl's timers are Oyl's, one timer system. A countdown started in toyl shows and rings here; paused, lengthened or stopped here, it is in toyl too, and its time goes on its task. One started here starts in toyl.
- **Safe saving:** Oyl writes toyl's list under the same lock toyl uses, keeping every field it doesn't use, so nothing either app saves is lost.
- **Ideas** live in tod's brain dump, or toyl's ideas list (the notch's ideas page was taken out on 2026-11-26).

**Without toyl:** the inbox page adds to tod's inbox ("#name" files it into a list), and the **projects outline** is Oyl's own. That's a window (right-click the notch, Projects…) of areas, projects, subprojects, tasks, ideas, notes and screenshots, typed like any outliner. Return, Tab and Shift-Tab work as usual, and a task's day and time ("essay fri 5pm") are read out of its text. A task with a time pops the notch open with a reminder.

---

## Settings

The gear, last in the notch's tabs (or Settings… on the notch's right-click). Each tab's settings are in titled groups, sixteen rows showing before they scroll; point at one to see what it does.

| Tab | Groups |
|---|---|
| Notch | Music, Pages, Stats, The notch |
| Oyls | On the bar, Which Oyls |
| Agents | Sounds, Morning start, Watching |
| Hands | (hand gestures, each on its own) |
| Keys | Shortcuts, Desktops, Windows, Camera |
| Dock | The Dock, The shelf, Screenshots |
| Oyl | The look, Phone remote, Oyl (open at login, quit, turn off) |

Many are a right-click away where they apply: right-click a page, a tab, the 5-hour row or GitHub's grid for its switches, each menu ending with Settings….

**Quitting:** right-click the notch for **Quit Oyl** (it opens again at login) or **Turn Off Oyl** (it doesn't, until you open it again). Either ends a keep-awake.

## Permissions

Oyl asks only when a feature needs it:

| Permission | Used for |
|---|---|
| Accessibility | The key taps and shortcuts, snapping windows, Mission Control's names and groups, manus mode's clicks, the desktop name's right-click, keeping out of Mission Control's way |
| Screen Recording | Picture in picture, the selfie's screenshot, editors' window titles (which desktop a Claude is on) |
| Camera | Hand gestures, the mirror |
| Downloads, Desktop, Photos | The shelf's saved files |
| Browser control | Reading Muse's page |

## Building

Needs macOS 14.2 or later and the Xcode Command Line Tools. No Xcode project.

```sh
./build.sh          # builds build/Oyl.app
./build.sh --run    # builds, then (re)launches it
```

The first build makes a local signing certificate in its own keychain, so macOS keeps the app's permissions across rebuilds.

The app icon (Oyl, on a dark tile) is drawn with the app's own Oyl: `Icon/make.sh` redraws it from `Icon/Icon.swift` into `Icon/Oyl.icns`, which the build puts in the app.

## Tests

`Tests/run.sh <mode> [pictures folder]` builds the tests with Oyl's sources and runs one mode: `desktops`, `mission`, `limit`, `github`, `snap`, `alerts`, `toyl`, `toylrender`, `pip`, `piprender`, `pc`, `tabs`, `morning`, `tokentime`, `tokengrid`, `settings`, `heldshot`. Given a folder, the modes that draw put their pictures there, in both looks.

They never move a window, post an event, or touch tod's or toyl's real data.

## Claude Code hooks

Oyl follows Claude Code sessions through hooks, which it installs as scripts in `~/Library/Application Support/nott/` each time it starts. Point Claude Code's hooks at `agent-hook` for its events.

- Requests for your OK aren't answered from Oyl: Claude Code asks for them where it runs, and an agent waiting on you shows as waiting on its Oyl.
- `permission-hook`, from when they were, is still written so an old `PermissionRequest` entry points at something, but it says nothing and returns at once; that entry can go.
- Stopped with Esc, Claude Code doesn't say so through its hooks, so Oyl reads it off the end of the session's transcript.
