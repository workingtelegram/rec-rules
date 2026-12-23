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
