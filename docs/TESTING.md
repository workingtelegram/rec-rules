# REC Rules V12.3.17: testing

This repo is for testing only. Do not use this script to decide real matches yet: Tier 3 has not been run as Administrator on a real PC, and Tier 2 only twice (see "Still to be tested").

## Status
- Automated tests: 575 of 575 passed on Windows 11 with Windows PowerShell 5.1, and 575 of 575 with PowerShell 7.4.6. The results are in `docs/test_results.json`.
- Practice runs on a real Windows 11 PC, without administrator rights and without starting a game: Tier 1, Tier 2 and Tier 3 went through all collection, report and ZIP steps. Upload size: about 2 MB (Tier 1) and 13 MB (Tier 2 and 3).
- First real run as Administrator (24 December 2026, Windows 11, Tier 1, version 12.3.5): it went through from the first question to the upload ZIP, the result was COMPLIANT, and the internet setting was put back. The match window was only 7 seconds long. The four problems seen in that run are fixed since 12.3.6.
- First real Tier 2 run as Administrator (24 December 2026, Windows 11, version 12.3.6): it finished. Roblox was deleted, downloaded, installed and checked in about 1 minute 20 seconds. The match window was 51 seconds. The result was REVIEW REQUIRED: some flags were true (a program outside the allowed list was open), some were false alarms, which 12.3.8 changes. That change has not been tried on an open game yet.
- Second real Tier 2 run as Administrator (24 December 2026, Windows 11, another PC, version 12.3.10, started with `L2.cmd`): it finished, with a match window of 15 minutes and every check completed. Every fingerprint in the package matched. It showed the false alarms and the buried findings that 12.3.11 changes.
- Results: COMPLIANT, REVIEW REQUIRED, INCOMPLETE or INVALID. They appear only in the findings package (top of flags.txt, FINAL_OUTCOME.txt), never in the PowerShell window.
- What changed: see the top of `CHANGELOG.md` in this folder.

### Still to be tested
- A whole run as Administrator in Tier 3, and any run as Administrator with version 12.3.11 or newer.
- The PowerShell command, `L1.cmd` and `L3.cmd` with the real Administrator question (`L2.cmd` worked).
- The reinstall of Roblox on other PCs and on a slow connection (it worked on two PCs).
- The changed checks of an open game (12.3.8 to 12.3.11), and the effect on FPS.
- The pictures from the graphics card (12.3.16) in a real match, on other AMD cards and on laptops with two graphics chips. NVIDIA and Intel cards get no pictures.
- Windows 10.

## Before you start
- Use a spare or clean Windows PC, not your main one.
- This build changes the PC: Tiers 2 and 3 delete and reinstall Roblox (Roblox Studio is in the same folder and goes too) and close unrecognised programs. Save your work first.
- Sign in to Windows with an administrator account. If you type the password of another account at the Administrator question, the script stops, because it would look at the wrong account.
- Check the script is unchanged. Expected SHA-256:
  `910F23A1EFE65263DE0A84F7BC78BCBE7E3A2A67AF94F7F5247E194E5DB226F1`
  In PowerShell: `Get-FileHash .\recrules_v12.3.17.ps1`
- Open `templates/REC-test-notes.txt` in Notepad and fill it in as you go. Write what actually happened, even if it looks wrong.

## How to run it
1. Open Windows PowerShell **as Administrator** (the blue one, without "(x86)" in its name).
2. Download the repo (Code > Download ZIP), extract it, and `cd` into the folder.
3. `Set-ExecutionPolicy -Scope Process Bypass`
4. `Get-ChildItem -Recurse | Unblock-File`
5. Run the tests (Test 1), then open a new Administrator window and run `.\recrules_v12.3.17.ps1`

Players start it with `L1.cmd`, `L2.cmd` or `L3.cmd` (see the README on the front page).

The one-line command in the README works too.

Every findings package holds the SHA-256 of the script that ran (00_MANIFEST.json and the custody log). If it is not the value above, the player ran something else.

## What the player does
1. Starts the recording, starts the script, types the tier, and answers YES.
2. Shows the run code on the recording. The same code comes back at the end and is in the report.
3. Tier 2 and 3: presses Enter to reinstall Roblox. The script deletes Roblox, downloads the installer from Roblox, checks that Roblox signed it, starts it and waits until the install is complete.
4. Joins the match when the script says so, shows Task Manager and the hidden icons by the clock once, and plays.
5. After the match: leaves Roblox open and types DONE.
6. Shows the codes, and sends the one AC-FINDINGS zip. The script has already copied it: Ctrl+V in Discord is enough.

The player can type STOP at any question. Settings are then put back, and one zip is still made. This also happens when the script stops because of an error. When the window is closed, or the PC loses power, the internet and logging settings are put back at once or at the next start of the script.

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
