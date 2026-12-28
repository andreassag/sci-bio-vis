<#
.SYNOPSIS
    Self-contained installer for Inkscape MCP (aravindev/inkscape_mcp) on Windows.
.DESCRIPTION
    Supports Windows PowerShell 5.1+ and PowerShell 7+.
    Configures Google Antigravity globally or per-project, using either native
    (uvx or dedicated Python venv) or containerized Docker Compose execution.
    Designed with an extensible client adapter layer for future MCP clients.
.EXAMPLE
    irm https://raw.githubusercontent.com/andreassag/setup-inkscape-mcp-tutorial/main/scripts/install.ps1 | iex
.EXAMPLE
    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/andreassag/setup-inkscape-mcp-tutorial/main/scripts/install.ps1))) -Mode container -Scope project -Yes
#>
param(
    [string]$Mode = '',
    [string]$Scope = '',
    [string]$Client = '',
    [string]$NativeMethod = '',
    [string]$VenvDir = '',
    [string]$ProjectDir = '',
    [string]$WorkspaceDir = '',
    [string]$Image = '',
    [string]$ServerName = '',
    [switch]$Yes,
    [switch]$NoInstallDeps,
    [switch]$DryRun,
    [switch]$Uninstall,
    [switch]$SkipVerify,
    [switch]$Force,
    [switch]$Help
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Constants & helpers
# ---------------------------------------------------------------------------
$DefaultClient = 'antigravity'
$SupportedClients = @('antigravity')
$DefaultNativeMethod = 'uvx'
$DefaultServerName = 'inkscape-mcp'
$DefaultGhcrImage = 'ghcr.io/andreassag/inkscape-mcp:latest'
$FallbackDockerHubImage = 'andreassag/inkscape-mcp:latest'

$IsPipedIex = [string]::IsNullOrEmpty($PSCommandPath)

function Write-Info  { param([string]$Msg) Write-Host "[INFO] $Msg" }
function Write-Ok    { param([string]$Msg) Write-Host "[OK]   $Msg" -ForegroundColor Green }
function Write-Warn  { param([string]$Msg) Write-Warning $Msg }
function Write-Err   { param([string]$Msg) Write-Host "[ERR]  $Msg" -ForegroundColor Red }

function Stop-Installer {
    param(
        [int]$Code = 1,
        [string]$Message = ''
    )
    if ($Message) { Write-Err $Message }
    if ($IsPipedIex) {
        if ($Message) { throw $Message }
        throw "Installer stopped with code $Code."
    }
    exit $Code
}

function Get-EnvValue {
    param([string]$Name)
    $val = [System.Environment]::GetEnvironmentVariable($Name)
    if ($null -eq $val) { return '' }
    return $val
}

function Test-Truthy {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $false }
    switch ($Value.Trim().ToLowerInvariant()) {
        '1'    { return $true }
        'true' { return $true }
        'yes'  { return $true }
        'y'    { return $true }
        'on'   { return $true }
        default { return $false }
    }
}

function Resolve-FullPath {
    param([string]$InputPath)
    if ([string]::IsNullOrWhiteSpace($InputPath)) { return (Get-Location).Path }
    $expanded = $InputPath
    if ($expanded -eq '~') {
        $expanded = $env:USERPROFILE
    } elseif ($expanded -like '~/*' -or $expanded -like '~\*') {
        $expanded = Join-Path $env:USERPROFILE $expanded.Substring(2)
    }
    return [System.IO.Path]::GetFullPath($expanded)
}

function Show-Help {
    @'
Inkscape MCP Installer (Windows PowerShell 5.1+ / 7+)

Usage:
  .\scripts\install.ps1 [OPTIONS]
  irm <raw-url>/scripts/install.ps1 | iex
  & ([scriptblock]::Create((irm <raw-url>/scripts/install.ps1))) [OPTIONS]

Options:
  -Mode <native|container>      Install mode: native host or Docker Compose container
  -Scope <global|project>       Config scope: global user config or project-local
  -Client <name>                Target MCP client (default: antigravity)
  -NativeMethod <uvx|venv>      Native Python runner (default: uvx)
  -VenvDir <path>               Venv location for -NativeMethod venv
                                (default: %LOCALAPPDATA%\inkscape-mcp\venv)
  -ProjectDir <path>            Project root for -Scope project (default: cwd)
  -WorkspaceDir <path>          Host dir mounted to /workspace in container mode
                                (project: project root; global: %USERPROFILE%\inkscape-workspace)
  -Image <ref>                  Container image reference
                                (default: ghcr.io/andreassag/inkscape-mcp:latest)
  -ServerName <name>            MCP server key under mcpServers (default: inkscape-mcp)
  -Yes                          Non-interactive: accept defaults & install native deps
  -NoInstallDeps                Check prerequisites only; never run package managers
  -DryRun                       Preview planned changes without writing files
  -Uninstall                    Remove MCP config entry and optionally compose/venv dir
  -SkipVerify                   Skip post-install pull / --help verification
  -Force                        Overwrite existing server entry without prompting
  -Help                         Show this help message and exit

Environment variable equivalents:
  INKSCAPE_MCP_MODE, INKSCAPE_MCP_SCOPE, INKSCAPE_MCP_CLIENT,
  INKSCAPE_MCP_NATIVE_METHOD, INKSCAPE_MCP_VENV_DIR, INKSCAPE_MCP_PROJECT_DIR,
  INKSCAPE_MCP_WORKSPACE_DIR, INKSCAPE_MCP_IMAGE, INKSCAPE_MCP_SERVER_NAME,
  INKSCAPE_MCP_YES, INKSCAPE_MCP_NO_INSTALL_DEPS, INKSCAPE_MCP_DRY_RUN,
  INKSCAPE_MCP_SKIP_VERIFY
'@ | Write-Host
}

if ($Help) {
    Show-Help
    if (-not $IsPipedIex) { exit 0 }
    return
}

# Seed unspecified options from environment variables
if (-not $Mode)         { $Mode = Get-EnvValue 'INKSCAPE_MCP_MODE' }
if (-not $Scope)        { $Scope = Get-EnvValue 'INKSCAPE_MCP_SCOPE' }
if (-not $Client)       { $Client = Get-EnvValue 'INKSCAPE_MCP_CLIENT' }
if (-not $NativeMethod) { $NativeMethod = Get-EnvValue 'INKSCAPE_MCP_NATIVE_METHOD' }
if (-not $VenvDir)      { $VenvDir = Get-EnvValue 'INKSCAPE_MCP_VENV_DIR' }
if (-not $ProjectDir)   { $ProjectDir = Get-EnvValue 'INKSCAPE_MCP_PROJECT_DIR' }
if (-not $WorkspaceDir) { $WorkspaceDir = Get-EnvValue 'INKSCAPE_MCP_WORKSPACE_DIR' }
$EnvImage = Get-EnvValue 'INKSCAPE_MCP_IMAGE'
$ImageCustom = (-not [string]::IsNullOrEmpty($Image)) -or (-not [string]::IsNullOrEmpty($EnvImage))
if (-not $Image)        { $Image = $EnvImage }
if (-not $ServerName)   { $ServerName = Get-EnvValue 'INKSCAPE_MCP_SERVER_NAME' }

$AssumeYes     = $Yes.IsPresent -or (Test-Truthy (Get-EnvValue 'INKSCAPE_MCP_YES'))
$NoInstall     = $NoInstallDeps.IsPresent -or (Test-Truthy (Get-EnvValue 'INKSCAPE_MCP_NO_INSTALL_DEPS'))
$IsDryRun      = $DryRun.IsPresent -or (Test-Truthy (Get-EnvValue 'INKSCAPE_MCP_DRY_RUN'))
$IsSkipVerify  = $SkipVerify.IsPresent -or (Test-Truthy (Get-EnvValue 'INKSCAPE_MCP_SKIP_VERIFY'))
$IsUninstall   = $Uninstall.IsPresent
$IsForce       = $Force.IsPresent

if (-not $Client)       { $Client = $DefaultClient }
if (-not $NativeMethod) { $NativeMethod = $DefaultNativeMethod }
if (-not $ServerName)   { $ServerName = $DefaultServerName }
if (-not $Image)        { $Image = $DefaultGhcrImage }
if (-not $VenvDir) {
    $localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $env:USERPROFILE 'AppData\Local' }
    $VenvDir = Join-Path $localApp 'inkscape-mcp\venv'
}

$Mode         = $Mode.Trim().ToLowerInvariant()
$Scope        = $Scope.Trim().ToLowerInvariant()
$Client       = $Client.Trim().ToLowerInvariant()
$NativeMethod = $NativeMethod.Trim().ToLowerInvariant()

# ---------------------------------------------------------------------------
# Prompt helpers
# ---------------------------------------------------------------------------
function Read-PromptLine {
    param(
        [string]$PromptMsg,
        [string]$DefaultVal = ''
    )
    $label = if ($DefaultVal) { "${PromptMsg} [${DefaultVal}]" } else { $PromptMsg }
    $reply = Read-Host -Prompt $label
    if ([string]::IsNullOrWhiteSpace($reply)) { return $DefaultVal }
    return $reply.Trim()
}

function Read-PromptConfirm {
    param(
        [string]$PromptMsg,
        [string]$DefaultAns = 'y'
    )
    $hint = if ($DefaultAns.ToLowerInvariant() -eq 'n') { '[y/N]' } else { '[Y/n]' }
    $reply = Read-PromptLine -PromptMsg "$PromptMsg $hint" -DefaultVal $DefaultAns
    return ($reply.ToLowerInvariant() -eq 'y' -or $reply.ToLowerInvariant() -eq 'yes')
}

function Read-PromptChoice {
    param(
        [string]$Header,
        [int]$DefaultIdx,
        [string[]]$Options
    )
    Write-Host ''
    Write-Host $Header
    for ($i = 0; $i -lt $Options.Count; $i++) {
        Write-Host ("  {0}) {1}" -f ($i + 1), $Options[$i])
    }
    while ($true) {
        $reply = Read-PromptLine -PromptMsg 'Select option' -DefaultVal ([string]$DefaultIdx)
        $parsed = 0
        if ([int]::TryParse($reply, [ref]$parsed) -and $parsed -ge 1 -and $parsed -le $Options.Count) {
            return $parsed
        }
        Write-Warn "Please enter a number between 1 and $($Options.Count)."
    }
}

# ---------------------------------------------------------------------------
# Client adapter layer (extend here for future MCP clients)
# ---------------------------------------------------------------------------
# To add a new client (e.g., claude-desktop, cursor, windsurf, vscode):
#   1. Add its identifier to $SupportedClients above.
#   2. Add a switch branch in Get-ClientConfigPath and Show-ClientPostInstallNotes.
function Test-SupportedClient {
    param([string]$ClientName)
    if ($SupportedClients -notcontains $ClientName) {
        Stop-Installer -Code 1 -Message ("Unsupported client '{0}'. Supported clients: {1}" -f $ClientName, ($SupportedClients -join ', '))
    }
}

function Get-ClientConfigPath {
    param(
        [string]$ClientName,
        [string]$ScopeName,
        [string]$ProjectPath
    )
    switch ($ClientName) {
        'antigravity' {
            if ($ScopeName -eq 'global') {
                $geminiDir = Join-Path $env:USERPROFILE '.gemini'
                $configDir = Join-Path $geminiDir 'config'
                return (Join-Path $configDir 'mcp_config.json')
            } else {
                $agentsDir = Join-Path $ProjectPath '.agents'
                return (Join-Path $agentsDir 'mcp_config.json')
            }
        }
        default {
            Stop-Installer -Code 1 -Message "No config path handler implemented for client '$ClientName'."
        }
    }
}

function Show-ClientPostInstallNotes {
    param(
        [string]$ClientName,
        [string]$ScopeName,
        [string]$ConfigPath
    )
    switch ($ClientName) {
        'antigravity' {
            Write-Info "Antigravity config: $ConfigPath"
            Write-Info "Reload/restart Antigravity App, IDE, or run '/mcp' in Antigravity CLI to connect."
            if ($ScopeName -eq 'project') {
                Write-Info 'Note: Workspace-level .agents\mcp_config.json requires Workspace Trust in Restricted Mode.'
            }
        }
    }
}

# ---------------------------------------------------------------------------
# File I/O helpers (UTF-8 without BOM, atomic write, timestamped backup)
# ---------------------------------------------------------------------------
function Write-Utf8NoBomAtomic {
    param(
        [string]$TargetPath,
        [string]$Content
    )
    $parent = Split-Path -Parent $TargetPath
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $tmpName = ".tmp.$([System.Guid]::NewGuid().ToString('N'))"
    $tmpPath = Join-Path $parent $tmpName
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $normalized = $Content.TrimEnd("`r", "`n") + "`n"
    [System.IO.File]::WriteAllText($tmpPath, $normalized, $utf8NoBom)
    Move-Item -LiteralPath $tmpPath -Destination $TargetPath -Force
}

function Backup-ConfigFile {
    param([string]$ConfigPath)
    if (Test-Path -LiteralPath $ConfigPath) {
        $ts = Get-Date -Format 'yyyyMMddHHmmss'
        $backupPath = "${ConfigPath}.bak.${ts}"
        Copy-Item -LiteralPath $ConfigPath -Destination $backupPath -Force
        Write-Ok "Backed up existing config to $backupPath"
    }
}

function Read-ConfigObject {
    param([string]$ConfigPath)
    if (-not (Test-Path -LiteralPath $ConfigPath)) {
        return [pscustomobject]@{}
    }
    $raw = [System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return [pscustomobject]@{}
    }
    try {
        $obj = $raw | ConvertFrom-Json
    } catch {
        Stop-Installer -Code 1 -Message "Existing config '$ConfigPath' is not valid JSON: $($_.Exception.Message)"
    }
    if ($null -eq $obj -or $obj -isnot [System.Management.Automation.PSCustomObject]) {
        Stop-Installer -Code 1 -Message "Existing config root in '$ConfigPath' must be a JSON object."
    }
    return $obj
}

function Test-ServerEntryExists {
    param(
        [string]$ConfigPath,
        [string]$Name
    )
    if (-not (Test-Path -LiteralPath $ConfigPath)) { return $false }
    $obj = Read-ConfigObject -ConfigPath $ConfigPath
    $serversProp = $obj.PSObject.Properties['mcpServers']
    if ($null -eq $serversProp -or $null -eq $serversProp.Value) { return $false }
    if ($serversProp.Value -isnot [System.Management.Automation.PSCustomObject]) { return $false }
    return ($null -ne $serversProp.Value.PSObject.Properties[$Name])
}

function Merge-McpServerConfig {
    param(
        [string]$ConfigPath,
        [string]$Operation, # 'set' | 'remove'
        [string]$Name,
        [string]$Command = '',
        [string[]]$CommandArgs = @(),
        [hashtable]$EnvMap = @{}
    )
    $obj = Read-ConfigObject -ConfigPath $ConfigPath
    $serversProp = $obj.PSObject.Properties['mcpServers']
    if ($null -eq $serversProp -or $null -eq $serversProp.Value) {
        $servers = [pscustomobject]@{}
        $obj | Add-Member -NotePropertyName 'mcpServers' -NotePropertyValue $servers -Force
    } elseif ($serversProp.Value -isnot [System.Management.Automation.PSCustomObject]) {
        Stop-Installer -Code 1 -Message "Existing 'mcpServers' field in '$ConfigPath' must be a JSON object."
    } else {
        $servers = $serversProp.Value
    }

    if ($Operation -eq 'set') {
        $entry = [ordered]@{
            command = $Command
            args    = @($CommandArgs)
        }
        if ($EnvMap -and $EnvMap.Count -gt 0) {
            $envOrdered = [ordered]@{}
            foreach ($k in ($EnvMap.Keys | Sort-Object)) {
                $envOrdered[$k] = [string]$EnvMap[$k]
            }
            $entry['env'] = $envOrdered
        }
        $entryObj = [pscustomobject]$entry
        if ($null -ne $servers.PSObject.Properties[$Name]) {
            $servers.PSObject.Properties.Remove($Name)
        }
        $servers | Add-Member -NotePropertyName $Name -NotePropertyValue $entryObj -Force
    } elseif ($Operation -eq 'remove') {
        if ($null -ne $servers.PSObject.Properties[$Name]) {
            $servers.PSObject.Properties.Remove($Name)
        }
    }

    return ($obj | ConvertTo-Json -Depth 10)
}

# ---------------------------------------------------------------------------
# Tool detection & dependency installation
# ---------------------------------------------------------------------------
function Find-CommandPath {
    param([string]$Name)
    $cmd = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return ''
}

function Find-InkscapeBin {
    $onPath = Find-CommandPath 'inkscape'
    if ($onPath) { return $onPath }

    $candidates = @()
    if ($env:ProgramFiles) {
        $candidates += (Join-Path $env:ProgramFiles 'Inkscape\bin\inkscape.exe')
    }
    $pf86 = [System.Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ($pf86) {
        $candidates += (Join-Path $pf86 'Inkscape\bin\inkscape.exe')
    }
    if ($env:LOCALAPPDATA) {
        $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\Inkscape\bin\inkscape.exe')
    }

    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ''
}

function Test-InkscapeVersion {
    param([string]$BinPath)
    try {
        $out = & $BinPath --version 2>$null | Select-Object -First 1
    } catch {
        $out = ''
    }
    if (-not $out) {
        Write-Warn "Could not determine Inkscape version from '$BinPath'."
        return
    }
    if ($out -match '(\d+)\.(\d+)') {
        $major = [int]$Matches[1]
        $minor = [int]$Matches[2]
        if ($major -lt 1 -or ($major -eq 1 -and $minor -lt 4)) {
            Write-Warn "Detected Inkscape ${major}.${minor} ($BinPath). Inkscape 1.4+ is recommended."
        } else {
            Write-Ok "Detected Inkscape ${major}.${minor} ($BinPath)"
        }
    } else {
        Write-Ok "Detected Inkscape: $out"
    }
}

function Find-DbusDaemonBin {
    $onPath = Find-CommandPath 'dbus-daemon'
    if ($onPath) { return $onPath }

    $candidates = @(
        'C:\msys64\mingw64\bin\dbus-daemon.exe',
        'C:\msys64\ucrt64\bin\dbus-daemon.exe',
        'C:\msys64\clang64\bin\dbus-daemon.exe'
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ''
}

function Find-UvxBin {
    $onPath = Find-CommandPath 'uvx'
    if ($onPath) { return $onPath }

    $candidates = @(
        (Join-Path $env:USERPROFILE '.local\bin\uvx.exe'),
        (Join-Path $env:USERPROFILE '.cargo\bin\uvx.exe')
    )
    if ($env:LOCALAPPDATA) {
        $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\uv\uvx.exe')
    }
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ''
}

function Find-PythonBin {
    $candidates = @()
    $cmds = Get-Command python -CommandType Application -ErrorAction SilentlyContinue
    if ($cmds) {
        foreach ($cmd in $cmds) { $candidates += $cmd.Source }
    }
    $pyLauncher = Find-CommandPath 'py'
    if ($pyLauncher) {
        try {
            $resolved = (& $pyLauncher -3 -c 'import sys; print(sys.executable)' 2>$null | Select-Object -First 1)
            if ($resolved) { $candidates += $resolved.Trim() }
        } catch { }
    }
    foreach ($c in $candidates) {
        if (-not $c) { continue }
        # Skip Microsoft Store alias stub and Inkscape's embedded Python
        if ($c -like '*\Microsoft\WindowsApps\*') { continue }
        if ($c -like '*\Inkscape\bin\python.exe') { continue }
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ''
}

function Test-ShouldInstallDeps {
    param([string]$Label)
    if ($NoInstall) { return $false }
    if ($IsDryRun) {
        Write-Info "[dry-run] Would offer to install: $Label"
        return $false
    }
    if ($AssumeYes) { return $true }
    return (Read-PromptConfirm -PromptMsg "Install $Label now?" -DefaultAns 'y')
}

function Install-NativeDeps {
    $inkBin = Find-InkscapeBin
    if (-not $inkBin) {
        Write-Warn 'Inkscape was not found.'
        $winget = Find-CommandPath 'winget'
        $choco = Find-CommandPath 'choco'
        if ($winget) {
            if (Test-ShouldInstallDeps 'Inkscape via winget (Inkscape.Inkscape)') {
                & $winget install --id Inkscape.Inkscape -e --accept-package-agreements --accept-source-agreements
                if ($LASTEXITCODE -ne 0) { Write-Warn "winget exited with code $LASTEXITCODE." }
            } else {
                Write-Info 'Install manually with: winget install --id Inkscape.Inkscape -e'
            }
        } elseif ($choco) {
            if (Test-ShouldInstallDeps 'Inkscape via Chocolatey (choco install inkscape)') {
                & $choco install inkscape -y
                if ($LASTEXITCODE -ne 0) { Write-Warn "choco exited with code $LASTEXITCODE." }
            } else {
                Write-Info 'Install manually with: choco install inkscape -y'
            }
        } else {
            Write-Info 'Install Inkscape 1.4+ manually from: https://inkscape.org/release/'
        }
    } else {
        Test-InkscapeVersion -BinPath $inkBin
    }

    # Check MSYS2 D-Bus (needed only for Live GUI Mode on Windows; guide-only)
    $dbusBin = Find-DbusDaemonBin
    if ($dbusBin) {
        Write-Ok "Found D-Bus daemon for Live GUI Mode: $dbusBin"
    } else {
        Write-Info 'Optional (for Live GUI Mode on Windows): MSYS2 dbus-daemon.exe was not found.'
        Write-Info '  To enable live canvas control, install MSYS2 (https://www.msys2.org/) and run:'
        Write-Info '    pacman -S mingw-w64-x86_64-dbus'
    }
}

function Install-UvIfNeeded {
    $uvxBin = Find-UvxBin
    if ($uvxBin) {
        Write-Ok "Found uvx: $uvxBin"
        return
    }
    Write-Warn 'Astral uv / uvx was not found.'
    $winget = Find-CommandPath 'winget'
    if ($winget) {
        if (Test-ShouldInstallDeps 'Astral uv via winget (astral-sh.uv)') {
            & $winget install --id astral-sh.uv -e --accept-package-agreements --accept-source-agreements
            if ($LASTEXITCODE -ne 0) { Write-Warn "winget exited with code $LASTEXITCODE." }
        } else {
            Write-Info 'Install manually with: winget install --id astral-sh.uv -e'
        }
    } else {
        if (Test-ShouldInstallDeps 'Astral uv via official PowerShell installer') {
            Invoke-RestMethod 'https://astral.sh/uv/install.ps1' | Invoke-Expression
        } else {
            Write-Info 'Install manually with: irm https://astral.sh/uv/install.ps1 | iex'
        }
    }
}

function Setup-PythonVenv {
    $pyBin = Find-PythonBin
    if (-not $pyBin) {
        Stop-Installer -Code 1 -Message 'Python 3.10+ (3.12+ recommended) is required for -NativeMethod venv. Install Python or use -NativeMethod uvx.'
    }
    $pyVer = (& $pyBin -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")' 2>$null | Select-Object -First 1)
    if ($pyVer -match '^(\d+)\.(\d+)$') {
        $major = [int]$Matches[1]
        $minor = [int]$Matches[2]
        if ($major -lt 3 -or ($major -eq 3 -and $minor -lt 10)) {
            Stop-Installer -Code 1 -Message "Python $pyVer found ($pyBin), but Python 3.10+ (3.12+ recommended) is required."
        } elseif ($major -eq 3 -and $minor -lt 12) {
            Write-Warn "Python $pyVer found ($pyBin). Python 3.12+ is recommended."
        } else {
            Write-Ok "Found Python $pyVer ($pyBin)"
        }
    }

    if ($IsDryRun) {
        Write-Info "[dry-run] Would create venv at '$VenvDir' and install 'inkscape-mcp'."
        return
    }

    $parent = Split-Path -Parent $VenvDir
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    Write-Info "Creating virtual environment at $VenvDir..."
    & $pyBin -m venv $VenvDir
    if ($LASTEXITCODE -ne 0) { Stop-Installer -Code $LASTEXITCODE -Message 'Failed to create virtual environment.' }

    $venvPip = Join-Path $VenvDir 'Scripts\pip.exe'
    & $venvPip install --upgrade pip
    & $venvPip install inkscape-mcp
    if ($LASTEXITCODE -ne 0) { Stop-Installer -Code $LASTEXITCODE -Message 'Failed to install inkscape-mcp into venv.' }
    Write-Ok "Installed inkscape-mcp into $VenvDir"
}

function Test-DockerPrereqs {
    $dockerBin = Find-CommandPath 'docker'
    if (-not $dockerBin) {
        Write-Err 'Docker was not found on PATH.'
        Write-Info 'Install Docker Desktop for Windows: https://docs.docker.com/desktop/setup/install/windows-install/'
        return $false
    }
    & $dockerBin compose version *> $null
    if ($LASTEXITCODE -ne 0) {
        Write-Err "'docker compose' (v2) is not available."
        Write-Info 'Ensure Docker Desktop is installed with Compose v2 enabled: https://docs.docker.com/compose/install/'
        return $false
    }
    Write-Ok "Found Docker and Docker Compose v2 ($dockerBin)"
    return $true
}

function Get-ComposeDirForScope {
    param(
        [string]$ScopeName,
        [string]$ProjectPath
    )
    if ($ScopeName -eq 'global') {
        $mcpDir = Join-Path $env:USERPROFILE '.mcp'
        return (Join-Path $mcpDir 'inkscape-mcp')
    }
    $mcpDir = Join-Path $ProjectPath '.mcp'
    return (Join-Path $mcpDir 'inkscape-mcp')
}

function Get-DockerComposeYaml {
    return @'
services:
  mcp:
    image: ${INKSCAPE_MCP_IMAGE:-ghcr.io/andreassag/inkscape-mcp:latest}
    stdin_open: true
    tty: false
    user: "${UID:-1000}:${GID:-1000}"
    environment:
      - HOME=/tmp
    volumes:
      - "${WORKSPACE_DIR:-.}:/workspace:rw"
    command: ["--mode", "stdio"]
'@
}

function Get-EnvFileContent {
    param(
        [string]$ImageRef,
        [string]$HostWorkspaceDir
    )
    $wsDocker = ($HostWorkspaceDir -replace '\\', '/') -replace '"', '\"'
    return @"
# Container image (default: GHCR; fallback: $FallbackDockerHubImage)
INKSCAPE_MCP_IMAGE=$ImageRef

# Container UID/GID (1000 matches the image's ubuntu user; Docker Desktop maps host permissions)
UID=1000
GID=1000

# Host directory mounted to /workspace inside the container
WORKSPACE_DIR="$wsDocker"
"@
}

# ---------------------------------------------------------------------------
# Uninstall flow
# ---------------------------------------------------------------------------
function Invoke-Uninstall {
    Test-SupportedClient -ClientName $Client

    if (-not $Scope) {
        if ($AssumeYes) {
            $Scope = 'global'
        } else {
            $globalPath = Get-ClientConfigPath -ClientName $Client -ScopeName 'global' -ProjectPath ''
            $choice = Read-PromptChoice -Header 'Which scope do you want to uninstall from?' -DefaultIdx 1 -Options @(
                "Global ($globalPath)",
                'Project-specific (<project>\.agents\mcp_config.json)'
            )
            $Scope = if ($choice -eq 1) { 'global' } else { 'project' }
        }
    }
    if ($Scope -ne 'global' -and $Scope -ne 'project') {
        Stop-Installer -Code 1 -Message "Invalid -Scope '$Scope'. Must be 'global' or 'project'."
    }

    if ($Scope -eq 'project') {
        if (-not $ProjectDir) {
            $ProjectDir = if ($AssumeYes) { (Get-Location).Path } else { Read-PromptLine -PromptMsg 'Project directory' -DefaultVal (Get-Location).Path }
        }
        $ProjectDir = Resolve-FullPath $ProjectDir
    } else {
        $ProjectDir = ''
    }

    $cfgPath = Get-ClientConfigPath -ClientName $Client -ScopeName $Scope -ProjectPath $ProjectDir
    Write-Info 'Uninstall plan:'
    Write-Info "  Client : $Client"
    Write-Info "  Scope  : $Scope"
    Write-Info "  Config : $cfgPath"
    Write-Info "  Server : $ServerName"

    if (Test-Path -LiteralPath $cfgPath) {
        if (Test-ServerEntryExists -ConfigPath $cfgPath -Name $ServerName) {
            $updatedJson = Merge-McpServerConfig -ConfigPath $cfgPath -Operation 'remove' -Name $ServerName
            if ($IsDryRun) {
                Write-Info "[dry-run] Would remove '$ServerName' from $cfgPath. Resulting JSON:"
                Write-Host $updatedJson
            } else {
                Backup-ConfigFile -ConfigPath $cfgPath
                Write-Utf8NoBomAtomic -TargetPath $cfgPath -Content $updatedJson
                Write-Ok "Removed '$ServerName' from $cfgPath"
            }
        } else {
            Write-Info "Entry '$ServerName' was not found in $cfgPath."
        }
    } else {
        Write-Info "Config file $cfgPath does not exist."
    }

    # Optional cleanup of generated compose directory (NEVER deletes WORKSPACE_DIR)
    $composeDir = Get-ComposeDirForScope -ScopeName $Scope -ProjectPath $ProjectDir
    $composeFile = Join-Path $composeDir 'docker-compose.yml'
    if ((Test-Path -LiteralPath $composeFile) -and ((Get-Content -LiteralPath $composeFile -Raw) -match 'inkscape-mcp')) {
        $removeCompose = $false
        if ($IsDryRun) {
            Write-Info "[dry-run] Would offer to remove generated compose directory: $composeDir (WORKSPACE_DIR is never deleted)."
        } elseif ($AssumeYes -or $IsForce) {
            $removeCompose = $true
        } elseif (Read-PromptConfirm -PromptMsg "Remove generated Docker Compose directory '$composeDir'? (WORKSPACE_DIR is kept)" -DefaultAns 'n') {
            $removeCompose = $true
        }
        if ($removeCompose) {
            Remove-Item -LiteralPath $composeDir -Recurse -Force
            Write-Ok "Removed $composeDir"
        }
    }

    # Optional cleanup of venv
    $venvFull = Resolve-FullPath $VenvDir
    $venvBin = Join-Path $venvFull 'Scripts\inkscape-mcp.exe'
    if (Test-Path -LiteralPath $venvBin) {
        $removeVenv = $false
        if ($IsDryRun) {
            Write-Info "[dry-run] Would offer to remove Python virtual environment: $venvFull"
        } elseif ($IsForce) {
            $removeVenv = $true
        } elseif (-not $AssumeYes -and (Read-PromptConfirm -PromptMsg "Remove Python virtual environment '$venvFull'?" -DefaultAns 'n')) {
            $removeVenv = $true
        }
        if ($removeVenv) {
            Remove-Item -LiteralPath $venvFull -Recurse -Force
            Write-Ok "Removed $venvFull"
        }
    }

    Write-Ok 'Uninstall complete.'
}

# ---------------------------------------------------------------------------
# Main install flow
# ---------------------------------------------------------------------------
function Invoke-Install {
    Test-SupportedClient -ClientName $Client

    if ($IsUninstall) {
        Invoke-Uninstall
        return
    }

    if (-not $Mode) {
        if ($AssumeYes) {
            $Mode = 'native'
        } else {
            $modeChoice = Read-PromptChoice -Header 'Choose installation mode:' -DefaultIdx 1 -Options @(
                'Native on this machine (recommended: live GUI + headless CLI)',
                'Containerized via Docker Compose (isolated, headless only)'
            )
            $Mode = if ($modeChoice -eq 1) { 'native' } else { 'container' }
        }
    }
    if ($Mode -ne 'native' -and $Mode -ne 'container') {
        Stop-Installer -Code 1 -Message "Invalid -Mode '$Mode'. Must be 'native' or 'container'."
    }

    if (-not $Scope) {
        if ($AssumeYes) {
            $Scope = 'global'
        } else {
            $globalPath = Get-ClientConfigPath -ClientName $Client -ScopeName 'global' -ProjectPath ''
            $scopeChoice = Read-PromptChoice -Header 'Choose Antigravity configuration scope:' -DefaultIdx 1 -Options @(
                "Global ($globalPath)",
                'Project-specific (<project>\.agents\mcp_config.json)'
            )
            $Scope = if ($scopeChoice -eq 1) { 'global' } else { 'project' }
        }
    }
    if ($Scope -ne 'global' -and $Scope -ne 'project') {
        Stop-Installer -Code 1 -Message "Invalid -Scope '$Scope'. Must be 'global' or 'project'."
    }

    if ($NativeMethod -ne 'uvx' -and $NativeMethod -ne 'venv') {
        Stop-Installer -Code 1 -Message "Invalid -NativeMethod '$NativeMethod'. Must be 'uvx' or 'venv'."
    }

    if ($Scope -eq 'project') {
        if (-not $ProjectDir) {
            $ProjectDir = if ($AssumeYes) { (Get-Location).Path } else { Read-PromptLine -PromptMsg 'Project directory' -DefaultVal (Get-Location).Path }
        }
        $ProjectDir = Resolve-FullPath $ProjectDir
    } else {
        $ProjectDir = ''
    }

    $VenvDir = Resolve-FullPath $VenvDir
    $cfgPath = Get-ClientConfigPath -ClientName $Client -ScopeName $Scope -ProjectPath $ProjectDir

    Write-Info 'Inkscape MCP Installer'
    Write-Info "  OS     : Windows"
    Write-Info "  Client : $Client"
    Write-Info "  Mode   : $Mode"
    Write-Info "  Scope  : $Scope"
    Write-Info "  Config : $cfgPath"
    if ($IsDryRun) {
        Write-Info '  DRY RUN: no files will be written and no packages will be installed'
    }

    $mcpCmd = ''
    $mcpArgs = @()
    $mcpEnv = @{}
    $composeDir = ''
    $composeFile = ''
    $envFile = ''
    $composeYaml = ''
    $envContent = ''
    $dockerBin = ''
    $uvxBin = ''
    $inkBin = ''

    if ($Mode -eq 'native') {
        Install-NativeDeps
        $inkBin = Find-InkscapeBin

        # Avoid modifying PATH with Inkscape's bin dir (embedded python.exe shadows user Python).
        # Pass INKSCAPE_BIN explicitly in env when detected.
        if ($inkBin) {
            $mcpEnv['INKSCAPE_BIN'] = $inkBin
        }
        $dbusBin = Find-DbusDaemonBin
        if ($dbusBin) {
            $mcpEnv['INKSCAPE_MCP_DBUS_DAEMON'] = $dbusBin
        }

        if ($NativeMethod -eq 'uvx') {
            Install-UvIfNeeded
            $uvxBin = Find-UvxBin
            if ($Scope -eq 'project') {
                $mcpCmd = 'uvx'
            } elseif ($uvxBin) {
                $mcpCmd = $uvxBin
            } else {
                $mcpCmd = 'uvx'
            }
            $mcpArgs = @('inkscape-mcp')
        } else {
            Setup-PythonVenv
            $mcpCmd = Join-Path $VenvDir 'Scripts\inkscape-mcp.exe'
            $mcpArgs = @()
        }
    } else {
        if (-not (Test-DockerPrereqs)) {
            if ($IsDryRun) {
                Write-Warn '[dry-run] Continuing preview even though Docker/Compose was not found.'
            } else {
                Stop-Installer -Code 1 -Message 'Docker and Docker Compose v2 are required for -Mode container.'
            }
        }
        $dockerBin = Find-CommandPath 'docker'

        $composeDir = Get-ComposeDirForScope -ScopeName $Scope -ProjectPath $ProjectDir
        $composeFile = Join-Path $composeDir 'docker-compose.yml'
        $envFile = Join-Path $composeDir '.env'

        if (-not $WorkspaceDir) {
            if ($Scope -eq 'project') {
                $WorkspaceDir = $ProjectDir
            } elseif ($AssumeYes) {
                $WorkspaceDir = Join-Path $env:USERPROFILE 'inkscape-workspace'
            } else {
                $defaultWs = Join-Path $env:USERPROFILE 'inkscape-workspace'
                $WorkspaceDir = Read-PromptLine -PromptMsg 'Host directory to mount as /workspace' -DefaultVal $defaultWs
            }
        }
        $WorkspaceDir = Resolve-FullPath $WorkspaceDir

        $composeYaml = Get-DockerComposeYaml
        $envContent = Get-EnvFileContent -ImageRef $Image -HostWorkspaceDir $WorkspaceDir

        $mcpCmd = if ($Scope -eq 'global' -and $dockerBin) { $dockerBin } else { 'docker' }
        $mcpArgs = @('compose', '-f', $composeFile, '--env-file', $envFile, 'run', '--rm', '-i', '-T', 'mcp')
    }

    if ((Test-Path -LiteralPath $cfgPath) -and (Test-ServerEntryExists -ConfigPath $cfgPath -Name $ServerName)) {
        if (-not $IsForce -and -not $AssumeYes -and -not $IsDryRun) {
            if (-not (Read-PromptConfirm -PromptMsg "Server '$ServerName' already exists in $cfgPath. Overwrite?" -DefaultAns 'y')) {
                Write-Info "Aborted without modifying $cfgPath."
                return
            }
        } else {
            Write-Info "Existing entry '$ServerName' in $cfgPath will be updated."
        }
    }

    $mergedJson = Merge-McpServerConfig `
        -ConfigPath $cfgPath `
        -Operation 'set' `
        -Name $ServerName `
        -Command $mcpCmd `
        -CommandArgs $mcpArgs `
        -EnvMap $mcpEnv

    if ($IsDryRun) {
        if ($Mode -eq 'container') {
            Write-Host ''
            Write-Host "--- [dry-run] $composeFile ---"
            Write-Host $composeYaml
            Write-Host ''
            Write-Host "--- [dry-run] $envFile ---"
            Write-Host $envContent
            Write-Host ''
            Write-Info "[dry-run] Would ensure workspace directory exists: $WorkspaceDir"
        }
        Write-Host ''
        Write-Host "--- [dry-run] $cfgPath ---"
        Write-Host $mergedJson
        Write-Host ''
        if (-not $IsSkipVerify) {
            if ($Mode -eq 'native') {
                Write-Info "[dry-run] Would verify Inkscape version and '$mcpCmd $($mcpArgs -join ' ') --help'."
            } else {
                Write-Info "[dry-run] Would run: docker compose -f `"$composeFile`" --env-file `"$envFile`" pull"
                Write-Info "[dry-run] Would run: docker compose -f `"$composeFile`" --env-file `"$envFile`" run --rm -T mcp --help"
            }
        }
        Write-Ok 'Dry run complete (no files written).'
        return
    }

    if ($Mode -eq 'container') {
        if (-not (Test-Path -LiteralPath $WorkspaceDir)) {
            New-Item -ItemType Directory -Path $WorkspaceDir -Force | Out-Null
        }
        Write-Utf8NoBomAtomic -TargetPath $composeFile -Content $composeYaml
        Write-Utf8NoBomAtomic -TargetPath $envFile -Content $envContent
        Write-Ok "Wrote $composeFile"
        Write-Ok "Wrote $envFile"
        Write-Ok "Ensured workspace directory: $WorkspaceDir"
    }

    Backup-ConfigFile -ConfigPath $cfgPath
    Write-Utf8NoBomAtomic -TargetPath $cfgPath -Content $mergedJson
    Write-Ok "Updated $cfgPath"

    if ($Scope -eq 'project' -and ($Mode -eq 'container' -or $NativeMethod -eq 'venv')) {
        Write-Warn "Project config contains machine-specific absolute paths. Consider adding '.agents\mcp_config.json' and '.mcp\' to .gitignore if you do not want to commit local paths."
    }

    if (-not $IsSkipVerify) {
        Write-Info 'Running post-install verification...'
        if ($Mode -eq 'native') {
            if ($inkBin) {
                Test-InkscapeVersion -BinPath $inkBin
            } else {
                Write-Warn 'Inkscape binary not detected; skipping Inkscape version check.'
            }
            if ($NativeMethod -eq 'uvx') {
                if ($uvxBin) {
                    & $uvxBin inkscape-mcp --help *> $null
                    if ($LASTEXITCODE -eq 0) {
                        Write-Ok "Verified: $uvxBin inkscape-mcp --help"
                    } else {
                        Write-Warn "Verification failed for '$uvxBin inkscape-mcp --help'. Check network access and prerequisites."
                    }
                } else {
                    Write-Warn 'uvx not available; skipping inkscape-mcp --help check.'
                }
            } else {
                $venvExe = Join-Path $VenvDir 'Scripts\inkscape-mcp.exe'
                & $venvExe --help *> $null
                if ($LASTEXITCODE -eq 0) {
                    Write-Ok "Verified: $venvExe --help"
                } else {
                    Write-Warn "Verification failed for '$venvExe --help'."
                }
            }
        } else {
            & $dockerBin compose -f $composeFile --env-file $envFile pull
            if ($LASTEXITCODE -ne 0) {
                if (-not $ImageCustom -and $Image -eq $DefaultGhcrImage) {
                    $useFallback = $false
                    Write-Warn "Failed to pull default image '$Image'."
                    if ($AssumeYes) {
                        Write-Warn "Falling back to Docker Hub image '$FallbackDockerHubImage'."
                        $useFallback = $true
                    } elseif (Read-PromptConfirm -PromptMsg "Fall back to Docker Hub image '$FallbackDockerHubImage'?" -DefaultAns 'y') {
                        $useFallback = $true
                    }
                    if ($useFallback) {
                        $Image = $FallbackDockerHubImage
                        $envContent = Get-EnvFileContent -ImageRef $Image -HostWorkspaceDir $WorkspaceDir
                        Write-Utf8NoBomAtomic -TargetPath $envFile -Content $envContent
                        Write-Ok "Updated $envFile to use $Image"
                        & $dockerBin compose -f $composeFile --env-file $envFile pull
                        if ($LASTEXITCODE -ne 0) {
                            Write-Warn "Pull of '$Image' also failed. Retry once Docker Hub/network is reachable."
                        }
                    }
                } else {
                    Write-Warn "Failed to pull '$Image'. Verify the image name and Docker connectivity."
                }
            }
            & $dockerBin compose -f $composeFile --env-file $envFile run --rm -T mcp --help *> $null
            if ($LASTEXITCODE -eq 0) {
                Write-Ok 'Verified: container responds to --help'
            } else {
                Write-Warn 'Container --help verification failed. Check Docker daemon status and image availability.'
            }
        }
    }

    Write-Host ''
    Write-Ok 'Installation complete!'
    Show-ClientPostInstallNotes -ClientName $Client -ScopeName $Scope -ConfigPath $cfgPath
}

Invoke-Install
