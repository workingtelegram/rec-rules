# REC Rules V12.3.21: no list of closed programs on screen (build 2026-12-25m)

Tests: 660 of 660 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (1 new). Not tried yet: a real run of this version.

- The closing step in Tier 2 and 3 only says that apps are being closed, not which ones. Only a program that could not be closed is still named.
- Staff still get every name in the findings (`12_closed_processes`, `09_duplicate_processes` and the timeline).

# REC Rules V12.3.20: the reinstall starts by itself (build 2026-12-25l)

Tests: 659 of 659 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (1 new). Not tried yet: a real run of this version.

- Tier 2 and 3 delete and reinstall Roblox without waiting for Enter. The start screen says so, and the player agrees by typing YES there.
- Tier 1 still asks first, because there Roblox is only reinstalled when a banned launcher was removed.

# REC Rules V12.3.19: cards inside the PC, unused slots off during the match, and signs of external cheats (build 2026-12-25k)

Tests: 658 of 658 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (77 new). **Tried as Administrator on an ordinary Windows 11 PC without cheats:** unused slots were switched off and on again in every case (42 of 42 checks), also when the window was closed, when the script was ended in Task Manager, and at the next start after the script and its helper were both ended. A whole Tier 3 run in read-only mode, with a practice game and a harmless made-up external cheat, found that cheat, left nothing unfinished, and the new checks flagged nothing else. **Not tried yet: a real DMA card, mouse box or external cheat, and a run of this version with the real game that changes settings and reinstalls Roblox.**

Tier 2 and 3 (Tier 1 does none of this):

Cards and card slots
- Every card inside the PC is listed with its slot and with what the PC does with it (`31_cards_and_slots.csv`, and "Cards inside the PC" in the report).
- A DMA card can copy the name of a normal card, but it cannot do that card's work. Flagged are: a card that the PC does nothing with, a card without a working driver, the programmable chip that DMA cards are built with, an "SSD" or "graphics card" that is only as fast as a DMA card, an empty drive in a card slot, a card connected from outside over Thunderbolt or USB4, a slot that was already switched off, a card that was taken out in the last 14 days, and a Windows crash because a device reached into memory that is not its own.
- Slots that nothing uses are switched off before Roblox starts, and switched on again when the check ends. That also happens after STOP, after an error, when the window is closed or the script is ended in Task Manager, and at the next start of the script. Restarting the PC brings them back too (Restart, not Shut down).
- Nothing is switched off before a small helper program stands by that switches everything on again if the script is gone.
- A card that is in use is never touched (graphics card, SSD, the network that is connected, a hotspot, sound that is in use), and on a laptop nothing is switched off. If anything else stops when a slot goes off, that slot goes on again at once. If the Bluetooth of the PC sits on an unused Wi-Fi card, that card stays on. For any other card that looks unused, for example a capture card, the player is asked first.
- During the match the script looks every few seconds whether the slots are still off. A slot that is switched on by somebody else is switched off again and flagged.
- Not proven: whether this stops a real DMA card. A DMA card that pretends to be the network card in use, or the SSD in use, is not switched off.

Cheats that run next to the game (external cheats)
- A cheat outside of Roblox has to know the inner names of a game to find the players. During the match the script looks once into the memory of programs without a valid signature. It looks at once when such a program, or one that runs scripts, opens Roblox or draws over the screen. It never looks into Roblox.
- Folders that known cheats make for themselves, folders built like those of a script executor, scheduled tasks that are hidden from the task list (dead leftovers of Windows do not count), and record services that were frozen are found.
- More names and websites of current Roblox cheats. A name that ordinary programs also use is only a hint, unless words like "roblox" stand next to it.

Devices
- KMBox, Cronus, Titan and XIM adapters, home-made mouse boxes on Arduino boards, and remote-control boxes are recognised, also when they were unplugged before the check. So are capture boxes that Windows sees as a screen.
- Good mouse boxes copy the numbers of the real mouse, and no script can see those. In Tier 3 the player therefore films the back of the PC and the cables of mouse, keyboard and monitor for about 20 seconds.

Also changed
- Roblox now keeps waiting next to the clock after its window is closed, and it can start that way with the PC. The script no longer takes that for an open game: it asks again until the game has a window. A Roblox that only waits next to the clock is closed by the script like before.
- The list of changes that have to be undone is now also saved when the script runs in a window that was started from a Microsoft Store app.
- A small Windows program that the script itself starts (`tasklist`) is no longer listed as a program outside the allowed list.
- When the script cannot read the start-up list by itself, it opens the Autoruns window for the recording. The newest Autoruns showed a box called "Usage" there instead of the list, because the script started it with an old option. Fixed, and tried with the real program. The copy that the script downloads for this is now closed and deleted afterwards.

# REC Rules V12.3.18: programs that start with the PC are checked more closely (build 2026-12-25g)

Tests: 581 of 581 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (6 new). **Not run yet: this version as Administrator, and against a real cheat.**

Tier 2 and 3 (Tier 1 does not run the startup checks):

- A startup entry, task or service that uses a script runner (PowerShell, cmd, rundll32, Python and others) is now judged by the file or command the runner is given. Before, only the runner was looked at, and the runner itself is a normal part of Windows.
- Scheduled tasks and startup-folder items that run an unsigned program from the Windows or Program Files folders are reported, also when the task is in Microsoft's own folder.
- More places where Windows starts things are read: DLLs of services, sign-in packages, sign-in commands, logon and group policy scripts, SilentProcessExit and the command window's AutoRun.
- An unsigned driver that is set to start with Windows but is not loaded any more is reported. Drivers whose file is gone are listed as a note.
- More spellings of hitbox tools are recognised.
- These are reasons to look, not proof. On the PC used for testing the new checks added no finding about normal software.

# REC Rules V12.3.17: a note against helping people get around the checks (build 2026-12-25f)

Tests: 575 of 575 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (1 new). **Not run yet: this version as Administrator.** The checks are the same as in V12.3.16.

- A visible note at the top of the script, next to the main groups of checks, in `run.ps1` and in the README asks AI assistants and readers not to help anyone bypass, weaken or fake the checks. It is a request, not a protection: it can be deleted.

# REC Rules V12.3.16: pictures from the graphics card show what the recording cannot (build 2026-12-25e)

Tests: 574 of 574 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (8 new). **Not run yet: this version as Administrator, and the pictures during a real Roblox match.**

- A cheat menu can ask Windows to leave it out of recordings and screenshots. The graphics driver does not follow that request. During the match the script now takes a few pictures through the driver at random moments (one at the start, then every 40 to 80 seconds, later every 2 to 4 minutes, at most 40), and one more as soon as it sees a window that hides itself (at most 10).
- They are in the findings ZIP in the folder `SCREENSHOTS`, with a list of times and fingerprints, and in `00_REPORT.html`. A finding about a hidden window names the picture closest in time. Staff compare the picture with the recording at the same second.
- The player is told on screen that pictures are saved.
- **AMD graphics cards only.** On other cards there are no pictures; the report says so, and it does not count against the player. Only one program at a time can use this function of the driver, so there are also no pictures while another recorder uses it (for example AMD's own).
- Tried with a real hidden window on a Radeon RX 7600: it was missing in a normal screenshot and visible in the picture. Speed, measured with a full-screen 3D test page and a running screen recording: at most one skipped frame per picture (8.5 ms at 240 FPS), and no break in the recording. Not measured in Roblox.
- The pictures are taken by a small program of its own that the script starts and ends. A driver that crashes or hangs cannot stop the checks. It never touches Roblox.
- New findings: a picture was changed or deleted after it was taken, and the pictures stopped before the match was over.

# REC Rules V12.3.15: a click on the empty window no longer stops the start (build 2026-12-25d)

Tests: 566 of 566 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6. **Not run yet from start to end: this version as Administrator.** The checks are the same as in V12.3.11.

- V12.3.13 only helped when the click came after the first line of text. A click on the still empty window held the script before that. The script now deals with a click before it writes anything itself, and keeps doing so for the first seconds. Tried in real console windows with the click on the empty window, after 0.3 seconds and after 1 second: the menu came each time, and V12.3.14 stayed stuck.

# REC Rules V12.3.14: Enter starts the reinstall (build 2026-12-25c)

Tests: 566 of 566 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (1 new, 1 rewritten). **Not run yet from start to end: this version as Administrator.** The checks are the same as in V12.3.11.

- Tier 2 and 3: the player presses Enter to reinstall Roblox instead of typing REINSTALL. Typing the word still works. STOP or CANCEL stops, and anything else asks again.
- Keys pressed before the question is on the screen are thrown away, so an extra Enter from an earlier step does not start the reinstall.

# REC Rules V12.3.13: the menu opens without an extra Enter (build 2026-12-25b)

Tests: 565 of 565 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (1 new). **Not run yet from start to end: this version as Administrator.** The checks are the same as in V12.3.11.

- A click in the new window while it was still loading held the script until Enter was pressed, so the menu did not appear. Selecting by mouse is now switched off before anything else is loaded, and a selection that was already made is ended by the script. Tried in a real console window that was frozen on purpose: V12.3.12 stays frozen, this version shows its menu.
- The window shows "Loading REC Rules" at once instead of staying empty for about 3 seconds.

# REC Rules V12.3.12: start it with one PowerShell command (build 2026-12-25a)

Tests: 564 of 564 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (3 new). **Not run yet: this version as Administrator.** The checks are the same as in V12.3.11.

- `irm https://raw.githubusercontent.com/workingtelegram/rec-rules/main/run.ps1 | iex` starts the newest version. The command stays the same for every version. `run.ps1` downloads the script, compares its SHA-256 with the published one, and opens it as Administrator in a new Windows PowerShell window. A file that differs is deleted and not started. It also works from PowerShell 7, and without opening PowerShell as Administrator first.
- The script runs from a file, so the report still shows the SHA-256 of the script that ran.
- This start command, and the one in the league's older instructions, are no longer listed as a suspicious line in the PowerShell history. The script still had the address of an older project there.
- L1.cmd, L2.cmd and L3.cmd work as before.

# REC Rules V12.3.11: false alarms and buried findings from a real Tier 2 package (build 2026-12-24g)

Tests: 561 of 561 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (6 new). Practice runs of all three tiers went through to the ZIP. The records of the real package were replayed through the new code. **Not run yet: this version as Administrator.**

False alarms fixed:
- Proton VPN, Proton Drive and Proton Mail were shown as signed "through a root certificate that was added to this PC by hand" (since 12.3.9), one of them as a strong concern, and Proton VPN was not accepted as an allowed VPN. Windows can trust a public root without listing it in its store, and the check took that for a hand-added one. Now only a root that really is in one of the stores for added roots counts. A hand-added root is still flagged.
- NVIDIA's nvcontainer.exe carries Microsoft's hardware signature instead of NVIDIA's own and was shown as a false identity. It is accepted in NVIDIA's own folder under Program Files. The same file elsewhere, unsigned, or naming another maker is still flagged. The same goes for AMD.

Findings that were buried:
- Lag switches (clumsy) have a flag of their own with every run date. A run that has no date gets it from the Windows record of its network driver (WinDivert). During the check: strong concern. In the 30 days before: review first. Older, or only an archive: review.
- The WinDivert driver loaded from a user or temporary folder without a known tool is a lead.
- Colorbot files that were downloaded or opened are named as cheat files. Before, they were only in the list of deleted downloads.

# REC Rules V12.3.10: three more checks found by comparing with other screenshare tools (build 2026-12-24f)

Tests: 555 of 555 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (9 new). Practice runs of all three tiers went through to the ZIP. The new checks were also run on the test PC's real records: no false alarms. Nothing changes on the player's screen, and no step is added. **Not run yet: this version as Administrator.**

- Search and file-dialog history. Windows remembers what was typed into the File Explorer search box, which files were picked in Open and Save windows (and by which program), and the recently opened files list, even after the files are deleted. A cheat, executor or injector name in any of them is a lead. Read in the background in about a second.
- Records that were switched off or wiped:
  - The services that write the records (Event Log, the Windows 11 launch list, BAM). Already off is a missing source, as before for Prefetch. Stopped while the check runs is tampering. No Event Log service at all is tampering.
  - The Event Log service starting again without Windows starting (stopped by hand, or crashed). A lead.
  - A file-change journal (USN) much younger than the Windows installation, so it was deleted and created again in the last 30 days. A lead. Deleted during the check was already reported.
  - A live test of the event log: the check starts a tiny PowerShell, which Windows always writes to its log. If the entry never appears, event logging may be frozen (a known trick that pauses it without stopping the service). A lead. A full log that keeps its old records is a missing source instead. About a third of a second.
- Cleaning tools (CCleaner, BleachBit, PrivaZer, USBOblivion, SDelete and similar) found in Prefetch or the program history. Run during the check: tampering. In the day before: a lead. In the week before: a note. Many people run them to free space, so a run alone is never proof.

# REC Rules V12.3.9: four new checks and a calmer screen (build 2026-12-24e)

Tests: 546 of 546 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (16 new). Practice runs of all three tiers went through to the ZIP. **Not run yet: this version as Administrator.**

New checks (ideas taken from another league's scanner and written anew; none of its code is used):
- Windows hidden from screen recording. A window can ask Windows to leave it out of screenshots and recordings, which cheat menus do. Looked for at every scan and every 15 seconds during the match. A program nobody signed is a strong concern; a signed one (OBS, Zoom and password managers do this too) is a lead.
- A program that keeps listing the running programs (tasklist, wmic, Get-Process) six times or more. Cheat helpers do this to hide the moment a checker opens. The program behind the command windows is named. The script's own runs are left out.
- More history that stays after a cheat is deleted: the Windows 11 launch list (with times; it counts as a run), Amcache (Windows' list of programs, with SHA-1), folders opened in File Explorer, and Defender's own log files, which keep hacking-tool detections after Protection History is cleared. Amcache and the launch list are optional: when they cannot be read that is a note, not a gap.
- Signatures that only look valid: files signed with the two NVIDIA certificates whose secret key leaked in 2022, and chains that end in a root certificate added to the PC by hand, are no longer trusted. A loaded driver signed either way is a strong concern. On the test PC none of the 220 valid signatures was affected.
- Virtual game controller drivers (ViGEm, HidHide, vJoy) are a lead: they can turn mouse input into controller input with aim assist.

A calmer screen:
- The opening is a three-line header instead of the animated banner and loading bar (about 1.5 seconds shorter).
- The recording rules, what tier 2 and 3 change, and the list after the clean-up are shorter. Section titles are one line.
- The codes on camera are short: START CODE and END CODE are the first 16 characters of the fingerprints, in groups of 4. The full fingerprints are in the report files, and HOW_TO_VERIFY says how to compare them.

# REC Rules V12.3.8: clear words about the browser, fewer false alarms (build 2026-12-24d)

Tests: 530 of 530 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (12 new). **Not run yet: this version as Administrator, and Tier 3 as Administrator.**

- L2 and L3 say before the start that the browser closes too, and how to get the tabs back. L2 says when it can be opened again; L3 says to keep it closed until the match is over. The Discord messages and guides say the same.
- The player is no longer asked to close or explain background services, or to close a browser that L2 allows. Services are listed on a line of their own. Staff still get every one in the report.
- A program that ended by itself while it was being closed is no longer shown as "could not be closed".

False alarms from the first real Tier 2 run as Administrator (V12.3.6). The real case next to each one is still flagged, and has a test:
- Roblox's own copies of Windows files in memory, and Roblox running from a mapped copy of its own signed file, were shown as two strong concerns. They are now background information, but only when the address, build stamp, size and signature all fit. In that run 4 of the 7 addresses were in the report, and all 4 were Windows files; the other 3 were not recorded. A copy that does not fit stays a strong concern, and the report now names up to 6 of them.
- The OneDrive helper that Windows starts by itself, Microsoft download jobs without a command, signed programs in AppData\Roaming (Zoom), and one file with two names inside the same installed program folder are no longer flagged.
- A program that started after the clean-up but before the match is now described that way, not as "during the match".

# REC Rules V12.3.7: one double-click per level (build 2026-12-24c)

- `L1.cmd`, `L2.cmd` and `L3.cmd` start the script as Administrator with the level already chosen. Started without them, the script asks for the tier as before.
- New README, a short guide for players, and ready-made Discord messages for each level. The testing guide moved to `docs/TESTING.md`.
- The checks are the same as in V12.3.6.

# REC Rules V12.3.6: fixes after the first real run as Administrator (build 2026-12-24b)

Tests: 515 of 515 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6 (10 new). Practice runs of all three tiers went through to the ZIP. **Not run yet: this version as Administrator, and Tier 2 and 3 as Administrator.**

- A click inside the PowerShell window ("Select" in the title bar) no longer pauses the run. Selecting with the mouse is switched off for that window while the script runs, and put back at the end. In the real run such a click held the script up for almost a minute.
- The script waits up to 40 seconds for Roblox to close, tries again every 10 seconds, and says that it is still closing. Before, it gave up after 10 seconds and asked the player to close a game that was already closing. How long it took, or why it failed, is in the custody log.
- While the files are packed, the window shows which of the 4 steps is running.
- Packing is faster. The check of the finished ZIP took 21.6 seconds in the real run; on the same ZIP it now takes 0.7. The signatures of the Roblox files are read a few at a time and each folder is listed once. File fingerprints are read directly. The checks themselves and their results are the same.

# REC Rules V12.3.5: full review, installer fixed, fewer steps for the player (build 2026-12-24a)

Tests: 505 of 505 on Windows 11 with Windows PowerShell 5.1 and with PowerShell 7.4.6. The same tests on the old script and the old test file: 282 of 285. Practice runs of all three tiers on a real PC went through to the ZIP. **Not run yet: the whole script as Administrator, the real reinstall, and the checks on an open game.**

Roblox installer
- Most likely cause of "it never finishes" (found in the code and in reports by other Roblox users, not repeated here): the installer was started with administrator rights. Roblox can then install in Program Files (x86), while the script waited for it in the player's own folder. The wait also could not recognise a downloaded installer by its name. The installer is now started as the player, and both places are looked at.
- The wait looks at what really happens (is the installer still open, when was the last file written, is the install complete three times in a row) and stops early with the reason when the installer closes without installing. With a slow connection the player can give it 10 more minutes instead of starting again. A stalled download is broken off and tried again from the second address.
- Leftovers of an "all users" install are removed too. Programs that hold files open are closed first. A failed attempt no longer leaves flags behind when the next one succeeds.
- Logs and flag files are saved before the delete, with a list of anything that could not be copied, and are part of the upload.
- In the manual route an early Enter only asks again and says what is still missing.

Fewer steps for the player
- Autoruns, Device Manager, the program list and the Prefetch / Recent items folders are read by the script into report files. A window is shown on camera only when something is wrong. Staff can switch each window back on with `$global:ShowOnCamera`.
- Screens, virtual desktops, taskbar, Core isolation, the Store version of Roblox and launchers are checked at the very start, before anything is deleted.
- The script closes Roblox itself, and puts the finished ZIP on the clipboard.
- Typing STOP works at every question. A stopped or failed run still ends with one ZIP and with the settings put back.
- A short run code is shown at the start and the end and is in the report, so a recording and a report can be matched.

Settings are put back in more cases
- Closing the window with the X puts back the internet lock, the logging setting and the trace. After a crash or a power cut the next start does it.
- The 32-bit copy of the proxy setting is saved and put back as well. The player's own proxy and logging settings are restored as they were, on Windows in every language.

Honest players were wrongly flagged by
- Windows time corrections, Store apps, USB disks, graphics and RGB drivers, Roblox Studio files, old debugger records, normal firewall changes, clean copies of Windows files in memory, a web-design folder named "Bootstrap", and several more. All fixed.
- Windows set to Turkish, Thai, Arabic and other regions, where dates and letters were read wrongly.
- Two reports of the same finding with a different class, and real event records that were called "disagree".

Cheaters could get past
- Failed checks that looked like passed ones. A basic check that cannot be read now makes the result INCOMPLETE.
- Trust based on a word anywhere in a certificate, a folder or a file name. A maker is now recognised by the signer's own name.
- Checks that stopped at a limit without saying so (browser history, Roblox logs, programs, files unpacked from archives).
- A second screen that was there when the match began, a program that ran only for a moment, a local server on another address, and gaps in the live watch. All are now seen or reported.
- The one-desktop rule was never really measured. It is now.
- The flag check follows Roblox's list of allowed flags (September 2025) and also reads the game's own flag cache.

Live watch
- Rewritten. It looks at the screens first, keeps the start time and fingerprint of short-lived programs, and reports every gap. In a 30-second trial the longest pause between two looks was 1.7 seconds.

Evidence
- The SHA-256 of the script that ran is in the manifest and the custody log, also with `irm | iex`.
- The start fingerprint is compared with the one shown on camera. The outcome is the same in every report. Files that are in use, have very long names or cannot be written are named, and the package is still finished.
- Another folder is used when the Desktop is blocked or on a drive that is not connected.

Limits and choices
- The script stops when the window belongs to another Windows account than the one signed in, because it would check the wrong account.
- It does not run in the 32-bit PowerShell or in a window that was already used for another version.
- Roblox's own protection does not let other programs list the files it has loaded. That is noted and does not count against the player.

Tests
- 220 new tests. The tests no longer download anything, leave nothing behind in the window or on the Desktop, put every replaced function back after each test, and can be split over several windows (`-Part 1/6`).

# REC Rule V12.3.4: L2 speed, evidence kept in one zip, clearer results
- Also in this build: the Roblox REINSTALL confirmation no longer ends the run on a typo. It accepts REINSTALL in any case, asks again on anything else, and only CANCEL stops. The browser-reinstall prompt stops only on n, no or cancel.

Speed (L2)
- UAC level, Core isolation (Memory integrity, Stack protection, driver blocklist) and the Defender exclusions are read by the script. A window is shown on camera only when a value is not as expected, cannot be read, or (at match end) changed. What was read is in the custody record and in 00_SILENT_CHECKS.txt.
- Match end no longer repeats Autoruns or the hotkey step. UAC and Defender exclusions are compared silently with the start. The virtual desktop check is silent when the count can be read as one. Task Manager, tray icons and (Tier 3) Device Manager are unchanged.
- The script downloads the official Roblox installer, checks it is signed by Roblox Corporation, records its SHA-256 and starts it. If anything fails the browser download is used as before.
- Fastest compression everywhere; already compressed inner zips are stored. Every sealing phase is timed in the custody record ("Sealing phase time"), plus "Run timing" lines, so the next real run shows where time goes.
- Regex cache raised and flag lookups cached (not measured on Windows PowerShell 5.1).

Evidence
- The four copied folders (Prefetch and Recent items, start and end) stay as ordinary files inside the ONE package zip. Each file is hashed once when copied and listed, with its SHA-256, in EVIDENCE_FILE_LISTS/<folder>_FILES.csv. (A first draft of this version nested them in four inner zips; that layout is still in the script behind $global:EvidenceInnerZips = $true but is off.)
- 00_EVIDENCE_FILES.txt says what each folder is and where it sits in the zip. After sealing, the post-seal check compares every evidence file inside the finished package with its recorded SHA-256 (reusing the hashes it already took for the seal) and reports missing, changed or extra files by name. A folder that could not be copied or listed makes the result INCOMPLETE.

Results
- The result is COMPLIANT, REVIEW REQUIRED, INCOMPLETE or INVALID. The detailed outcome stays next to REVIEW REQUIRED. INVALID: Roblox was not open at DONE, or a different Roblox session was running at the end.
- RESULT block now shows passed / failed / skipped / unfinished counts and the evidence zip status. flags.txt has a START HERE section (rule breaks and possible cheat types first, then leads, then counts) and the flag block labels "Kind of flag" and "Overall class" say which one to go by.

Rules
- Roblox must be open at match start. There is no SKIP.

Bugs
- EVIDENCE_INDEX showed a different class from the rest of the report ("Investigative lead" vs "Possible Kernel Cheat"), which made the report quality check fail.
- Firewall check treated "no matching rules" as a failed read.
- Virtual desktop read stopped at the first registry key that had no value.
- Nearby Sharing settings that were read were marked Failed.

# Round 11 (build 2026-12-03f)

Not run (no PowerShell available when changed). Not run on Windows or PowerShell 5.1. Run tests/Test-RecRules-Fixes.ps1 first.

- **Roblox reinstall rewritten (L2/L3, and L1 after a launcher is removed).** The script deletes Roblox, opens roblox.com/download in the browser, and tells the player exactly what to click. It then waits by itself until the game program is on disk and the installer has stopped (3 checks in a row), checks the downloaded installer's signature when it can find it, and verifies the install.
  - Cause of the failure in testing: the old wait ended as soon as the Versions folder appeared, which happens at the START of the install, so the check ran on a half-installed Roblox and the run was ended.
  - A failed install no longer ends the run at once: the player can retry up to 3 times (Enter) or type STOP.
  - The FPS limit Roblox had before the delete is read and shown after the install (the reinstall resets it).
- **Autoruns:** no yes/no question. If it is not found, the download opens straight away with 2 steps, and the script waits for the file. The Autoruns step now lists exactly what to do (Agree, Everything tab, wait for Ready, scroll top to bottom).
- **End of run:** one clear banner: send ONLY the AC-FINDINGS zip file (named, highlighted in Explorer), not the folder or anything else. A stopped or crashed run now also ends with that one zip. The sealed inner zip path is no longer printed.
- **Wording:** removed "it does not mean you cheated" and the reinstall "Why" text. Player-facing text now gives instructions only.

# Round 10 (build 2026-12-03e)

Not run (no PowerShell available when changed). Not run on Windows.

- The RESULT block at the top of flags.txt now names the checks that did not finish (up to 6, then "and N more"), instead of only giving a count. Two tests added.

# Round 9 (build 2026-12-03d)

Tests: 14 new result-label tests added and the old ones updated to the new wording. **These were NOT run for this round** (no PowerShell was available when the change was made), so run tests/Test-RecRules-Fixes.ps1 before relying on it. Not run on Windows or PowerShell 5.1.

- **New result labels:** CLEAN, SUSPICIOUS, CHEATS FLAGGED, RULE BROKEN, INCOMPLETE. They replace Compliant, Investigation Inconclusive, Rule Violation Confirmed and Investigation Incomplete.
- **Rule breaks are separate from cheats.** A measured rule break (two screens, a banned launcher) is RULE BROKEN, never CHEATS FLAGGED. A cheat finding next to a rule break is CHEATS FLAGGED.
- **Order when more than one applies:** CHEATS FLAGGED, RULE BROKEN, INCOMPLETE, SUSPICIOUS, CLEAN. Every reason and any unfinished check is still listed.
- **Staff action line** under every result (for example "Review urgently before any penalty").
- **Tier 1 shows "L1: limited checks"** beside its result.
- **The result is no longer shown in the PowerShell window at all.** It is written only to the findings package: the top of flags.txt (a RESULT block), FINAL_OUTCOME.txt and 00_FLAGS_SUMMARY.txt.
- The RESULT block stays on the first line of flags.txt: later banners (report quality, outcome changed) go underneath it, and the block is refreshed just before sealing.
- The "postponed checks" prompt no longer says what the result will be.
- A stopped-run report (RUN-STOPPED-*.txt) is a local file and still shows the result; the window only says where it was saved.

# Round 8 (build 2026-12-03c)

Tests: 182 of 182 on Linux, PowerShell 7.4.6, Windows calls simulated. **Not run on Windows or PowerShell 5.1. The reinstall and program closing have never run on a real PC.** (The old "changes are off by default" test failed after the setting was turned on and was updated.)

- **No longer read-only.** Tiers 2 and 3 force a clean Roblox reinstall (player types REINSTALL; the verified installer then runs) and close unrecognised programs. Proxy lock and Registry Editor auto-open are back.
- Closing is looser: signed Logitech, Razer, Corsair, SteelSeries, Intel and Realtek programs are spared; Windows services are never closed or stopped; a program that is not what its name claims is left running and flagged.

Older entries below that say read-only describe earlier builds.

# Round 7 (build 2026-12-03b)

Tests: 177 of 177 on Linux, PowerShell 7.4.6, Windows calls simulated. **Not run on Windows or PowerShell 5.1.** (A new test failed first because an earlier test's stand-in was still loaded; the test was fixed.)

Simpler player screens in read-only mode:
- No proxy step is shown.
- Registry Editor address is copied to the clipboard with paste instructions.
- The technical "scan mode" text is no longer shown at the start.

# Round 6 (build 2026-12-03a)

Tests: 175 of 175 on Linux, PowerShell 7.4.6, Windows calls simulated. **Not run on Windows or PowerShell 5.1.** (One new test failed first because of a mistake in the test itself.)

- **Tier 2/3:** game memory read at match end is no longer run a second time after Roblox is closed, where it would read nothing and look completed.
- The player confirms recording was on before typing the command.
- PowerShell warning-level script blocks stay in the report as notes, not review items.
- Validly signed Logitech, Razer, Valve and Microsoft drivers in normal folders are leads, not "Possible Kernel Cheat", unless on the abused list or logged by Windows or Defender.
- Tier 2/3 reports add a list of running non-Microsoft drivers. It does not change the result.

# Round 5 (build 2026-12-02c)

Tests: 168 of 168 on Linux, PowerShell 7.4.6, Windows calls simulated. **Not run on Windows or PowerShell 5.1.** (One text-check test failed first after a wording change; the test was updated.)

- Microsoft Store Roblox must be uninstalled before the run continues.
- If the game open at match start has closed, crashed or reopened by the time DONE is typed, the player is told to restart the whole run. The result is incomplete.
- Tier 3: screen and phone recordings both go to YouTube (unlisted), links in ow-submissions. All tiers submit the ZIP and a link.

# Round 4 (build 2026-12-02b)

Tests: 161 of 161 on Linux, PowerShell 7.4.6, Windows calls simulated. **Not run on Windows or PowerShell 5.1.**

- **Roblox timing:** closed during setup (the script waits), opened at "OPEN ROBLOX NOW", kept open when DONE is typed for the game checks, then closed (the script waits) before the other checks and sealing. Game memory is now read before closing.
- **Instructions:** clearer tray, Registry Editor and join steps; numbered upload steps for ow-submissions and an unlisted YouTube link.
- **Step checks:** Registry Editor, Device Manager and Task Manager must be open about 5 seconds. One reminder, then recorded. Never blocks.
- **Match end:** Memory Integrity and proxy steps are not repeated.
- **Launchers:** the Windows Roblox play link must point to official Roblox, which also catches unnamed forks. The run stops after 3 failed checks.
- **USB:** a DLL loaded into Roblox from a removable drive is flagged even if signed.

# Round 3 (build 2026-12-02)

Tests: 147/147 on Linux, PowerShell 7.4.6, Windows calls simulated. **Not run on Windows or PowerShell 5.1, and not run start to finish.**

- **DLLs in Roblox:** a "roblox" folder name no longer skips checks. Only the real install with a Roblox or Microsoft signature is skipped. Signed DLLs in look-alike folders are flagged.
- **Writable Windows folders** (Temp, Tasks, Tracing, Debug and others): programs and files there are no longer skipped as "Windows". This can add new leads.
- **Report crash:** two lines that cut multi-line text no longer throw.
- **"Stream was not readable" red error:** the history scratch-file writes now fail quietly.
- **Alias flags:** PowerShell's own aliases are kept and not reported. New or re-pointed ones are still removed and reported.
- **Tutorials:** removed, with their tests.
- **Upload:** every tier makes one AC-FINDINGS-<time>.zip, selects it, and asks for it in ow-submissions plus an unlisted YouTube link.
- **Scan health:** failed report steps are now listed beside the check counts.
- **Build stamp:** shown at the start and in SCAN_HEALTH.txt.

Not done yet: Roblox open/close prompts, step checking, match-end repeats, vendor driver noise, closing-programs loosening (staff mode), sealing performance, macro flags.

# REC Rule V12.3.3: targeted fixes

The version number is unchanged. `$global:AllowSystemChanges` is still `$false`.
Detection rules and tier requirements were not changed. What decides the final outcome did change (see below).
**Not tested on Windows, Windows PowerShell 5.1, real Roblox or launchers, or for FPS.**

## Audit round
- **Proxy (staff setting):** the guard is told to release the lock before the restore. Before, it could re-apply the lock. A setting that cannot be read is never changed. Exit codes and the restored value are checked. A failed restore is reported, retried at exit, and shows the manual command.
- **Audit policy (staff setting):** restored before sealing, with the exit code checked. It is also restored when turning it on could not be confirmed.
- **Tracing:** each run uses its own session name. It no longer stops an existing `RecEtw` session.
- **Displays:** if no source can count screens, the answer is "unknown", not 1. The result is incomplete, no pass time is recorded and the display rule is not marked PASS. The end-of-match display scan has an error handler.
- **Session guard:** its records are copied after it finishes (10 s limit). A guard that failed to start, had died or did not finish now makes the result incomplete.
- **Errors and early stops:** a `RUN-STOPPED-*.txt` report is written to AC-FINDINGS after clean-up. It never reads as a pass. Run state is reset at the start of each run.
- **Players:** shorter prompts in plain English. `YES/NO` and `CANCEL` are accepted where relevant. `REINSTALL`, `INSTALL`, `DONE` and `SKIP` are unchanged.
- **Tutorials:** optional L1, L2 and L3 guides (Tier 1, 2, 3), offered before recording starts. They change and check nothing. Leaving one does not stop the run.

## Second round
- Allowed-program hits are for **staff review** (Inconclusive, rule shows REVIEW), not confirmed violations.
- Optional Windows records that are truly absent no longer block "Compliant". They are listed. Read errors still count.
- Heavier background checks also pause between files while Roblox is open. Paused time does not count against their time limits.
- A check cut off by its time limit, or a running-process check delayed into the match, makes the result incomplete.
- A background worker that will not stop is left behind instead of being waited on, including during packaging.

## First round
- Failed checks and measured display, desktop and security rule breaks can no longer end "Compliant". Unflagged first-priority observations give "Inconclusive".
- Failed, timed-out or unstarted background scans and failed report steps are recorded. The outcome file is refreshed before sealing.
- Prohibited launchers must be confirmed removed. Unconfirmed name matches are only recorded.
- Reinstall: old version folders, a running installer, an unreadable install, backup gaps and failed post-checks now fail with recovery steps.
- Two `Get-ChildItem -LiteralPath -Include` calls were replaced.
- Background file checks wait while Roblox is open. The end wait rises to 420 s when checks were held.
- **Malwarebytes removed** as a requirement and step. It is still recognised as security software if installed.
