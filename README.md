# REC Rules V12.3.4: testing

This repo is for testing only. Do not use this script to decide real matches yet.

## Status
- Automated tests: 182 passed in round 8 on Linux with PowerShell 7.4.6 (Windows calls simulated). Rounds 9 to 11 added result-label and reinstall tests that have not been run yet.
- Results: CLEAN, SUSPICIOUS, CHEATS FLAGGED, RULE BROKEN, INCOMPLETE. They appear only in the findings package (top of flags.txt, FINAL_OUTCOME.txt), never in the PowerShell window.
- NOT tested: Windows 10/11, Windows PowerShell 5.1, real Roblox, real launchers, the full script start to finish, or game performance (FPS).
- That is what this testing is for.

## Before you start
- Use a spare or clean Windows PC, not your main one.
- This build changes the PC: Tiers 2 and 3 delete and reinstall Roblox and close unrecognised programs. Save your work first.
- Check the script is unchanged. Expected SHA-256:
  `3A112DF77C38F556EE624F95444C12DF6E8FE2E22C119CBFCD315491C13B6C32`
  In PowerShell: `Get-FileHash .\recrules_v12.3.4.ps1`
- Open `templates/REC-test-notes.txt` in Notepad and fill it in as you go. Write what actually happened, even if it looks wrong.

## How to run it
1. Open Windows PowerShell **as Administrator**.
2. Download the repo (Code > Download ZIP), extract it, and `cd` into the folder.
3. `Set-ExecutionPolicy -Scope Process Bypass`
4. `Get-ChildItem -Recurse | Unblock-File`
5. Run the tests (Test 1), then `.\recrules_v12.3.4.ps1`

Separate test: `irm https://raw.githubusercontent.com/strafe45345/rec-rule-testing/main/recrules_v12.3.4.ps1 | iex`

## Test 1: automated tests (about 5 minutes)
1. Open Windows PowerShell 5.1 (the blue one).
2. `Set-ExecutionPolicy -Scope Process Bypass`
3. `.\tests\Test-RecRules-Fixes.ps1`
4. Save the full output. Repeat in PowerShell 7 if installed.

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
- Launchers: install Bloxstrap or Fishstrap; it should block you until removed. Also try typing CANCEL at that prompt.
- Failures: close the window halfway, press Ctrl+C, disconnect the network. Check what is left in AC-FINDINGS on the Desktop.
- Reinstall: a normal run, then one with an old Roblox version folder left behind.
- Tiers 2 and 3 now change the PC by default (reinstall, closing programs). Use a disposable VM or spare PC.

## What to send back
1. Your filled-in REC-test-notes.txt
2. Full output of the automated tests
3. The AC-FINDINGS folder from each run (report, flags, outcome, ZIP, and any RUN-STOPPED-*.txt)
4. Screenshots of errors or confusing prompts
5. FPS numbers with and without the script

## Privacy
Results contain usernames, paths, installed programs and hashes. Send them only to the repo owner. Never post them publicly. Do not upload the ZIP to the real submissions channel.
