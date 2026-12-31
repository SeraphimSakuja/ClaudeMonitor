# `Linux/` — headless smoke tool

`claude-monitor` is a **development aid**, not a release artefact. It runs the real chain
`ClaudeMonitorCore` → `ClaudeMonitorShared` on Linux and prints a defined state. It is strictly
read-only: it never writes, never takes a lock and never calls `SnapshotStore.write`.

The package is invisible to Xcode (no `PBXFileSystemSynchronizedRootGroup` entry) and
`scripts/release.sh` does not touch it.

## Toolchain

Minimum: **Swift 6.0**. Put the full `swift --version` output into any report that claims a
platform difference — a compile error only counts as a platform finding if it is attributable to
the *platform*, not to the *compiler version*.

Three routes, in this order.

### a) swiftly

```sh
curl -O https://download.swift.org/swiftly/linux/swiftly-x86_64.tar.gz
tar zxf swiftly-x86_64.tar.gz
./swiftly init --platform ubuntu24.04
swiftly install latest
```

`--platform` is needed on distributions without an official Swift tarball; verify the flag name
with `swiftly init --help` before using it. A flag that is missing or named differently is a
naming finding, not a failure of this route.

A toolchain installed this way still needs a working C toolchain and the runtime libraries of the
distribution it was built for. If `swift build` fails to link with messages like
`crtbeginS.o not found`, `-lgcc not found` or `libxml2.so.2 / libicuuc.so.74: cannot open shared
object file`, the host distribution is too new for the tarball. Installing those system packages
requires administrator rights — if that is not desirable, go to route (c) instead.

### b) Tarball for the nearest supported release

Download the official tarball built for the closest supported Ubuntu release and unpack it into a
user-owned directory. glibc is backwards compatible, so an older build runs on a newer glibc.

Abandon this route **only** if all three hold: `ldd` reports unresolvable dependencies **and** the
toolchain tree contains no `libFoundation*` / `libswiftCore*` **and** a real `swift build` fails
with a *toolchain* error rather than a source error.

### c) Official Swift container image (no administrator rights needed)

```sh
docker run --rm \
  --user "$(id -u):$(id -g)" \
  --memory 8g --memory-swap 8g \
  -v "$PWD:/work" -w /work \
  --tmpfs /hometmp:exec,mode=0777 \
  --tmpfs /worktmp:exec,mode=0777 \
  -e HOME=/hometmp \
  -e TMPDIR=/worktmp \
  swift:6.3.3 bash -lc '( cd Core && swift build && swift test )'
```

Binding obligations:

1. **`--user "$(id -u):$(id -g)"` is mandatory.** Without it `Core/.build`, `Shared/.build` and
   `Linux/.build` are created as `root` inside the working tree.
2. **Bind-mount to a fixed path, and build and test in the SAME container run**
   (`-v "$PWD:/work" -w /work`). Both the source scan of the ordering guard and the fixture lookup
   resolve through `#filePath`; a host build combined with a container run makes both look in the
   wrong place.
3. **Set `HOME` explicitly, to a writable directory.** SwiftPM writes caches there.
4. **Set `TMPDIR` explicitly and mount that exact path.** Mounting a literal `/tmp` misses the
   target whenever `TMPDIR` points somewhere else — the oversized-file fixture needs a filesystem
   that supports `ftruncate`, so the mounted path must be the one actually used.
5. **Check tzdata and ICU before the first test run:** `/usr/share/zoneinfo/Pacific/Kiritimati`
   must exist, and `ldconfig -p | grep libicu` must return entries. If the time zone database is
   missing, a red reset-timing test is an *environment* finding, not a code finding — install
   tzdata and repeat the run instead of bracketing the test.
6. **On switching lanes** between a host toolchain (a/b) and the container (c), delete
   `Core/.build`, `Shared/.build` and `Linux/.build` first. Two toolchains must not share a module
   cache.

## Running the smoke tool

```sh
( cd Linux && swift build )
( cd Linux && swift run claude-monitor ) ; echo "smoke exit=$?"
```

The run is deliberately **not** chained with `&&`: it is judged by the case it prints and its exit
code, not by exit 0.

| Exit | Case | Channel |
|---|---|---|
| 0 | `success` — account count, one line per account, one line per menu bar segment, popover case | stdout |
| 2 | `storeNotFound` — all searched paths, each redacted | stderr |
| 3 | `unsupportedSchemaVersion` — both numbers | stderr |
| 4 | `unreadable` — the reason, redacted | stderr |

**All four are a pass.** The tool proves that the chain builds, loads and yields a defined state —
not that data exists on the machine. Without a store, exit 2 is the normal outcome. A crash, a hang
or **exit 1** is a failure; exit 1 is reserved for unexpected errors and is claimed by none of the
four cases.

To reach `success` in a container, mount an existing store **read-only**. Note that
`homeDirectoryForCurrentUser` resolves through the password database on Linux, not through `$HOME`,
so the mount target is the home directory recorded for the container user:

```sh
-v "$HOME/.local/share/claude-swap:/home/<container-user>/.local/share/claude-swap:ro"
```

The `:ro` binding enforces the read-only promise mechanically.

## What the tool never prints

No personal and no externally supplied string: no display name, e-mail address, organisation UUID
or name, no alias, no `lastError`, no window label or window id, and not the raw key of the `other`
window kind — that one is mapped to the fixed text `other`. Reflection output of a model or display
type is likewise forbidden (string interpolation of a model value, `print` of a model value,
`dump`, `debugPrint`, `String(describing:)`), because none of these types is
`CustomStringConvertible` and the default reflection would print every stored field, display name
included. Every line is assembled from named scalars and passes through a single `redact(_:)`
function.

The home directory is determined **once** and the same value is used both for the store lookup and
as the redaction prefix, so a path can never be printed against a prefix that does not occur in it.
If that value is empty or `/`, no path is printed at all.

One line is knowingly less safe than the rest: the reason of the `unreadable` case can be a decoder
error text, which is platform dependent in wording and language. It is redacted like everything
else, but its content is not under this project's control.

---

# `claude-monitor-tray` — the resident tray process (CM-20)

Unlike the smoke tool above, this **is** a user-facing artefact: a resident process that shows the
same numbers in the GNOME panel that the macOS build shows in the menu bar. It speaks
`org.kde.StatusNotifierItem` and `com.canonical.dbusmenu` directly, over a D-Bus client written in
plain Swift (Foundation + Glibc sockets). No GTK, no libayatana-appindicator, no libdbus, no
GObject introspection, no pkg-config, no `-dev` headers. Exactly one SwiftPM dependency:
`swift-crypto` (pinned to 4.5.2, statically linked), and only for the Ed25519 check of the update
manifest (CM-36). Its license and notices ship in the tarball as `THIRD-PARTY-NOTICES`.

The reason for that route is not purity, it is the **self-contained single binary** that `CM-22`
packages. A release binary links against `libm`, `libstdc++`, `libgcc_s`, `libc`, `ld-linux` and the
kernel's vDSO — **six entries in `ldd`, counting `linux-vdso.so.1`** — and nothing else; any foreign
runtime in the shipped artefact would be a step back from that goal.

The vDSO is easy to miss when counting: it is not a file on disk but an object the kernel maps into
every process, and it still shows up as a full line in `ldd` output. `scripts/release-linux.sh`
compares the set of **sonames** (a raw `ldd` diff is never stable — the load addresses move with
every run because of ASLR) against exactly those six.

## Packaging (CM-22)

`scripts/release-linux.sh` turns this binary into a downloadable tarball with a checksum and an
**unsigned** manifest under `build/linux/`. It is the twin of `scripts/release.sh` and, like it,
uploads nothing. The signing key never enters the build container: `scripts/sign-linux-manifest.sh
sign` signs the manifest on the machine that holds the key, `… verify` checks that the candidate
belongs to this build's unsigned document and to this binary's full version line, lets the built
binary accept it (`--check-update`, exit 0) and only then writes `docs/linux-latest.json`
(CM-36, CM-40).

The compatibility floor it promises is **`glibc ≥ 2.38`** and **`GLIBCXX ≥ 3.4.32`** — the highest
symbol versions the release binary actually requires, measured, not estimated. That floor is a
property of the build environment rather than of the source, so the script refuses to run outside
the pinned image (`swift:6.3.3`, Ubuntu 24.04): building on a newer host would silently raise the
floor and the run would still be green. The floor is held as a single constant in the script, which
checks this file, `README.md` and `Linux/INSTALL.md` against it.

`Linux/INSTALL.md` is the document that ships **inside** the tarball; it is written for the person
who downloaded it, not for this repository.

## Targets

| Target | Kind | Contains |
|---|---|---|
| `DBusWire` | library | values, marshalling, message framing, socket + SASL EXTERNAL + `Hello` + `poll()` dispatch, object protocol |
| `TrayPresentation` | library | the **one** translation point `MonitorViewState` → (label, icon, menu), plus the layout/property mapping, the `ItemsPropertiesUpdated` diff and the checkmark transitions (`TrayUnitToggle`) of "Start at login" and "Automatic updates" and the result line of "Check for updates now" (`TrayUpdateCheck`) |
| `Autostart` | library | the rules of the systemd user service: paths from an injected environment, unit text, `is-enabled` mapping, set-up/removal decision tables, texts |
| `GnomeExtension` | library | the GNOME extension as payload (embedded files), its paths, the `gsettings` list rules (`parseStrv`/`renderStrv`, enable/disable plan) and texts (CM-43) |
| `Update` | library | the rules of the Linux auto-update (CM-29): fixed addresses, Ed25519 check of the manifest over its bytes (`UpdateSignature`, CM-36), manifest check, build comparison, glibc floor, `--version` contract, mapping of `curl`/`wget` exit codes, timer/service unit texts, texts. Depends on `Autostart` for the one `ExecStart=` quoting rule |
| `claude-monitor-tray` | executable | socket, registration, event loop, signals, exit contract, `--selftest` |
| `TrayTests` | test | the proof slot for the libraries |

The split is deliberate. Everything that can be judged without a live session lives in a library, so
that it is reachable from the test slot; the executable keeps only what needs a real bus.

## Building and running

```sh
( cd Linux && swift build )
( cd Linux && swift build -c release --static-swift-stdlib )   # the shippable binary, ~70 MB
./Linux/.build/release/claude-monitor-tray
```

The binary also carries the GNOME extension (CM-43): the 7 files of `Linux/Extension/` are embedded with SwiftPM `.embedInCode`, no files next to the binary, and the `ldd` set stays unchanged.

The process runs in the **foreground**, does not fork and does not daemonise — `--install-autostart`
wraps it in a systemd user service (see below). `SIGTERM`/`SIGINT` tear it down cleanly; the watcher notices and drops the
item from the panel. It re-registers by itself when `gnome-shell` restarts (`NameOwnerChanged`). A freshly installed GNOME extension is only loaded after a log-out and log-in.

`SIGPIPE` is ignored process-wide (`signal(SIGPIPE, SIG_IGN)`, first statement of `runTray`). The
D-Bus socket is written with `write(2)`, which has no `MSG_NOSIGNAL` flag, so without that switch a
bus teardown during a write would kill the process by signal (exit 141) instead of honouring the
exit contract below. With it, `write` returns `EPIPE`, the teardown surfaces on the next `pump()`
and the loop leaves with exit 6. The switch covers the tray process only — the `claude-monitor`
smoke tool keeps dying on `SIGPIPE` when piped, as a CLI should.

The tray process is strictly read-only, like the smoke tool: it never writes, never locks and never
calls `SnapshotStore.write` — the tray targets do not even link `SnapshotStore`, so the promise
cannot be broken by accident. That holds for `--selftest` too. The only writers are the
subcommands: the unit commands write their units (`--install-autostart`; `--install-auto-update`,
timer and service), and `--update` replaces the binary itself and locks its directory with `flock`
while doing so; `--check-update` writes only its private temporary directory. None of them touches
`usage.json`.

## Exit contract

| Exit | Meaning |
|---|---|
| 0 | ended normally, or `--selftest` passed |
| 5 | `DBUS_SESSION_BUS_ADDRESS` is not set — **there was no session** |
| 6 | connection or SASL failed, or the bus disappeared while running |
| 7 | `--selftest` only: registered, but the query sequence never arrived |
| 8 | another instance already owns `org.claudemonitor.Tray` |
| 9 | `--selftest` only: no `org.kde.StatusNotifierWatcher` on the bus |
| 10 | autostart and auto-update commands: the request could not be carried out (unknown option, foreign file or symlink at the target path, masked unit, systemd uses another unit file of the same name; auto-update: binary directory not writable). Nothing was overwritten or removed |
| 11 | autostart and auto-update commands: nothing could be **measured** — no user manager reachable, no home directory, unusable `systemctl` answer, the unit file systemd uses could not be determined |
| 12 | `--update` and `--check-update`: nothing could be **checked** — no `curl`/`wget`, network or HTTP error, timeout, no manifest. Never "up to date" |
| 13 | `--update` and `--check-update`: **refused** — signature missing or wrong, manifest invalid or another schema, below the glibc floor; `--update` also: size/sha256 mismatch, load test failed, directory not writable, another update running. The binary is unchanged |
| 14 | `--check-update` only: a newer version is available and fits this machine; nothing was downloaded |

12, 13 and 14 come only from `--update` and `--check-update`; the resident tray never ends with
them, so `RestartPreventExitStatus` of the autostart unit stays as it is.

Exit 8 is the single-instance guard. Without it, an autostart instance plus a hand start — the
normal case once autostart is set up — would put **two** entries in the panel, because the watcher
keys items by `busName@objectPath`.

## Autostart (`--install-autostart`)

Front-door subcommands, all of them evaluated **before** the bus is touched, because none of them
needs a bus: `--install-autostart`, `--uninstall-autostart`, `--autostart-status` and, since CM-29,
`--version`, `--update`, `--install-auto-update`, `--uninstall-auto-update`, `--auto-update-status`
and, since CM-36, `--check-update`
and, since CM-43, `--install-gnome-extension`, `--uninstall-gnome-extension`, `--refresh-gnome-extension`.
Each one only on its own. Any other `--` argument is refused with exit 10 instead of silently
falling through into the resident tray — a typo must not look like a successful setup.

The unit is generated at install time, not shipped:

```ini
# generated by claude-monitor-tray --install-autostart
[Unit]
Description=ClaudeMonitor tray icon
After=graphical-session.target
PartOf=graphical-session.target

[Service]
Type=simple
ExecStart=/absolute/path/to/claude-monitor-tray
Restart=on-failure
RestartSec=5
RestartPreventExitStatus=5 8 127 203

[Install]
WantedBy=graphical-session.target
```

Why it looks like that:

* **`WantedBy=graphical-session.target`, not `default.target`** — measured: only the graphical
  target actually becomes an active target group in a GNOME session.
* **`ExecStart` comes from `readlink("/proc/self/exe")`**, never from `argv[0]`. Started over `PATH`
  — the normal way in `INSTALL.md` — `argv[0]` is just `claude-monitor-tray`, and systemd would fail
  with `203/EXEC` at the next login, long after "set up" was printed. The path is checked (absolute,
  regular file, executable) before anything is written, and quoted if it contains spaces; a literal `%`
  is written as `%%` because systemd expands specifiers in command lines. Paths containing `"`, `'`, `\` or
  control characters are refused — systemd rejects them in `ExecStart=`.
* **`RestartPreventExitStatus=5 8 127 203`** — no session, another instance: conditions a
  restart cannot fix. **203** is systemd's own code for `ExecStart` failing (`203/EXEC`) — the binary
  was deleted, moved or lost its execute bit; restarting finds the same missing file, so the service
  fails once per login and stays `failed` instead of retrying every 5 s. **127** comes from the dynamic
  loader when a shared library is missing — only builds without `--static-swift-stdlib`, whose
  RUNPATH points into a removed or switched toolchain; a restart hits the same gap.
  **7 and 9 are deliberately absent** (they can only come from `--selftest`, which the
  service never runs; without a watcher the process waits instead of exiting),
  and so is **6**: a bus teardown is the one failure that does pass, and
  restarting after it is exactly right.
* **No `Environment=` line** — `systemd --user` already carries `DBUS_SESSION_BUS_ADDRESS`, `HOME`
  and `XDG_RUNTIME_DIR` (measured via `systemctl --user show-environment`). A copy here would be a
  second source of truth that goes stale.

The unit is written with `open(O_WRONLY|O_CREAT|O_NOFOLLOW|O_TRUNC)`, not `Data.write`: at a symlink
the former stops with `ELOOP`, the latter replaces the link with a regular file (measured) or writes
straight through it to, say, `/dev/null`. After `enable`, the state is **asked again** and that
answer is reported — never derived from the return code of `enable`.

Removal checks the state **before** `disable`: for a masked unit `systemctl --user disable` returns
0, says "is masked, ignoring" and leaves the `.wants` link behind. The link is therefore removed
directly, and "removed" is only printed once no link points at the deleted unit any more. A mask is
never lifted by this program — that is your systemd setting. Removal also runs the same target
check as setting up, **before** `disable` and `unlink`: a symbolic link, a unit file without the
marker or an unreadable file at the target path is left alone together with its activation (exit
10) — otherwise unticking the menu entry below would delete a hand-written unit.

Both commands also check **which unit file systemd actually uses** for the name (CM-32):
`daemon-reload` first — without it a running service still reports the path from before the
change —, then `systemctl --user show -p FragmentPath --value`. The value is read raw (only the
line end is dropped; no trimming, no case folding). An empty value means systemd knows no file of
that name. Any other file than the target path — same path or same device + inode counts as the
same file —, in whatever directory, ends setting up and removal with exit 10 before anything is
written, enabled, disabled or unlinked; `enable`/`disable`/`is-enabled` act on the name, so they
would switch that other unit. If the file cannot be determined (`daemon-reload` or `show` failing,
a value that is not absolute) the commands exit with 11 and change nothing. A masked unit is not
checked this way — its FragmentPath is the mask link itself; instead removal refuses (exit 10) when
a `.wants` link points at an existing file other than the own unit file. CM-AUF-1: when the
autostart unit reads `enabled`, `--autostart-status` and the menu also look at FragmentPath (one
`daemon-reload` plus `show`, ≈ 0.3 s per menu open, silent). If systemd loads another file, the
status names that file instead of the own path (and no started binary), and the menu entry is
unticked and greyed out with a hint line naming the file. A failed measurement falls back to the
plain reading. CM-AUF-27: the same for the update timer — `--auto-update-status` names the other
file instead of the own path, and the "Automatic updates" entry is unticked and greyed out with a
hint line naming it (precedence: masked > not measurable > other unit > failed attempt).

### Auto-update units (`--install-auto-update`, CM-29)

`--install-auto-update`, `--uninstall-auto-update` and `--auto-update-status` run through the same
`AutostartInstaller` chain as the autostart commands, parametrised by a `ManagedUnit` descriptor
(name, enableable or static, marker, rendered text, text set) — the autostart output is unchanged.
Two units are written next to the autostart unit. If the `wget` fallback is used, the tarball size
is only bounded after the download (`timeout 600`); integrity rests on the sha256 check.

```ini
# generated by claude-monitor-tray --install-auto-update
[Unit]
Description=ClaudeMonitor tray: daily update check

[Timer]
OnStartupSec=15min
OnUnitActiveSec=1d

[Install]
WantedBy=timers.target
```

```ini
# generated by claude-monitor-tray --install-auto-update
[Unit]
Description=ClaudeMonitor tray: install an available update

[Service]
Type=oneshot
ExecStart=/absolute/path/to/claude-monitor-tray --update
TimeoutStartSec=30min
```

* **Only the timer is enabled**, without `--now`: the first update run (check and install) comes
  15 min after the user manager starts, then daily. **No `Persistent=`** — it would make systemd keep a timestamp file.
* **The service is static** (no `[Install]`): `is-enabled` answers `static`, which the installer
  reads as "present, not masked" (`masked` = mask, `not-found` = absent) instead of an unexpected
  word. Both files are measured and planned (symlink, mask, foreign file, unreadable, other unit
  file of the same name) **before** either is written; if one is refused, none is written.
* **`TimeoutStartSec=30min`** — a `oneshot` has no start limit otherwise; a hanging download would
  leave the service "activating" and the timer would never fire it again. The value is above the
  sum of the single limits (manifest 120 s, tarball 600 s, load test 30 s, extension refresh 30 s).
* **Removal** disables **and stops** the timer — no update run comes in this session any more — and
  removes both files. `--auto-update-status` reports the timer's `is-enabled` and, when the last
  run of the service ended with 12 or 13 (`show -p Result,ExecMainStatus,ExecMainExitTimestamp`),
  that run with its code and time; the exit stays 0.
* Setting up refuses with 10 when the binary's directory is not writable — the service could never
  replace the binary there.

`--update` (`UpdateClient`) never uses `URLSession`: with `--static-swift-stdlib` it would pull
`libcurl`, `libssl` and more into the binary, far beyond the six sonames. It starts `curl` instead —
always with `-q` first (no `~/.curlrc`), `--proto =https --proto-redir =https`, `--max-filesize`
and `--max-time` — and **only if `curl` cannot be spawned (`ENOENT`)** `wget`, under `timeout`,
with `--no-config` and `--hsts-file` inside its private temporary directory (otherwise
`~/.wget-hsts` would stay behind) and, for the manifest, `--max-redirect=0`. A failed `curl` run
never falls back to `wget`. `curl` 63 (larger than announced) and 1 (redirect to a non-https
address) count as refused (13); everything else is "nothing checked" (12). The manifest must be at
most 65536 bytes, schema 1, and name exactly the download address the program builds itself; the
tarball's origin is then secured by the sha256 from a redirect-free https manifest. The directory
is locked with `flock` on an `O_CLOEXEC` descriptor (no lock file), the new binary is staged next
to the old one with `O_EXCL|O_NOFOLLOW`, `fchmod 0755` (the umask does not apply) and `fsync`, load
tested with `--version` and moved into place with `rename`. A restart (`systemctl --user
try-restart claude-monitor-tray.service`) only happens after the same `daemon-reload` + `show -p
FragmentPath` check as above, when systemd loads the own autostart unit, it carries the marker and
it equals the unit rendered for the replaced path; otherwise the message asks to restart the tray.

**Signature (CM-36).** `linux-latest.json` ends in a fixed 110-byte trailer
`,\n  "signature": "<88 Base64 chars>"\n}\n`, measured from the end of the file. The signed bytes are
the file without that trailer plus `"\n}\n"` — exactly the unsigned file `release-linux.sh` writes —
and only those bytes are parsed afterwards. The key is the Sparkle key of the macOS line
(`UpdateEndpoints.manifestPublicKey`, guarded against `SPARKLE_PUBLIC_KEY` in `scripts/release.sh`).
Missing or wrong ⇒ 13, before any field is read; there is no fallback to the sha256 alone. Key and
trailer are frozen in every installed client. Tests get their own key pair and binary path through
`UpdateClient.init(trustedKey:executable:)`; the program never passes either.

**Daily look-up (CM-36).** `--check-update` fetches and checks the manifest only — no write access,
no lock, never the tarball — and exits 0 (up to date), 14 (newer, nothing downloaded), 12 or 13. The
resident tray starts it itself as a child through the same starter as "Check for updates now"
(`TrayProcess.pollAutomaticCheck(now:)`): 15 min after start, then every 24 h from the start of the
previous look-up, one retry 15 min after an exit 12, never in `--selftest`, never while another
child runs. `CLAUDE_MONITOR_NO_UPDATE_CHECK=1` in the tray's environment switches it off. It runs
independently of the auto-update timer. On exit 14 the tray checks `access(dir, W_OK)` on the
binary's directory and promises installation only if it is writable. Exit 12 and "could not run"
leave the menu as it was; the tray logs `update=autocheck starting|started pid=|exit= outcome=`,
the child's own message goes to the same journal. No timestamp is stored.

`--version` prints `claude-monitor-tray <version> (build <n>)` on **stdout** and exits 0. That line
and its channel are a frozen contract between versions: every installed client compares it
character for character before replacing itself; `scripts/release-linux.sh` checks it on the built
and on the unpacked binary.

### Menu entry "Start at login" (CM-30)

The tray menu carries a checkable entry right after the content and before "Checked … ago" — the
macOS order. It calls the same `AutostartInstaller` logic as the front door, synchronously from the
one event loop (`daemon-reload` measured at ≈ 0.3 s — setting up and removal run it twice since
CM-32, still far below the 10 s deadline of the shell); the
installer's messages go through a `TrayLog` whose redaction prefix is `$HOME`, like the front door.

* **Properties:** `toggle-type` = `"checkmark"` (`s`), `toggle-state` = `1`/`0` as **`int32`**, not
  `bool` — `ubuntu-appindicators` drops a mistyped value with "type mismatch" and shows no checkmark
  (`dbusMenu.js:52-55,82-83`). Both are always present, as `visible` is.
* **State:** the checkmark mirrors `systemctl --user is-enabled` (`enabled` → ticked, `disabled`/
  `not-found` → unticked). `masked` greys the entry out with the `unmask` command below it; an
  answer that is no measurement (no user manager, `systemctl` not runnable, unexpected word) greys
  it out as unticked with "Autostart state unknown" — never as a switchable "off". CM-34: When the
  menu opens, the unit file at the target path is also compared with the running binary (the file
  only, no `systemctl`). If it points at another or a missing binary, one hint line appears and the
  checkmark stays; precedence: masked > not measurable > other unit (CM-AUF-1) > failed attempt > binary. `--autostart-status`
  names the started path when enabled.
* **When it is asked:** once at start, after **every** attempt, and whenever the shell sends
  `opened` for the root (id 0) — so a change made in a terminal shows up on the next open. The
  30 s store tick does not ask. Side effect of the refresh on open, intended: all time-dependent
  lines ("Checked … ago", countdowns) are recomputed as well, so opening usually sends one
  `ItemsPropertiesUpdated`.
* **Click:** the direction is the reverse of the checkmark **shown at the click**. An attempt counts
  as failed when the installer does not return 0 **or** the state asked afterwards is not the target
  (`enabled` resp. `disabled`); then a line names the front-door command that prints the details.
  After a masked outcome only the mask line shows. The failure line survives opening the menu — the
  click closes it (gnome-shell `popupMenu.js:746-750,785-787`), so clearing on open would hide it —
  and goes away with the next attempt or a different state. A second click that arrived while an
  attempt was blocking the loop saw the old state; it is picked up right after the attempt and
  discarded instead of reversing it.

Exit 9 is only an abort in `--selftest`. In normal operation a missing watcher is not a reason to
stop: the process says so once and registers as soon as the watcher appears.

## `--selftest` runs on the host, never in the container

⚠️ **The container (`swift:6.3.3`) has no session bus.** `--selftest` there yields exit 5, and
**exit 5 is "did not run", never a pass.** The self-test is only meaningful on a host with a live
session, that is where `busctl --user list` shows `org.kde.StatusNotifierWatcher`:

```sh
busctl --user list | grep StatusNotifierWatcher     # precondition
./Linux/.build/release/claude-monitor-tray --selftest ; echo "selftest exit=$?"
```

It passes when the shell asks for the item's properties **and** fetches the menu layout. Both are
required: an item whose menu is never queried is never visible either, which is the whole reason the
menu is mandatory rather than optional.

Useful counter-checks while an instance is running:

```sh
busctl --user get-property org.claudemonitor.Tray /StatusNotifierItem \
  org.kde.StatusNotifierItem XAyatanaLabel Status IconPixmap
busctl --user get-property org.claudemonitor.Tray /StatusNotifierItem \
  org.kde.StatusNotifierItem AnythingUnknown          # must NOT be an Unknown* error
busctl --user call org.claudemonitor.Tray /StatusNotifierItem/Menu \
  com.canonical.dbusmenu GetLayout iias 0 -- -1 0
```

The second one matters more than it looks: the `ubuntu-appindicators` extension **destroys** an item
that answers its 10-second liveness question with `org.freedesktop.DBus.Error.Unknown*` — even while
`Status` is `Active`. The dispatcher therefore answers every property, unknown ones with a
type-appropriate empty value. It cannot do otherwise: the result type of an object handler has no
error case at all.

What the panel shows is the one thing no machine check here covers. That `XAyatanaLabel` really
appears as text in the panel, and changes within 30 s of a change in `usage.json`, is a **manual**
acceptance point and is recorded as one.

Manual acceptance hint for the click (CM-41): a left click opens the menu immediately, because
`Activate` is no longer in the introspection data. A double click opens and closes it again; that
is expected, not a defect.

## The popover interface (CM-41)

A third object, `/Popover` (`org.claudemonitor.Tray.Popover1`), hands the popover state to the
GNOME extension: `GetState` returns one JSON string (protocol 1, every key always present, a missing
value is `null`), `StateChanged(s)` carries the same string when it changed, `Invoke(key)` presses
a menu entry through the same pending list as a menu click (returns `false` for an unknown or
disabled key), `Opened` equals opening the menu. While `org.claudemonitor.Popover` has an owner the
item reports `Status = Passive` (never under `--selftest`). The duties of the extension are in the
doc comment of `TrayPopoverInterface`.

```sh
busctl --user call org.claudemonitor.Tray /Popover org.claudemonitor.Tray.Popover1 GetState
```

Protocol 1 grew four keys in CM-42, all additive and always present: `contentText` (`"Loading…"` /
`"No accounts in claude-swap"` for `loading`/`empty` — `"All accounts are disabled in claude-swap"`
for `empty` when every account is disabled — else `null`), `issue.isSevere`, `panel.title`
and `panel.<mode>.label`. The extension invents no text of its own.

## The GNOME extension (CM-42)

`Linux/Extension/` holds the GNOME 50 extension `claudemonitor@markusfricke.at`. It draws the panel
display and the popover after the macOS model from the state the tray hands over, and calculates
nothing itself. It claims `org.claudemonitor.Popover` only once the popover stands in the panel; from
then on the tray hides its own icon. With the extension off, broken or the tray too old (no
`/Popover`, unknown protocol) the name is free and the tray icon and menu are back.

**Customers** get the extension from the binary (CM-43): `claude-monitor-tray --install-gnome-extension`
writes the embedded files to `~/.local/share/gnome-shell/extensions/<uuid>`, compiles the schema with
`glib-compile-schemas` and switches the extension on in `enabled-extensions` (read back after the
`set`). `--uninstall-gnome-extension` switches it off and removes it; `--refresh-gnome-extension`
brings an installed one up to the binary and is what `--update` runs after the `rename`, before
`try-restart`. A symbolic link at the target (a developer link onto `Linux/Extension`), at
`<target>/schemas` or foreign files there make all three commands stop with exit 10 and change
nothing; a second command at the same time stops with 10 as well.

**What takes effect when (FE-9).** On an update of a running session the stylesheets and
`schemas/gschemas.compiled` are read again at the next unlock or colour-scheme change, while
`extension.js` and `popoverState.js` only change at the next log-in. Developer rule: between two
versions, schema keys and CSS classes are only **added**, never renamed or removed.

**Developers** can still pack from the source tree (the schema is compiled by `install`; a plain copy
without `glib-compile-schemas` leaves the extension in `ERROR` and the tray icon stays visible):

```sh
gnome-extensions pack Linux/Extension --force \
    --extra-source=popoverState.js \
    --extra-source=stylesheet-dark.css --extra-source=stylesheet-light.css \
    --schema=schemas/org.gnome.shell.extensions.claudemonitor.gschema.xml -o /tmp/cm-ext
unzip -l /tmp/cm-ext/claudemonitor@markusfricke.at.shell-extension.zip   # 8 entries incl. both stylesheets
gnome-extensions install --force /tmp/cm-ext/claudemonitor@markusfricke.at.shell-extension.zip
gnome-extensions enable claudemonitor@markusfricke.at
```

On Wayland the running shell only finds a newly installed extension after a log-out and log-in; then
run the `enable` line again if the extension is not listed as enabled. Off again:
`gnome-extensions disable claudemonitor@markusfricke.at`.

The mode shown in the panel (`Active account` or `Overview`) is switched in the popover and kept in
GSettings (`org.gnome.shell.extensions.claudemonitor panel-mode`). The extension logs only scalar
lines (`[ClaudeMonitor] popover=shown …`, `popover=hidden reason=<trayAbsent|call|parse|protocol|shape|render|disabled>`,
`name=owned|released|lost`). The check on the host (not in the container):
`bash scripts/gnome-extension-smoke.sh`. It runs the smoke test twice: once with the zip packed from
the source tree, once through `claude-monitor-tray --install-gnome-extension`, so the folder the
installer lays out loads in a real shell. That second run needs the static release binary
(`build/linux/scratch/x86_64-unknown-linux-gnu/release/claude-monitor-tray`, or `CM_TRAY_BIN`); it
fails when the binary's payload differs from `Linux/Extension/`.

## What the tray process never prints

The same print contract as the smoke tool, with one addition and one tightening.

The addition: on macOS `os_log` redacts dynamic strings by itself, and `UsageMonitor` relies on
that. A hand-written logger does not, so `TrayLog` does it — every line is assembled from named
scalars and passes through a single `redact(_:)`. No reflection of a model, display or menu type, and
no wire dump of D-Bus messages: a message body can carry every name in the store.

The tightening: the `reason` of the `unreadable` case is **not** printed at all. The smoke tool still
prints it, knowingly, because it is a one-shot developer aid. This process is resident and its lines
stay in the journal.

The target is **stderr only** — no log file of its own. Under `CM-21` the journal handles capture and
rotation; a second pile next to it is one nobody clears out. Repeated lines are debounced, the same
way `UsageMonitor.logIfChanged` does it.

The **surface** is the opposite case and deliberately so: the menu shows `displayName`, because
without it the accounts cannot be told apart. Redaction applies to the log, not to the menu.

## Colours

The three levels use Linux-specific sRGB values: green (52, 199, 89), yellow (255, 149, 0), red
(255, 59, 48). The yellow one has a twin on macOS — `StatusAppearance.swift:19-25` maps the same
level to `systemOrange`, for the same reason: yellow on a light background is effectively invisible.
The level keeps the name `yellow` on both sides; the name belongs to the model, the colour to the
presentation.

Two further icons exist beside the three levels: a neutral dot for an account without a verdict, and
an open ring for "no usable data". Neither may ever be sent empty — an empty pixmap makes the
extension raise `Empty Icon found` and the panel falls back to `image-loading-symbolic`, the error
placeholder.

## Test baseline

The Linux baseline is **three** numbers now:

```sh
( cd Core && swift test )     # 148 tests
( cd Shared && swift test )   # 112 tests
( cd Linux && swift test )    # 40 tests — TrayTests, the CM-20/CM-26/CM-27 slot
```

`scripts/release-linux.sh` runs all three and treats these numbers as a **lower bound**: a green run
with fewer tests than last time is a finding, not a pass.

The third suite was built from the real diff after the verify gate, not by the implementer
(Auflage 17, CM-20 Phase 4): `TrayPresentationContractTests.swift` (panel label, menu identifier
stability, icon-never-empty, property dispatcher) and `DBusWireCodecTests.swift` (wire round-trip
and 8-byte alignment).
