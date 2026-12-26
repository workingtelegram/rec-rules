# REC Rules V12.3.20: testing

This repo is for testing only. Do not use this script to decide real matches yet: Tier 3 has only been run as Administrator in read-only mode with a practice game, and Tier 2 only twice (see "Still to be tested").

## Status
- Automated tests: 659 of 659 passed on Windows 11 with Windows PowerShell 5.1, and 659 of 659 with PowerShell 7.4.6. The results are in `docs/test_results.json`.
- Practice runs on a real Windows 11 PC, without administrator rights and without starting a game: Tier 1, Tier 2 and Tier 3 went through all collection, report and ZIP steps. Upload size: about 2 MB (Tier 1) and 13 MB (Tier 2 and 3).
- First real run as Administrator (24 December 2026, Windows 11, Tier 1, version 12.3.5): it went through from the first question to the upload ZIP, the result was COMPLIANT, and the internet setting was put back. The match window was only 7 seconds long. The four problems seen in that run are fixed since 12.3.6.
- First real Tier 2 run as Administrator (24 December 2026, Windows 11, version 12.3.6): it finished. Roblox was deleted, downloaded, installed and checked in about 1 minute 20 seconds. The match window was 51 seconds. The result was REVIEW REQUIRED: some flags were true (a program outside the allowed list was open), some were false alarms, which 12.3.8 changes. That change has not been tried on an open game yet.
- Second real Tier 2 run as Administrator (24 December 2026, Windows 11, another PC, version 12.3.10, started with `L2.cmd`): it finished, with a match window of 15 minutes and every check completed. Every fingerprint in the package matched. It showed the false alarms and the buried findings that 12.3.11 changes.
- The new part of 12.3.19 on a real PC (25 December 2026, Windows 11): started as Administrator. Two empty slots and an unused network chip were really switched off and on again: 42 of 42 checks passed. Off and on took about 4 seconds each, and the internet stayed on. They also came back after the window was closed with the X and after the script was ended in Task Manager (within a second), at the next start after the script and its helper were both ended, and when Windows says that it shuts down (only that message was sent, the PC stayed on). A slot that another program switched on was found and switched off again. Then came a whole Tier 3 run in read-only mode, with a practice game window and a harmless made-up external cheat: it ended without an error after 5 and a half minutes, 0 of 96 checks were unfinished, the made-up cheat was reported as a strong concern, and the new checks flagged nothing else. After that run two small things were changed: a program of Windows that the script itself starts is no longer listed as a program outside the allowed list, and the Autoruns window, which only opens when the script cannot read the start-up list by itself, opens correctly again (tried with the real Autoruns).
- Results: COMPLIANT, REVIEW REQUIRED, INCOMPLETE or INVALID. They appear only in the findings package (top of flags.txt, FINAL_OUTCOME.txt), never in the PowerShell window.
- What changed: see the top of `CHANGELOG.md` in this folder.

### Still to be tested
- A whole run as Administrator in Tier 3 that changes settings, with the real game. The same for Tier 1 and 2 with version 12.3.11 or newer.
- The PowerShell command, `L1.cmd` and `L3.cmd` with the real Administrator question (`L2.cmd` worked).
- The reinstall of Roblox on other PCs and on a slow connection (it worked on two PCs).
- The changed checks of an open game (12.3.8 to 12.3.11), and the effect on FPS.
- The pictures from the graphics card (12.3.16) in a real match, on other AMD cards and on laptops with two graphics chips. NVIDIA and Intel cards get no pictures.
- Switching off the unused card slots (12.3.19) with a real DMA card, on other motherboards, and on laptops (there nothing should be switched off).
- The card slots after "Shut down" in the middle of a check, with Fast Startup on.
- The checks for external cheats and mouse boxes (12.3.19) against real ones, and their effect on FPS during a match.
- Windows 10.

## Before you start
- Use a spare or clean Windows PC, not your main one.
- This build changes the PC: Tiers 2 and 3 delete and reinstall Roblox (Roblox Studio is in the same folder and goes too), close unrecognised programs, and switch off card slots that nothing uses until the check ends. Save your work first.
- Sign in to Windows with an administrator account. If you type the password of another account at the Administrator question, the script stops, because it would look at the wrong account.
- Check the script is unchanged. Expected SHA-256:
  `059D3EF32519A9F24925E7CBCB23D8BFBFE790D2AD19BEDEEA0853447088D17B`
  In PowerShell: `Get-FileHash .\recrules_v12.3.20.ps1`
- Open `templates/REC-test-notes.txt` in Notepad and fill it in as you go. Write what actually happened, even if it looks wrong.

## How to run it
1. Open Windows PowerShell **as Administrator** (the blue one, without "(x86)" in its name).
2. Download the repo (Code > Download ZIP), extract it, and `cd` into the folder.
3. `Set-ExecutionPolicy -Scope Process Bypass`
4. `Get-ChildItem -Recurse | Unblock-File`
5. Run the tests (Test 1), then open a new Administrator window and run `.\recrules_v12.3.20.ps1`

Players start it with `L1.cmd`, `L2.cmd` or `L3.cmd` (see the README on the front page).

The one-line command in the README works too.

Every findings package holds the SHA-256 of the script that ran (00_MANIFEST.json and the custody log). If it is not the value above, the player ran something else.

## What the player does
1. Starts the recording, starts the script, types the tier, and answers YES.
2. Shows the run code on the recording. The same code comes back at the end and is in the report.
3. Tier 2 and 3: waits while Roblox is reinstalled by itself. The script deletes Roblox, downloads the installer from Roblox, checks that Roblox signed it, starts it and waits until the install is complete.
4. Joins the match when the script says so, shows Task Manager and the hidden icons by the clock once, and plays.
5. After the match: leaves Roblox open and types DONE.
6. Shows the codes, and sends the one AC-FINDINGS zip. The script has already copied it: Ctrl+V in Discord is enough.

The player can type STOP at any question. Settings and card slots are then put back, and one zip is still made. This also happens when the script stops because of an error. When the window is closed, or the PC loses power, the internet and logging settings and the card slots are put back at once or at the next start of the script. Restarting the PC (Restart, not Shut down) also brings the card slots back.

## For staff: steps on camera
The script now reads these things by itself, puts them in the report, and shows a window on the recording only when a value is wrong or cannot be read: the Autoruns list, Device Manager, the Prefetch and Recent items folders, the program list, UAC, Core isolation, Defender exclusions and virtual desktops.

To see a window every time, add its name to `$global:ShowOnCamera` near the top of the script, for example `@('Autoruns', 'Folders')`. The names are listed there. Changing the script changes its SHA-256, so write the new value here and in the README.

For the Autoruns list the script downloads Microsoft's own command-line version, checks Microsoft's signature, and removes it afterwards. By starting, the player accepts Microsoft's licence for it: https://learn.microsoft.com/sysinternals/license-terms

## Test 1: automated tests (about 1 to 3 minutes)
1. Open Windows PowerShell 5.1 (the blue one).
2. `Set-ExecutionPolicy -Scope Process Bypass`
3. `.\tests\Test-RecRules-Fixes.ps1`
4. Save the full output. Repeat in PowerShell 7 if installed.

The tests use stand-ins. They do not download, install or close anything.

## Test 2: real runs
Run Tier 1 first and send the results. Only then try Tier 2 and 3.
- Only press and type what the screen tells you.
- Note every confusing prompt and every red error, copied exactly.
- Note the final result in exact words and every reason listed.
- Malwarebytes should never be requested.

## Test 3: performance (Tier 2 or 3)
Same game, server and settings, with and without the script. Record average FPS and any stutter (PresentMon, or the Roblox FPS counter). Time the end-of-match wait.

To see FPS, no download is needed: in Roblox press Shift+F5 and read the numbers on your recording.

## Test 4: special cases (one at a time)
- Displays: one screen, two screens, a screen plugged in mid-match.
- Virtual desktops: a second one (Windows + Ctrl + D) during the match.
- Launchers: install Bloxstrap or Fishstrap; it should block you until removed. Also try typing CANCEL at that prompt.
- Failures: close the window halfway, press Ctrl+C, type STOP, disconnect the network. Check what is left in AC-FINDINGS on the Desktop, and that `netsh winhttp show proxy` shows the same as before.
- Card slots (Tier 2 and 3): with a card that nothing uses (a spare sound or capture card), once press Enter and once type KEEP. Then close the window halfway and look in Device Manager under System devices: no "PCI Express Root Port" may be switched off a few seconds later.
- Reinstall: a normal run, then one with an old Roblox version folder left behind, then one with Roblox Studio open.
- Tiers 2 and 3 change the PC by default (reinstall, closing programs). Use a disposable VM or spare PC.

## What to send back
1. Your filled-in REC-test-notes.txt
2. Full output of the automated tests
3. The AC-FINDINGS zip from each run
4. Screenshots of errors or confusing prompts
5. FPS numbers with and without the script

## Privacy
Results contain usernames, paths, installed programs and hashes. Send them only to the repo owner. Never post them publicly. Do not upload the ZIP to the real submissions channel.
