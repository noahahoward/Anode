# Changelog

Versions are `MAJOR.MINOR.PATCH`: the last number for bug fixes and speed or battery work, the middle number for a new
feature or a visible change in how something works, the first only for a rewrite or a break (see `CLAUDE.md`).
`VERSION` in `build-app.sh` is what About shows; the build number beside it is the commit count.

Nothing was bumped between 1.0.0 and 1.15.0. Those versions were assigned afterwards from the history and exist as
git tags (`git show v1.7.0`); builds made before 1.15.0 still say 1.0.0 in their About box.

## 1.40.2 — 2026-12-30
- Sensors, Fans, Resources and Hardware show their temperatures and fan speeds sooner: Anode reads the sensors once when its window opens, instead of waiting until you pick one of those tabs.
- The Sensors tab no longer holds up the window while it reads: its temperature bar and the line of a picked sensor each read every sensor again, on the part of the app that draws. All of them now share one reading.
- In the Battery menu, "True Batt" is a little smaller and stands a little further from the title.

## 1.40.1 — 2026-12-29
- Nothing changes in the app itself. Anode's own tests now run out of sight, without taking the focus, so the Mac can be used while they run.
- The test of the Uninstall button closes only the Terminal windows it opened itself.

## 1.40.0 — 2026-12-29
- Top Up (Charge to Full) stays on until you end it. It used to stop the moment the charger was unplugged, even for two seconds, and the limit went back to yours without a word. Now it charges to 100% and stays there through unplugging, sleep, updates and restarts, whatever your limit, week or Ready By say. Press it again to go back to your limit; starting a drain or switching Charge Control off ends it too.
- While Anode is closed, macOS's own charge settings are in force, as before; Top Up carries on when Anode opens.
- The Battery menu shows the charge the battery really holds beside its title ("97% True Batt"). macOS's own percentage reads a little higher, and stays at 100% for a while after you unplug. The time left is worked out from the true charge.

## 1.39.6 — 2026-12-28
- Taskbar (beta), Dock replica: the name above an icon keeps up with a fast pointer much better.
- The name now goes as soon as the Dock starts to hide, instead of staying behind for a moment.
- If the name above the Dock is ever for a different icon than the one under the pointer, it now corrects itself.

## 1.39.5 — 2026-12-28
- Taskbar (beta), Dock replica: fixed a case where the Dock would not come up until Anode was restarted. Anode now notices that macOS has left its window on no desktop and makes a new one. The name label above the icons gets the same check.

## 1.39.4 — 2026-12-28
- Disk sizes now read the way macOS shows them: a 4 TB drive says 4.00 TB instead of 3.6 TB. This covers the volumes in the storage details and the free space on the disk card. Memory sizes are unchanged.

## 1.39.3 — 2026-12-28
- Moving to a new Mac (Migration Assistant, a restore, a copied home folder): Anode no longer treats the old Mac's records as this Mac's. The first launch on the new Mac puts the old battery and per-app energy history, the discharge trend, the lifetime drain, the learned charger speed and charge limit, and the old drive's write anchor into a folder called "From another Mac" inside Anode's support folder, and starts fresh. Your settings, clipboard history and wallpapers stay. An install made before this version cannot tell which Mac its files came from, so it keeps them.

## 1.39.2 — 2026-12-28
- Taskbar: when you change macOS's icon style (tinted, dark, clear or the default) or its appearance, the Dock replica and the bar show the new app icons within a few seconds. They used to keep the old ones until Anode was quit and opened again.

## 1.39.1 — 2026-12-27
- Nothing changes in the app. The project's VS Code launch settings now include the AnodeCLI program, for whoever builds Anode.

## 1.39.0 — 2026-12-27
- New beta feature, Taskbar: a bar along the bottom of the main screen drawn from your Dock's apps, with the real Dock hidden while it is on (turned off, your Dock settings come back as they were). It steps aside for a full-screen window, keeps windows above it, and can be switched in Beta Features.
- Taskbar's Dock replica style looks and acts like the macOS Dock: the same glass, size, magnification, hover names, launch and minimize bounces, red badges, running dots, right-click menus, window previews, side and bottom Docks, the divider, dragging an app out to remove it, and the shelf sliding in and out at your display's full speed. A minimized window shows as its own small picture with the app's icon at the corner.
- Apps you hid and locked stay out of the Taskbar, including their minimized windows, and their windows are never captured.
- Charge Control now follows simple rules: Ready By holds the battery only after a plug-in it saw, starts about an hour before the time plus the climb, and measures a newly plugged charger for 90 seconds. Nothing is held or charged to below 50%, so a stored limit below 50 now reads as 50. Hold Level During Sleep is removed, and the Battery menu has a status line saying what Anode is doing and until when.
- A new Charger History window (View menu) keeps the charger's watts, its rating, the battery's flow and the lid with each history row, and the battery's temperature is kept too, with a heat crossing or macOS's own not-charging reason written to the charge log.
- The run log says who asked for a reopen and what brought a window forward over another app.

## 1.38.0 — 2026-12-16
- Holding a temperature: the fans no longer go to full speed on the way up. Below your full-speed temperature the speed is held to a line that starts at 50% at your target and reaches 100% only at the full-speed temperature, so a load too big for the fans to hold the target winds the speed up as the chip warms, not straight to 100%. The 95 °C ceiling and macOS's own thermal pressure still take the fans to full speed at once.
- Anode no longer quits when macOS's App Intents service (`linkd`) asks it to. On the macOS 27 beta that service opens Anode when Apple Intelligence looks at apps and asks it to quit once it has sat idle, which closed Anode twice in two days with nobody asking. Quits from you, from a script or from macOS shutting down are obeyed as before, and the ignored one is written to the run log.
- The Claude Code program is listed as claude in the Processes table instead of its version number (2.1.349), and its processes from different versions are now one row.

## 1.37.0 — 2026-12-12
- Holding a temperature: the fans now follow a straight line from your target (fans just on) to your full-speed temperature (fans at 100%), so a chip that is 79 °C on a 65 to 90 hold gets about half speed at once, whatever the Gentle, Mid or Hard setting. The setting decides how much more than the line the fans add to bring the chip back.
- A load that arrives suddenly no longer sends the fans from stopped to a high speed in one step. Each look moves them up by at most one second's worth of the 20 points a second limit, even when the chip was cool and only looked at every few seconds. The slow first-minute climb is only for a chip that is already hot when the hold starts.
- If the hottest part of the chip stays over 95 °C for two seconds the fans climb to full speed (about two seconds from stopped), and they start coming down as soon as it is under 95 °C again, not only once the whole chip is under your target.
- The Fans tab now says so, in the warning colour, when the hottest die over its limit (or macOS reporting serious thermal pressure) is why the fans are at full speed.
- While the hold is on Anode keeps a record of every look it takes (temperatures, the hottest sensors, what it asked the fans to do and why, and any look that came late) in `fan-hold.log` in its Application Support folder, cut back to the last day or so.

## 1.36.0 — 2026-12-09
- Processes tab: a new Swapped column shows how much of each app's memory is swapped out or compressed, added up across the app's processes, so you can see which apps are holding the swap. Sort by it to rank them.
- Resources, Memory: a new "Most swapped or compressed" list names the eight apps holding the most.
- macOS does not tell swapped from compressed per app, so these figures count both and can add up to more than the swap file the Swap block shows. An app shows "—" when it was not measured, for example when all its processes are under 32 MB.
- Anode reads this only while the Memory view is on screen (the Processes tab sorted by Memory or Swapped, or Resources with Memory selected), once at the start and then every 20 seconds. On any other tab, or with the window closed, it reads nothing and costs nothing.
- The Memory column's tooltip now says what it is: the memory figure Activity Monitor shows, including compressed and swapped pages.

## 1.35.0 — 2026-12-09
- Fans tab: the drawn fan curve is gone. In its place the fans hold a temperature. Pick a target from 50 to 85 °C, the temperature the fans are at full speed by (90 °C on most chips), and Gentle, Mid or Hard, and the fans work to keep the chip at the target without the temperature and the fan speed swinging up and down. They come on one degree over the target and stop once the chip has stayed 4 °C under it for 30 seconds.
- The fans never jump. They speed up over time, faster the further the chip is over the target (Hard fastest), stay at full speed until the chip is back at the target, then come down over about 30 seconds. Every change is smoothed over about five seconds, and Anode checks the temperature every second while the fans are moving.
- Switching the hold on, or restarting Anode while it is on, carries on from the speed macOS already has the fans at. On a hot chip the fans work up to speed over the first minute instead of going straight to full speed.
- The status line now says what the chip is at beside the target it is holding.
- A fan curve that was switched on in 1.34 is switched off by this update; the hold starts only when you switch it on.
- The hold needs the same newer Anode helper as the curve did.

## 1.34.1 — 2026-12-06
- Switching the fan curve off now turns fan control off too when the curve was what turned it on. If fan control was already on before the curve, it stays on. Handing the fans back by hand from the Hardware tab does the same; setting a speed by hand keeps fan control on.
- If Anode freezes while the fan curve is on, the helper now gives back every fan it was holding for the curve, even if a speed for a different fan was set by hand in the meantime. Before, that could leave a stopped fan without a time limit.

## 1.34.0 — 2026-12-06
- Fans tab: you can now draw a fan curve. Drag points on the graph to say how fast the fans should run at each chip temperature, then switch the curve on. Fans can stop completely at a low temperature. From 65 °C they are always kept on, and at 90 °C they are at full speed, whatever the curve says.
- The fans change speed smoothly instead of in steps: they speed up by at most 20% a second and slow down a little more gently, and Anode looks at the temperature more often the hotter the chip is. A sudden jump in heat is answered at once only at 95 °C or when macOS says the Mac is under serious pressure.
- If Anode quits, crashes or freezes, the helper gives the fans back to macOS by itself within seconds. Nothing runs until the curve is switched on.
- The curve needs the newer Anode helper. When the installed one is older, the Fans tab says so, shows an Update Anode Helper button beside the curve switch, and will not let the curve be switched on until it is updated (one password). Updating the helper no longer turns fan control on by itself.
- The "Install the Anode helper?" window now fits on a small screen and keeps its buttons in view: the long explanation scrolls inside it, and a blank strip at the top of the window is gone.

## 1.33.2 — 2026-12-06
- The `anode` command, and Claude's tools, now also print numbers as 78.6 instead of 78.599999999999994. 1.33.1 fixed that only in what other programs receive directly.

## 1.33.1 — 2026-12-06
- The numbers Anode gives to programs and to Claude are now written the way you would write them: 78.6 instead of 78.599999999999994.

## 1.33.0 — 2026-12-05
- Programs on your Mac, and Claude, can now ask Anode for its readings and change a few things. Settings → Beta Features → Programs & Claude has the switches. Anode answers through a private file only you can open, with an `anode` command (it can be added to your Terminal from that section) and a Claude connector (`anode mcp`). Nothing leaves your Mac and nothing asks for a password.
- What they can read: the battery and the time left, the charger's watts, CPU, GPU, memory, temperatures, fans, SSD wear, which apps use the most power, and the settings you have changed. What they can change, only after you tick "Let other programs change charge and Keep Awake settings" (off until you do): the charge limit, Charge to Full, Soft Drain, Ready By and Never Sleep. Always Stay Awake, fan control and Hard Drain cannot be reached this way.
- For developers there is also a web address, `http://127.0.0.1:48620`, which is off until you turn it on. It needs a key (Copy Key and New Key are in the same section), and a web page in your browser is refused even with the key. The guide is in `docs/API.md`.
- Uninstalling Anode now also removes the `anode` command's link, the key for the web address, and the private file, and leaves a link or file of yours that is not Anode's.

## 1.32.0 — 2026-12-04
- Charge Control: each day of the week can now have its own charge limit and its own Ready By time (By Day of the Week, under Ready By). Days left on Default use your usual settings. When the next day's limit is lower, it takes over an hour early for every 10% lower (from 100% to 80% at 10 pm) so a full battery has time to come down. A higher limit takes over at midnight and wakes the Mac to do it.
- Ready By now starts charging based on how fast your charger actually charges and how much power the Mac is using, so a small charger or a busy Mac starts sooner. When you plug in, Anode charges for about 4 minutes to measure that charger before it holds the battery. It also leaves a little more time to spare: 15 minutes plus 15% of the time the charge should take.
- Ready By now counts from where the battery really is when it has dropped while on the charger, rather than from the level it was held at.

## 1.31.2 — 2026-12-04
- Updating Anode no longer lets macOS start the new build as a second copy in the moment the old copy quits. macOS was still finding the new build after it was renamed, so 1.30.5 had to stop that copy afterwards. Now macOS no longer finds the new build until it is installed.

## 1.31.1 — 2026-12-04
- Nothing changes in how Anode works. From now on every release also refreshes the saved GitHub clone count, so the number Settings shows under the version stays current.

## 1.31.0 — 2026-12-03
- Settings now says, under the version, how many times Anode has been cloned from GitHub (for example "Cloned from GitHub 270 times"). It is a count of installs from GitHub, not of people, and it comes with the build itself: nothing is sent from your Mac and nothing is looked up.

## 1.30.5 — 2026-12-03
- Updating Anode now also stops a second copy that macOS sometimes starts from the new build in the moment the old copy quits. In 1.30.3 and 1.30.4 that copy could keep running beside the installed one.

## 1.30.4 — 2026-12-03
- Opening the Sound or Battery menu while Anode is hidden with ⌘H no longer leaves macOS believing Anode is shown. Another app's Show All brings it back again. On an auto-hiding menu bar, while Anode is hidden, the first click on another menu bar item goes back to only closing Anode's menu, as in 1.30.2.
- Updating Anode no longer reports stopping a second copy that wasn't there, and no longer waits an extra 10 seconds. It also no longer risks stopping Anode's own helper processes during an update.

## 1.30.3 — 2026-12-03
- Updating Anode no longer leaves a second copy running beside the new one. macOS sometimes started Anode again the moment the old copy quit.
- With two copies of Anode running at once, Charge Control no longer mistakes one for a crash. That mistake could leave your Mac's original charge settings recorded wrong.
- With "Automatically hide and show the menu bar" on, one click on another menu bar item now also opens it while Anode is hidden with ⌘H and its Sound or Battery menu is open.
- Behind the scenes: the owner now keeps a running count of how many times Anode's install command has been run, from GitHub's own numbers. Nothing is sent from your Mac, and the app is unchanged.

## 1.30.2 — 2026-12-03
- With "Automatically hide and show the menu bar" on, one click on another menu bar item (Control Center, Wi-Fi, an app's menu) now opens it while the Sound or Battery menu is open. In 1.30.1 the first click only closed Anode's menu.
- The menu bar is now held the way macOS holds it under its own menus, and slides away as usual once the menu closes.

## 1.30.1 — 2026-12-03
- With "Automatically hide and show the menu bar" on, the Sound and Battery menus now keep the menu bar on screen while they are open, as macOS's own menus do. Before, the bar slid away as soon as you moved into the menu and the menu closed with it, so neither could be used.
- Clicking the Sound or Battery icon again closes its menu on an auto-hiding bar too.
- While one of these menus is open on an auto-hiding bar, the first click on another menu bar item may only close the menu; click the item again to open it.

## 1.30.0 — 2026-11-30
- When you hide Anode with ⌘H, its main window stays hidden. Opening Clipboard History, the Sound or Battery menu or the window switcher used to bring it back, and so did an app entering or leaving full screen with Menu Bar Backdrop on. The same change covers the desktop switcher, Dock previews, the Ultra Low Power confirmation, the Game Mode strip, the window snapping preview and Menu Bar Hider.
- Menu Bar Backdrop and Menu Bar Hider's covers now stay in place when you press ⌘H. They used to disappear with Anode.

## 1.29.0 — 2026-11-26
- New in Beta Features: Clipboard History, off until you turn it on. Press Globe + Space for a panel like Spotlight's listing what you have copied, search it, and press Return to paste. The history stays on this Mac. Copies that apps mark as private, such as those from password managers, are not recorded. Globe can now be part of your own shortcuts too.
- Memory Watch: the low-memory warning now follows how much memory is left, not the colour of macOS's memory pressure graph. It warns at 2.5 GB or less and sends a critical alert at 0.5 GB or less, repeating every two minutes until memory is freed. Smaller Macs use lower limits. To keep the critical alert on screen, set Anode's notification style to Alerts in System Settings.
- Memory Watch: a "possible memory leak" is withdrawn if the memory comes back down. The red label in Processes goes away and an open details window says "Memory came back down".
- Ultra Low Power Mode: the screen cap is now a setting in Beta Features, from 10% to 50% of the slider. On a new install it starts at half (it was a fixed quarter). If you already used the mode, yours stays at a quarter until you change it.
- Ultra Low Power Mode: on battery, the "Now" menu bar reading stays live, updating once a minute (first after 30 seconds) with a countdown beside its name. Anode's window says its readings are paused, and Settings shows "Sample every" locked at 60 s.
- Ready By: while it waits, a low battery is now charged to 20 under your limit (never past Hold No Higher Than) and held there, instead of being held wherever it was. Your Hold No Higher Than setting stays as it was; on a new install it starts at 80% (it was 50%).
- Sound menu: the Adaptive Audio slider can be dragged from Anode's menu. While your pointer is on it, macOS's own slider is placed underneath and takes the drag.
- The "Now" menu bar reading says Charging, Holding, Full or On AC on the charger instead of showing a dash.
- Sound and Battery menus close when the menu bar hides itself, and when you click in one of Anode's own windows.
- Pressing the Low Power mode that is already on turns it off.
- Features that watch the keyboard or mouse now explain macOS's "Accessing all apps" message in bold, and once in a box when you turn one on.
- Menu Bar Backdrop: no more 1-point gap under a notch when the menu bar hides itself, a note with a button to Menu Bar settings when macOS's own bar covers the strip, and less power used when it is set not to show on the desktop.
- Anode no longer lists itself under "Using Significant Energy" in its Battery menu: what it costs there is almost all the work of measuring the other apps.

## 1.28.0 — 2026-11-24
- A new Hardware tab at the bottom of the sidebar (⌘6). It draws your Mac from the inside, and every reading sits on the part it belongs to: each fan's speed in the middle of the fan, with a slider under it, CPU and GPU temperature on the heat pipe, memory use and pressure on the memory, free space and activity on the storage, network speed on the Wi-Fi part, charge, rate, temperature and health on the battery cells, power coming in at the MagSafe port, power going out on the battery, and the screen as a small desktop with your own menu bar items on it. Hover a part for what it is and whether the figure is measured or an estimate; click it to keep the details open. In a narrow window, tabs along the top jump between the parts.
- Only real readings are shown. A figure Anode cannot read says "—" instead of a made-up number, and Wi-Fi signal strength, per-core figures and the screen's temperature are not shown because macOS does not give them out.
- The picture is a stand-in teardown photo of an Intel MacBook Pro (CC0, from Wikimedia Commons) and the tab says so. The tab appears only on Macs Anode knows the inside of: the 14-inch and 16-inch MacBook Pro, the 14-inch with a base chip (one fan), the MacBook Neo, and the Mac mini with M4. On any other Mac the tab is not shown.
- Fan sliders work only when the Anode helper is installed; without it the sliders are replaced by a quiet install prompt, and nothing is ever installed without asking.
- The tab costs nothing until you open it. It reads only what the sidebar already reads, stops drawing when the window is covered or the screen is off, and the fan blades turn only while you can see them and stop when a fan is parked or when Reduce Motion is on.

## 1.27.2 — 2026-11-19
- Memory Watch now looks at how busy an app was. The quick "possible memory leak" notice is no longer raised for an app that was working hard while its memory grew (an editor during a long test run, say): growth under load is expected. It is raised for growth in an app that is mostly idle, which is the usual sign of a real leak. The slow two-hour check ignores CPU, so a leak in an app you use all day is still found, only later. The leak window now says how much of a core the app used while its memory grew.
- The Processes ledger shows a small red "⚠️ Possible Memory Leak" at the right end of an app's row while a leak notice for a running app is open. Pressing it opens the same window as the notification. Nothing is shown when nothing is flagged.

## 1.27.1 — 2026-11-19
- The low-memory warning is less twitchy: it follows macOS's own memory pressure graph and nothing else. It warns when the graph has stayed orange for two minutes and sends a critical warning when it turns red. Heavy swap use and one big app no longer raise an alert by themselves, because a Mac that is running well can show both.
- Anode uses much less energy while it sits in the menu bar. On one Mac with Memory Watch switched on, its processor use fell from about 0.5% of one core to about 0.2%, and it wakes the processor far less often.
- The Sound and Battery menu icons no longer ask macOS for the whole list of audio devices and menu bar items every three seconds. Following the icon now costs a few cheap reads, once every ten seconds.
- A widget that shows the GPU reads one value from it instead of copying all of the GPU's properties, which more than halved the cost of the background reading.
- Menu bar widgets are redrawn only when what they show changes, not on every reading.
- Keep Awake's closed-lid mode is told by macOS when the lid opens or closes, instead of looking once a second. A slow check remains as a backstop.
- Background checks across the app now let macOS combine their wakeups with other activity, so they cost far less battery.

## 1.27.0 — 2026-11-19
- Possible memory leaks (Beta Features, off until you turn it on): Anode watches for an app or process whose memory keeps growing and sends a notification saying a possible leak was found. It catches fast growth (about 50 MB a minute or more) within a few minutes, and slow growth (about 6 MB a minute or more, such as a browser that creeps up over days) after about two hours. It says "possible" because Anode can only see an app's memory size from outside.
- Clicking that notification opens a window for the app: a graph of its memory, how much it grew and how fast, why Anode flagged it, and large Quit and Force Quit buttons. Nothing is ever quit automatically. Force Quit asks first, says how many processes it will end and that unsaved work may be lost, and a tool that lives inside an app's folder (such as a bundled Python) is quit on its own, not as the app.
- Warn when memory is running low (Beta Features, off until you turn it on): a notification when your Mac is close to slowing down because of high memory pressure, heavy swapping, or one app holding about half of your memory. It names the biggest app so you can quit it before the Mac stalls.
- Neither part uses administrator rights: they read memory sizes only, run no commands, and add no measurable cost when switched off.
- Administrator rights: a freshly installed Anode no longer offers to install its helper at the first launch, so nothing asks for a password until you turn on something that needs it. Opening Beta Features no longer runs any sudo check while Keep Awake is off. Turning Keep Awake on now shows a warning that Always Stay Awake runs sudo commands, and the helper install notices say they run as root and may appear in an organisation's audit logs.

## 1.26.0 — 2026-11-18
- Sound menu: with AirPods in Adaptive, the Adaptive Audio slider shows under it, where macOS's own menu has it and at macOS's level. Clicking it opens macOS's own Sound menu, where the slider is dragged (macOS does not let another app move it).
- Sound menu: Adaptive is always asked of macOS. Anode used to refuse it by itself when it guessed one AirPod was out, and it guessed wrong with both in. When macOS refuses, its reason is shown and the check stays on the mode the AirPods are really in.
- Sound menu: the AirPods row no longer slides over "Listening Mode" when a note appears under the rows, and a one-line note no longer leaves an empty line under it.
- Per-app volume: setting an app back to 100 % gives it its own sound back sooner, so the break in its audio is shorter. Nothing of Anode's stays on an app at 100 %, so macOS shows no recording indicator for it.

## 1.25.5 — 2026-11-18
- With the readings list open (the menu bar widget that lists every reading), one click on another reading now closes the list and opens Anode's window on that reading. Before, that click only closed the list and a second click was needed.

## 1.25.4 — 2026-11-18
- Opening Anode's Sound or Battery menu now closes any other Anode menu that is open in the menu bar (the readings list, Keep Awake's menu, and the rest) at the same moment. Before, the other menu stayed up for a moment and the new one covered half of it.

## 1.25.3 — 2026-11-18
- Anode's Battery and Sound menus no longer stay open beside macOS's own right-click menu. Right-clicking (or Control-clicking) the icon while Anode's menu is open now closes Anode's menu, as macOS closes its own panel, instead of leaving both on the screen.
- Clicking the icon while macOS's right-click menu ("Show Percentage", "Remove from Menu Bar") is open now closes that menu and opens Anode's, instead of opening Anode's menu beside it.

## 1.25.2 — 2026-11-18
- Nothing changes in Anode itself. The checks run before every release now take about two minutes instead of ten (the whole test run uses the Mac's cores at once, and the install and uninstall scripts no longer sit through real one-second pauses), so a fix can reach you sooner.

## 1.25.1 — 2026-11-18
- Typing costs Anode less. Dragging a window toward a screen edge (Window Actions) used to be watched by a listener that also saw every key press; it now watches only the mouse, and Escape is checked directly while a window is being dragged. Measured while typing: Anode's processor use and energy fell by about a quarter to a third, and key presses pass through Anode's listeners 5–8 % faster. Dragging, the snap outline and snapping after you let go are unchanged, and Escape still cancels a snap.
- Anode's shared shortcut listener now runs only while at least one shortcut is set (or while you are recording one). With every shortcut removed, Anode no longer watches the keyboard for them at all.

## 1.25.0 — 2026-11-17
- Beta Features now says, under every feature that watches the keyboard or mouse, that macOS 27.3 and later will show "Accessing all apps" for Anode in the menu bar while it is on, and why: the window and desktop switchers, Window Actions and Window Groups, the Sound and Battery menus (when they open from macOS's own icons), Ultra Low Power Mode, Live Wallpapers, the Menu Bar Hider and the Keyboard & Screen Cleaner.
- The welcome notice and the Sound and Battery menus no longer say that wording comes from Accessibility. Reading other apps through Accessibility is named app by app ("Accessing Dock"); "all apps" is what macOS says for anything that watches every key press or click, and the notes now say so.

## 1.24.0 — 2026-11-17
- A fresh install is welcomed first. A short notice says what Anode may ask of your Mac (Accessibility, Screen Recording, and your password once to install the Anode helper), that all of it is optional, and that macOS 27.3 and later shows "Accessing all apps" in the menu bar while Anode reads or presses macOS's own panels. It comes before the automatic-update question and the helper's offer, and only once.
- Battery menu: press an app under Using Significant Energy and the menu closes and Anode's window opens on the Processes list with that app selected.
- Opening an Anode menu while macOS's volume pill is still on screen (after a volume key) now covers the pill, as macOS's own panel does, instead of the menu opening on top of it.
- Sound menu: when both AirPods report a battery, each gets its own reading, as macOS draws it, instead of one reading for the pair.
- The Terminal window of the installer, of the uninstaller and of the Uninstall button now closes itself 15 seconds after a good run, counting down on screen; Control-C keeps it open. A window with something in it to read (a failed run, a source folder it kept, commands left for you to run) stays open.

## 1.23.1 — 2026-11-17
- Battery menu: the apps under Using Significant Energy are now the apps Anode measures at 0.5 % of the battery an hour or more, the biggest first, instead of whatever macOS's panel lists a minute or two late. macOS itself lists an app once it uses about half a watt for a minute or two, which is what that line is. A row stays until its app falls well below the line, so rows do not come and go, and apps using almost nothing (0.03 %/hr) are no longer listed.
- Going from the Battery menu to the Sound menu, or to another icon's menu in the menu bar, now swaps in one frame, as macOS does. Before, the old menu faded out over a quarter of a second while the new one appeared, and the fade stuttered while the new menu was opening. The fade when a menu closes is now smooth even while the Mac is busy.
- Both menus follow the Display settings in Accessibility: Reduce Transparency gives a solid panel instead of glass, Increase Contrast makes the lines and the dim text stronger, and Reduce Motion takes away the fade and the springs.
- VoiceOver can read both menus: the Energy Modes and the outputs are checkboxes with their names, the sliders say what they are and their value and step up and down, and the Top Up, Drain, gear and speaker buttons are named.
- Beta Features now says, under the Sound and Battery menus, that macOS 27.3 and later may show "Accessing all apps" under the menu bar while Anode reads or presses macOS's own panel: that is macOS's own wording for Accessibility.

## 1.23.0 — 2026-11-17
- Battery menu (Beta Features): Anode draws its own copy of macOS's Battery menu and opens it when you click macOS's own Battery icon. It has the Energy Mode rows, the power source (and the line macOS adds on the charger, such as "1h 51m until fully charged"), the apps using significant energy, and Battery Settings, and it looks and moves like macOS's: the same sizes, the same hover and press, the badge turning blue on a spring when you choose a mode, and a fade as it closes.
- Next to each app under Using Significant Energy, Anode shows its own figures for it, such as "0.32 %/hr · 4.1% CPU". Rest on the row for its memory and the minutes quitting it would give back.
- Ultra Low Power Mode (when it is on in Beta Features) is a fourth Energy Mode in the menu. It asks before it starts, and choosing another mode ends it.
- Charge Control (when it is on) adds a Charge Limit section: the heading shows the limit ("Charge Limit: 80%") and follows the slider as you drag it, and the limit is set when you let go. Top Up charges to 100% this once and ends when you unplug (it needs the charger, and is dim without it). Drain starts Soft Drain to Limit; hold it for three seconds and it asks whether you would like to Hard Drain.
- The Battery menu and the Sound menu each have a small gear at the right end of the title that opens Beta Features.
- Anode's two menus close each other, and close a macOS menu you already had open, as macOS does when you click another icon.
- If you drag the Sound or Battery icon far to the left of the menu bar, macOS opens its panel to the right of the icon instead of the left. Anode's menus now open on the same side, and the first click on an icon you have just moved is taken by Anode instead of macOS.

## 1.22.0 — 2026-11-16
- Sound menu (Beta Features): Anode draws its own copy of macOS's Sound menu and opens it when you click macOS's own Sound icon. It has the volume slider, every output with its battery, the AirPods listening mode, Spatial Audio and Conversation Awareness, and Sound Settings, and it looks and moves like macOS's: the same sizes, the same hover, and rows that glide in and out as devices come and go.
- Hold the slider's knob and it turns into a glass bubble, as in macOS. Click the track and the knob slides there; the speaker icons at the ends step the volume by ten points. The volume keys move the open menu's volume without macOS's own volume bubble appearing beside it.
- Volume for each app (Beta Features, under the Sound menu): an Apps section lists every open app that can make sound, each with a mute button and a slider from 0 to 100%. Every app starts at 100%, whether or not it is playing. What you set is remembered by app, comes back when the app or Anode starts again, and is undone the moment Anode quits, is switched off, or stops: the app is simply itself again. An app that opens a new sound process after you muted it may be heard for a moment before Anode catches it.
- Keep Awake now remembers whether it was on, and its mode, when Anode restarts, so it no longer has to be switched on again after every relaunch.
- Fixed: after the Mac's light or dark appearance changed while the menu bar backdrop was on and no widget was showing, the strip behind the menu bar could stay white under white menu bar text, so the whole bar looked empty.

## 1.21.0 — 2026-11-15
- Hard Drain on battery keeps going until you press Stop Hard Drain or the battery is down to 5%, whatever your limit or Ready By's Hold No Higher Than. Before, it stopped at the level the battery would be held at on the charger, and never went below 30%.
- Hard Drain no longer stops by itself after three hours. It still stops when the Mac goes to sleep, and still waits while the battery is warm or a power-saving mode is on.
- On the charger nothing changes: it brings the battery down to the level it is held at, where the charger takes over.

## 1.20.0 — 2026-11-15
- Charge Control: a new button, Hard Drain, beside Soft Drain to Limit. It brings the battery down fast to the level it is held at (your limit, or Ready By's Hold No Higher Than when that is lower) by giving the processor and the GPU extra work. Measured on a 14-inch MacBook Pro: about a battery an hour, against about four percent an hour idle.
- It works on the charger and on battery. On battery it drains to the level the battery would be held at on the charger, and never below 30%.
- It goes all out, whether or not you are using the Mac: two processor cores are always left free, and it makes room for whatever your apps are using. It eases off only when macOS says the Mac is hot. The Mac gets warm and its fans may be heard, and it stays awake while Hard Drain runs (closing the lid still sleeps it), but not while Low Power Mode or Ultra Low Power Mode is on.
- It stops by itself at the level, when the Mac goes to sleep, after three hours, and when you press Stop Hard Drain. It waits while the battery is at the Pause When Hot temperature (until it has cooled two degrees), while macOS says the Mac is hot, and while Low Power Mode or Ultra Low Power Mode is on; the section says which.
- Drain to Limit is now called Soft Drain to Limit, and Drain Automatically Above the Limit is Soft Drain Automatically Above the Limit, so neither is taken for Hard Drain. They work as before: the battery comes down only as fast as the Mac uses power.
- The battery chart's rate scale goes above 100 %/hr when the Mac does, instead of drawing the line flat along the top.
- The two battery rate widgets now say which is which: Drain is the half-hour average that time left is worked out from, and Now is the last few minutes, which jumps as soon as the drain changes.

## 1.19.0 — 2026-11-14
- Ready By: a new line, Hold No Higher Than (50% until you change it, on by default). While Ready By waits, a battery above that level is not charged: the charger supplies nothing and the Mac runs from the battery until it has come down to the level, where it is then held until it is time to charge. Before, a battery plugged in at 97% was held at 97% all night, which is the opposite of what Ready By is for.
- It comes down only as fast as the Mac uses power: quickly while you work, slowly while the Mac sleeps. Switch the line off to hold the battery wherever it is, as before.
- The start of the charge allows for where the battery will have come down to by then, and the wake the Anode helper was given is always the start, so a battery that came down less than expected is not held again when the Mac wakes for it.

## 1.18.15 — 2026-11-14
- The notice that offers to install or update the Anode helper has no app logo any more. The logo sat in a column of its own beside three paragraphs of text and squeezed them; the text now runs the whole width of the box.

## 1.18.14 — 2026-11-14
- Ready By: the time is now taken once you have stopped changing it (a second and a half after the last change, or at once when you switch Ready By or quit Anode). Before, every step of the time picker was acted on immediately, so changing the hour and then the minutes could pass through a time that was only minutes away, and the charger was switched on and then off again two seconds later.

## 1.18.13 — 2026-11-14
- Ready By: it now waits whenever your time is within the next 16 hours, where it was 12. A Mac plugged in late in the evening for a time late the next morning (13:00, set at 23:49) was more than 12 hours from it, so nothing was held and it charged straight to the limit.
- This needs a small update to the Anode helper, which until now would not plan a wake more than 13 hours ahead: Anode offers it the first time it opens after this update (one notice, then your password). Until the helper is updated Ready By keeps to 12 hours, so it never holds the battery without being able to wake the Mac for it.

## 1.18.12 — 2026-11-14
- Ready By: charging to a limit above 80% now starts earlier. Anode assumed a battery charges at half speed above 80%; on a real overnight run to 100% it was slower than that (about two fifths of the usual speed, and slower again for the last few percent), and the battery was at 98% nine minutes before the time, with the whole safety margin used.
- Anode now learns how fast your Mac and your charger really charge between 80% and 95%, the same way it learns the speed below 80%, and counts the last five percent slower still.

## 1.18.11 — 2026-11-13
- Ultra Low Power Mode: an app that is frozen is hidden first again, and comes back into view when the mode is turned off (on macOS 27 it stayed on screen during the mode and was left hidden afterwards).

## 1.18.10 — 2026-11-13
- Automatic updates: if the folder Anode was built from sits in Downloads, Desktop or Documents and was moved or renamed, the check Anode makes when it opens was skipped from then on, with the setting still showing on and nothing saying why. Anode now reads the folder again the first time its window opens (macOS may ask for permission then), and from the next launch the check runs by itself again.

## 1.18.9 — 2026-11-13
- Ultra Low Power Mode: the confirm box now says which apps will be left running because a part of them cannot be frozen ("Leaves Backup and VPN running: each has a part Anode cannot freeze."). Before, such an app was in neither the kept nor the frozen list, and its still running after Confirm looked like a mistake.

## 1.18.8 — 2026-11-13
- Menu bar: the pair of watts shown on the charger (for example 12/0.5W) is now captioned "Used/Charger": the first number is what the Mac is using and the second is what the charger is supplying. The caption used to be "Power", which named neither, and during a drain to the limit the pair was easy to read as the battery being charged.

## 1.18.7 — 2026-11-13
- The closing lines of an install or update said "fan control" where they meant the Anode helper. They now name the helper, say what uses it (fans, Charge Control and Low Power Mode), and say that Anode offers to install it the first time it opens; the commands for running it by hand and for undoing it are still there.

## 1.18.6 — 2026-11-13
- Running Anode's tests (./test.sh) no longer leaves files behind: test settings are kept in memory, where each run used to leave hundreds of empty com.anode.tests files in ~/Library/Preferences.
- A test run no longer writes into Anode's own folder in Application Support (a line had appeared in the real Keep Awake log, and the folder was made again on a Mac where Anode was uninstalled): in a test run Anode's files go to a temporary folder that is removed when the run ends.
- Nothing changes in how the app itself works.

## 1.18.5 — 2026-11-13
- Anode now quits when it is asked to while one of its own questions is on screen. Before, with the first-run question about automatic updates or the helper notice up, the updater and the uninstaller found Anode still running on a freshly installed Mac, and logging out was held up.
- A question that was closed this way counts as not answered: the one about automatic updates is asked again the next time Anode opens.
- The updater and the uninstaller ask Anode to quit by its identifier, so another copy of Anode.app on the Mac is never reached instead, and the updater waits for Anode to be gone before replacing it.

## 1.18.4 — 2026-11-13
- Pause When Hot: the temperature it starts at is now 40 °C, not 35 °C. Batteries are built to charge up to 45 °C and age faster the warmer they charge, but a MacBook's battery sits in the low 30s at light load and passes 35 °C under ordinary work, so 35 °C paused charging on a Mac that was only doing its job. 40 °C pauses for real heat and still well before the limit.
- A temperature you set yourself is kept. The Pause When Hot tooltip says where the number comes from.

## 1.18.3 — 2026-11-13
- Pause When Hot: closing the lid on a warm Mac used to leave charging paused until the Mac was next opened, because nothing reads the battery's temperature while it sleeps. With the Anode helper installed, the Mac is now woken half an hour later, and charging resumes to your limit if the battery has cooled; if it is still hot it is paused again and tried again half an hour after that.
- Without the helper nothing can wake the Mac, so the pause is set aside while the Mac sleeps and the battery charges as usual; the pause is back as soon as the Mac wakes.
- A battery that was hot when the Mac went to sleep and is cool when it wakes is no longer paused for another five minutes after the wake.

## 1.18.2 — 2026-11-13
- Charge Control: on a Mac where Anode cannot use the folder every account shares (/Users/Shared/Anode), it used to keep a private record of macOS's charging settings instead. With two accounts using Charge Control that could leave one account's limit in force after both had quit Anode. It now holds no limit on such a Mac and says why in its section; turning Charge Control off and on tries the folder again.
- A limit left by an earlier version on such a Mac is still put back the next time Anode opens, and a record that is lost while a limit is held no longer leaves the limit in force after a quit.

## 1.18.1 — 2026-11-13
- Charge Control: if Anode crashes or is force quit while it holds a limit, macOS's own charging settings are put back within a few seconds, by a small watcher that runs beside Anode while Charge Control is on. Before, the limit stayed in force until Anode was next opened, which could be never.
- The next time Anode opens after that it still waits a minute before holding a limit again, as before.

## 1.18.0 — 2026-11-13
- The Anode helper is offered as soon as Anode is installed or updated: the first time it opens, one notice says what the helper does (one helper for fans, Charge Control and Low Power Mode), then macOS asks for your password.
- Nothing appears when the helper installed is already current, and "Not Now" is not asked again until the next update. The buttons in the Fans tab, Charge Control and Ultra Low Power Mode still install it later.

## 1.17.0 — 2026-11-13
- Charge Control (Beta Features, off by default): hold the battery at a charge limit you choose, from 20% to 100%. The limit applies while Anode is running: quitting Anode, or turning Charge Control off, puts macOS's own charging settings back as they were, and opening Anode again brings your limit back.
- If Anode ever stops without quitting, the next time it opens it lifts the limit first and waits a minute before setting it again, so an Anode that is not working does not hold your battery.
- Ready By: choose a time of day, and while the Mac is plugged in Anode holds the battery where it is, then charges it so it is at your limit by that time. It only waits when the time is within the next 12 hours, never waits below 30%, and wakes a sleeping Mac once to start charging.
- Drain to Limit runs the Mac from the battery down to your limit while it stays plugged in, and Charge to Full charges to 100% once and returns to your limit when you unplug.
- Drift Below the Limit lets the battery fall a few percent below the limit before recharging. Pause When Hot pauses charging while the battery is hot. Hold Level During Sleep keeps the level where it is while the Mac sleeps, and Drain Automatically Above the Limit drains whenever the battery is above the limit.
- Limits other than 80, 85, 90, 95 or 100%, draining and Ready By need the Anode helper (the same one the fans use). The helper reconnects the charger when Anode quits, before the Mac sleeps and when the cable is pulled, and a helper that was stopped part-way reconnects it when it next starts.
- The main card's "charging to" and "held at" lines follow Charge Control's limit while it is on.
- Uninstalling Anode puts macOS's own charging settings back before anything is removed, and stops if Anode is still running.
- Ultra Low Power Mode (Beta Features, off by default), for when the battery has to last: press Start (or ⌃⌥⌘U), then Confirm, and Anode freezes every app and background tool except the app in front, the ones you list to always keep, and macOS's own. Frozen apps come back exactly where they were when you turn it off, and clicking one in the Dock brings it back early.
- While it is on, what still runs is kept on the efficiency cores, the screen is held at a quarter brightness or lower and set to its lowest refresh rate, the desktop behind your windows goes black, the keyboard light goes off, macOS's Low Power Mode is switched on, and Anode's own measuring pauses (the menu bar readings say "Paused").
- Only you turn it on and only you turn it off. Turning it off, quitting Anode, or Anode stopping unexpectedly puts everything back: the apps continue, and the brightness, refresh rate, keyboard light and Low Power Mode return to what they were.
- An app with a part Anode cannot freeze is left running whole, and an app on a call is taken off the efficiency cores. No running time is promised. Measured on a 14-inch MacBook Pro: freezing a busy background app took the Mac from 7.5 W to 3.2 W, and keeping heavy work on the efficiency cores from 27 W to 5 W; at rest, only the darker screen saves anything.
- One helper for everything: the fan helper is now called the Anode helper, and the same one does fans, Charge Control and Low Power Mode. Install it again once after this update (Install Anode Helper… in the Fans tab, Charge Control or Ultra Low Power Mode) so it can switch Low Power Mode on; fans and Charge Control keep working with the one you have until then.
- Installing or removing the helper from any of those places is noticed by the others within a few seconds.
- Uninstalling Anode now removes everything: the Anode helper and the Always Stay Awake permission go too (the uninstaller's Terminal window asks for your password once), along with the caches, crash records and test files it used to leave. It also resets Anode's privacy approvals, so a reinstalled Anode asks for Accessibility and Screen Recording again.

## 1.16.0 — 2026-11-11
- Menu bar hider (Beta Features, off by default): a chevron in the menu bar tucks other apps' icons out of sight, leaving macOS's own icons (Wi-Fi, sound, battery, the microphone light and the rest) and the ones you choose to keep. Press the chevron (or ⌃⌥⌘B) and a small panel under the notch shows the rest, each one clickable.
- Icons macOS had parked off the left edge when the bar got too full (they could not be seen or clicked) are reachable from the panel too.
- Choose what stays on the bar and what sits behind the chevron by dragging, in Beta Features. Anode's own menu bar widgets can be tucked away the same way.
- Right-click the chevron to pick how long the panel stays open (5, 10 or 30 seconds, or until you close it). Turning the feature off, or quitting Anode, puts the bar back as it was.
- Installs and updates now check that the copy of Anode that is running is the copy just installed, and restart it if not (a stale copy made the fan helper refuse the app).

## 1.15.0 — 2026-11-11
- Keep Awake with the lid shut no longer makes Anode draw for a screen nobody can see (it had used 400–600 mW for the whole session). The live wallpaper pauses then too.
- The open window uses less CPU: fonts are shared, unchanged table cells are not redrawn, measured column widths are remembered.
- Opening a group in the Sensors list no longer lights every row as hovered.
- The update screen shows the version and two plain sentences about the update. Versions are numbered by the convention above.

## 1.14.1 — 2026-11-10
- Permissions survive updates (builds are signed with a stable local identity), and a Reset button re-asks for a stuck approval.
- Fixed the crash when the window switcher went to one of Anode's own windows; runs that end without a crash report are logged.
- Install builds on older Swift compilers, and a failed install removes everything it made. Installs and updates build about twice as fast.

## 1.14.0 — 2026-11-09
- Game mode: a small strip of live readings over full-screen games, with a hot corner to show it in any app.

## 1.13.0 — 2026-11-06
- Live wallpapers: video, image, web page or video link as the desktop, on any display, pausing when covered, locked, on battery or in Low Power Mode.

## 1.12.0 — 2026-11-06
- Keyboard cleaner: lock the keyboard and trackpad and black out the screen while you wipe them.

## 1.11.0 — 2026-11-05
- Keep Awake: Never Sleep and Always Stay Awake (lid closed) from a menu bar icon. Fixed a freeze when Anode moved its own windows.

## 1.10.0 — 2026-11-04
- Lid Glass: a frosted-glass fold effect that follows the lid as it closes.

## 1.9.0 — 2026-11-03
- Dock previews list an app's windows on other desktops too.

## 1.8.1 — 2026-10-31
- Mouse and shortcut taps run on their own thread; a setting stops the menu bar widgets collapsing when the bar looks full.

## 1.8.0 — 2026-10-30
- Desktop switcher, window actions (halves, thirds, maximize and more), window groups, drag-to-edge snapping, and changeable keyboard shortcuts.

## 1.7.0 — 2026-10-29
- Window switcher with previews, and Dock window previews (both off by default).

## 1.6.0 — 2026-10-27
- Menu bar backdrop (blur or solid) and a Beta Features window; Anode Stats under Developer Tools; widgets remember their layout per app and display.

## 1.5.0 — 2026-10-20
- Choose the lines on the history graph; a load-following time left beside the steady one; watts used and supplied on the AC widget.

## 1.4.0 — 2026-10-13
- Optional automatic update at launch behind a progress window; a recent drain rate beside the all-time one.

## 1.3.1 — 2026-10-07
- Recovers a stranded window; stops raising consent prompts for folders nobody asked it to read.

## 1.3.0 — 2026-09-29
- Time left from what this Mac usually draws, a Forecast Check window that compares it with real discharge, and correct readings on every Mac including the MacBook Neo.

## 1.2.1 — 2026-09-10
- Fan control started again (launchd binds its socket somewhere else).

## 1.2.0 — 2026-09-04
- The SSD's own health counters, swap and drive health for the menu bar.

## 1.1.0 — 2026-08-18
- The menu bar panel is grouped by subject and can be rearranged; it samples live while it is open.

## 1.0.0 — 2026-08-13
- First release.

## 0.2.0 — 2026-08-08
- First numbered build.
