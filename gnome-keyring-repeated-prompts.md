# 2026-11-15: GNOME Keyring repeatedly prompting to create a new default keyring

**Symptom:** any app that touches the freedesktop Secret Service — Chrome
(including the one GP Connect launches for Broadcom VPN SSO), Proton VPN,
originally KeePassXC-Browser too — would periodically show a GTK dialog,
*"Choose password for new keyring: An application wants to create a new
keyring called 'Default keyring'"*. Setting a password (or even blank) and
continuing never stuck: the next trigger (often just the next reboot) asked
again, creating yet another throwaway collection. Over about a month this
produced a graveyard of unused files in `~/.local/share/keyrings/`:
`Default.keyring`, `Default_Keyring.keyring`, `Default_Keyring_1.keyring`
through `_4`, etc. — each one, when inspected, contained nothing but a lone
"Chrome Safe Storage" item.

Relevant background: this machine autologins via `greetd`
(`system/greetd-config.toml` — `command = "start-hyprland"`, no password
prompt at boot at all), so there is no login password anywhere in the boot
sequence for PAM to use to auto-unlock a traditional "login" keyring. Any fix
had to work without one.

## What didn't help (dead ends, in the order tried)

- **Assuming it was KeePassXC-Browser-specific.** There was a real, separate
  bug there (the extension was reinstalling as a Chrome-Web-Store-synced
  extension even after being set up as a non-synced external install, because
  Chrome's `external_uninstalls` prefs list silently blacklists an extension
  ID from ever being re-installed by an external provider once a user
  uninstalls it once — fixed by clearing that list in Chrome's `Preferences`
  JSON). That was real, but unrelated to the keyring prompt, which kept
  happening long after KeePassXC was dropped from the picture entirely.
- **Seahorse ("Passwords and Keys" GUI) → right-click → "Set as default."**
  Appeared to work in the moment. Never survived a reboot, for reasons that
  only became clear later (see root cause #1): whichever daemon instance
  happened to be running when you did this wasn't necessarily the one
  running next time.
- **Suspecting Chrome's desktop-environment auto-detection** (GP Connect
  runs as a background process with PPID 1, not a child of the Hyprland
  session, so its spawned Chrome might not inherit
  `XDG_CURRENT_DESKTOP=Hyprland` the way normally-launched Chrome does).
  Plausible contributing factor for *why Chrome's embedded SSO browser*
  specifically triggered it, but Proton VPN hitting the exact same prompt
  (a completely separate binary, not Chrome-related at all) ruled this out
  as the actual root cause.

## Root cause (two independent bugs — both had to be fixed)

**1. Four separate mechanisms could each independently spin up
`org.freedesktop.secrets`:**

- PAM: `/etc/pam.d/greetd` had `session optional pam_gnome_keyring.so
  auto_start` (and an `auth` line too).
- XDG autostart: `/etc/xdg/autostart/gnome-keyring-secrets.desktop` and
  `gnome-keyring-pkcs11.desktop`, which systemd's
  `xdg-desktop-autostart-generator` turns into two more user units
  (`app-gnome-keyring-{secrets,pkcs11}@autostart.service`).
- The native systemd user units, `gnome-keyring-daemon.service` +
  `.socket` — properly supervised, but only one of four sources.
- Plain D-Bus service activation via
  `/usr/share/dbus-1/services/org.freedesktop.secrets.service`, which had
  no `SystemdService=` directive, so any client reaching the bus by the
  classic (non-systemd) activation path got dbus-daemon spawning its own
  completely independent `gnome-keyring-daemon` process, bypassing systemd
  entirely.

  Whichever of these won the race at a given moment owned the Secret
  Service — and a fresh instance has no memory of what a *previous*
  instance loaded or aliased as default. `journalctl --user -u
  gnome-keyring-daemon` showed the same long-lived PID logging `asked to
  register item .../Default_Keyring/2, but it's already registered` over
  multiple days, which looked like one stable daemon — but the *other*
  three activation paths were still capable of spawning competing ones at
  any time, confirmed by literally watching two brand-new independent PIDs
  appear from a single test `gdbus call ... Peer.Ping`.

**2. Every single keyring file on disk was corrupted.** Once the racing was
fixed and a daemon could be started cleanly in the foreground to watch its
own startup log, it printed this for every existing file:

```
keyring was in an invalid or unrecognized format: /home/zach/.local/share/keyrings/Default_Keyring.keyring
keyring was in an invalid or unrecognized format: /home/zach/.local/share/keyrings/Default_Keyring_2.keyring
keyring was in an invalid or unrecognized format: /home/zach/.local/share/keyrings/Default_Keyring_4.keyring
keyring was in an invalid or unrecognized format: /home/zach/.local/share/keyrings/Default.keyring
```

So even with exactly one daemon running, there was never a single valid
"default" collection anywhere on disk for it to load — meaning *any*
requesting app was always going to be forced into "create a new one," every
time, forever, independent of the racing bug. (Origin of the corruption
itself wasn't root-caused — plausibly written by a daemon instance that got
killed mid-write during some earlier racing episode, or just never
written in a format this `gnome-keyring-daemon` version, 51.1, could parse.
Not pursued further since the fix is the same either way: stop trusting the
existing files.)

## The actual fix

1. **Removed PAM's involvement entirely** — deleted both `pam_gnome_keyring.so`
   lines from `/etc/pam.d/greetd` (root-owned, not tracked by this repo,
   edited live via `sudo sed -i '/pam_gnome_keyring.so/d' /etc/pam.d/greetd`).
   Redundant now that startup goes through systemd, and was one of the four
   racing sources.

2. **Hid the XDG-autostart duplicates**, two ways (belt and suspenders):
   - `~/.config/autostart/gnome-keyring-secrets.desktop` and
     `gnome-keyring-pkcs11.desktop`, each just:
     ```ini
     [Desktop Entry]
     Hidden=true
     ```
     (a per-user override of the `/etc/xdg/autostart/` originals)
   - `systemctl --user mask app-gnome-keyring-pkcs11@autostart.service
     app-gnome-keyring-secrets@autostart.service`

3. **Overrode the raw D-Bus service-activation file** so it defers to
   systemd instead of spawning its own process. Created
   `~/.local/share/dbus-1/services/org.freedesktop.secrets.service`
   (`$XDG_DATA_HOME`-style paths take precedence over `/usr/share/...`):
   ```ini
   [D-BUS Service]
   Name=org.freedesktop.secrets
   Exec=/usr/bin/systemctl --user start gnome-keyring-daemon.service
   SystemdService=gnome-keyring-daemon.service
   ```
   The running session bus doesn't watch a directory that didn't exist
   when it started, so this needed one manual nudge to take effect:
   `dbus-send --session --dest=org.freedesktop.DBus --type=method_call
   /org/freedesktop/DBus org.freedesktop.DBus.ReloadConfig`. A real reboot
   makes this a non-issue going forward, since the directory will already
   exist before the bus starts.

4. **Deleted every corrupted `.keyring` file**, after moving them to
   `~/.local/share/keyrings/corrupted-backup/` just in case (confirmed
   unreadable, so nothing recoverable — all any of them ever held was a
   regenerated "Chrome Safe Storage" item, not anything load-bearing).

5. **Let the next "create new keyring" prompt happen once more** (triggered
   deliberately via `secret-tool store`) — but this time, with the garbage
   cleared out, chose a **blank password** at the dialog. This produced a
   clean `~/.local/share/keyrings/Default_keyring.keyring` and set
   `~/.local/share/keyrings/default` to point at it. Blank password was the
   deliberate choice (not just laziness): with autologin and no boot-time
   password, there's nothing to tie an encrypted keyring's unlock to, so an
   always-unlocked blank one is the only kind that can unlock itself
   without a prompt.

6. **Verified it actually survives a cold restart** — the one thing every
   previous attempt had failed to do. Killed the daemon, let `systemctl
   --user start gnome-keyring-daemon.socket` + a plain `gdbus call ...
   Peer.Ping` bring it back with *zero* extra flags (the stock, unmodified
   systemd unit), and confirmed:
   ```
   $ gdbus call --session --dest org.freedesktop.secrets \
       --object-path /org/freedesktop/secrets \
       --method org.freedesktop.Secret.Service.ReadAlias "default"
   (objectpath '/org/freedesktop/secrets/collection/Default_5fkeyring',)
   ```
   — a real collection, not empty, and it stayed that way across the
   restart.

## Verification checklist

- `pgrep -af gnome-keyring` right after login should show **exactly one**
  process.
- `systemctl --user status gnome-keyring-daemon.socket` →
  `active (listening)`.
- `gdbus call --session --dest org.freedesktop.secrets --object-path
  /org/freedesktop/secrets --method org.freedesktop.Secret.Service.ReadAlias
  "default"` should return a real object path, not an error or empty tuple.
- No "Choose password for new keyring" dialog from Chrome / GP Connect /
  Proton VPN on a fresh reboot.

**Status:** confirmed fixed. Held through a real reboot and retriggering the
prompt for real (GP Connect / Proton VPN) — no more "create a new keyring"
dialog.
