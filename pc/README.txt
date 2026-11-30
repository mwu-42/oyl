Oyl: this PC's Claude Code usage, on your Mac's usage page
============================================================

What it does: every 5 minutes, hidden, it reads Claude Code's chats on this PC and sends Oyl on
your Mac just the numbers of each reply in the last 30 days (when it was, which model, how many
tokens of each kind). Never a word of what was said, nor any folder's name. And this PC's stats:
its processor, memory and battery, and an NVIDIA graphics card's use, temperature and memory, every
30 seconds (every 5 while the Mac's Computer page is open). It goes only to your Mac, over
Tailscale, with a code only your Mac knows. On the Mac the usage shows on the usage page's personal
bars, striped, with "PC ..." on the personal line; the stats under the Mac's own on the Computer
page, with whether the PC's up and a button to open it in RustDesk.

Set it up before? Windows names the newest one "oyl-usage (2).ps1" or so in Downloads, if the old
ones are still there: use the newest (or delete the old ones first). The same line puts it in the
old one's place.

To set it up
------------
1. Tailscale put oyl-usage.ps1 in your Downloads folder (if Tailscale's icon by the clock asks,
   accept the files first).
2. Open PowerShell (Start, type PowerShell, press Enter) and run this line:

   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\Downloads\oyl-usage.ps1" -Install

3. That's all. It copies itself to %LOCALAPPDATA%\Oyl, sends once right away, then every 5
   minutes while you're signed in, without a window.

On the Mac, Oyl's settings (Notch section, "Other computers") say when the PC was last heard from.
If the Mac's firewall asks whether Oyl may accept incoming connections, allow it.

Screen off
----------
Setting it up also puts a "Screen off" shortcut on your desktop: double-click it to turn the
screen off now (a key or the mouse wakes it). Oyl's PC page on the Mac has a Screen off button
too, done as this PC next sends its stats (within a few seconds while that page is open).
Nothing this sends wakes the PC or its screen; RustDesk does, to show it.

Some PCs can also turn the screen off with the power button: Control Panel, Power Options,
"Choose what the power buttons do", "Turn off the display", if your PC offers it.

To check on it
--------------
%LOCALAPPDATA%\Oyl\oyl-usage.log has a line for each time it sends (or why it couldn't: the Mac
asleep, or away from Tailscale, and it tries again 5 minutes on).

To see what it would send, without sending:

   powershell -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Oyl\oyl-usage.ps1" -DryRun

To take it out
--------------

   powershell -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Oyl\oyl-usage.ps1" -Uninstall

That stops it and deletes what it kept.
