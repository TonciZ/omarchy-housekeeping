# Housekeeping

<img src="preview.png" width="400" alt="Housekeeping with CPU, RAM and disk rings above numbered issue cards">

A vacuum cleaner with a face in the Omarchy bar that watches for what silently slows your machine down,
and cleans up on one click.

It was made for a desktop where coding agents and many small scripts run on their own.
Nothing should eat CPU, RAM, disk or the log unnoticed.

**It asks you only about concerning things:**

- **New or changed startup items.** Autostart entries, systemd units, pacman hooks, shell startup
  files, `environment.d`, Hyprland's `autostart.lua` and `hyprland.lua`, shell plugins (their code, one
  line per plugin), the commands Claude Code runs on its own (hooks, status line, plugins), SSH keys,
  sudo rules and scripts in `~/.local/bin` that hide a system command. Folders
  linked into those places (by a dotfiles manager) are watched too. It shows the changed lines.
- **Protection that goes away.** The firewall (ufw) switched off, the virus scanner (ClamAV)
  removed or its service disabled, or a startup item removed that protected you: firewall, virus scan, sudo rules, pacman
  hooks, snapshots, masks. Add your own names with `protect`.
- **Disk.** Read, write or checksum errors that btrfs counted, a disk that is almost full.
- **Problems that last.** A program busy for an hour, a memory leak, a service that failed or keeps
  restarting, a log flood that is still there an hour later, folders that grow fast.
- **Leftovers.** Dev servers, headless browsers, watchers and loops still running hours
  after the agent or terminal that started them is gone.
- **Network.** New ports that the network can reach.
- **Security fixes** waiting to be installed (with `arch-audit`, optional).

**Everyday changes are only written down in History:** apps you removed, short busy moments, new
files in your home folder, big new files.

The window also shows the biggest folders in your home (measured once a day) and, after 30 days of
watching what runs, programs that were not seen running. It looks every 10 minutes, so a
command that only runs for a second can be missed: treat that list as suggestions.

The vacuum is plain when all is well, yellow or red when something needs you, with a
count, and its face changes too. Click it for the panel. Three compact rings show CPU, RAM and disk usage.
Below them you can see CPU wait time, swap usage and free disk space. A ring changes color
when a related issue needs attention.

## Deciding

Every problem gets a number, such as HK-12, and keeps it: when it comes back it is the same
number again. The panel only asks what to do with it.

One event is one card: startup changes that the same check found are listed together, except SSH
keys, sudo rules and hidden system commands, which always get their own. Each card says why it matters.

- **The first button** deals with it: stop the program, open the log, update, or see what changed.
- **Ask agent**: your coding agent looks into it and reports the result back under that number.
- **Not now**: it stays away until it gets worse, or for 7 days (`later_days`).
- **It's mine** (startup changes and unknown programs): remember this exact version.

Things that end by themselves, such as high CPU, close on their own once a check no longer
sees them. Something marked as fixed is checked too: if it is still there, it opens again.

**Details** opens a window with the rest: everything about each issue, **Ignore for good**, the
changed lines of a startup file, a searchable History (what changed, what was decided by whom and
why, what is ignored), Clean up, and what is busy or big on this system.

<img src="screenshots/window.png" width="820" alt="Housekeeping details showing the changed startup line and available actions">

## Themes

The panel takes its colors from your Omarchy theme.

| Tokyo Night | Catppuccin Latte | Gruvbox |
|---|---|---|
| <img src="screenshots/theme-tokyo-night.png" width="270" alt="Housekeeping in the Tokyo Night theme"> | <img src="screenshots/theme-catppuccin-latte.png" width="270" alt="Housekeeping in the Catppuccin Latte theme"> | <img src="screenshots/theme-gruvbox.png" width="270" alt="Housekeeping in the Gruvbox theme"> |

## Install

Requires Omarchy 4 (tested on 4.6.1) with its system Python 3 and systemd.

```bash
omarchy plugin add https://github.com/TonciZ/omarchy-housekeeping.git --enable
```

Then click the vacuum and press **Set up**, or run the installer yourself:

```bash
bash ~/.config/omarchy/plugins/io.github.tonciz.housekeeping/install.sh
```

The installer needs no password for the main part. It links the checker to
`~/.local/bin/omarchy-housekeeping` and starts four systemd user units (every 10
minutes, hourly, daily, and one that refreshes the panel). The first results show up
within a minute or two.

After `omarchy plugin update`, run `install.sh` again so the copied timers and the root part
are refreshed.

### The optional system part (asks for sudo)

At the end the installer asks whether to add the system part. Say no and everything
above still works. Say yes and it also:

- lists programs in `/usr/bin` that no package installed, and big folders in `/var/lib`
  that no installed package owns (often left by a removed app)
- watches the sudo rules (`/etc/sudoers`, `/etc/sudoers.d`), which a normal user can't read
- reports firewall (ufw) openings nothing has used for 30 days

It installs `/usr/local/bin/omarchy-housekeeping-root` and a timer that runs it every 6
hours. It writes to `/var/lib/omarchy-housekeeping`, readable by root and the `wheel`
group only. The system part never deletes anything and never changes system settings
(it does not use the kernel's process accounting). You can add it later by running the installer again.

## Clean up

The window's Clean up tab lists what can be cleaned, each with its size and a tick box:

| Item | Starts | How |
|---|---|---|
| Caches over 100 MB in `~/.cache` | ticked | deletes the folder (apps rebuild their cache) |
| Old package versions | ticked | `sudo paccache -rk2` and `sudo paccache -ruk0` (keeps two versions for downgrades) |
| Unused flatpak runtimes | ticked | `flatpak uninstall --user --unused` |
| Unfinished downloads in your download folder | not ticked | deletes the file |
| Packages nothing needs | not ticked | `sudo pacman -Rns`, pacman lists them and asks first |
| Leftover `/var/lib` folders | report only | shows the command, never deletes it for you |

Press **Clean**, then **Delete?** to confirm. Anything that needs sudo opens one terminal
that asks for your password. Afterwards the tab shows how much was freed. Folders in
`~/.local/share` are never offered for cleaning: that is your apps' data.

## Safety

- **It reports and never fixes on its own.** Stopping, deleting and accepting a startup change
  take two presses; ignoring takes one and has Undo. Holding a key down counts as one press, and Enter on a button the mouse
  scrolled out of view only brings it back into view first.
- **A removed startup item is only written down**, unless it protected you (see above). So a program
  running as you could remove an ordinary startup item and you would only see it in History. It can't
  add or change one quietly this way. No check that runs as you can stop a program that also runs as you.
- To show changed lines it keeps a private copy (readable only by you) of the startup files you
  accepted, in `~/.local/state/omarchy-housekeeping/copies`. SSH keys, sudo rules and your personal crontab are never copied or shown.
  The same goes for a startup file that links to a known place for keys and logins (such as
  `~/.ssh`, `~/.gnupg` or a `.pem` file), or to a file whose own permissions keep other users out: a
  change to it is still reported, without its contents. Of
  Claude's settings only the commands are copied, of a plugin only file names and fingerprints.
- **Stop** checks the process again before acting (start time and owner, through a
  pidfd), and never offers to stop the desktop, sound or the bar.
- Cards about a service have **Open log**, which shows its last 300 log lines in a terminal
  (one press, it only reads). A user outside the `wheel` or `systemd-journal` group sees only
  their own services' logs there.
- What you ignored for good stays ignored: an agent's answer is only written in the log.
- Startup changes and unknown programs can't be ignored, only accepted by you, since hiding is
  how a malicious program would silence the check. An agent can say it looks fine, but the
  **It's mine** button stays yours.
- **Ask agent** opens a terminal that shows the whole prompt built from the chosen issues (paths,
  unit names, counts). Nothing is sent until you have read it and
  press **y**, which starts your default coding agent (`omarchy agent`) with it; **c** copies
  it for a manual handoff instead. The agent runs with its usual tools: the prompt asks it to
  change nothing without your yes, but that is a request, not a restriction. Control
  characters in the findings are replaced, so the preview shows what is really sent.
- The agent answers with `omarchy-housekeeping reply`, which takes results only for the issues
  in that request, for a week. This guards against mix-ups; it is not a lock against a program that
  already runs as you. Every answer is in the log, marked as the agent's.
- A full disk warning can be dismissed until the disk is 3% fuller. At 95% it can't be
  dismissed.
- Ports, startup files and home-folder entries that exist when you install it count as
  known. Only what changes afterwards is reported.
- Nothing is sent anywhere. With `arch-audit` installed, the daily check downloads Arch's security list.

## Settings

Optional, in `~/.config/omarchy-housekeeping/config.json`. Any key you leave out keeps
its default. A few useful ones:

```json
{
  "known_ports": [8080, 5173],
  "ports_file": "",
  "protect": [],
  "quiet_apps": ["steam", "steamwebhelper", "gamescope", "obs", "HandBrake", "ghb"],
  "disk_warn_pct": 90,
  "cache_dir_offer_mb": 100,
  "notify_warn_after_min": 60,
  "later_days": 7
}
```

- `known_ports`: ports you expect to be open.
- `ports_file`: a Markdown file whose table lists your known ports in its first column.
- `quiet_apps`: programs allowed to use a lot of CPU (games, video tools).
- `later_days`: how long **Not now** keeps something away.
- `protect`: parts of startup item names; removing one of these asks you.
- `cpu_minutes`: how long a program must be busy before it gets a card (60).

The full list of keys and defaults is `DEFAULTS` at the top of `bin/omarchy-housekeeping`.

## What is stored

| What | Where |
|---|---|
| Findings, issues and their history, copies of accepted startup files, samples, folder sizes and what has been seen | `~/.local/state/omarchy-housekeeping/` (owner-only) |
| Settings | `~/.config/omarchy-housekeeping/config.json` |
| System part results | `/var/lib/omarchy-housekeeping/` (root and `wheel` only) |

You can read the latest report as text with `omarchy-housekeeping text`, and every issue with
`omarchy-housekeeping issues all`.

## Remove

```bash
bash ~/.config/omarchy/plugins/io.github.tonciz.housekeeping/uninstall.sh
omarchy plugin remove io.github.tonciz.housekeeping
```

The uninstaller stops the timers and removes the system part if it is there (asks for
sudo). It keeps your findings and settings. Add `--purge` to delete them too.

If the plugin folder is already gone, stop the timers with:
`systemctl --user disable --now omarchy-housekeeping-{quick,hourly,daily}.timer omarchy-housekeeping-report.path`

## Requirements

- Omarchy 4, Python 3 and systemd (all part of Omarchy)
- Optional: `arch-audit` for the security-fix check (`sudo pacman -S arch-audit`), `ufw`
  for the firewall check, `flatpak` for flatpak runtimes

## Tests

```bash
python3 -m unittest discover -s tests
```

## License

MIT
