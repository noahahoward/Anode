# Anode's local API

Programs on this Mac, and Claude, can ask a running Anode for its readings and change a short list of things. Settings →
Beta Features → **Programs & Claude** has the switches.

- **Reading** needs nothing but Anode running. It is open to programs run by the same user, through a private socket.
- **Changing** needs "Let other programs change charge and Keep Awake settings" ticked (off until you do).
- **The web address** (`http://127.0.0.1:48620`) is off until you tick "Web address for developers". Every request needs its key.

Nothing here runs sudo, asks for a password or leaves the Mac. The figures in the examples below are illustrative.

## What it protects against, and what it does not

The socket is `~/Library/Application Support/Anode/api.sock`, mode 0600, and a connection from another user is closed unanswered.
The web address accepts only `127.0.0.1:48620` or `localhost:48620` as its Host, refuses any request carrying an `Origin` header
(which every cross-site request from a browser has), sends no CORS headers, and wants `Authorization: Bearer <key>` (the key is in
`api-key`, in the same folder, mode 0600; Copy Key puts it on the clipboard marked as a secret, and New Key replaces it).

That keeps out web pages and other accounts. It does **not** keep out a hostile program already running as you: that program can
edit Anode's settings file, the switches included. The switch for changes is there so nothing changes by accident.

## Using it

```sh
curl --unix-socket "$HOME/Library/Application Support/Anode/api.sock" http://anode/v1/battery
anode battery
anode set charge-limit 80
curl -H "Authorization: Bearer $(cat "$HOME/Library/Application Support/Anode/api-key")" http://127.0.0.1:48620/v1/battery
claude mcp add anode -- "$HOME/Applications/Anode.app/Contents/MacOS/anode" mcp     # Claude Code
```

The `anode` command is inside the app; "Add the anode Command" links it as `~/.local/bin/anode`. `anode --help` lists everything.
Exit status: 0 done, 1 refused or failed (the reason is printed), 2 not understood, 3 Anode is not running.

## Reading

Every reading says how old it is (`ageSeconds`). Anode samples little while its window is closed, so a reading older than 10 s is
taken fresh first (at most one sample every 2 s however many ask), and in Ultra Low Power Mode nothing is forced: the last readings
come back with their age. A reading that is unknown is `null`, never 0. Estimates are named in `estimated`.

| Path | Gives |
|---|---|
| `GET /v1` | the API and Anode versions, whether changes are allowed, every path |
| `GET /v1/status` | a summary of battery, charger, system, charge and Keep Awake |
| `GET /v1/battery` | `percent`, `state`, `minutesToEmpty` (the figure Anode shows), `minutesToTarget` + `targetPercent`, `macOSMinutesRemaining`, `drainPercentPerHour`, `systemWatts`, `healthPercent`, `celsius`, … |
| `GET /v1/charger` | `connected`, `ratedWatts`, `inputWatts`, `usedWatts`, `cannotKeepUp` |
| `GET /v1/system` | `cpu`, `memory` (with swap), `gpu`, `network`, `disk`, `temperatures`, `fans`, `ssd` (what the drive reports) |
| `GET /v1/apps?limit=N` | apps by power in %/hr and watts (default 10). Estimated rows (system processes, GPU share) are in `modelled`, never added into the measured ones |
| `GET /v1/metrics` | every metric by id: `value` (`null` for words such as "Holding"), `text`, `unit`, `isEstimate` |
| `GET /v1/charge` | `limitAsSet`, `limitInForce` and `reason` (they differ while Ready By or heat holds the charge lower), Charge to Full, Soft Drain, Ready By, `helperAvailable` |
| `GET /v1/keep-awake` | `mode`, `endsAt`, `startedByProgram` |
| `GET /v1/settings` | the settings you have changed from their defaults |

```json
{ "available": true, "percent": 61.2, "state": "discharging", "minutesToEmpty": 412.0, "minutesToTarget": null,
  "macOSMinutesRemaining": null, "drainPercentPerHour": 14.6, "systemWatts": 8.1, "ageSeconds": 2.4,
  "estimated": ["minutesToEmpty", "minutesToTarget"] }
```

## Changing

All need the switch, or they answer `403 changes_off`. A call asking for the state something is already in changes nothing. A
refusal is `409` with `{"error":{"code":…,"message":…}}` and changes nothing.

| Call | Body | Refused with |
|---|---|---|
| `PUT /v1/charge/limit` | `{"percent":80}` (20–100) | `charge_off`; `needs_helper` for any limit but 80, 85, 90, 95, 100 without the Anode helper |
| `POST /v1/charge/full` | `{"on":true}` | `charge_off`; `no_charger` |
| `POST /v1/charge/soft-drain` | `{"on":true}` | `charge_off`; `needs_helper` |
| `PUT /v1/charge/ready-by` | `{"on":true,"time":"07:00"}` (`time` optional) | `charge_off`; `needs_helper`; `week_on` (the weekly schedule has a Ready By per day) |
| `PUT /v1/keep-awake` | `{"mode":"never-sleep","minutes":60}` or `{"mode":"off"}` (15, 60 or 240, or left out) | `keep_awake_off`; `always_awake_running`; `keep_awake_failed` |

`PUT /v1/charge/limit` does what the Battery menu does: with the weekly schedule on it changes that day's own limit, and the reply
gives the limit as set and the one in force. A Keep Awake started this way never changes the mode or time the menu bar icon
remembers.

**Always Stay Awake cannot be started, changed or ended through the API** (`400 not_offered`): it needs administrator rights, and
nothing here uses them. Fan control (and holding a temperature), Hard Drain and the Beta Features' own switches are not available either.

Every change and every refusal is written to `api.log` beside Anode's other logs, with the name of the calling program.

## Errors

`400 bad_request` (a body or query that is not what the path reads), `401 key_required`, `403 changes_off` / `origin_refused` /
`host_refused`, `404 not_found`, `405 method_not_allowed`, `409` (a refusal above), `413`/`431` (too large), `503 busy` (sixteen
requests are already being answered) or `no_key`, `504 timed_out`. Within `/v1` fields are added and never renamed.
