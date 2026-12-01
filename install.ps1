param(
  [switch]$Test,
  [switch]$BuildOnly,
  [switch]$NoLaunch,
  [switch]$Only,
  [switch]$Remove,
  [string]$InstallDir = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if ($Only -and $Remove) {
  throw "Cannot combine -Only and -Remove."
}

$PluginName     = "previous-episodes"
$PluginTitle    = "Previous Episodes"
$PatchName      = "previous-episodes.patch"
$UpstreamUrl    = if ($env:UPSTREAM_URL)    { $env:UPSTREAM_URL }    else { "https://github.com/ayman700-UX/VyseTV.git" }
$UpstreamBranch = if ($env:UPSTREAM_BRANCH) { $env:UPSTREAM_BRANCH } else { "main" }
$PatchRepoRaw   = if ($env:PATCH_REPO_RAW)  { $env:PATCH_REPO_RAW }  else { "https://raw.githubusercontent.com/2wnontop/vysetv-previous-episodes-plugin/main" }
$VyseDir        = if ($env:VYSE_DIR)        { $env:VYSE_DIR }        else { Join-Path $env:TEMP "VyseTV" }
$PluginsDir     = if ($env:VYSE_PLUGINS_DIR){ $env:VYSE_PLUGINS_DIR }else { Join-Path $env:LOCALAPPDATA "vysetv-plugins" }
$FlutterVersion = if ($env:FLUTTER_VERSION) { $env:FLUTTER_VERSION } else { "3.47.1" }
$FlutterDir     = if ($env:FLUTTER_DIR)     { $env:FLUTTER_DIR }     else { Join-Path $env:TEMP "flutter-$FlutterVersion" }

$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { "" }
$PatchFile = if ($env:PATCH_FILE) { $env:PATCH_FILE } elseif ($ScriptDir) { Join-Path $ScriptDir $PatchName } else { "" }

# Run external tools without Windows PowerShell 5.1 turning stderr progress lines into exceptions.
function Invoke-Native {
  param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [string[]]$Arguments = @(),
    [switch]$AllowFailure,
    [switch]$Quiet
  )
  $prev = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  try {
    if ($Quiet) {
      & $Exe @Arguments *> $null
    } else {
      & $Exe @Arguments
    }
    $code = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $prev
  }
  if (-not $AllowFailure -and $code -ne 0) {
    throw "Command failed (exit $code): $Exe $($Arguments -join ' ')"
  }
  return $code
}

function Refresh-Path {
  $machine = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
  $user    = [System.Environment]::GetEnvironmentVariable("Path", "User")
  $env:Path = "$machine;$user"
}

function Find-ExistingInstall {
  $regKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{7C1E5B0A-3D4F-4E86-9B2A-51F0C8D2A6E3}_is1"
  if (Test-Path $regKey) {
    $loc = (Get-ItemProperty -Path $regKey -ErrorAction SilentlyContinue).InstallLocation
    if ($loc) {
      $clean = $loc.TrimEnd('\')
      if (Test-Path (Join-Path $clean "vyse_tv.exe")) { return $clean }
    }
  }
  $candidates = @(
    (Join-Path $env:LOCALAPPDATA "Programs\VyseTV"),
    (Join-Path $env:LOCALAPPDATA "VyseTV"),
    (Join-Path $env:ProgramFiles "VyseTV")
  )
  foreach ($dir in $candidates) {
    if (Test-Path (Join-Path $dir "vyse_tv.exe")) {
      return $dir
    }
  }
  return (Join-Path $env:LOCALAPPDATA "Programs\VyseTV")
}

function Has-CppTools {
  $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
  if (-not (Test-Path $vswhere)) { return $false }
  $found = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
  if ($found) { return $true }
  $arm = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.ARM64 -property installationPath 2>$null
  return [bool]$arm
}

$LockFile = Join-Path $env:TEMP "vysetv-installer.lock"
if (Test-Path $LockFile) {
  $oldPid = (Get-Content $LockFile -ErrorAction SilentlyContinue | Select-Object -First 1)
  if ($oldPid -and (Get-Process -Id $oldPid -ErrorAction SilentlyContinue)) {
    throw "Another VyseTV plugin installer is already running (PID $oldPid). Wait for it to finish and try again."
  }
  Remove-Item $LockFile -Force -ErrorAction SilentlyContinue
}
Set-Content -Path $LockFile -Value $PID -Encoding Ascii

$TargetDir = if ($InstallDir) { $InstallDir } else { Find-ExistingInstall }

Write-Host "VyseTV $PluginTitle Installer (Windows)"
Write-Host "  Target folder: $TargetDir"
Write-Host "  User data:     untouched"
Write-Host ""

$TempPatch = $null
try {
  # 1. Git
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
      throw "Git is not installed and winget is unavailable. Install Git from https://git-scm.com/download/win and re-run."
    }
    Write-Host "Git not found, installing via winget..."
    Invoke-Native "winget" @("install", "--id", "Git.Git", "-e", "--source", "winget", "--accept-source-agreements", "--accept-package-agreements")
    Refresh-Path
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
      throw "Git was installed, but PATH needs a fresh terminal. Close and reopen PowerShell, then re-run."
    }
  }

  # 2. Visual Studio C++ Build Tools
  if (-not (Has-CppTools)) {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
      throw "Visual Studio C++ Build Tools are required. Install Visual Studio Build Tools with 'Desktop development with C++' and re-run."
    }
    Write-Host "Visual Studio C++ Build Tools not found, installing via winget (this may take a few minutes)..."
    Invoke-Native "winget" @(
      "install", "--id", "Microsoft.VisualStudio.2022.BuildTools", "-e", "--source", "winget",
      "--accept-source-agreements", "--accept-package-agreements",
      "--override", "--quiet --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
    )
    Refresh-Path
  }

  # 3. Flutter 3.47.1 (VyseTV's patched Windows engine requires this exact version)
  if ($env:FLUTTER_BIN -and (Test-Path $env:FLUTTER_BIN)) {
    $FlutterBin = $env:FLUTTER_BIN
    $env:Path = "$(Split-Path -Parent $FlutterBin);$env:Path"
  } else {
    if (-not (Test-Path (Join-Path $FlutterDir "bin\flutter.bat"))) {
      Write-Host "Downloading Flutter $FlutterVersion to $FlutterDir..."
      Invoke-Native "git" @("clone", "--depth", "1", "--branch", $FlutterVersion, "https://github.com/flutter/flutter.git", $FlutterDir)
    }
    $env:Path = "$(Join-Path $FlutterDir 'bin');$env:Path"
    $FlutterBin = Join-Path $FlutterDir "bin\flutter.bat"
  }

  # 4. Sync plugin registry so installing one plugin never wipes out another
  New-Item -ItemType Directory -Path $PluginsDir -Force | Out-Null
  if ($Remove) {
    Remove-Item (Join-Path $PluginsDir "$PluginName.patch") -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $PluginsDir "$PluginName.url") -Force -ErrorAction SilentlyContinue
  } else {
    if (-not $PatchFile -or -not (Test-Path $PatchFile)) {
      $TempPatch = Join-Path $env:TEMP "vyse-$PluginName-$([guid]::NewGuid().ToString('N')).patch"
      Write-Host "Downloading $PatchName..."
      Invoke-WebRequest -UseBasicParsing -Uri "$PatchRepoRaw/$PatchName" -OutFile $TempPatch
      $PatchFile = $TempPatch
    }
    if (-not $Only) {
      $stage = Join-Path $PluginsDir ".$PluginName.$([guid]::NewGuid().ToString('N')).tmp"
      Copy-Item -Path $PatchFile -Destination $stage -Force
      Move-Item -Path $stage -Destination (Join-Path $PluginsDir "$PluginName.patch") -Force
      Set-Content -Path (Join-Path $PluginsDir "$PluginName.url") -Value "$PatchRepoRaw/$PatchName" -Encoding Ascii
    }
  }

  # Refresh other saved plugins if online (keep local copy on network failure)
  if (-not $Only) {
    Get-ChildItem -Path $PluginsDir -Filter "*.url" -ErrorAction SilentlyContinue | ForEach-Object {
      $otherName = [System.IO.Path]::GetFileNameWithoutExtension($_.Name)
      if ($otherName -ne $PluginName) {
        $otherUrl = (Get-Content $_.FullName -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($otherUrl) {
          $stage = Join-Path $PluginsDir ".$otherName.$([guid]::NewGuid().ToString('N')).tmp"
          try {
            Invoke-WebRequest -UseBasicParsing -Uri $otherUrl.Trim() -OutFile $stage
            if ((Get-Item $stage).Length -gt 0) {
              Move-Item -Path $stage -Destination (Join-Path $PluginsDir "$otherName.patch") -Force
            } else {
              Remove-Item $stage -Force -ErrorAction SilentlyContinue
            }
          } catch {
            Remove-Item $stage -Force -ErrorAction SilentlyContinue
          }
        }
      }
    }
  }

  $ActivePatches = @()
  if ($Only) {
    $ActivePatches = @($PatchFile)
  } else {
    $ActivePatches = @(Get-ChildItem -Path $PluginsDir -Filter "*.patch" -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { $_.FullName })
  }

  # Clone or update upstream VyseTV with LF line endings so git apply matches cleanly
  if (Test-Path (Join-Path $VyseDir ".git")) {
    Write-Host "Updating VyseTV source in $VyseDir..."
    Invoke-Native "git" @("-C", $VyseDir, "config", "core.autocrlf", "false") -Quiet
    Invoke-Native "git" @("-C", $VyseDir, "reset", "--hard", "HEAD") -Quiet
    Invoke-Native "git" @("-C", $VyseDir, "clean", "-fd", "lib/", "test/") -Quiet
    Invoke-Native "git" @("-C", $VyseDir, "fetch", "origin", $UpstreamBranch)
    Invoke-Native "git" @("-C", $VyseDir, "checkout", $UpstreamBranch)
    Invoke-Native "git" @("-C", $VyseDir, "reset", "--hard", "origin/$UpstreamBranch")
  } else {
    Write-Host "Cloning VyseTV source to $VyseDir..."
    Invoke-Native "git" @("-c", "core.autocrlf=false", "clone", "--branch", $UpstreamBranch, $UpstreamUrl, $VyseDir)
  }

  $ServerConfig = Join-Path $VyseDir "lib\data\server_config.dart"
  $ServerConfigExample = Join-Path $VyseDir "lib\data\server_config.example.dart"
  if (-not (Test-Path $ServerConfig) -and (Test-Path $ServerConfigExample)) {
    Copy-Item $ServerConfigExample $ServerConfig
  }

  if ($ActivePatches.Count -eq 0) {
    Write-Host "Building clean upstream VyseTV (no plugins active)..."
  } else {
    Write-Host "Applying plugins ($($ActivePatches.Count)):"
    foreach ($p in $ActivePatches) {
      $pName = [System.IO.Path]::GetFileNameWithoutExtension($p)
      Write-Host "  + $pName"
      $checkCode = Invoke-Native "git" @("-C", $VyseDir, "apply", "--check", "--whitespace=nowarn", $p) -AllowFailure -Quiet
      if ($checkCode -eq 0) {
        Invoke-Native "git" @("-C", $VyseDir, "apply", "--whitespace=nowarn", $p)
      } else {
        $mergeCode = Invoke-Native "git" @("-C", $VyseDir, "apply", "--3way", "--whitespace=nowarn", $p) -AllowFailure
        if ($mergeCode -ne 0) {
          throw "Plugin '$pName' could not apply cleanly against the current VyseTV source. Re-run with -Only or remove $p and retry."
        }
        Write-Host "    (merged with 3-way)"
      }
      Invoke-Native "git" @("-C", $VyseDir, "add", "-A") -Quiet
    }
    Invoke-Native "git" @("-C", $VyseDir, "reset", "-q") -Quiet
  }

  Push-Location $VyseDir
  try {
    Write-Host "Installing VyseTV's patched Windows Flutter engine..."
    Invoke-Native $FlutterBin @("precache", "--windows")

    $EngineScript = Join-Path $VyseDir "windows\tool\install-patched-engine.ps1"
    if (Test-Path $EngineScript) {
      & $EngineScript
      if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw "install-patched-engine.ps1 failed." }
    }

    Invoke-Native $FlutterBin @("pub", "get")

    if ($Test) {
      $statusLines = & git status --porcelain test/
      $testFiles = @($statusLines | ForEach-Object { ($_ -split '\s+')[-1] } | Where-Object { $_ -like '*_test.dart' })
      if ($testFiles.Count -gt 0) {
        Write-Host "Running plugin tests ($($testFiles.Count))..."
        Invoke-Native $FlutterBin (@("test") + $testFiles)
      }
    }

    Write-Host "Building VyseTV (Windows Release)..."
    Invoke-Native $FlutterBin @("build", "windows", "--release")
  } finally {
    Pop-Location
  }

  $Arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }
  $BuiltDir = Join-Path $VyseDir "build\windows\$Arch\runner\Release"
  if (-not (Test-Path (Join-Path $BuiltDir "vyse_tv.exe"))) {
    $FallbackDir = Join-Path $VyseDir "build\windows\x64\runner\Release"
    if (Test-Path (Join-Path $FallbackDir "vyse_tv.exe")) {
      $BuiltDir = $FallbackDir
    } else {
      throw "Build finished but vyse_tv.exe was not found in $BuiltDir."
    }
  }

  if ($BuildOnly) {
    Write-Host "Built: $BuiltDir"
    return
  }

  $procs = Get-Process -Name "vyse_tv" -ErrorAction SilentlyContinue
  if ($procs) {
    $procs | Stop-Process -Force -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 20; $i++) {
      if (-not (Get-Process -Name "vyse_tv" -ErrorAction SilentlyContinue)) { break }
      Start-Sleep -Milliseconds 500
    }
    Start-Sleep -Milliseconds 500
  }

  $BackupDir = $null
  if (Test-Path $TargetDir) {
    $BackupDir = "$TargetDir.backup.$([guid]::NewGuid().ToString('N').Substring(0,8))"
    Write-Host "Backing up existing VyseTV..."
    Move-Item -Path $TargetDir -Destination $BackupDir
  }

  try {
    Write-Host "Installing to $TargetDir..."
    New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    Get-ChildItem -Path $BuiltDir | Where-Object {
      $_.Extension -notin @(".lib", ".exp", ".pdb", ".ilk")
    } | ForEach-Object {
      Copy-Item -Path $_.FullName -Destination $TargetDir -Recurse -Force
    }

    if ($BackupDir) {
      Get-ChildItem -Path $BackupDir -Filter "unins000.*" -ErrorAction SilentlyContinue | ForEach-Object {
        Copy-Item -Path $_.FullName -Destination $TargetDir -Force
      }
    }

    $StartMenu = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\VyseTV.lnk"
    $WshShell = New-Object -ComObject WScript.Shell
    $Shortcut = $WshShell.CreateShortcut($StartMenu)
    $Shortcut.TargetPath = Join-Path $TargetDir "vyse_tv.exe"
    $Shortcut.WorkingDirectory = $TargetDir
    $Shortcut.Save()

    if ($BackupDir -and (Test-Path $BackupDir)) {
      Remove-Item -Path $BackupDir -Recurse -Force
      $BackupDir = $null
    }
  } catch {
    if ($BackupDir -and (Test-Path $BackupDir)) {
      if (Test-Path $TargetDir) { Remove-Item -Path $TargetDir -Recurse -Force -ErrorAction SilentlyContinue }
      Move-Item -Path $BackupDir -Destination $TargetDir -ErrorAction SilentlyContinue
      Write-Warning "Restored previous VyseTV install after error."
    }
    throw
  }

  if (-not $NoLaunch) {
    Start-Process -FilePath (Join-Path $TargetDir "vyse_tv.exe")
  }

  Write-Host "Done. VyseTV updated at $TargetDir."
} finally {
  if ($TempPatch -and (Test-Path $TempPatch)) {
    Remove-Item $TempPatch -Force -ErrorAction SilentlyContinue
  }
  if (Test-Path $LockFile) {
    Remove-Item $LockFile -Force -ErrorAction SilentlyContinue
  }
}
