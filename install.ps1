# Installs the ProtoMap CLI on Windows from its GitHub releases, or from ProtoMap's copy of them on Google Cloud when
# GitHub does not answer, in PowerShell. The latest release:
#
#   irm https://protomap.ai/install.ps1 | iex
#
# Or a version, which then stays: it turns the CLI's automatic updates off, and installing the latest release turns
# them on again:
#
#   & ([scriptblock]::Create((irm https://protomap.ai/install.ps1))) -Version <version>
#
# The CLI installs to %LOCALAPPDATA%\protomap\bin, or to PROTOMAP_INSTALL_DIR, and the folder goes first on the user's
# PATH. A folder named bin also keeps each version in versions\<version> beside it and names the current one in
# bin\current, the layout that `protomap update` keeps current; another folder holds just the binary. Run as an
# administrator, the script installs the CLI for every user, in %ProgramFiles%\protomap\bin, first on the system's
# PATH, and that CLI never updates itself: running this script again as an administrator upgrades it. An
# administrator's install in a folder outside Program Files, as PROTOMAP_INSTALL_DIR may name, is installed as a user's is.
# Releases have builds for Windows on amd64 and arm64, named protomap-windows-<arch>.exe, and a SHA256SUMS file that
# each download must match before it replaces the installed CLI. Linux and macOS install with install.sh instead.
#
# PROTOMAP_RELEASES_URL replaces https://github.com/hounddogai/protomap/releases, and PROTOMAP_RELEASES_MIRROR_URL the
# copy, https://storage.googleapis.com/protomap-releases. Each serves the same paths, as a test's server does:
# <url>/latest/download/<file> and <url>/download/<version>/<file>.

# The installation runs in a script block of its own, so that iex leaves no variables or preferences behind in the
# session that runs it.
& {
    param([object[]]$Arguments)

    Set-StrictMode -Version Latest
    $ErrorActionPreference = 'Stop'
    # The progress bar slows downloads in Windows PowerShell several times over.
    $ProgressPreference = 'SilentlyContinue'

    $Scripts = 'https://protomap.ai'
    $Version = ''
    $IsVersionGiven = $false
    for ($Index = 0; $Index -lt $Arguments.Count; $Index++) {
        $Argument = [string]$Arguments[$Index]
        if ($Argument -in @('-Version', '-v', '--version')) {
            if ($Index + 1 -ge $Arguments.Count) {
                throw "$Argument requires a version argument, such as $Argument 1.2.3."
            }
            $Index++
            $Version = [string]$Arguments[$Index]
            $IsVersionGiven = $true
        } elseif ($Argument -in @('-Help', '-h', '--help')) {
            Write-Host "Usage: & ([scriptblock]::Create((irm $Scripts/install.ps1))) [-Version <version>]"
            Write-Host ''
            Write-Host '  -v, -Version <version>  Install a specific version, such as 1.2.3 or 1.2.3-beta.1,'
            Write-Host '                          and disable automatic updates. Defaults to the latest release.'
            Write-Host '  -h, -Help               Show this help message.'
            return
        } else {
            throw "Unknown option: $Argument`nRun with -Help to see the options."
        }
    }
    # Bold marks the title and the commands to copy, in a console that shows it.
    $Bold = ''
    $Reset = ''
    if (-not [Console]::IsOutputRedirected -and $Host.UI.SupportsVirtualTerminal -and -not $env:NO_COLOR) {
        $Bold = "$([char]27)[1m"
        $Reset = "$([char]27)[0m"
    }
    # A version is a release's tag, such as 1.2.3 or 1.2.3-beta.1. \z ends the match at the very end, where $ would
    # also allow a line break.
    if ($IsVersionGiven -and $Version -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?\z') {
        throw "$Version is not a valid ProtoMap CLI version.`nExpected a version like 1.2.3 or 1.2.3-beta.1."
    }
    if ($env:OS -ne 'Windows_NT') {
        $Command = "curl -fsSL $Scripts/install.sh | sh"
        if ($Version) {
            $Command += " -s -- --version $Version"
        }
        throw "This script installs ProtoMap CLI on Windows.`nOn Linux and macOS, run:`n  $Command"
    }
    # A 32-bit PowerShell on 64-bit Windows finds the computer's architecture in PROCESSOR_ARCHITEW6432.
    $Machine = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    $Arch = switch ($Machine) {
        'AMD64' { 'amd64' }
        'ARM64' { 'arm64' }
        default { throw "Unsupported architecture: $Machine.`nProtoMap CLI supports AMD64 and ARM64." }
    }
    $Releases = 'https://github.com/hounddogai/protomap/releases'
    if ($env:PROTOMAP_RELEASES_URL) {
        $Releases = $env:PROTOMAP_RELEASES_URL.TrimEnd('/')
    }
    $Mirror = 'https://storage.googleapis.com/protomap-releases'
    if ($env:PROTOMAP_RELEASES_MIRROR_URL) {
        $Mirror = $env:PROTOMAP_RELEASES_MIRROR_URL.TrimEnd('/')
    }
    if ($Version) {
        $Folder = "download/$Version"
        $Release = "ProtoMap CLI $Version"
    } else {
        $Folder = 'latest/download'
        $Release = 'the latest ProtoMap CLI release'
    }
    $Asset = "protomap-windows-$Arch.exe"

    # Downloads SHA256SUMS to $Sums, and this computer's build to $Download, from the releases at $Source. Answers
    # nothing when both arrive, or else the HTTP status of the first that did not, 0 when no server answered, its name,
    # and the error. A server error or a timeout is tried again, three times, waiting a second, then two, then four,
    # since GitHub sometimes answers with one for a moment, and Windows PowerShell's Invoke-WebRequest cannot retry.
    function Get-Release([string]$Source) {
        foreach ($Name in @('SHA256SUMS', $Asset)) {
            $Path = if ($Name -eq 'SHA256SUMS') { $Sums } else { $Download }
            for ($Attempt = 1; ; $Attempt++) {
                try {
                    Invoke-WebRequest -Uri "$Source/$Folder/$Name" -OutFile $Path -UseBasicParsing
                    break
                } catch {
                    $Response = $_.Exception.PSObject.Properties['Response']
                    $Status = if ($Response -and $Response.Value) { [int]$Response.Value.StatusCode } else { 0 }
                    $IsTransient = ($Status -eq 0) -or ($Status -eq 408) -or ($Status -eq 429) -or ($Status -ge 500)
                    if (-not $IsTransient -or $Attempt -gt 3) {
                        return [pscustomobject]@{ Status = $Status; Name = $Name; Message = $_.Exception.Message }
                    }
                    Start-Sleep -Seconds ([math]::Pow(2, $Attempt - 1))
                }
            }
        }
    }

    $Identity = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    $IsAdministrator = $Identity.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $Directory = $env:PROTOMAP_INSTALL_DIR
    if (-not $Directory -and $IsAdministrator) {
        $Directory = Join-Path $env:ProgramFiles 'protomap\bin'
    } elseif (-not $Directory) {
        $Directory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'protomap\bin'
    }
    New-Item -ItemType Directory -Path $Directory -Force | Out-Null
    $Directory = (Resolve-Path -LiteralPath $Directory).ProviderPath
    # A drive's root keeps its separator, since C: alone names the drive's current folder.
    if ($Directory -notmatch '^[A-Za-z]:\\$') {
        $Directory = $Directory.TrimEnd('\')
    }
    # A semicolon splits a PATH's folders, and Windows reads %NAME% in one as a variable.
    if ($Directory -match '[;%]') {
        throw "The install directory cannot contain a semicolon or a percent sign because it is added to your PATH:`n" +
            "  $Directory`nSet PROTOMAP_INSTALL_DIR to another directory."
    }
    # Windows PowerShell, and PowerShell before 7.1, read the file a download goes to as a wildcard pattern, in which
    # brackets stand for one of the characters between them, so the download would find no file to write. No Windows
    # user name has brackets, so the default folders never do. Downloading into memory instead, to write the file with
    # .NET, would hold several copies of the CLI in memory at once.
    if ($Directory -match '[\[\]]') {
        throw "The install directory cannot contain square brackets:`n" +
            "  $Directory`nSet PROTOMAP_INSTALL_DIR to another directory."
    }
    $Binary = Join-Path $Directory 'protomap.exe'
    # One installation into the folder at a time, so none deletes the files another is using. The lock file goes when
    # its handle closes, also when PowerShell ends.
    try {
        # Typed arguments, since PowerShell would read the options as a Boolean and pick another constructor.
        $Lock = [IO.FileStream]::new((Join-Path $Directory '.protomap.lock'), [IO.FileMode]::OpenOrCreate,
            [IO.FileAccess]::ReadWrite, [IO.FileShare]::None, 1, [IO.FileOptions]::DeleteOnClose)
    } catch {
        $Cause = if ($_.Exception.InnerException) { $_.Exception.InnerException } else { $_.Exception }
        # 32 is ERROR_SHARING_VIOLATION: another installation holds the lock.
        if (($Cause.HResult -band 0xFFFF) -eq 32) {
            throw "Another ProtoMap CLI installation to $Directory is already in progress.`nWait for it to finish, then try again."
        }
        throw
    }
    # Download beside the destination and rename, so a failed download never replaces a working CLI.
    $Download = Join-Path $Directory ".protomap-$([Guid]::NewGuid().ToString('N')).exe"
    $Sums = Join-Path $Directory ".protomap-$([Guid]::NewGuid().ToString('N')).sums"
    # Windows PowerShell offers servers only TLS 1.0 and older unless the system's settings say otherwise, and GitHub
    # refuses them, so TLS 1.2 is offered too while the CLI downloads. The system's default, 0, which older .NET
    # releases have no name for and PowerShell 7 uses, offers it already.
    $Protocols = [Net.ServicePointManager]::SecurityProtocol
    try {
        if ([int]$Protocols -ne 0) {
            [Net.ServicePointManager]::SecurityProtocol = $Protocols -bor [Net.SecurityProtocolType]::Tls12
        }
        # What an earlier installation left: a CLI that was running as it was replaced, or a download it did not finish.
        Get-ChildItem -LiteralPath $Directory -Filter '.protomap-*' -Force |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Write-Host "${Bold}Installing ProtoMap CLI...$Reset"
        Write-Host ''
        $Source = $Releases
        $Failure = Get-Release $Releases
        # Both files come from one place, so they belong to the same release. GitHub answering that a file is missing
        # settles it, and any other failure turns to the copy.
        if ($Failure -and $Failure.Status -ne 404) {
            Write-Host 'Could not download from GitHub. Trying the mirror on Google Cloud instead.'
            Write-Host ''
            $Source = $Mirror
            $Failure = Get-Release $Mirror
        }
        if ($Failure -and $Failure.Status -eq 404 -and $Failure.Name -eq 'SHA256SUMS') {
            throw "Cannot find $Release.`nSee releases at:`n  $Releases"
        }
        if ($Failure -and $Failure.Status -eq 404) {
            throw "There is no build for Windows on $Arch in $Release.`nSee releases at:`n  $Releases"
        }
        if ($Failure) {
            throw "Cannot download:`n  $Source/$Folder/$($Failure.Name)`n$($Failure.Message)"
        }
        # SHA256SUMS lists each file as <checksum>  <name>, or <checksum> *<name> in binary mode.
        $Expected = $null
        foreach ($Line in Get-Content -LiteralPath $Sums) {
            if ($Line -match '^([0-9A-Fa-f]{64}) [ *](.+)$' -and $Matches[2] -ceq $Asset) {
                $Expected = $Matches[1]
                break
            }
        }
        if (-not $Expected) {
            throw "SHA256SUMS for $Release does not contain a checksum for $Asset."
        }
        # -ne compares regardless of case, since Get-FileHash answers in upper case.
        if ((Get-FileHash -LiteralPath $Download -Algorithm SHA256).Hash -ne $Expected) {
            throw "The downloaded file $Asset failed checksum verification against SHA256SUMS.`n" +
                "Your existing CLI installation was not modified.`n" +
                'Try again. If this persists, a network proxy or intermediary may be modifying downloads.'
        }
        # Windows cannot replace a program while it runs, such as the CLI a coding agent runs as its MCP server, but it
        # can rename it. The running CLI moves aside, and the next installation deletes it.
        $Previous = $null
        if (Test-Path -LiteralPath $Binary) {
            $Previous = Join-Path $Directory ".protomap-$([Guid]::NewGuid().ToString('N')).old"
            Move-Item -LiteralPath $Binary -Destination $Previous
        }
        try {
            Move-Item -LiteralPath $Download -Destination $Binary
        } catch {
            if ($Previous) {
                Move-Item -LiteralPath $Previous -Destination $Binary
            }
            throw
        }
        if ($Previous) {
            Remove-Item -LiteralPath $Previous -Force -ErrorAction SilentlyContinue
        }
    } finally {
        Remove-Item -LiteralPath $Download, $Sums -Force -ErrorAction SilentlyContinue
        [Net.ServicePointManager]::SecurityProtocol = $Protocols
        $Lock.Dispose()
    }
    # The release a download of the latest one is, as the CLI tells it, such as `protomap 0.1.0`.
    if (-not $Version) {
        try {
            $Told = @(& $Binary --version 2> $null)
            if ($Told.Count -gt 0 -and "$($Told[0])" -match '(\S+)\s*$') {
                $Version = $Matches[1]
            }
        } catch {
            # A CLI that does not run on this computer tells no release, and the summary names the latest instead.
        }
    }
    $Cli = if ($Version) { "ProtoMap CLI $Version" } else { 'the latest ProtoMap CLI' }
    # A folder for every user, which only an administrator may change, never updates itself. ProgramData is not one: a
    # folder made there lets every user add files, so on the system's PATH it would run any program one put there.
    $IsShared = $false
    foreach ($Shared in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432)) {
        if ($Shared -and $Directory.StartsWith($Shared.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
            $IsShared = $true
        }
    }
    # The note on automatic updates for the summary.
    $Updates = $null
    # The layout `protomap update` keeps current, beside a folder named bin: it copies a newer version into bin and
    # renames the running copy aside, as this script does.
    if (-not $IsShared -and $Version -match '^[0-9A-Za-z.-]+$' -and (Split-Path -Leaf $Directory) -eq 'bin') {
        $Kept = Join-Path (Join-Path (Split-Path -Parent $Directory) 'versions') $Version
        # The copy goes to a partial download's folder, which the updater never activates and deletes when it prunes,
        # and is renamed into place once complete, so an interrupted install leaves no truncated copy to roll back to.
        $Staged = "$Kept.partial"
        if (Test-Path -LiteralPath $Staged) {
            Remove-Item -LiteralPath $Staged -Recurse -Force
        }
        New-Item -ItemType Directory -Path $Staged -Force | Out-Null
        Copy-Item -LiteralPath $Binary -Destination (Join-Path $Staged 'protomap.exe') -Force
        if (Test-Path -LiteralPath $Kept) {
            Remove-Item -LiteralPath $Kept -Recurse -Force
        }
        Move-Item -LiteralPath $Staged -Destination $Kept
        Set-Content -LiteralPath (Join-Path $Directory 'current') -Value $Version -NoNewline -Encoding ascii
        # A given version stays until the user asks for another, so it turns automatic updates off, and installing
        # the latest release turns them on again. A release too old to have automatic updates refuses the command.
        $Settings = Join-Path (Split-Path -Parent $Directory) 'settings.json'
        $Automatic = $null
        if ($IsVersionGiven) {
            $Automatic = 'off'
        } elseif ((Test-Path -LiteralPath $Settings -PathType Leaf) -and
            (Select-String -LiteralPath $Settings -SimpleMatch '"automatic": false' -Quiet)) {
            $Automatic = 'on'
        }
        if ($Automatic) {
            # Windows PowerShell stops at a program's error output while errors stop the script.
            $Preference = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                & $Binary update --auto $Automatic *> $null
                $IsSwitched = $LASTEXITCODE -eq 0
            } catch {
                $IsSwitched = $false
            } finally {
                $ErrorActionPreference = $Preference
            }
            if ($IsSwitched -and $Automatic -eq 'off') {
                $Updates = "Automatic updates are disabled; the CLI will stay on $Version. To re-enable them, run: protomap update --auto on"
            } elseif ($IsSwitched) {
                $Updates = 'Automatic updates have been re-enabled.'
            }
        }
    } else {
        # A binary whose version is unknown must not pass for the one bin\current names.
        Remove-Item -LiteralPath (Join-Path $Directory 'current') -Force -ErrorAction SilentlyContinue
        if ($IsShared) {
            $Updates = 'Installed for all users (automatic updates disabled). To upgrade, re-run this script as an administrator.'
        }
    }
    # The folder as the summary names it, from %LOCALAPPDATA% when it is there, which reads shorter.
    $LocalAppData = [Environment]::GetFolderPath('LocalApplicationData').TrimEnd('\')
    $Shown = $Directory
    if ($Shown.StartsWith("$LocalAppData\", [StringComparison]::OrdinalIgnoreCase)) {
        $Shown = '%LOCALAPPDATA%' + $Shown.Substring($LocalAppData.Length)
    }
    Write-Host "Downloaded and verified $Cli for Windows ($Arch)."
    Write-Host "Installed binary at $(Join-Path $Shown 'protomap.exe')."
    if ($Updates) {
        Write-Host $Updates
    }

    # The folder goes first on the PATH, the system's for a folder for every user and the user's otherwise, which the
    # registry holds with its variables unexpanded, such as %USERPROFILE%, and which they keep. Terminals opened from
    # now on find the CLI, and so does this session.
    $IsOther = { param($Entry) $Entry -and $Entry.TrimEnd('\') -ine $Directory.TrimEnd('\') }
    $Scope = if ($IsShared) { 'Machine' } else { 'User' }
    $Key = if ($IsShared) {
        [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment')
    } else {
        [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    }
    try {
        $StoredPath = [string]$Key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
        $NewPath = (@($Directory) + @($StoredPath.Split(';') | Where-Object { & $IsOther $_ })) -join ';'
        if ($NewPath -ne $StoredPath) {
            # A PATH stored as plain text stays plain, so a % in one of its folders' names keeps meaning a %.
            $Kind = if ($Key.GetValueNames() -contains 'Path') { $Key.GetValueKind('Path') } else { 'ExpandString' }
            $Key.SetValue('Path', $NewPath, $Kind)
            # Setting a variable through .NET tells running programs, such as Explorer, that the environment changed,
            # so the terminals they open read the new PATH.
            $Notice = "PROTOMAP_$([Guid]::NewGuid().ToString('N'))"
            [Environment]::SetEnvironmentVariable($Notice, '1', $Scope)
            [Environment]::SetEnvironmentVariable($Notice, [NullString]::Value, $Scope)
            Write-Host "Added $Shown to your PATH."
        }
    } finally {
        $Key.Dispose()
    }
    $env:Path = (@($Directory) + @($env:Path.Split(';') | Where-Object { & $IsOther $_ })) -join ';'

    # Windows puts the system's PATH before the user's, so a CLI installed for every user runs in new terminals instead
    # of one installed for this user.
    $Shadowing = ''
    if (-not $IsShared) {
        $MachinePath = [string][Environment]::GetEnvironmentVariable('Path', 'Machine')
        foreach ($Entry in $MachinePath.Split(';')) {
            if (-not (& $IsOther $Entry)) {
                continue
            }
            try {
                $Candidate = Join-Path $Entry 'protomap.exe'
                if (Test-Path -LiteralPath $Candidate -PathType Leaf) {
                    $Shadowing = $Candidate
                    break
                }
            } catch {
                # A folder whose name no path can hold finds nothing.
            }
        }
    }
    if ($Shadowing) {
        Write-Host "Warning: Another ProtoMap CLI at $Shadowing takes precedence on the system PATH and will be used in new terminals."
        Write-Host 'Uninstall it as an administrator, or re-run this script as an administrator to upgrade it.'
    }

    # This session finds the CLI too, so the next steps need no new terminal.
    Write-Host ''
    Write-Host 'ProtoMap CLI is installed. Next:'
    Write-Host ''
    Write-Host '  1. Log in to ProtoMap:'
    Write-Host ''
    Write-Host "     ${Bold}protomap login$Reset"
    Write-Host ''
    Write-Host '     For self-hosted ProtoMap, add --server=<URL>.'
    Write-Host ''
    Write-Host '  2. Add ProtoMap to your coding agent, such as Claude Code:'
    Write-Host ''
    Write-Host "     ${Bold}claude mcp add -s user protomap -- protomap mcp serve$Reset"
} $args
