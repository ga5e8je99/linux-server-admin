# linux-server-admin

Shell scripts that set up a basic security and maintenance baseline on an Ubuntu server: SSH hardening, ufw firewall, fail2ban, automatic security updates, Nginx, backups with rotation, and a health check.

Targets Ubuntu 22.04 LTS (and should work on 24.04, see Testing). Plain Bash, no extra tools.

## Safety first

- Every script that changes the system is a **dry run** unless you add `--apply`. A dry run prints what it would do and writes nothing.
- Config files are backed up (`file.bak.<timestamp>`) before they are replaced.
- SSH: the script refuses to run unless the user already has a public key, and it checks the config with `sshd -t` before reloading. Keep your first SSH session open and test a new login in a second terminal.
- Try it on a throwaway VM before a real server.

## Quick start

```bash
git clone <this repo> /opt/linux-server-admin
cd /opt/linux-server-admin/scripts

# 1. Make sure your SSH key is installed first:  ssh-copy-id you@server
# 2. Look at what would happen:
sudo ./baseline.sh --user you --domain example.com
# 3. Apply:
sudo ./baseline.sh --user you --domain example.com --apply

sudo ./60-backup.sh          # first backup
./70-health-check.sh         # check the server
```

## Scripts

| Script | What it does |
| --- | --- |
| `baseline.sh` | Runs 10 to 50 in a safe order. Options: `--user`, `--domain`, `--ssh-port`, `--ignore-ip`, `--reboot-at`, `--skip-nginx`, `--apply`. |
| `10-ssh-harden.sh` | Writes `/etc/ssh/sshd_config.d/00-hardening.conf`: no root login, no password login, keys only, only the given user may log in (`AllowUsers`), `MaxAuthTries 3`, no X11 forwarding, idle timeout. Optional `--port`. |
| `20-ufw.sh` | Installs ufw, denies incoming, allows outgoing, rate-limits the SSH port, optional `--web` opens 80 and 443. The SSH rule is added before the firewall is enabled. |
| `30-fail2ban.sh` | Installs fail2ban with an sshd jail: 5 failures in 10 minutes bans the IP for 1 hour. `--ignore-ip` keeps your own IP safe. Uses the systemd journal backend. |
| `40-unattended-upgrades.sh` | Turns on automatic updates (Ubuntu's default policy: the security pocket). No automatic reboot unless you pass `--reboot-at HH:MM`. |
| `50-nginx.sh` | Installs Nginx, hides the version, closes connections for unknown host names (444), creates a static site for `--domain` with basic security headers. Checks with `nginx -t` before reload. **No HTTPS**: add a certificate yourself afterwards. |
| `60-backup.sh` | tar.gz of `BACKUP_PATHS` (default `/etc /var/www /home`) into `BACKUP_DIR` (default `/var/backups/server-admin`), integrity check, SHA-256 file, keeps the newest `KEEP` (default 7). Backups are root-only and stay on the same machine: copy them elsewhere too. |
| `70-health-check.sh` | Prints OK / WARN / FAIL for disk, memory, load, services (ssh, nginx, fail2ban), failed systemd units, ufw, pending security updates, reboot needed, and the age of the last backup. Exit code 0 OK, 1 warnings, 2 failures. Thresholds are environment variables (see the top of the script). |
| `lib.sh` | Shared helpers (dry run, file writing with backup, logging). |

### Daily backup with systemd

The unit files in `systemd/` expect the repository in `/opt/linux-server-admin`:

```bash
sudo cp systemd/server-admin-backup.* /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now server-admin-backup.timer
systemctl list-timers server-admin-backup.timer
```

## Testing

Run `./tests/run-tests.sh` (no root needed, writes only to a temp folder). It runs shellcheck if installed.

What was actually run, on an Ubuntu 22.04 userland in a sandbox:

- **Automated tests (36, all pass):** shellcheck at warning level and `bash -n` on every script; input checks (root user refused, missing key refused, bad port, bad domain, bad time, `KEEP=0`); dry runs print the right config and write nothing; `--apply` without root is refused; backup creates archives with matching SHA-256 files, keeps exactly `KEEP` archives, skips missing paths, uses a 700 folder; health check prints a summary and returns exit codes 0, 1 or 2 correctly.
- **Real binaries, in an unprivileged chroot (no systemd, no kernel firewall):** with the real Ubuntu 22.04 `openssh-server`, `nginx-light`, `fail2ban` and `unattended-upgrades` packages unpacked:
  - `sshd -T` showed that the hardened values win over a `50-cloud-init.conf` that says `PasswordAuthentication yes` (this is why the file is named `00-hardening.conf`); `sshd -t` rejected a deliberately bad drop-in and the script rolled its change back.
  - `fail2ban-client -t` accepted the generated jail file.
  - `apt-config dump` read the generated unattended-upgrades settings.
  - Nginx accepted the generated config syntax (`syntax is ok`). The full `nginx -t` run inside the script failed in the chroot only because the sandbox cannot chown `/var/lib/nginx`, and the script removed the new site links as designed.

What was NOT tested, and needs a real Ubuntu VM or server:

- Real `--apply` runs on a full system: package installs, `systemctl` enable/reload/restart, services actually starting.
- ufw. It needs kernel firewall support that the sandbox does not have. Only the dry run was checked.
- fail2ban actually banning an IP, and the sshd jail reading the journal.
- A real SSH login with the new settings, and a port change with the firewall.
- The systemd backup timer.
- Ubuntu 24.04.
- Health checks of services and failed units (the sandbox has no systemd, so they were skipped).

Please run the baseline in a VM first, keep a console or second SSH session open, and read the dry run output before using `--apply`.

## Layout

```
scripts/   the scripts and lib.sh
systemd/   backup service and timer
tests/     run-tests.sh
```
