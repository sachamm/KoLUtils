param(
 [Parameter(Mandatory=$true)][string]$MafiaJar,
 [string]$Java=(Get-Command java -ErrorAction Stop).Source,
 # Optional JVM time zone, so the game-date checks also run away from UTC.
 [string]$TimeZone=''
)
$ErrorActionPreference='Stop'
$testRepo=Split-Path $PSScriptRoot -Parent
$testRuntime=Join-Path $PSScriptRoot '.runtime'
$testJar=(Resolve-Path -LiteralPath $MafiaJar).Path
$null=New-Item -ItemType Directory -Force -Path $testRuntime,(Join-Path $testRuntime 'scripts')
Copy-Item (Join-Path $testRepo 'scripts\*.ash') (Join-Path $testRuntime 'scripts')
Copy-Item (Join-Path $PSScriptRoot '*Test.ash') (Join-Path $testRuntime 'scripts')
[IO.File]::WriteAllText((Join-Path $testRuntime 'stdin-empty'),'')
@('ash print("SMM_TZ " + now_to_string("Z"))','try; smmUtilsMechanicsTest','try; smmAcquisitionAbortTest','exit') | Set-Content (Join-Path $testRuntime 'scripts\zz_utils_tests.txt') -Encoding ascii
$testOut=Join-Path $testRuntime 'results.log'
$testErr=Join-Path $testRuntime 'errors.log'
$jvmArgs=@('-Djava.awt.headless=true','-DuseCWDasROOT=true')
if ($TimeZone) { $jvmArgs+="-Duser.timezone=$TimeZone" }
$jvmArgs+=@('-jar',('"'+$testJar+'"'),'--CLI','zz_utils_tests.txt')
$testProcess=Start-Process -FilePath $Java -ArgumentList $jvmArgs -WorkingDirectory $testRuntime -WindowStyle Hidden -PassThru -RedirectStandardInput (Join-Path $testRuntime 'stdin-empty') -RedirectStandardOutput $testOut -RedirectStandardError $testErr
if (-not $testProcess.WaitForExit(30000)) { Stop-Process -Id $testProcess.Id -Force; throw 'Offline utilities tests timed out' }
$testText=[IO.File]::ReadAllText($testOut)
if ($testProcess.ExitCode -ne 0 -or $testText -notmatch '(?m)^PASS smmUtilsMechanicsTest: [0-9]+ checks\s*$' -or $testText -notmatch '(?m)^PASS smmAcquisitionAbortTest: [0-9]+ checks\s*$' -or $testText -match '(?m)^FAIL') {
 Get-Content $testOut -Tail 20
 throw 'Offline utilities tests failed'
}
# Prove the JVM ran in the requested zone: KoLmafia's own offset must match.
if ($TimeZone) {
 $zone=[TimeZoneInfo]::FindSystemTimeZoneById($TimeZone)
 $offset=$zone.GetUtcOffset([DateTimeOffset]::UtcNow)
 $expected=('{0}{1:hhmm}' -f ($(if ($offset -lt [TimeSpan]::Zero) {'-'} else {'+'})),$offset.Duration())
 if ($testText -notmatch "(?m)^SMM_TZ $([regex]::Escape($expected))\s*$") {
  Get-Content $testOut -Tail 20
  throw "KoLmafia did not run in $TimeZone (expected UTC offset $expected)"
 }
 "Time zone $TimeZone ($expected) confirmed"
}
($testText -split '\r?\n') | Where-Object {$_ -match '^PASS '}
