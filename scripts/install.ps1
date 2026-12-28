<#
.SYNOPSIS
    Self-contained installer for sci-bio-vis ("Scientific biology visualization") on Windows.
.DESCRIPTION
    Supports Windows PowerShell 5.1+ and PowerShell 7+.
    Installs the Antigravity plugin bundle (sci-bio-vis) and configures
    inkscape-mcp + biocartoon-mcp in native, hybrid, container, or hosted modes.
.EXAMPLE
    irm https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.ps1 | iex
.EXAMPLE
    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.ps1))) -Mode hybrid -Scope global -Yes
#>
param(
    [string]$Mode = '',
    [string]$Inkscape = '',
    [string]$Biocartoon = '',
    [switch]$SkipPlugin,
    [string]$Scope = '',
    [string]$Client = '',
    [string]$NativeMethod = '',
    [string]$VenvDir = '',
    [string]$ProjectDir = '',
    [string]$WorkspaceDir = '',
    [string]$AssetCacheDir = '',
    [string]$BiocartoonPort = '',
    [string]$InkscapeImage = '',
    [string]$Image = '',
    [string]$BiocartoonImage = '',
    [switch]$SyncAssets,
    [string]$SyncLimit = '',
    [string]$Repo = '',
    [string]$Ref = '',
    [string]$SourceDir = '',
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
$DefaultRepo = 'andreassag/sci-bio-vis'
$DefaultRef = 'main'
$DefaultPluginName = 'sci-bio-vis'
$DefaultNativeMethod = 'uvx'
$DefaultInkscapeName = 'inkscape-mcp'
$DefaultBiocartoonName = 'biocartoon-mcp'
$DefaultInkscapeGhcr = 'ghcr.io/andreassag/inkscape-mcp:latest'
$FallbackInkscapeDockerHub = 'andreassag/inkscape-mcp:latest'
$DefaultBiocartoonGhcr = 'ghcr.io/andreassag/biocartoon-mcp:latest'
$FallbackBiocartoonDockerHub = 'andreassag/biocartoon-mcp:latest'
$HostedBiocartoonUrl = 'https://mcp.biocartoon.com/mcp'
$DefaultBiocartoonPort = '8080'

$IsPipedIex = [string]::IsNullOrEmpty($PSCommandPath)

function Write-Info { param([string]$Msg) Write-Host "[INFO] $Msg" }
function Write-Ok   { param([string]$Msg) Write-Host "[OK]   $Msg" -ForegroundColor Green }
function Write-Warn { param([string]$Msg) Write-Warning $Msg }
function Write-Err  { param([string]$Msg) Write-Host "[ERR]  $Msg" -ForegroundColor Red }

function Stop-Installer {
    param([int]$Code = 1, [string]$Message = '')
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
        '1' { return $true }
        'true' { return $true }
        'yes' { return $true }
        'y' { return $true }
        'on' { return $true }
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
Scientific Biology Visualization (sci-bio-vis) Installer (Windows PowerShell 5.1+ / 7+)

Usage:
  .\scripts\install.ps1 [OPTIONS]
  irm https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.ps1 | iex
  & ([scriptblock]::Create((irm https://raw.githubusercontent.com/andreassag/sci-bio-vis/main/scripts/install.ps1))) [OPTIONS]

Options:
  -Mode <native|hybrid|container>
                                Preset mode (native, hybrid, container)
  -Inkscape <native|container|skip>
                                Override Inkscape MCP mode
  -Biocartoon <container|native|hosted|skip>
                                Override BioCartoon MCP mode
  -SkipPlugin                   Skip installing the sci-bio-vis Antigravity plugin
  -Scope <global|project>       Config scope: global user config or project-local
  -Client <name>                Target MCP client (default: antigravity)
  -NativeMethod <uvx|venv>      Native Python runner (default: uvx)
  -VenvDir <path>               Venv location for -NativeMethod venv
  -ProjectDir <path>            Project root for -Scope project (default: cwd)
  -WorkspaceDir <path>          Host dir mounted to /workspace in container mode
  -AssetCacheDir <path>         Shared BioCartoon SVG cache
  -BiocartoonPort <port>        Localhost port for BioCartoon HTTP MCP (default: 8080)
  -InkscapeImage, -Image <ref>  Inkscape container image
  -BiocartoonImage <ref>        BioCartoon container image
  -SyncAssets                   Opt-in: run biocartoon-sync to mirror SVGs
  -SyncLimit <N>                Optional --limit N for biocartoon-sync warmup
  -Repo <owner/repo>            GitHub repository for plugin archive (default: andreassag/sci-bio-vis)
  -Ref <branch|tag>             Git ref for plugin archive (default: main)
  -SourceDir <path>             Install plugin/ from a local directory instead of downloading
  -Yes                          Non-interactive: accept defaults & install native deps
  -NoInstallDeps                Check prerequisites only; never run package managers
  -DryRun                       Preview planned changes without writing files
  -Uninstall                    Remove MCP entries, plugin, and compose dir (keeps workspace & cache)
  -SkipVerify                   Skip post-install pull / --help / HTTP verification
  -Force                        Overwrite existing entries without prompting
  -Help                         Show this help message and exit
'@ | Write-Host
}

if ($Help) {
    Show-Help
    if (-not $IsPipedIex) { exit 0 }
    return
}

# Seed unspecified options from environment variables
if (-not $Mode)           { $Mode = Get-EnvValue 'SCI_BIO_VIS_MODE' }
if (-not $Mode)           { $Mode = Get-EnvValue 'INKSCAPE_MCP_MODE' }
if (-not $Inkscape)       { $Inkscape = Get-EnvValue 'SCI_BIO_VIS_INKSCAPE' }
if (-not $Biocartoon)     { $Biocartoon = Get-EnvValue 'SCI_BIO_VIS_BIOCARTOON' }
if (-not $Scope)          { $Scope = Get-EnvValue 'SCI_BIO_VIS_SCOPE' }
if (-not $Scope)          { $Scope = Get-EnvValue 'INKSCAPE_MCP_SCOPE' }
if (-not $Client)         { $Client = Get-EnvValue 'SCI_BIO_VIS_CLIENT' }
if (-not $Client)         { $Client = Get-EnvValue 'INKSCAPE_MCP_CLIENT' }
if (-not $NativeMethod)   { $NativeMethod = Get-EnvValue 'SCI_BIO_VIS_NATIVE_METHOD' }
if (-not $NativeMethod)   { $NativeMethod = Get-EnvValue 'INKSCAPE_MCP_NATIVE_METHOD' }
if (-not $VenvDir)        { $VenvDir = Get-EnvValue 'SCI_BIO_VIS_VENV_DIR' }
if (-not $ProjectDir)     { $ProjectDir = Get-EnvValue 'SCI_BIO_VIS_PROJECT_DIR' }
if (-not $WorkspaceDir)   { $WorkspaceDir = Get-EnvValue 'SCI_BIO_VIS_WORKSPACE_DIR' }
if (-not $AssetCacheDir)  { $AssetCacheDir = Get-EnvValue 'SCI_BIO_VIS_ASSET_CACHE_DIR' }
if (-not $BiocartoonPort) { $BiocartoonPort = Get-EnvValue 'SCI_BIO_VIS_BIOCARTOON_PORT' }
if (-not $SyncLimit)      { $SyncLimit = Get-EnvValue 'SCI_BIO_VIS_SYNC_LIMIT' }
if (-not $Repo)           { $Repo = Get-EnvValue 'SCI_BIO_VIS_REPO' }
if (-not $Ref)            { $Ref = Get-EnvValue 'SCI_BIO_VIS_REF' }
if (-not $SourceDir)      { $SourceDir = Get-EnvValue 'SCI_BIO_VIS_SOURCE_DIR' }

if (-not $InkscapeImage -and $Image) { $InkscapeImage = $Image }
$EnvInkImg = Get-EnvValue 'SCI_BIO_VIS_INKSCAPE_IMAGE'
if (-not $EnvInkImg) { $EnvInkImg = Get-EnvValue 'INKSCAPE_MCP_IMAGE' }
$InkscapeImageCustom = (-not [string]::IsNullOrEmpty($InkscapeImage)) -or (-not [string]::IsNullOrEmpty($EnvInkImg))
if (-not $InkscapeImage) { $InkscapeImage = $EnvInkImg }

$EnvBioImg = Get-EnvValue 'SCI_BIO_VIS_BIOCARTOON_IMAGE'
$BiocartoonImageCustom = (-not [string]::IsNullOrEmpty($BiocartoonImage)) -or (-not [string]::IsNullOrEmpty($EnvBioImg))
if (-not $BiocartoonImage) { $BiocartoonImage = $EnvBioImg }

$SkipPluginFlag = $SkipPlugin.IsPresent -or (Test-Truthy (Get-EnvValue 'SCI_BIO_VIS_SKIP_PLUGIN'))
$SyncAssetsFlag = $SyncAssets.IsPresent -or (Test-Truthy (Get-EnvValue 'SCI_BIO_VIS_SYNC_ASSETS'))
$AssumeYes      = $Yes.IsPresent -or (Test-Truthy (Get-EnvValue 'SCI_BIO_VIS_YES')) -or (Test-Truthy (Get-EnvValue 'INKSCAPE_MCP_YES'))
$NoInstall      = $NoInstallDeps.IsPresent -or (Test-Truthy (Get-EnvValue 'SCI_BIO_VIS_NO_INSTALL_DEPS'))
$IsDryRun       = $DryRun.IsPresent -or (Test-Truthy (Get-EnvValue 'SCI_BIO_VIS_DRY_RUN'))
$IsSkipVerify   = $SkipVerify.IsPresent -or (Test-Truthy (Get-EnvValue 'SCI_BIO_VIS_SKIP_VERIFY'))
$IsUninstall    = $Uninstall.IsPresent
$IsForce        = $Force.IsPresent

if (-not $Client)          { $Client = $DefaultClient }
if (-not $NativeMethod)    { $NativeMethod = $DefaultNativeMethod }
if (-not $InkscapeImage)   { $InkscapeImage = $DefaultInkscapeGhcr }
if (-not $BiocartoonImage) { $BiocartoonImage = $DefaultBiocartoonGhcr }
if (-not $BiocartoonPort)  { $BiocartoonPort = $DefaultBiocartoonPort }
if (-not $Repo)            { $Repo = $DefaultRepo }
if (-not $Ref)             { $Ref = $DefaultRef }

$localApp = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $env:USERPROFILE 'AppData\Local' }
if (-not $VenvDir)       { $VenvDir = Join-Path $localApp 'sci-bio-vis\venv' }
if (-not $AssetCacheDir) { $AssetCacheDir = Join-Path $localApp 'sci-bio-vis\asset-cache' }

$Mode         = $Mode.Trim().ToLowerInvariant()
$Inkscape     = $Inkscape.Trim().ToLowerInvariant()
$Biocartoon   = $Biocartoon.Trim().ToLowerInvariant()
$Scope        = $Scope.Trim().ToLowerInvariant()
$Client       = $Client.Trim().ToLowerInvariant()
$NativeMethod = $NativeMethod.Trim().ToLowerInvariant()

# ---------------------------------------------------------------------------
# Prompt helpers
# ---------------------------------------------------------------------------
function Read-PromptLine {
    param([string]$PromptMsg, [string]$DefaultVal = '')
    $label = if ($DefaultVal) { "${PromptMsg} [${DefaultVal}]" } else { $PromptMsg }
    $reply = Read-Host -Prompt $label
    if ([string]::IsNullOrWhiteSpace($reply)) { return $DefaultVal }
    return $reply.Trim()
}

function Read-PromptConfirm {
    param([string]$PromptMsg, [string]$DefaultAns = 'y')
    $hint = if ($DefaultAns.ToLowerInvariant() -eq 'n') { '[y/N]' } else { '[Y/n]' }
    $reply = Read-PromptLine -PromptMsg "$PromptMsg $hint" -DefaultVal $DefaultAns
    return ($reply.ToLowerInvariant() -eq 'y' -or $reply.ToLowerInvariant() -eq 'yes')
}

function Read-PromptChoice {
    param([string]$Header, [int]$DefaultIdx, [string[]]$Options)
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
function Test-SupportedClient {
    param([string]$ClientName)
    if ($SupportedClients -notcontains $ClientName) {
        Stop-Installer -Code 1 -Message ("Unsupported client '{0}'. Supported clients: {1}" -f $ClientName, ($SupportedClients -join ', '))
    }
}

function Get-ClientConfigPath {
    param([string]$ClientName, [string]$ScopeName, [string]$ProjectPath)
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

function Get-ClientPluginDir {
    param([string]$ClientName, [string]$ScopeName, [string]$ProjectPath)
    switch ($ClientName) {
        'antigravity' {
            if ($ScopeName -eq 'global') {
                $geminiDir = Join-Path $env:USERPROFILE '.gemini'
                $configDir = Join-Path $geminiDir 'config'
                $pluginsDir = Join-Path $configDir 'plugins'
                return (Join-Path $pluginsDir $DefaultPluginName)
            } else {
                $agentsDir = Join-Path $ProjectPath '.agents'
                $pluginsDir = Join-Path $agentsDir 'plugins'
                return (Join-Path $pluginsDir $DefaultPluginName)
            }
        }
        default { return '' }
    }
}

function Show-ClientPostInstallNotes {
    param([string]$ClientName, [string]$ScopeName, [string]$ConfigPath, [string]$PluginDir)
    switch ($ClientName) {
        'antigravity' {
            Write-Info "Antigravity MCP config : $ConfigPath"
            if ($PluginDir -and -not $SkipPluginFlag) {
                Write-Info "Antigravity plugin     : $PluginDir"
            }
            Write-Info "Reload/restart Antigravity App, IDE, or run '/mcp' in Antigravity CLI to connect."
            if ($ScopeName -eq 'project') {
                Write-Info 'Note: Workspace-level .agents\ requires Workspace Trust in Restricted Mode.'
            }
        }
    }
}

# ---------------------------------------------------------------------------
# File I/O & JSON merge (UTF-8 without BOM, PS 5.1+ compatible)
# ---------------------------------------------------------------------------
function Write-Utf8NoBomAtomic {
    param([string]$TargetPath, [string]$Content)
    $parent = Split-Path -Parent $TargetPath
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $tmpPath = Join-Path $parent (".tmp.$([System.Guid]::NewGuid().ToString('N'))")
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
    if (-not (Test-Path -LiteralPath $ConfigPath)) { return [pscustomobject]@{} }
    $raw = [System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) { return [pscustomobject]@{} }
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

function Apply-JsonOps {
    param([string]$ConfigPath, [hashtable[]]$Ops)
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

    foreach ($op in $Ops) {
        $name = $op.name
        if ($op.op -eq 'set_stdio') {
            $entry = [ordered]@{
                command = $op.command
                args    = @($op.args)
            }
            if ($op.env -and $op.env.Count -gt 0) {
                $envOrdered = [ordered]@{}
                foreach ($k in ($op.env.Keys | Sort-Object)) {
                    $envOrdered[$k] = [string]$op.env[$k]
                }
                $entry['env'] = $envOrdered
            }
            $entryObj = [pscustomobject]$entry
            if ($null -ne $servers.PSObject.Properties[$name]) { $servers.PSObject.Properties.Remove($name) }
            $servers | Add-Member -NotePropertyName $name -NotePropertyValue $entryObj -Force
        } elseif ($op.op -eq 'set_http') {
            $entryObj = [pscustomobject][ordered]@{ serverUrl = $op.url }
            if ($null -ne $servers.PSObject.Properties[$name]) { $servers.PSObject.Properties.Remove($name) }
            $servers | Add-Member -NotePropertyName $name -NotePropertyValue $entryObj -Force
        } elseif ($op.op -eq 'remove') {
            if ($null -ne $servers.PSObject.Properties[$name]) { $servers.PSObject.Properties.Remove($name) }
        }
    }

    return ($obj | ConvertTo-Json -Depth 10)
}

# ---------------------------------------------------------------------------
# Plugin installation (from -SourceDir or GitHub archive)
# ---------------------------------------------------------------------------
function Resolve-LocalSourceDir {
    if ($SourceDir) {
        $full = Resolve-FullPath $SourceDir
        if (-not (Test-Path -LiteralPath (Join-Path $full 'plugin\plugin.json'))) {
            Stop-Installer -Code 1 -Message "-SourceDir '$full' does not contain plugin\plugin.json."
        }
        return $full
    }
    $cwdPlugin = Join-Path (Get-Location).Path 'plugin\plugin.json'
    if (Test-Path -LiteralPath $cwdPlugin) {
        return (Get-Location).Path
    }
    return ''
}

function Install-PluginBundle {
    param([string]$TargetDir)
    $localSrc = Resolve-LocalSourceDir
    if ($IsDryRun) {
        if ($localSrc) {
            Write-Info "[dry-run] Would copy plugin from '$(Join-Path $localSrc 'plugin')' to '$TargetDir'"
        } else {
            Write-Info "[dry-run] Would download archive 'https://github.com/$Repo/archive/refs/heads/$Ref.zip' and extract plugin\ to '$TargetDir'"
        }
        return
    }

    $stageTmp = Join-Path ([System.IO.Path]::GetTempPath()) ("sci-bio-vis-plugin-" + [System.Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stageTmp -Force | Out-Null
    try {
        $pluginSrc = ''
        if ($localSrc) {
            $pluginSrc = Join-Path $localSrc 'plugin'
        } else {
            $zipUrl = "https://github.com/$Repo/archive/refs/heads/$Ref.zip"
            $zipPath = Join-Path $stageTmp 'repo.zip'
            $extractDir = Join-Path $stageTmp 'extract'
            Write-Info "Downloading plugin bundle from $zipUrl..."
            Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing
            Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force
            $rootDir = Get-ChildItem -LiteralPath $extractDir -Directory | Select-Object -First 1
            if ($rootDir) {
                $pluginSrc = Join-Path $rootDir.FullName 'plugin'
            }
        }
        if (-not $pluginSrc -or -not (Test-Path -LiteralPath (Join-Path $pluginSrc 'plugin.json'))) {
            Stop-Installer -Code 1 -Message 'Plugin archive did not contain plugin\plugin.json.'
        }

        $parent = Split-Path -Parent $TargetDir
        if ($parent -and -not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        if (Test-Path -LiteralPath $TargetDir) {
            Remove-Item -LiteralPath $TargetDir -Recurse -Force
        }
        Copy-Item -LiteralPath $pluginSrc -Destination $TargetDir -Recurse -Force
        Write-Ok "Installed Antigravity plugin '$DefaultPluginName' to $TargetDir"
    } finally {
        if (Test-Path -LiteralPath $stageTmp) {
            Remove-Item -LiteralPath $stageTmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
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
    if ($env:ProgramFiles) { $candidates += (Join-Path $env:ProgramFiles 'Inkscape\bin\inkscape.exe') }
    $pf86 = [System.Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ($pf86) { $candidates += (Join-Path $pf86 'Inkscape\bin\inkscape.exe') }
    if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\Inkscape\bin\inkscape.exe') }
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ''
}

function Test-InkscapeVersion {
    param([string]$BinPath)
    try { $out = & $BinPath --version 2>$null | Select-Object -First 1 } catch { $out = '' }
    if ($out -match '(\d+)\.(\d+)') {
        $major = [int]$Matches[1]; $minor = [int]$Matches[2]
        if ($major -lt 1 -or ($major -eq 1 -and $minor -lt 4)) {
            Write-Warn "Detected Inkscape ${major}.${minor} ($BinPath). Inkscape 1.4+ is recommended."
        } else {
            Write-Ok "Detected Inkscape ${major}.${minor} ($BinPath)"
        }
    }
}

function Find-DbusDaemonBin {
    $onPath = Find-CommandPath 'dbus-daemon'
    if ($onPath) { return $onPath }
    foreach ($c in @(
        'C:\msys64\mingw64\bin\dbus-daemon.exe',
        'C:\msys64\ucrt64\bin\dbus-daemon.exe',
        'C:\msys64\clang64\bin\dbus-daemon.exe'
    )) {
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
    if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\uv\uvx.exe') }
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ''
}

function Find-PythonBin {
    $candidates = @()
    $cmds = Get-Command python -CommandType Application -ErrorAction SilentlyContinue
    if ($cmds) { foreach ($cmd in $cmds) { $candidates += $cmd.Source } }
    $pyLauncher = Find-CommandPath 'py'
    if ($pyLauncher) {
        try {
            $resolved = (& $pyLauncher -3 -c 'import sys; print(sys.executable)' 2>$null | Select-Object -First 1)
            if ($resolved) { $candidates += $resolved.Trim() }
        } catch { }
    }
    foreach ($c in $candidates) {
        if (-not $c) { continue }
        if ($c -like '*\Microsoft\WindowsApps\*') { continue }
        if ($c -like '*\Inkscape\bin\python.exe') { continue }
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return ''
}

function Test-ShouldInstallDeps {
    param([string]$Label)
    if ($NoInstall) { return $false }
    if ($IsDryRun) { Write-Info "[dry-run] Would offer to install: $Label"; return $false }
    if ($AssumeYes) { return $true }
    return (Read-PromptConfirm -PromptMsg "Install $Label now?" -DefaultAns 'y')
}

function Install-NativeInkscapeDeps {
    $inkBin = Find-InkscapeBin
    if (-not $inkBin) {
        Write-Warn 'Inkscape was not found.'
        $winget = Find-CommandPath 'winget'
        $choco = Find-CommandPath 'choco'
        if ($winget) {
            if (Test-ShouldInstallDeps 'Inkscape via winget (Inkscape.Inkscape)') {
                & $winget install --id Inkscape.Inkscape -e --accept-package-agreements --accept-source-agreements
            } else {
                Write-Info 'Install manually with: winget install --id Inkscape.Inkscape -e'
            }
        } elseif ($choco) {
            if (Test-ShouldInstallDeps 'Inkscape via Chocolatey') {
                & $choco install inkscape -y
            }
        } else {
            Write-Info 'Install Inkscape 1.4+ manually from: https://inkscape.org/release/'
        }
    } else {
        Test-InkscapeVersion -BinPath $inkBin
    }

    $dbusBin = Find-DbusDaemonBin
    if ($dbusBin) {
        Write-Ok "Found D-Bus daemon for Live GUI Mode: $dbusBin"
    } else {
        Write-Info 'Optional (for Live GUI Mode on Windows): MSYS2 dbus-daemon.exe not found (install MSYS2 and run: pacman -S mingw-w64-x86_64-dbus).'
    }
}

function Install-UvIfNeeded {
    $uvxBin = Find-UvxBin
    if ($uvxBin) { Write-Ok "Found uvx: $uvxBin"; return }
    Write-Warn 'Astral uv / uvx was not found.'
    $winget = Find-CommandPath 'winget'
    if ($winget) {
        if (Test-ShouldInstallDeps 'Astral uv via winget (astral-sh.uv)') {
            & $winget install --id astral-sh.uv -e --accept-package-agreements --accept-source-agreements
        }
    } elseif (Test-ShouldInstallDeps 'Astral uv via official PowerShell installer') {
        Invoke-RestMethod 'https://astral.sh/uv/install.ps1' | Invoke-Expression
    }
}

$script:VenvPrepared = $false
function Setup-PythonVenv {
    param([string[]]$Packages)
    if ($script:VenvPrepared) {
        if (-not $IsDryRun) {
            $venvPip = Join-Path $VenvDir 'Scripts\pip.exe'
            & $venvPip install @Packages
        }
        return
    }
    $pyBin = Find-PythonBin
    if (-not $pyBin) { Stop-Installer -Code 1 -Message 'Python 3.10+ (3.12+ recommended) is required for -NativeMethod venv.' }

    if ($IsDryRun) {
        Write-Info "[dry-run] Would create/update venv at '$VenvDir' with: $($Packages -join ' ')"
        $script:VenvPrepared = $true
        return
    }

    $parent = Split-Path -Parent $VenvDir
    if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    if (-not (Test-Path -LiteralPath $VenvDir)) {
        & $pyBin -m venv $VenvDir
        if ($LASTEXITCODE -ne 0) { Stop-Installer -Code $LASTEXITCODE -Message 'Failed to create virtual environment.' }
        $venvPip = Join-Path $VenvDir 'Scripts\pip.exe'
        & $venvPip install --upgrade pip
    }
    $venvPip = Join-Path $VenvDir 'Scripts\pip.exe'
    & $venvPip install @Packages
    if ($LASTEXITCODE -ne 0) { Stop-Installer -Code $LASTEXITCODE -Message 'Failed to install packages into venv.' }
    $script:VenvPrepared = $true
    Write-Ok "Installed ($($Packages -join ', ')) into $VenvDir"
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
        return $false
    }
    Write-Ok "Found Docker and Docker Compose v2 ($dockerBin)"
    return $true
}

function Get-ComposeDirForScope {
    param([string]$ScopeName, [string]$ProjectPath)
    if ($ScopeName -eq 'global') {
        return (Join-Path (Join-Path $env:USERPROFILE '.mcp') 'sci-bio-vis')
    }
    return (Join-Path (Join-Path $ProjectPath '.mcp') 'sci-bio-vis')
}

function Get-DockerComposeYaml {
    return @'
services:
  inkscape-mcp:
    image: ${INKSCAPE_MCP_IMAGE:-ghcr.io/andreassag/inkscape-mcp:latest}
    stdin_open: true
    tty: false
    user: "${UID:-1000}:${GID:-1000}"
    environment:
      - HOME=/tmp
    volumes:
      - "${WORKSPACE_DIR:-.}:/workspace:rw"
      - "${ASSET_CACHE_DIR:-./asset-cache}:/data/assets:ro"
    command: ["--mode", "stdio"]

  biocartoon-mcp:
    image: ${BIOCARTOON_MCP_IMAGE:-ghcr.io/andreassag/biocartoon-mcp:latest}
    restart: unless-stopped
    user: "${UID:-1000}:${GID:-1000}"
    ports:
      - "127.0.0.1:${BIOCARTOON_PORT:-8080}:8080"
    volumes:
      - biocartoon_state:/data/cache
      - "${ASSET_CACHE_DIR:-./asset-cache}:/data/assets:rw"
      - "${WORKSPACE_DIR:-.}:/workspace:rw"
    command: ["mcp", "--http", "--listen", "0.0.0.0:8080"]

  biocartoon-sync:
    image: ${BIOCARTOON_MCP_IMAGE:-ghcr.io/andreassag/biocartoon-mcp:latest}
    profiles: ["sync"]
    user: "${UID:-1000}:${GID:-1000}"
    volumes:
      - biocartoon_state:/data/cache
      - "${ASSET_CACHE_DIR:-./asset-cache}:/data/assets:rw"
    entrypoint: ["/bin/sh", "-c"]
    command:
      - "biocartoon sync && biocartoon bulk-download --files icons,metadata --icons-ext svg --output-dir /data/assets ${BIOCARTOON_SYNC_ARGS:-}"

volumes:
  biocartoon_state:
'@
}

function Get-EnvFileContent {
    param([string]$InkImg, [string]$BioImg, [string]$BioPort, [string]$HostWs, [string]$HostCache, [string]$SyncArgs = '')
    $wsDocker = ($HostWs -replace '\\', '/') -replace '"', '\"'
    $cacheDocker = ($HostCache -replace '\\', '/') -replace '"', '\"'
    return @"
# Container images (default: GHCR; Docker Hub fallbacks: $FallbackInkscapeDockerHub, $FallbackBiocartoonDockerHub)
INKSCAPE_MCP_IMAGE=$InkImg
BIOCARTOON_MCP_IMAGE=$BioImg

# Localhost port for BioCartoon Streamable HTTP MCP (127.0.0.1:${BioPort}/mcp)
BIOCARTOON_PORT=$BioPort

# Container UID/GID (1000 matches image users; Docker Desktop maps host permissions)
UID=1000
GID=1000

# Host figure workspace and shared BioCartoon SVG cache
WORKSPACE_DIR="$wsDocker"
ASSET_CACHE_DIR="$cacheDocker"

# Optional flags for biocartoon-sync (e.g. --limit 50)
BIOCARTOON_SYNC_ARGS="$SyncArgs"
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
            $choice = Read-PromptChoice -Header 'Which scope do you want to uninstall from?' -DefaultIdx 1 -Options @(
                'Global (%USERPROFILE%\.gemini\config\...)',
                'Project-specific (<project>\.agents\...)'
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
    $pluginDir = Get-ClientPluginDir -ClientName $Client -ScopeName $Scope -ProjectPath $ProjectDir
    $composeDir = Get-ComposeDirForScope -ScopeName $Scope -ProjectPath $ProjectDir

    Write-Info 'Uninstall plan:'
    Write-Info "  Client  : $Client ($Scope)"
    Write-Info "  Config  : $cfgPath (remove '$DefaultInkscapeName' & '$DefaultBiocartoonName')"
    Write-Info "  Plugin  : $pluginDir"
    Write-Info "  Compose : $composeDir (WORKSPACE_DIR & ASSET_CACHE_DIR are NEVER deleted)"

    if (Test-Path -LiteralPath $cfgPath) {
        $ops = @(
            @{ op = 'remove'; name = $DefaultInkscapeName },
            @{ op = 'remove'; name = $DefaultBiocartoonName }
        )
        $updatedJson = Apply-JsonOps -ConfigPath $cfgPath -Ops $ops
        if ($IsDryRun) {
            Write-Info "[dry-run] Would update ${cfgPath}:"
            Write-Host $updatedJson
        } else {
            Backup-ConfigFile -ConfigPath $cfgPath
            Write-Utf8NoBomAtomic -TargetPath $cfgPath -Content $updatedJson
            Write-Ok "Removed '$DefaultInkscapeName' and '$DefaultBiocartoonName' from $cfgPath"
        }
    }

    if ($pluginDir -and (Test-Path -LiteralPath $pluginDir)) {
        if ($IsDryRun) {
            Write-Info "[dry-run] Would remove plugin directory: $pluginDir"
        } elseif ($AssumeYes -or $IsForce -or (Read-PromptConfirm -PromptMsg "Remove plugin directory '$pluginDir'?" -DefaultAns 'y')) {
            Remove-Item -LiteralPath $pluginDir -Recurse -Force
            Write-Ok "Removed $pluginDir"
        }
    }

    $composeFile = Join-Path $composeDir 'docker-compose.yml'
    if (Test-Path -LiteralPath $composeFile) {
        if ($IsDryRun) {
            Write-Info "[dry-run] Would stop & remove compose directory: $composeDir"
        } elseif ($AssumeYes -or $IsForce -or (Read-PromptConfirm -PromptMsg "Stop & remove Docker Compose directory '$composeDir'?" -DefaultAns 'y')) {
            $dockerBin = Find-CommandPath 'docker'
            if ($dockerBin) { & $dockerBin compose -f $composeFile down *> $null }
            Remove-Item -LiteralPath $composeDir -Recurse -Force
            Write-Ok "Removed $composeDir"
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

    if (-not $Mode -and (-not $Inkscape -or -not $Biocartoon)) {
        if ($AssumeYes) {
            $Mode = 'native'
        } else {
            $modeChoice = Read-PromptChoice -Header 'Choose installation preset:' -DefaultIdx 2 -Options @(
                'Native (both Inkscape & BioCartoon local via uvx/venv)',
                'Hybrid (recommended: Native Inkscape Live GUI + Containerized BioCartoon HTTP cache)',
                'Containerized (both Inkscape & BioCartoon in Docker Compose)'
            )
            switch ($modeChoice) {
                1 { $Mode = 'native' }
                2 { $Mode = 'hybrid' }
                3 { $Mode = 'container' }
            }
        }
    }

    if ($Mode) {
        switch ($Mode) {
            'native' {
                if (-not $Inkscape) { $Inkscape = 'native' }
                if (-not $Biocartoon) { $Biocartoon = 'native' }
            }
            'hybrid' {
                if (-not $Inkscape) { $Inkscape = 'native' }
                if (-not $Biocartoon) { $Biocartoon = 'container' }
            }
            'container' {
                if (-not $Inkscape) { $Inkscape = 'container' }
                if (-not $Biocartoon) { $Biocartoon = 'container' }
            }
            default { Stop-Installer -Code 1 -Message "Invalid -Mode '$Mode'. Must be 'native', 'hybrid', or 'container'." }
        }
    }

    if (@('native', 'container', 'skip') -notcontains $Inkscape) {
        Stop-Installer -Code 1 -Message "Invalid -Inkscape '$Inkscape'. Must be 'native', 'container', or 'skip'."
    }
    if (@('container', 'native', 'hosted', 'skip') -notcontains $Biocartoon) {
        Stop-Installer -Code 1 -Message "Invalid -Biocartoon '$Biocartoon'. Must be 'container', 'native', 'hosted', or 'skip'."
    }

    if (-not $Scope) {
        if ($AssumeYes) {
            $Scope = 'global'
        } else {
            $scopeChoice = Read-PromptChoice -Header 'Choose Antigravity configuration scope:' -DefaultIdx 1 -Options @(
                'Global (%USERPROFILE%\.gemini\config\...)',
                'Project-specific (<project>\.agents\...)'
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
    $AssetCacheDir = Resolve-FullPath $AssetCacheDir
    $cfgPath = Get-ClientConfigPath -ClientName $Client -ScopeName $Scope -ProjectPath $ProjectDir
    $pluginDir = Get-ClientPluginDir -ClientName $Client -ScopeName $Scope -ProjectPath $ProjectDir

    Write-Info 'sci-bio-vis Installer'
    Write-Info '  OS         : Windows'
    Write-Info "  Client     : $Client ($Scope)"
    Write-Info "  Inkscape   : $Inkscape"
    Write-Info "  BioCartoon : $Biocartoon"
    Write-Info ("  Plugin     : {0}" -f $(if ($SkipPluginFlag) { 'skipped' } else { $pluginDir }))
    Write-Info "  MCP Config : $cfgPath"
    if ($IsDryRun) { Write-Info '  DRY RUN    : no files will be written and no packages will be installed' }

    $needDocker = ($Inkscape -eq 'container' -or $Biocartoon -eq 'container')
    $dockerBin = ''; $composeDir = ''; $composeFile = ''; $envFile = ''; $composeYaml = ''; $envContent = ''

    if ($needDocker) {
        if (-not (Test-DockerPrereqs)) {
            if ($IsDryRun) {
                Write-Warn '[dry-run] Continuing preview even though Docker/Compose was not found.'
            } else {
                Stop-Installer -Code 1 -Message 'Docker and Docker Compose v2 are required for container mode.'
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
                $WorkspaceDir = Join-Path $env:USERPROFILE 'sci-bio-vis-workspace'
            } else {
                $WorkspaceDir = Read-PromptLine -PromptMsg 'Host directory to mount as /workspace' -DefaultVal (Join-Path $env:USERPROFILE 'sci-bio-vis-workspace')
            }
        }
        $WorkspaceDir = Resolve-FullPath $WorkspaceDir
        $syncArgs = if ($SyncLimit) { "--limit $SyncLimit" } else { '' }
        $composeYaml = Get-DockerComposeYaml
        $envContent = Get-EnvFileContent -InkImg $InkscapeImage -BioImg $BiocartoonImage -BioPort $BiocartoonPort -HostWs $WorkspaceDir -HostCache $AssetCacheDir -SyncArgs $syncArgs
    }

    $inkBin = ''; $dbusBin = ''; $uvxBin = ''; $venvPkgs = @()
    if ($Inkscape -eq 'native') {
        Install-NativeInkscapeDeps
        $inkBin = Find-InkscapeBin
        $dbusBin = Find-DbusDaemonBin
        if ($NativeMethod -eq 'uvx') { Install-UvIfNeeded } else { $venvPkgs += 'inkscape-mcp' }
    }
    if ($Biocartoon -eq 'native') {
        if ($NativeMethod -eq 'uvx') { Install-UvIfNeeded } else { $venvPkgs += 'biocartoon' }
    }
    if ($venvPkgs.Count -gt 0) { Setup-PythonVenv -Packages $venvPkgs }
    $uvxBin = Find-UvxBin

    $ops = @()
    if ($Inkscape -eq 'native') {
        $inkEnv = @{}
        if ($inkBin) { $inkEnv['INKSCAPE_BIN'] = $inkBin }
        if ($dbusBin) { $inkEnv['INKSCAPE_MCP_DBUS_DAEMON'] = $dbusBin }
        if ($NativeMethod -eq 'uvx') {
            $inkCmd = if ($Scope -eq 'project' -or -not $uvxBin) { 'uvx' } else { $uvxBin }
            $ops += @{ op = 'set_stdio'; name = $DefaultInkscapeName; command = $inkCmd; args = @('inkscape-mcp'); env = $inkEnv }
        } else {
            $ops += @{ op = 'set_stdio'; name = $DefaultInkscapeName; command = (Join-Path $VenvDir 'Scripts\inkscape-mcp.exe'); args = @(); env = $inkEnv }
        }
    } elseif ($Inkscape -eq 'container') {
        $dCmd = if ($Scope -eq 'global' -and $dockerBin) { $dockerBin } else { 'docker' }
        $ops += @{ op = 'set_stdio'; name = $DefaultInkscapeName; command = $dCmd; args = @('compose', '-f', $composeFile, '--env-file', $envFile, 'run', '--rm', '-i', '-T', 'inkscape-mcp'); env = @{} }
    }

    if ($Biocartoon -eq 'container') {
        $ops += @{ op = 'set_http'; name = $DefaultBiocartoonName; url = "http://127.0.0.1:${BiocartoonPort}/mcp" }
    } elseif ($Biocartoon -eq 'hosted') {
        $ops += @{ op = 'set_http'; name = $DefaultBiocartoonName; url = $HostedBiocartoonUrl }
    } elseif ($Biocartoon -eq 'native') {
        if ($NativeMethod -eq 'uvx') {
            $bioCmd = if ($Scope -eq 'project' -or -not $uvxBin) { 'uvx' } else { $uvxBin }
            $ops += @{ op = 'set_stdio'; name = $DefaultBiocartoonName; command = $bioCmd; args = @('biocartoon', 'mcp'); env = @{} }
        } else {
            $ops += @{ op = 'set_stdio'; name = $DefaultBiocartoonName; command = (Join-Path $VenvDir 'Scripts\biocartoon.exe'); args = @('mcp'); env = @{} }
        }
    }

    $mergedJson = Apply-JsonOps -ConfigPath $cfgPath -Ops $ops

    if ($IsDryRun) {
        if (-not $SkipPluginFlag -and $pluginDir) { Install-PluginBundle -TargetDir $pluginDir }
        if ($needDocker) {
            Write-Host ''
            Write-Host "--- [dry-run] $composeFile ---"
            Write-Host $composeYaml
            Write-Host ''
            Write-Host "--- [dry-run] $envFile ---"
            Write-Host $envContent
        }
        Write-Host ''
        Write-Host "--- [dry-run] $cfgPath ---"
        Write-Host $mergedJson
        Write-Ok 'Dry run complete (no files written).'
        return
    }

    if (-not $SkipPluginFlag -and $pluginDir) { Install-PluginBundle -TargetDir $pluginDir }

    if ($needDocker) {
        if (-not (Test-Path -LiteralPath $WorkspaceDir)) { New-Item -ItemType Directory -Path $WorkspaceDir -Force | Out-Null }
        if (-not (Test-Path -LiteralPath $AssetCacheDir)) { New-Item -ItemType Directory -Path $AssetCacheDir -Force | Out-Null }
        Write-Utf8NoBomAtomic -TargetPath $composeFile -Content $composeYaml
        Write-Utf8NoBomAtomic -TargetPath $envFile -Content $envContent
        Write-Ok "Wrote $composeFile and $envFile"
    }

    Backup-ConfigFile -ConfigPath $cfgPath
    Write-Utf8NoBomAtomic -TargetPath $cfgPath -Content $mergedJson
    Write-Ok "Updated $cfgPath"

    if (-not $IsSkipVerify) {
        Write-Info 'Running post-install verification...'
        if ($Inkscape -eq 'native' -and $NativeMethod -eq 'uvx' -and $uvxBin) {
            & $uvxBin inkscape-mcp --help *> $null
            if ($LASTEXITCODE -eq 0) { Write-Ok 'Verified: inkscape-mcp --help' }
        }
        if ($Biocartoon -eq 'native' -and $NativeMethod -eq 'uvx' -and $uvxBin) {
            & $uvxBin biocartoon --version *> $null
            if ($LASTEXITCODE -eq 0) { Write-Ok 'Verified: biocartoon --version' }
        }
        if ($Inkscape -eq 'container') {
            & $dockerBin compose -f $composeFile --env-file $envFile pull inkscape-mcp
            if ($LASTEXITCODE -ne 0 -and -not $InkscapeImageCustom) {
                if ($AssumeYes -or (Read-PromptConfirm -PromptMsg "Fall back to Docker Hub '$FallbackInkscapeDockerHub'?" -DefaultAns 'y')) {
                    $InkscapeImage = $FallbackInkscapeDockerHub
                    $envContent = Get-EnvFileContent -InkImg $InkscapeImage -BioImg $BiocartoonImage -BioPort $BiocartoonPort -HostWs $WorkspaceDir -HostCache $AssetCacheDir -SyncArgs $(if ($SyncLimit) { "--limit $SyncLimit" } else { '' })
                    Write-Utf8NoBomAtomic -TargetPath $envFile -Content $envContent
                    & $dockerBin compose -f $composeFile --env-file $envFile pull inkscape-mcp
                }
            }
            & $dockerBin compose -f $composeFile --env-file $envFile run --rm -T inkscape-mcp --help *> $null
            if ($LASTEXITCODE -eq 0) { Write-Ok 'Verified: inkscape-mcp container responds to --help' }
        }
        if ($Biocartoon -eq 'container') {
            & $dockerBin compose -f $composeFile --env-file $envFile pull biocartoon-mcp
            if ($LASTEXITCODE -ne 0 -and -not $BiocartoonImageCustom) {
                if ($AssumeYes -or (Read-PromptConfirm -PromptMsg "Fall back to Docker Hub '$FallbackBiocartoonDockerHub'?" -DefaultAns 'y')) {
                    $BiocartoonImage = $FallbackBiocartoonDockerHub
                    $envContent = Get-EnvFileContent -InkImg $InkscapeImage -BioImg $BiocartoonImage -BioPort $BiocartoonPort -HostWs $WorkspaceDir -HostCache $AssetCacheDir -SyncArgs $(if ($SyncLimit) { "--limit $SyncLimit" } else { '' })
                    Write-Utf8NoBomAtomic -TargetPath $envFile -Content $envContent
                    & $dockerBin compose -f $composeFile --env-file $envFile pull biocartoon-mcp
                }
            }
            & $dockerBin compose -f $composeFile --env-file $envFile up -d biocartoon-mcp
            & $dockerBin compose -f $composeFile --env-file $envFile exec -T biocartoon-mcp biocartoon sync *> $null
            if ($LASTEXITCODE -eq 0) { Write-Ok 'BioCartoon SQLite catalog warmed (~3 MB)' }
            if ($SyncAssetsFlag) {
                Write-Info "Mirroring BioCartoon SVGs into $AssetCacheDir..."
                & $dockerBin compose -f $composeFile --env-file $envFile --profile sync run --rm biocartoon-sync
            } else {
                Write-Info "Tip: Mirror BioCartoon SVGs locally anytime with: docker compose -f `"$composeFile`" --env-file `"$envFile`" --profile sync run --rm biocartoon-sync"
            }
        }
    }

    Write-Host ''
    Write-Ok 'Installation complete!'
    Show-ClientPostInstallNotes -ClientName $Client -ScopeName $Scope -ConfigPath $cfgPath -PluginDir $pluginDir
}

Invoke-Install
