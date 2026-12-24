# Runs the tigr_compute checks: dependency direction, no finalizers, interpreter, strict native
# host x64 (Windows or Linux, with the binary's own SHA-256 passed in as probe evidence), leak gate, and the
# ARM build-only gate (android-arm64 and android-armv7; nothing runs on a device).
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 [-Daomai daomai] [-Tensor ..\tigr_tensor] [-Commit <compiler commit>]
param(
    [string]$Daomai = 'daomai',
    [string]$Tensor = '',
    [string]$RuntimeRoot = '',
    [string]$Commit = '5f7ce8de068c6b6fd8d987b7be6a6a1393e9342c'
)
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
if ($Tensor -eq '') { $Tensor = Join-Path (Split-Path -Parent $root) 'tigr_tensor' }
$out = Join-Path $root 'out'
New-Item -ItemType Directory -Force $out | Out-Null
$paths = @('--path', '.', '--path', $Tensor)
if ($RuntimeRoot) { $paths += @('--path', $RuntimeRoot) }
$fail = 0
# The native gates build for and execute on the host: windows-x64, or linux-x64 elsewhere
# ($env:OS is set only on Windows, in Windows PowerShell 5.1 and pwsh alike).
$onWindows = $env:OS -eq 'Windows_NT'
$hostTarget = if ($onWindows) { 'windows-x64' } else { 'linux-x64' }
$exe = if ($onWindows) { '.exe' } else { '' }
function Check([string]$name, [bool]$ok) {
    if ($ok) { Write-Host "ok   $name" } else { Write-Host "FAIL $name"; $script:fail++ }
}

# One-way dependency: compute imports tensor; tensor never imports compute.
$reverse = Select-String -Path (Join-Path $Tensor 'tensor\*.tg') -Pattern '^\s*(from|import)\s+compute\b'
Check 'tensor does not import compute' ($null -eq $reverse)
$forward = Select-String -Path (Join-Path $root 'compute\*.tg') -Pattern '^\s*from\s+tensor\s+import'
Check 'compute imports tensor' ($null -ne $forward)
$dels = Select-String -Path (Join-Path $root 'compute\*.tg'), (Join-Path $root 'tests\*.tg'), (Join-Path $Tensor 'tensor\*.tg') -Pattern '__del__'
Check 'no __del__ in compute, tests or tensor' ($null -eq $dels)

& $Daomai run @paths --strict --no-cache tests/test_compute.tg | Out-Host
Check 'interpreter tests' ($LASTEXITCODE -eq 0)

$test = Join-Path $out "test_compute$exe"
& $Daomai build tests/test_compute.tg @paths --strict --no-cache -o $test --target $hostTarget | Out-Host
Check 'native build' ($LASTEXITCODE -eq 0)
$sha = (Get-FileHash $test -Algorithm SHA256).Hash.ToLower()
Write-Host "test_compute$exe sha256 $sha"
$run = Join-Path $out 'native_run.txt'
# A binary that fails to start must not inherit the build's exit code.
$global:LASTEXITCODE = -1
& $test $sha $Commit | Tee-Object -FilePath $run | Out-Host
Check 'native tests (with artifact evidence)' ($LASTEXITCODE -eq 0)
$line = (Select-String -Path $run -Pattern '^CAPABILITY_JSON ').Line
$capability = Join-Path $out "capability-$hostTarget.json"
if ($line) { $line.Substring(16) | Set-Content -Encoding ascii $capability }
Check 'capability JSON parses' ($null -ne ($line) -and $null -ne ((Get-Content $capability -Raw) | ConvertFrom-Json))
Check 'capability claims carry the binary SHA-256' ($null -ne $line -and $line.Contains($sha))

$leak = Join-Path $out "leak$exe"
& $Daomai build tests/leak_driver.tg @paths --strict --mem-stats --no-cache -o $leak --target $hostTarget | Out-Host
Check 'leak driver build' ($LASTEXITCODE -eq 0)
$live = @()
$released = $true
foreach ($n in 10, 1000) {
    $global:LASTEXITCODE = -1
    if ($onWindows) {
        # The runtime prints the mem line on stderr; cmd merges it into the captured text.
        $text = (cmd /c "`"$leak`" $n probe 2>&1" | Out-String)
    } else {
        $text = (& $leak $n probe | Out-String)
    }
    $code = $LASTEXITCODE
    Write-Host $text.Trim()
    if ($code -ne 0 -or $text -notmatch 'open_buffers 0 open_tensors 0 pending_fences 0') { $released = $false }
    if ($code -eq 0 -and $text -match 'live=(\d+)') { $live += [int]$Matches[1] } else { $live += -1 }
}
Check 'leak driver closes every buffer, tensor and fence after 10 and 1000 rounds' $released
if ($onWindows) {
    Check 'leak gate (live blocks equal for 10 and 1000 rounds, probe path included)' ($live[0] -ge 0 -and $live[0] -eq $live[1])
} else {
    # The linux-x64 back end does not implement --mem-stats, so there is no heap block count to compare.
    Write-Host 'NOT RUN heap block leak gate: it needs --mem-stats, which only windows-x64 binaries implement'
}

foreach ($target in 'android-arm64', 'android-armv7') {
    foreach ($entry in 'test_compute', 'leak_driver') {
        & $Daomai build "tests/$entry.tg" @paths --strict --no-cache --target $target -o (Join-Path $out "$entry-$target") | Out-Host
        Check "ARM-BUILD-GATE $entry $target" ($LASTEXITCODE -eq 0)
    }
}

if ($fail -gt 0) { Write-Host "FAILED: $fail check(s)"; exit 1 }
Write-Host 'all checks passed'
