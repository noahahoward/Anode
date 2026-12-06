# Local API: let scripts, developer tools and Claude read Anode and change a few things

Approved by the owner on 2026-12-05 ("b": Always Stay Awake is left out of the API; the rest as written).

## Intent
The owner wants Anode to expose APIs locally on the Mac so developers and Claude can use them: settings, stats (GPU, CPU,
RAM, charger watts and so on), battery stats (time remaining, time to empty), the charge limit, and other things useful
for a developer or Claude to see or change.

## Goals
- A program on this Mac can read what Anode knows, and the numbers match what Anode itself shows.
- A program can change a short list of things (below), only after the person turns that on.
- Claude can use it as built-in tools; a script can use one command and parse JSON; a developer can use a web address.

## Non-goals
- No access from other machines.
- No changes beyond the short list: no Hard Drain, fan control, Ultra Low Power Mode, turning features on or off,
  installing or removing the helper or Anode, updating, or changing the API's own switches.
- Never exposed, read or write: clipboard history contents, window titles, file contents.
- No history or time series, and no push/subscribe events, in the first version.

## Anti-goals (a failure even if it works)
- A web page in a browser can read or change anything.
- Any call runs sudo, shows a password prompt or puts up a permission box.
- Anode costs measurably more battery while nobody is asking.
- The API reports a number that disagrees with Anode's own for the same thing, or reports 0 for "not measured".
- An update changes any existing setting.

## Constraints
- Swift, SwiftPM, macOS 13+, ad-hoc signed, no new package dependencies.
- No sudo in the base app. Charge limits other than 80/85/90/95/100, drains and Ready By need the Anode helper, which
  the API never installs: without it the call is refused with the reason and nothing changes.
- The running app answers. Time to empty depends on history and smoothing it holds, and a setting written from outside
  the process does not notify the app (`Settings.init`).
- Tests and the `./test.sh --full` sandbox copy (`AppSandbox`) never touch the person's settings, socket, key file,
  port or `~/.local/bin`. The sandbox copy runs beside the person's own Anode and shares its Application Support folder,
  so it starts no socket and no web address, and its section does not add or remove the command. Tests use temporary
  folders.

## Approaches considered
- **A. A private socket in the running app, with an `anode` command and a Claude connector (MCP) on it.** No network
  port, so websites cannot reach it. Not reachable by URL.
- **B. A web address on 127.0.0.1.** Familiar and usable from any language, but browsers can try to reach it, so it needs
  a key and extra checks, and Claude would still need a key or a connector.
- **C. Both: A, plus B behind its own switch, off by default.** Most flexible; two ways in to secure and test.

The owner picked **C**. (A was recommended, as the least exposure.) A command that reads the hardware without the app was
ruled out: its time to empty could disagree with the menu bar, and it could not reliably change anything.

## Decided with the owner
- Approach C.
- Changes are limited to a short list (charge limit, Charge to Full, Ready By, Keep Awake and similar), behind a switch
  that is off by default. Reading works without it.
- The web address has its own switch, off by default.

## Design (my calls unless listed above)

### One interface, two ways in
Both ways in speak the same HTTP/1.1 + JSON and go through one request router, so there is one thing to test.
- **Socket:** `~/Library/Application Support/Anode/api.sock`, mode 0600, and the peer's user id must be Anode's
  (`getpeereid`, as `FanLink` does). On whenever Anode runs. `curl --unix-socket` works against it. A stale socket left by
  a crash is replaced; a live one (another copy of Anode) is not taken over. If the path is too long for a socket
  address, the section says the API cannot start.
- **Web address:** `http://127.0.0.1:48620`, loopback only, off by default. Every request needs
  `Authorization: Bearer <key>`. A request with an `Origin` header, or a `Host` other than `127.0.0.1:48620` or
  `localhost:48620`, is refused; no CORS headers are ever sent. The key is 32 random bytes in
  `~/Library/Application Support/Anode/api-key` (0600), made when the switch is first turned on; "New Key" replaces it.
  If the port is taken (another account's Anode, another program), the section says so; no other port is picked.
- Requests have a size limit and a time limit, and socket work never runs on the main thread.

**What the protection covers.** It keeps out websites and other accounts. It does not keep out a hostile program already
running as the same user: that program could edit Anode's settings file, including the switches. The "allow changes"
switch is there so nothing changes by accident or without the person having chosen it.

### Reading
| Path | What it gives |
|---|---|
| `GET /v1` | API version, Anode version, the paths, whether changes are allowed |
| `GET /v1/status` | a summary: battery, charger, CPU, memory, GPU, temperatures, charge control, Keep Awake |
| `GET /v1/battery` | percent, state, minutes to empty (the figure Anode shows), minutes to the charge target and the target, macOS's own estimate, drain in %/hr (shown and recent), watts, health, cycles, temperature |
| `GET /v1/charger` | connected, rated watts, watts coming in, watts the Mac is using, whether the charger cannot keep up |
| `GET /v1/system` | CPU, memory and swap, GPU, network, disk, temperatures, fan speeds, SSD health |
| `GET /v1/apps?limit=N` | the apps using the most power, with %/hr and watts (default 10; see Apps below) |
| `GET /v1/metrics` | every metric in `MetricRegistry` by its existing ID: value, text, unit, estimate flag (see Metrics below) |
| `GET /v1/charge` | Charge Control on or off, the limit as set, the limit in force and why they differ, what it is doing, drain / full charge / Ready By state, whether the helper is there |
| `GET /v1/keep-awake` | mode, time left |
| `GET /v1/settings` | Anode's settings and their current values (read only) |

Rules: field names carry their unit (`minutesToEmpty`, `inputWatts`, `celsius`); an estimate is marked as one; a value
that cannot be measured is `null` with a short reason where there is one, never 0; every reply says when its readings were
taken. Within `/v1`, fields are added and never renamed or repurposed. Watts are included because the owner asked for
charger watts, read from the battery and power readings; the metric registry itself is not changed.

**Apps.** The same rows and figures as the main window's process list, including system processes whatever the "show
daemons" setting says, with no display floor. Figures that are modelled (system processes, each app's share of the GPU)
are separate fields marked as modelled, with their age, and never folded into the measured one. The system rollup behind
them is expensive: it runs only because an apps request asked, no more often than the app runs it with its window open.
This is not the Battery menu's "significant energy" list, which filters and caps.

**Metrics.** Registry values are translated, not passed through. Status readings ("Charging", "Holding", "Full", "On AC")
and the idle-on-charger drain carry 0 inside the app, and time left on the charger is not a number: all of these become
`value: null` with the words kept in `text`. On the charger two battery metrics' text is already a pair of watts
("23/18W"); it is passed on as it is.

### Fresh readings without a running cost
- The listeners sleep until a request arrives. No new timers.
- Anode samples little while its window is closed. A request for something not sampled recently gets a fresh sample
  through the app's own sampling queue (never a second sampler), waiting for the second reading that rates such as CPU,
  network and per-app power need. The first reply may take a couple of seconds.
- Callers that ask together share one sample, and forced samples are no closer together than 2 s. Nothing keeps sampling
  after the reply.
- In Ultra Low Power Mode nothing is forced: the last readings are returned with their age.

### Changing (the short list)
All refused with `403` and how to turn it on unless "Let other programs change charge and Keep Awake settings" is ticked.

| Call | Does | Refused when |
|---|---|---|
| `PUT /v1/charge/limit {"percent":80}` | sets the limit in force, the way Anode's own menu does (`setScheduledLimit`, so a day's own limit in the week is respected) | Charge Control is off; out of range; needs the helper and it is not there |
| `POST /v1/charge/full {"on":true}` | Charge to Full on or off | Charge Control is off; no charger |
| `POST /v1/charge/soft-drain {"on":true}` | Soft Drain to Limit on or off | Charge Control is off; no helper |
| `PUT /v1/charge/ready-by {"on":true,"time":"07:00"}` | Ready By on or off, and its time | Charge Control is off; no helper that can do it; the weekly schedule is on (change it in Anode) |
| `PUT /v1/keep-awake {"mode":"never-sleep","minutes":60}` | `off` or `never-sleep`; minutes 15, 60, 240 or none | Keep Awake is not enabled in Anode; `always-awake` is asked for (not offered); an Always Stay Awake session is running, which the API neither ends nor changes |

- Asking for the state something is already in changes nothing (the controller's presses are toggles; the API is not).
- A refusal gives a short code and a plain sentence, and changes nothing. A reply to an accepted change gives the state
  afterwards, including anything Anode is still waiting on or has been refused by macOS or the helper.
- With the weekly schedule on, Ready By working towards another day can make the limit in force differ from the one the
  menu sets. The limit call does exactly what the menu does, and its reply gives both with the reason. "Already in that
  state" is judged on the limit as set.
- A Keep Awake call does not change the mode or duration Anode remembers for its own button. This includes after a
  relaunch: today `KeepAwakeController.resume` writes the resumed session's mode to the remembered one, so a saved
  session has to record that a program started it.
- Every change and refusal is written to `api.log` beside Anode's other logs, with the calling program's name where
  macOS gives it (socket only).

### The `anode` command
- A new small client program, in the app as `Anode.app/Contents/MacOS/anode`. The existing `anode` diagnostics tool,
  which holds hardware experiments, is not shipped.
- `anode status | battery | charger | system | apps | metrics | charge | keep-awake | settings` print JSON.
- `anode set charge-limit 80`, `anode set charge-full on|off`, `anode set soft-drain on|off`,
  `anode set ready-by 07:00|off`, `anode set keep-awake off|never-sleep [--minutes 60]`.
- It talks to the socket only. If Anode is not running it says so and exits non-zero; it does not start Anode. A refusal
  exits non-zero and prints the reason.

### Claude
- `anode mcp` is an MCP server on standard input/output with one tool per read path and per change, forwarding to the
  socket. Refusals come back as tool errors with the same sentence.
- Anode does not edit Claude's configuration. The section shows the line to copy, for example
  `claude mcp add anode -- "<path to anode>" mcp`.

### In Anode
A new Beta Features section, "Programs & Claude":
- a sentence saying that programs on this account can read Anode's readings and settings whenever Anode is running;
- "Let other programs change charge and Keep Awake settings" (off);
- "Web address for developers" (off), with the address, "Copy Key" and "New Key";
- "Add the anode Command", which links `~/.local/bin/anode` (never a place that needs sudo), says if that folder is not
  on the PATH, and removes it again;
- the Claude line, with a copy button.

### Housekeeping
- The socket, key and log are in Anode's Application Support folder, which uninstalling already removes. New for both
  `uninstall.sh` and `Uninstall.swift`: remove the `~/.local/bin/anode` link, only if it points into the bundle being
  uninstalled.
- A short `docs/API.md` lists the paths with an example of each; the README links to it.
- Release is a new feature (middle version number), with the usual changelog and note, when the owner says push.

## Decided: Always Stay Awake is not in the API
Starting or ending it runs `sudo -n pmset` through the rule the person installed. The owner chose to leave it out, so
no API call runs sudo and the anti-goal stands as written. `GET /v1/keep-awake` still reports it when the person has
it on. Reading is all the API does with it, so no code path from the API reaches `KeepAwakeAuthorisation` or
`PmsetClosedLidSleep`.

## Left to the builder
File layout and types; how the server is written (the codebase already uses plain unix sockets); exact JSON shapes within
the rules above; how an on-demand sample is requested from the sampling code; exact wording in the app.
