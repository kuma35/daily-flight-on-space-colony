# Checks on the real Windows PC that GitHub Actions cannot do (items 1-5). ASCII only.
# Started by go.bat. Results: C:\dfsc_tools_results\<stamp>\ and copied to <share>\results\tools-<stamp>\
param([string]$Kit = "")
$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$Tools = "C:\dfsc_tools\daily-flight-tools"
$R = "C:\dfsc_tools_results\" + (Get-Date -Format "yyyyMMdd-HHmm")
New-Item -ItemType Directory -Force $R | Out-Null
Set-Location $Tools
$Report = "$R\report.md"
function Say($m) { Write-Host $m; Add-Content -Path $Report -Value $m -Encoding UTF8 }
function RunTool([string]$out, [string[]]$a) {
    # Run tools.bat python ... ; append the output to a file (UTF-8) and to the screen
    $o = & "$Tools\tools.bat" python @a 2>&1 | Out-String
    $code = $LASTEXITCODE
    Add-Content -Path $out -Value $o -Encoding UTF8
    Write-Host $o
    return $code
}

Say "# Windows check of the edit tools ($(Get-Date -Format s))"
Say ("- Windows: " + [System.Environment]::OSVersion.VersionString + " / PowerShell " + $PSVersionTable.PSVersion)
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$dev = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock" -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense
Say "- Administrator: $admin / Developer mode (1=on): $dev"

# ---- item 1: real Python and tools.bat ----
Say "`n## 1. Python and tools.bat"
$pyv = (& py -3 --version 2>&1 | Out-String).Trim()
$c1 = RunTool "$R\env.txt" @("--version")
Say "- py -3: $pyv"
Say ("- tools.bat python --version: exit code $c1 -> " + $(if ($c1 -eq 0) { "OK" } else { "NG" }))

# ---- item 2: where the tools put user:// ----
Say "`n## 2. user:// location (the game's folder is checked, the game itself is not run)"
$env:FLIGHT_USERDATA = $null
$env:FLIGHT_PLAY = $null
$c2 = RunTool "$R\slots-default.txt" @("tools\city_slots.py", "slots")
$gdir = "$env:APPDATA\Godot\app_userdata\Daily Flight on Space Colony"
$txt = Get-Content "$R\slots-default.txt" -Raw -Encoding UTF8
$same = $txt.Contains("$gdir\terrain")
Say "- tool prints the Godot default folder ($gdir): $same (exit code $c2)"
Say ("- that folder exists: " + (Test-Path $gdir))
Say "- NOT checked: the game reading a city put by the tool; zip-version run.bat (it points APPDATA into the zip)"

# ---- item 3: use without symlink privilege ----
Say "`n## 3. city_slots.py use when symlinks are not allowed"
$env:FLIGHT_USERDATA = "C:\dfsc_work\ud"
if (Test-Path $env:FLIGHT_USERDATA) { Remove-Item -Recurse -Force $env:FLIGHT_USERDATA }
$L = "$env:FLIGHT_USERDATA\terrain_library\t1"
New-Item -ItemType Directory -Force "$L\lod2" | Out-Null
Set-Content "$L\meta.json" '{"sector": 4, "axial_cells": 1, "angle_cells": 1}'
Set-Content "$L\height.f32" "xxxxxxxxxx"
Set-Content "$L\lod2\lod2.json" "{}"
$c3 = RunTool "$R\use-test.txt" @("tools\city_slots.py", "use", "t1")
$items = Get-ChildItem "$env:FLIGHT_USERDATA\terrain\t1" -Force -ErrorAction SilentlyContinue | Select-Object Name, LinkType | Out-String
Add-Content "$R\use-test.txt" $items -Encoding UTF8
Write-Host $items
$out3 = Get-Content "$R\use-test.txt" -Raw -Encoding UTF8
$warned = $out3.Contains([string][char]0x30B3 + [char]0x30D4 + [char]0x30FC + [char]0x306B)   # the word "copy" followed by ni (Japanese): the warning text
$linked = (Get-Item "$env:FLIGHT_USERDATA\terrain\t1\height.f32" -ErrorAction SilentlyContinue).LinkType
Say "- use exit code: $c3 / height.f32 LinkType: '$linked' (empty = a copy) / copy warning printed: $warned"
Say ("- expected: Administrator=False and Developer mode off -> a copy with the warning. This PC: Administrator=$admin, Developer mode=$dev")

# ---- item 4: use is refused while Godot runs ----
Say "`n## 4. use is refused while Godot is running"
$ans = Read-Host "Start Godot (the game or the editor) and leave it running, then press Enter (type s to skip)"
if ($ans -ne "s") {
    $c4 = RunTool "$R\godot-running.txt" @("tools\city_slots.py", "use", "t1")
    Say "- while Godot runs: exit code $c4 (expected: not 0, with a message that Godot is running)"
    Read-Host "Close Godot completely, then press Enter" | Out-Null
    $c4b = RunTool "$R\godot-closed.txt" @("tools\city_slots.py", "use", "t1")
    Say "- after Godot is closed: exit code $c4b (expected: 0)"
} else { Say "- skipped" }

# ---- item 5: a browser opens ----
Say "`n## 5. a page opens in the browser"
Set-Content "$R\wb.py" "import webbrowser`nprint(webbrowser.open('https://www.python.org/'))"
$bo = & "$Tools\tools.bat" python "$R\wb.py" 2>&1 | Out-String
$ans5 = Read-Host "Did a browser window open? (y/n)"
Say "- webbrowser.open returned: $($bo.Trim()) / a window opened (user): $ans5"

# ---- the end: copy results to the share ----
$env:FLIGHT_USERDATA = $null
Say "`n## Done: $R"
if ($Kit -ne "") {
    $share = Split-Path ($Kit.TrimEnd('\')) -Parent
    $dst = "Microsoft.PowerShell.Core\FileSystem::" + $share + "\results\tools-" + (Split-Path $R -Leaf)
    try { Copy-Item -Recurse $R $dst -ErrorAction Stop; Write-Host "Copied to $dst" }
    catch { Write-Host "COPY TO THE SHARE FAILED: $_ (copy $R by hand)" }
}
