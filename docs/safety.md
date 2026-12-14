# How PureClean keeps your files safe

PureClean's first rule: **freeing 5 GB safely is better than promising 20 GB and losing something
you needed.** Every part of the app is built around that.

## 1. Nothing happens without you

- PureClean never cleans on its own. There's no background cleaning and no schedule — and, on
  purpose, no "always clean automatically" setting. The menu bar item, Open at login and the
  low-space warning are off until you turn them on, and they only show your free space.
- Scanning only *looks*. It reads names, sizes and dates, never what's inside your files, and
  changes nothing.
- Every cleanup shows you the list first. Caches and logs that rebuild themselves are grouped by
  kind, with every item one click away. Everything else is listed in full: its size, why it's
  suggested and what removing it means, and it asks you once more before moving. Untick anything
  you want to keep. Nothing moves until you click Move to Trash.

## 2. Only what your Mac rebuilds is chosen for you

Smart Clean picks caches, downloaded updates and old logs that your apps and tools recreate by
themselves. Anything personal, anything that might matter and anything PureClean isn't sure about
waits for your decision — it's never ticked for you. See [What Smart Clean removes](what-smart-clean-removes.md).

## 3. Everything goes to the Trash

PureClean moves items to the Trash the same way Finder does. They stay there until **you** empty it —
PureClean never empties the Trash and never deletes anything permanently. Changed your mind? Click
**Undo** right after a cleanup, put items back later from PureClean's History, or use Finder's
*Put Back*. Undo and History check that each item in the Trash is still the one PureClean moved.

## 4. Checked again at the very last moment

Files can change between the moment you review them and the moment you confirm. So right before
each item moves, PureClean checks again that:

- it's still the very same file or folder you saw (not something new with the same name),
- it's still inside the place it's allowed to clean,
- it belongs to you and isn't locked or protected by macOS,
- the app it belongs to isn't running.

If anything changed, that item is skipped and the result tells you why.

## 5. Some places are always off-limits

PureClean never cleans:

- macOS system files, and files of other users on your Mac
- Mail, Messages, your keychains and iCloud Drive
- Libraries managed by other apps, such as Photos, Music and TV
- App settings, sign-ins, saved passwords and browser profiles

You can add your own folders to the exclusion list in Settings, too.

## 6. Leftovers need evidence

When you uninstall an app or look for leftovers of deleted apps, PureClean links each file to its app
with evidence you can see — and a leftover is shown only when several independent checks agree the
app is really gone. Anything uncertain is labeled *Needs Review* and never chosen for you.

## 7. Every cleanup is recorded first

Before the first file moves, PureClean records the whole cleanup on your Mac. If it can't record it,
it doesn't start. If something interrupts a cleanup, History shows exactly what was and wasn't
recorded, with steps to put things back in Finder.

## 8. Honest numbers

PureClean reports what it found, what it moved to the Trash, and how your free space actually
changed — separately. Space comes back when you empty the Trash, and macOS features such as APFS
snapshots can make the change smaller than the size moved. PureClean tells you that instead of
inflating the result.

## 9. No special powers

PureClean runs with your normal user rights and in Apple's App Sandbox. It never asks for your
administrator password, never installs helpers and never uses private system interfaces. It reads
only places you allowed: your Mac's disk (one permission, asked once) or just your home folder, plus
any drive or folder you add. Settings → Permissions lists them all and lets you take any back.
Full Disk Access is optional: without it, PureClean simply lists the places it couldn't read.

---

Found something that doesn't live up to this page? Please [tell us](https://github.com/OpenAppBox/PureClean/issues/new/choose) —
or, if it's a security problem, report it privately as described in [SECURITY.md](../SECURITY.md).
