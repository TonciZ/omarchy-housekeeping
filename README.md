# Housekeeping

<img src="preview.png" width="436" alt="Housekeeping: the panel with CPU, RAM and disk rings and numbered cards, each with Accept and Ask agent buttons">

A vacuum cleaner with a face in the Omarchy bar that watches for what silently slows your machine down,
and cleans up on one click.

It was made for a desktop where coding agents and many small scripts run on their own.
Nothing should eat CPU, RAM, disk or the log unnoticed.

- **Runaways.** Programs that use a lot of CPU or RAM for a while, or keep leaking memory.
- **Leftovers.** Dev servers, headless browsers, watchers and loops still running hours
  after the agent or terminal that started them is gone.
- **Restart loops and failed services**, and zombie processes that don't go away.
- **Slow drag.** Services that add up to hours of CPU a day.
- **Growth.** Folders in `~/.cache`, `~/.config`, `~/.local/state` and `/tmp` that grow
  fast, and programs that write thousands of log lines an hour.
- **Network.** New ports that the network can reach.
- **Startup changes.** New autostart entries, systemd units, pacman hooks, shell startup
  files, SSH keys and scripts in `~/.local/bin` that hide a system command. Folders
  linked into those places (by a dotfiles manager) are watched too.
- **Wrong place.** New files or folders straight in your home folder.
- **Disk.** Disk space, btrfs running out of room for new blocks, big new files.
- **Biggest folders.** Which folders in your home hold the most space, measured once a day.
  It only shows and opens them.
- **Security fixes** waiting to be installed (with `arch-audit`, optional).
- **Unused programs** after 30 days of watching what runs. It looks every 10 minutes, so a
  command that only runs for a second can be missed: treat the list as suggestions.

The vacuum is plain when all is well, yellow or red when something needs you, with a
count, and its face changes too. Click it for the panel.

## Deciding

Every problem gets a number, such as HK-12, and keeps it: when it comes back it is the same
number again. The panel only asks what to do with it.

- **Accept**: this is fine, ignore it for good. For a startup change: remember it as mine.
- **Ask agent**: your coding agent looks into it and reports the result back under that number.
- **×**: not now. It stays away until it gets worse, or for 7 days (`later_days`).

Things that end by themselves, such as high CPU, close on their own once a check no longer
sees them. Something marked as fixed is checked too: if it is still there, it opens again.

**Details** opens a window with the rest: everything about each issue and its other buttons
(stop a program, open a log), what is ignored, a log of every decision (who, when and why),
Clean up, and what is busy or big on this system.

<img src="screenshots/window.png" width="820" alt="The Housekeeping window on the Log tab: numbered issues with what was decided, by whom, when and why">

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
- **Stop** checks the process again before acting (start time and owner, through a
  pidfd), and never offers to stop the desktop, sound or the bar.
- Cards about a service have **Open log**, which shows its last 300 log lines in a terminal
  (one press, it only reads). A user outside the `wheel` or `systemd-journal` group sees only
  their own services' logs there.
- What you ignored for good stays ignored: an agent's answer is only written in the log.
- Startup changes and unknown programs can't be ignored, only accepted by you, since hiding is
  how a malicious program would silence the check. An agent can say it looks fine, but the
  Accept button stays yours.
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
- `later_days`: how long × keeps something away.

The full list of keys and defaults is `DEFAULTS` at the top of `bin/omarchy-housekeeping`.

## What is stored

| What | Where |
|---|---|
| Findings, issues and their log, samples, folder sizes and what has been seen | `~/.local/state/omarchy-housekeeping/` (owner-only) |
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
