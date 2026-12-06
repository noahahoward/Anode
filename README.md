# Anode

A macOS system monitor: processes, CPU, memory, GPU, disk, network, temperatures
and fan control, in one window with a menu bar you can bind any of it to.

## INSTALLATION

**Run this script to install.** Paste it into Terminal and press Return:

```sh
curl -fsSL https://raw.githubusercontent.com/noahahoward/Anode/main/install.sh | bash
```

That is the whole installation. It clones the source to a hidden folder,
`~/.anode/source`, builds it, installs `~/Applications/Anode.app`, and opens it.
It takes a few minutes the first time, needs no password, and nothing runs as
root. If the build fails it prints the compiler errors and removes everything
it had made, leaving only the log, `~/Library/Logs/Anode-install.log`.

**Requirements:** an Apple Silicon Mac on macOS 13+, and Apple's command line
tools. If you do not have those, run `xcode-select --install` first.

To update later: **Settings → General → Update and Rebuild**, or `~/.anode/source/update.sh`.
To remove it: **Settings → General → Uninstall Anode…**, or `~/.anode/source/uninstall.sh`.
(An install made by an earlier version of the script is in `~/Developer/Anode`, and keeps working there.)

<details>
<summary><b>Why there is no download button</b></summary>

Anode is ad-hoc signed and not notarised, because notarising requires a paid
Apple Developer ID and this is a hobby project. Measured on the shipped bundle:

```
codesign -dvv   →  Signature=adhoc, TeamIdentifier=not set
spctl --assess  →  rejected
```

A `.app` that arrives through a browser is quarantined, and that rejection then
stops it opening. The usual workaround is `xattr -dr com.apple.quarantine`, and
for this app that is a bad trade: it is deliberately **unsandboxed** and
enumerates every process on the machine, which is precisely the case Gatekeeper
exists for. Teaching a stranger to switch it off is not worth saving them a
paste.

Nothing the install script fetches passes through a browser, so nothing is
quarantined and there is no check to disable — the app is compiled on your
machine from source you can read. [install.sh](install.sh) is 70 lines and
mostly comments.

</details>

<details>
<summary><b>Keeping macOS permissions across rebuilds (optional)</b></summary>

Because the signature is ad-hoc it is only a hash of the code, so every rebuild
looks like a new program and macOS forgets what it was allowed to do. Features
that need a permission (the menu bar backdrop reading other windows needs Screen
Recording) then fall back until you approve them again. Running
`./make-signing-identity.sh` once makes a certificate for this Mac, kept in its own
keychain (your login keychain is untouched), and `build-app.sh` signs with it from
then on, so an approval survives rebuilds. It is optional: without it, builds are
ad-hoc exactly as before, and release bundles are always ad-hoc.
`./make-signing-identity.sh --remove` undoes it.

The trade-off: an ad-hoc approval is pinned to one exact build, so nothing else can
borrow it, whereas this identity can be used by any program running as you to pass
itself off as Anode and inherit what Anode was allowed (Screen Recording, for
instance). Its keychain password is public, so only other users and sandboxed apps
are kept out, not code already running as you. Skip it if that matters more to you
than re-approving after each rebuild.

</details>

---

Its reason for existing is the battery tab, which reports per-app cost in **real,
absolute units** — not Activity Monitor's unitless, relative "Energy Impact"
score. Everything below argues that case, because it is the part that was hard
and the part nothing else does.

## Why

Activity Monitor's Energy Impact is a heuristic weighted sum, not a measurement. Its
coefficients are visible in `/usr/share/pmenergy/`:

```
kcpu_time = 1     kgpu_time = 4.4     kcpu_wakeups = 0.0002
```

A GPU-second is *defined* as 4.4× a CPU-second. The number has no unit, cannot be
compared across machines, and Apple's own developer support declines to give it one.
It is also relative: quit a heavy app and every other app's number changes, though
nothing about their behaviour did.

Anode measures joules instead.

## How

| Source | Provides | Privilege |
|---|---|---|
| `proc_pid_rusage` V6 → `ri_energy_nj` | Per-process energy in **nanojoules**, from the kernel | none (same-uid only, ~63% of pids) |
| SMC `PSTR` | Whole-system watts, updates on every read | none |
| `AppleSmartBattery.PowerTelemetryData` | Authoritative 60 s mean, used to correct PSTR's gain | none |
| IOReport `Energy Model` | Per-rail energy (on this M5, GPU only) | none |
| `systemstats` `CoalitionUsage` | Root-owned processes, per-app GPU, history | none |
| NVMe SMART log page 0x02 | SSD wear, lifetime bytes, error counters | none (the *namespace* node vends it, not the controller) |

Units displayed: **%/hour**, **10 hr power** (% of battery over a trailing on-battery
window), and **minutes of runtime cost**. Watts are measured internally and never shown.

## The invariant

```
Σ app energy + display + radios + storage + kernel + residual  ≡  measured total
```

Rows sum to a **measured** total and the residual is **printed, never redistributed**.
Showing that honestly is the point.

The unidentified remainder started at 85–95% and is now, measured across 494
windows on the development machine, **1.94 W median (2.7 %/hr)** — about a third
of an idle machine. Naming display, memory, storage, USB and the root-owned
processes is what moved it.

**It is a floor, not a share, and that is the thing worth understanding.** Under
an all-core load the whole-system total rose 10.7 W while the remainder rose
0.4 W; at the busiest moments it reaches zero. So it is roughly constant power —
~38% of an idle machine and ~0% of a busy one — and it looks dominant at idle
precisely because everything else has been driven down around it.

What is left has been attacked and holds: the display rail is complete to 3%
(of 39 rails, only `PDBR` tracks brightness); the remainder *falls* as CPU rises
(r = −0.33), so it is not unmeasured CPU; ~0.3 W is converter loss, which is
inside the measured total but in no load-side rail and therefore irreducible by
construction. Two independent estimates of the floor agree: 2.34 W by regression
across load, 2.25 W from the brightness-sweep intercept.


## For scripts and Claude

Anode answers programs on the same Mac: its readings (battery and time left, charger watts, CPU, GPU, memory, which apps use the
most power) and a short list of changes (charge limit, Charge to Full, Ready By, Keep Awake), through a private socket, an
`anode` command and a Claude (MCP) server, and, if you turn it on, a web address on 127.0.0.1. See [docs/API.md](docs/API.md).

## Build

```
./build-app.sh          # builds and installs to ~/Applications
```

CLI, for diagnostics:

```
swift build
./.build/debug/anode -w 5 -n 15     # one-shot report
./.build/debug/anode --watch -w 2   # live
./.build/debug/anode --smc          # SMC power sensor discovery
./.build/debug/anode --ssd          # NVMe SSD health, and what writes to it
```

### How many people install it

Nothing is sent from anyone's Mac. The install clones this repository, and GitHub counts clones for the
owner, but only for the last 14 days. `./clone-stats.sh` (needs `gh`, signed in as someone who can push here)
saves them into [docs/clone-counts.csv](docs/clone-counts.csv); run it at least every two weeks and commit the
file. A clone is not a person: bots, the owner's own checkouts and re-installs are in it.

### Tests

They run on your own Mac; there is no CI service, because the app is AppKit, IOKit and private
frameworks and builds nowhere else.

```
./test.sh                  # build every product, then the whole test suite (about 2 minutes)
./test.sh --quick          # the test suite only (about 1 minute)
./test.sh --full           # also a REAL install and uninstall into a throwaway home
./test.sh --install-hook   # optional: run --quick before every `git push` (`git push --no-verify` skips it once)
```

The suite includes tests of `install.sh` and `uninstall.sh` (`Tests/installer-tests.sh`): an install lands
where it says, a failed one takes away everything it made and nothing it did not, and an uninstall leaves
nothing of Anode. They run in a temporary home and cannot touch your own install or keychain.

Handing it to someone else to test: see [TESTING.md](TESTING.md). Short version —
send the repo, not a `.app`, and expect a larger unattributed share on hardware
this was not calibrated on.

## Requirements

macOS 13+ (Apple Silicon), Xcode 26. The app is **not sandboxed** — App Sandbox denies
`process-info-listpids`, which is required to enumerate processes. It therefore cannot
ship on the Mac App Store.

## Attribution

Battery IORegistry key semantics and SMC decoding informed by
[exelban/stats](https://github.com/exelban/stats) (MIT, © 2019 Serhiy Mytrovtsiy).
No code was copied from it — the debt is to its sensor tables, which are one of
the three kinds of evidence `SensorNaming.swift` accepts for a sensor's name.

## Licence

[GNU General Public License v3.0 or later](LICENSE). Copyright 2026 noahahoward.

You can use it, read it, change it, share it and charge for it. What you cannot
do is take it closed: anything you distribute that is built on Anode has to come
with its source under the same licence.

That is the whole reason for the choice. No open-source licence forbids selling —
the Open Source Definition requires that it not be forbidden, and MIT even says
"and/or sell" in its text. What copyleft prevents is someone building a
proprietary product on this work and giving nothing back, which is a different
worry and the one worth acting on.

If you are behind a corporate licence review and GPL is blocked there, open an
issue — a project this small can be pragmatic about it.
