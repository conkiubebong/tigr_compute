# Runs the tigr_compute checks: dependency direction, no finalizers, interpreter, strict native
# windows-x64 (with the binary's own SHA-256 passed in as probe evidence), leak gate, and the
# ARM build-only gate (android-arm64 and android-armv7; nothing runs on a device).
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 [-Daomai daomai] [-Tensor ..\tigr_tensor] [-Commit <compiler commit>]
param(
    [string]$Daomai = 'daomai',
    [string]$Tensor = '',
    [string]$RuntimeRoot = '',
    [string]$Commit = 'bbda5f51114ddeaa243a00de9cf9b83ccb71ca17',
    [switch]$SkipArm
)
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
if ($Tensor -eq '') { $Tensor = Join-Path (Split-Path -Parent $root) 'tigr_tensor' }
$out = Join-Path $root 'out'
New-Item -ItemType Directory -Force $out | Out-Null
$paths = @('--path', '.', '--path', $Tensor)
if ($RuntimeRoot) { $paths += @('--path', $RuntimeRoot) }
$fail = 0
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

& $Daomai build tests/test_compute.tg @paths --strict --no-cache -o "$out\test_compute.exe" --target windows-x64 | Out-Host
Check 'native build' ($LASTEXITCODE -eq 0)
$sha = (Get-FileHash "$out\test_compute.exe" -Algorithm SHA256).Hash.ToLower()
Write-Host "test_compute.exe sha256 $sha"
& "$out\test_compute.exe" $sha $Commit | Tee-Object -FilePath "$out\native_run.txt" | Out-Host
Check 'native tests (with artifact evidence)' ($LASTEXITCODE -eq 0)
$line = (Select-String -Path "$out\native_run.txt" -Pattern '^CAPABILITY_JSON ').Line
if ($line) { $line.Substring(16) | Set-Content -Encoding ascii "$out\capability-windows-x64.json" }
Check 'capability JSON parses' ($null -ne ($line) -and $null -ne ((Get-Content "$out\capability-windows-x64.json" -Raw) | ConvertFrom-Json))

& $Daomai build tests/leak_driver.tg @paths --strict --mem-stats --no-cache -o "$out\leak.exe" --target windows-x64 | Out-Host
Check 'leak driver build' ($LASTEXITCODE -eq 0)
$live = @()
foreach ($n in 10, 1000) {
    # The runtime prints the mem line on stderr; cmd merges it into the captured text.
    $text = (cmd /c "`"$out\leak.exe`" $n probe 2>&1" | Out-String)
    Write-Host $text.Trim()
    if ($text -match 'live=(\d+)') { $live += [int]$Matches[1] } else { $live += -1 }
}
Check 'leak gate (live blocks equal for 10 and 1000 rounds, probe path included)' ($live[0] -ge 0 -and $live[0] -eq $live[1])

if ($SkipArm) {
    Write-Host 'NOT RUN: Android ARM build gates (-SkipArm)'
} else {
    foreach ($target in 'android-arm64', 'android-armv7') {
        foreach ($entry in 'test_compute', 'leak_driver') {
            & $Daomai build "tests/$entry.tg" @paths --strict --no-cache --target $target -o "$out\$entry-$target" | Out-Host
            Check "ARM-BUILD-GATE $entry $target" ($LASTEXITCODE -eq 0)
        }
    }
}

if ($fail -gt 0) { Write-Host "FAILED: $fail check(s)"; exit 1 }
Write-Host 'all checks passed'
