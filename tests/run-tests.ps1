param(
 [Parameter(Mandatory=$true)][string]$MafiaJar,
 [string]$Java=(Get-Command java -ErrorAction Stop).Source
)
$ErrorActionPreference='Stop'
$testRepo=Split-Path $PSScriptRoot -Parent
$testRuntime=Join-Path $PSScriptRoot '.runtime'
$testJar=(Resolve-Path -LiteralPath $MafiaJar).Path
$null=New-Item -ItemType Directory -Force -Path $testRuntime,(Join-Path $testRuntime 'scripts')
Copy-Item (Join-Path $testRepo 'scripts\*.ash') (Join-Path $testRuntime 'scripts')
Copy-Item (Join-Path $PSScriptRoot '*Test.ash') (Join-Path $testRuntime 'scripts')
[IO.File]::WriteAllText((Join-Path $testRuntime 'stdin-empty'),'')
@('try; smmUtilsMechanicsTest','exit') | Set-Content (Join-Path $testRuntime 'scripts\zz_utils_tests.txt') -Encoding ascii
$testOut=Join-Path $testRuntime 'results.log'
$testErr=Join-Path $testRuntime 'errors.log'
$testProcess=Start-Process -FilePath $Java -ArgumentList '-Djava.awt.headless=true','-DuseCWDasROOT=true','-jar',('"'+$testJar+'"'),'--CLI','zz_utils_tests.txt' -WorkingDirectory $testRuntime -WindowStyle Hidden -PassThru -RedirectStandardInput (Join-Path $testRuntime 'stdin-empty') -RedirectStandardOutput $testOut -RedirectStandardError $testErr
if (-not $testProcess.WaitForExit(30000)) { Stop-Process -Id $testProcess.Id -Force; throw 'Offline utilities tests timed out' }
$testText=[IO.File]::ReadAllText($testOut)
if ($testProcess.ExitCode -ne 0 -or $testText -notmatch '(?m)^PASS smmUtilsMechanicsTest: [0-9]+ checks\s*$' -or $testText -match '(?m)^FAIL') {
 Get-Content $testOut -Tail 20
 throw 'Offline utilities tests failed'
}
($testText -split '\r?\n') | Where-Object {$_ -match '^PASS '}
