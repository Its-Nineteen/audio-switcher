#requires -Version 5.1
# Recovery uses fictitious endpoints; file tests use a disposable directory.
# The application is never launched; preflight IO uses only test fixtures.
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'AudioSwitcher.ps1'), [ref]$tokens, [ref]$parseErrors)

if ($parseErrors.Count -ne 0) { throw (($parseErrors | ForEach-Object Message) -join "`n") }

$functions = @('Get-OptionalProperty', 'Get-ConfiguredDevices', 'Assert-Configuration',
    'Repair-ConfigurationDeviceIds', 'Select-TargetProfile', 'Resolve-TargetProfile',
    'Find-AudioConfiguration', 'Save-AudioConfiguration')

foreach ($name in $functions) {
    $node = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)

    if ($null -eq $node) { throw "Function $name was not found." }

    . ([scriptblock]::Create($node.Extent.Text))
}

$count = 0

function Assert-Equal {
    param($Actual, $Expected, [string]$Name)

    if ($Actual -cne $Expected) { throw "FAIL $Name : received '$Actual'; expected '$Expected'." }

    $script:count++
}

function Assert-Rejected {
    param([scriptblock]$Action, [string]$Name)
    $rejected = $false

    try { & $Action | Out-Null }
    catch { $rejected = $true }

    Assert-Equal $rejected $true $Name
}

function New-TestSettings {
    return [pscustomobject]@{
        Version = 2
        OutputA = [pscustomobject]@{ Id = 'game-old'; Name = 'A50 X Game' }
        OutputB = [pscustomobject]@{ Id = 'speakers-old'; Name = 'Speakers' }
        CommunicationsA = [pscustomobject]@{ Mode = 'Device'; Id = 'voice-old'; Name = 'A50 X Voice' }
        CommunicationsB = [pscustomobject]@{ Mode = 'Device'; Id = 'speakers-old'; Name = 'Speakers' }
        Extra = [pscustomobject]@{ Note = 'Preserve café settings' }
    }
}

function New-TestDevice {
    param([string]$Id, [string]$Name)
    return [pscustomobject]@{ Id = $Id; Name = $Name }
}

$active = @(
    New-TestDevice 'game-new' 'A50 X Game'
    New-TestDevice 'voice-new' 'A50 X Voice'
    New-TestDevice 'speakers-new' 'Speakers'
)
$original = New-TestSettings
$originalJson = $original | ConvertTo-Json -Depth 10
$repaired = Repair-ConfigurationDeviceIds -Settings $original -Devices $active -KnownDevices $active
Assert-Equal $repaired.Changed $true 'Recover changed endpoint IDs'
Assert-Equal $repaired.Settings.OutputA.Id 'game-new' 'Recover the general headset endpoint'
Assert-Equal $repaired.Settings.CommunicationsA.Id 'voice-new' 'Recover Voice separately from Game'
Assert-Equal $repaired.Settings.OutputB.Id 'speakers-new' 'Recover the speaker endpoint'
Assert-Equal $repaired.Settings.CommunicationsB.Id 'speakers-new' 'Recover repeated references to the same old ID together'
Assert-Equal $repaired.Settings.Version 2 'Keep the existing configuration schema'
Assert-Equal $repaired.Settings.Extra.Note 'Preserve café settings' 'Preserve unknown configuration fields'
Assert-Equal ($original | ConvertTo-Json -Depth 10) $originalJson 'Recovery never mutates the input configuration'
Assert-Configuration $repaired.Settings
$count++

foreach ($case in @(
    @{ Current = 'game-new'; Expected = 'B' },
    @{ Current = 'speakers-new'; Expected = 'A' },
    @{ Current = 'third-output'; Expected = 'A' },
    @{ Current = $null; Expected = 'A' }
)) {
    $profile = Select-TargetProfile -CurrentId $case.Current -OutputAId $repaired.Settings.OutputA.Id
    $target = Resolve-TargetProfile -Settings $repaired.Settings -Devices $active -Profile $profile
    Assert-Equal $profile $case.Expected 'Select the opposite profile using recovered IDs'
    Assert-Equal $target.OutputId $repaired.Settings.('Output' + $case.Expected).Id 'Resolve the selected recovered output'
}

$again = Repair-ConfigurationDeviceIds -Settings $repaired.Settings -Devices $active -KnownDevices $active
Assert-Equal $again.Changed $false 'Recovered configuration needs no further writes'
$renamed = @(
    New-TestDevice 'game-new' 'A new display name'
    New-TestDevice 'voice-new' 'Another display name'
    $active[2]
)
$byId = Repair-ConfigurationDeviceIds -Settings $repaired.Settings -Devices $renamed -KnownDevices $renamed
Assert-Equal $byId.Changed $false 'An existing ID takes precedence over a changed display name'
Assert-Equal (Resolve-TargetProfile -Settings $byId.Settings -Devices $renamed -Profile A).OutputName 'A new display name' 'Present the live name without changing endpoint identity'

$keep = New-TestSettings
$keep.CommunicationsA = [pscustomobject]@{ Mode = 'Keep'; Id = ''; Name = 'Legacy label' }
Assert-Equal @(Get-ConfiguredDevices -Settings $keep).Count 3 'Keep is excluded from recovery candidates'
$kept = Repair-ConfigurationDeviceIds -Settings $keep -Devices $active -KnownDevices $active
Assert-Equal ($kept.Settings.CommunicationsA | ConvertTo-Json) ($keep.CommunicationsA | ConvertTo-Json) 'Preserve all Keep fields'
Assert-Equal ($null -eq (Resolve-TargetProfile -Settings $kept.Settings -Devices $active -Profile A).CommunicationsId) $true 'Keep does not acquire a communications endpoint'

# Missing or uncertain entries stay unresolved; valid targets remain usable.
$onlySpeakers = @($active[2])
$partial = Repair-ConfigurationDeviceIds -Settings (New-TestSettings) -Devices $onlySpeakers -KnownDevices $onlySpeakers
Assert-Equal $partial.Settings.OutputA.Id 'game-old' 'Keep an absent inactive profile unresolved'
Assert-Equal (Resolve-TargetProfile -Settings $partial.Settings -Devices $onlySpeakers -Profile B).OutputId 'speakers-new' 'An unavailable inactive profile does not block a valid target'
Assert-Rejected { Resolve-TargetProfile -Settings $partial.Settings -Devices $onlySpeakers -Profile A } 'Missing required output is still rejected'
$noVoice = @($active[0], $active[2])
$partial = Repair-ConfigurationDeviceIds -Settings (New-TestSettings) -Devices $noVoice -KnownDevices $noVoice
Assert-Rejected { Resolve-TargetProfile -Settings $partial.Settings -Devices $noVoice -Profile A } 'Missing required communications is still rejected'
$none = Repair-ConfigurationDeviceIds -Settings (New-TestSettings) -Devices @() -KnownDevices @()
Assert-Equal $none.Changed $false 'No endpoints means no recovery'

foreach ($badName in @($null, '', ' ', 'A50 X', 'a50 x game', 'A50 X Game ')) {
    $settings = New-TestSettings
    $settings.OutputA.Name = $badName
    $result = Repair-ConfigurationDeviceIds -Settings $settings -Devices $active -KnownDevices $active
    Assert-Equal $result.Settings.OutputA.Id 'game-old' 'Missing, partial, case-changed or whitespace-different names are not guessed'
}

$settings = New-TestSettings
$settings.OutputA.PSObject.Properties.Remove('Name')
$result = Repair-ConfigurationDeviceIds -Settings $settings -Devices $active -KnownDevices $active
Assert-Equal $result.Settings.OutputA.Id 'game-old' 'An absent optional name prevents recovery only for that entry'

$known = @($active) + @(New-TestDevice 'game-old' 'A50 X Game')
$result = Repair-ConfigurationDeviceIds -Settings (New-TestSettings) -Devices $active -KnownDevices $known
Assert-Equal $result.Settings.OutputA.Id 'game-old' 'Do not replace a saved endpoint that still exists but is inactive'
$known = @($active) + @(New-TestDevice 'other-inactive' 'A50 X Game')
$result = Repair-ConfigurationDeviceIds -Settings (New-TestSettings) -Devices $active -KnownDevices $known
Assert-Equal $result.Settings.OutputA.Id 'game-old' 'An inactive endpoint with the same name makes recovery ambiguous'
$result = Repair-ConfigurationDeviceIds -Settings (New-TestSettings) -Devices $known -KnownDevices $known
Assert-Equal $result.Settings.OutputA.Id 'game-old' 'Multiple active endpoints with the same name are ambiguous'
$result = Repair-ConfigurationDeviceIds -Settings (New-TestSettings) -Devices @($active[1], $active[2]) -KnownDevices $active
Assert-Equal $result.Settings.OutputA.Id 'game-old' 'A uniquely named replacement must also be active'
$duplicateId = @($active) + @(New-TestDevice 'game-new' 'Different name')
$result = Repair-ConfigurationDeviceIds -Settings (New-TestSettings) -Devices $duplicateId -KnownDevices $duplicateId
Assert-Equal $result.Settings.OutputA.Id 'game-old' 'A duplicated replacement ID is not usable'

$settings = New-TestSettings
$settings.OutputB.Name = 'A50 X Game'
$settings.CommunicationsB.Name = 'A50 X Game'
$result = Repair-ConfigurationDeviceIds -Settings $settings -Devices $active -KnownDevices $active
Assert-Equal $result.Settings.OutputA.Id 'game-old' 'Do not merge different old IDs sharing a configured name'
Assert-Equal $result.Settings.OutputB.Id 'speakers-old' 'Preserve the other profile in a name collision'
$settings = New-TestSettings
$settings.CommunicationsA.Name = 'A50 X Game'
$result = Repair-ConfigurationDeviceIds -Settings $settings -Devices $active -KnownDevices $active
Assert-Equal $result.Settings.OutputA.Id 'game-old' 'General and communications endpoints cannot be merged by name'
Assert-Equal $result.Settings.CommunicationsA.Id 'voice-old' 'Preserve the separate communications choice when names collide'
$settings = New-TestSettings
$settings.OutputB.Id = 'game-new'
$settings.CommunicationsB.Id = 'game-new'
$result = Repair-ConfigurationDeviceIds -Settings $settings -Devices $active -KnownDevices $active
Assert-Equal $result.Settings.OutputA.Id 'game-old' 'Do not claim an ID already assigned to another configured endpoint'
$settings = New-TestSettings
$settings.CommunicationsB.Name = 'A conflicting saved name'
$result = Repair-ConfigurationDeviceIds -Settings $settings -Devices $active -KnownDevices $active
Assert-Equal $result.Settings.OutputB.Id 'speakers-old' 'Conflicting names for one old ID prevent partial recovery'
Assert-Equal $result.Settings.CommunicationsB.Id 'speakers-old' 'Repeated old-ID references stay consistent when unresolved'

# Run the entry point through the playback call with simulated audio.
$source = $ast.Extent.Text
$startMarker = 'if (-not $sourcePath) {'
$switch = $ast.Find({ param($n)
    $n -is [System.Management.Automation.Language.IfStatementAst] -and
        $n.Extent.Text.Contains('[AudioSwitcher.Audio]::SetPlaybackDefaults(') -and
        $n.Extent.Text.Contains('[AudioSwitcher.Audio]::SetPlaybackProfile(')
}, $true)

if ($null -eq $switch -or [regex]::Matches($source, [regex]::Escape($startMarker)).Count -ne 1) {
    throw 'The switch boundaries changed. Review this test harness.'
}

$start = $source.IndexOf($startMarker, [StringComparison]::Ordinal)
$flow = $source.Substring($start, $switch.Extent.EndOffset - $start).Replace('[AudioSwitcher.Audio]', '$boundary')
$boundarySource = @'
public static class RecoveryBoundary
{
    public static string Current;
    public static object[] Known;
    public static int KnownCalls;
    public static bool FailSwitch;
    public static string Applied;
    public static string GetDefaultId(int role) { return Current; }
    public static object[] GetKnownOutputs() { KnownCalls++; return Known; }
    public static void SetPlaybackDefaults(string id, bool includeCommunications)
    {
        SetPlaybackProfile(id, includeCommunications ? id : null);
    }

    public static void SetPlaybackProfile(string id, string communicationsId)
    {
        if (FailSwitch) throw new System.InvalidOperationException("Simulated audio failure");

        Applied = id + "/" + (communicationsId ?? "Keep");
        Current = id;
    }
}
'@
$boundary = Add-Type -TypeDefinition $boundarySource.Replace('RecoveryBoundary', 'RecoveryBoundary_' + [Guid]::NewGuid().ToString('N')) -PassThru

function Invoke-TestSwitch {
    param($Settings, [object[]]$Active, [object[]]$Known, [string]$Current,
        [Exception]$SaveError, [switch]$FromLauncher, [switch]$Quiet, [switch]$FailSwitch,
        [string]$ConfigPath, [string]$AppDirectory)
    $boundary::Current = $Current
    $boundary::Known = $Known
    $boundary::KnownCalls = 0
    $boundary::FailSwitch = $FailSwitch.IsPresent
    $boundary::Applied = ''
    $state = @{ Saves = 0 }
    $devices = $Active
    $profile = $null
    $target = $null
    $failure = $null
    $warnings = @()

    if (-not $ConfigPath) {
        $configPath = 'Unused fixture path'
        $sourcePath = $configPath
        function Get-Content { param($LiteralPath, [switch]$Raw, $Encoding) $Settings | ConvertTo-Json -Depth 10 }
        function Save-AudioConfiguration {
            param($Settings, $Path, [switch]$CreateOnly)
            $state.Saves++

            if ($null -ne $SaveError) { throw $SaveError }
        }
    }
    else {
        if (-not $AppDirectory) { $AppDirectory = Split-Path $configPath -Parent }

        $sourcePath = Find-AudioConfiguration -Path $configPath -AppDirectory $AppDirectory
    }

    try { $warnings = @(. ([scriptblock]::Create($flow)) 3>&1) }
    catch { $failure = $_ }

    return [pscustomobject]@{
        KnownCalls = $boundary::KnownCalls; Saves = $state.Saves; Profile = $profile
        Target = $target; Failure = $failure; Applied = $boundary::Applied
        Current = $boundary::Current; Warnings = $warnings.Count
    }
}

$normal = New-TestSettings
$normal.OutputA.Id = 'game-new'
$normal.CommunicationsA.Id = 'voice-new'
$flowResult = Invoke-TestSwitch $normal $active $active 'third-output'
Assert-Equal ($null -eq $flowResult.Failure) $true 'A valid normal target completes preflight'
Assert-Equal $flowResult.KnownCalls 0 'The normal path never enumerates recovery endpoints, even if an inactive profile has stale IDs'
Assert-Equal $flowResult.Saves 0 'The normal path never rewrites configuration'
Assert-Equal $flowResult.Target.OutputId 'game-new' 'The normal path uses the existing target ID'
$flowResult = Invoke-TestSwitch (New-TestSettings) $active $active 'game-new'
Assert-Equal ($null -eq $flowResult.Failure) $true 'Recover after normal preflight fails'
Assert-Equal $flowResult.KnownCalls 1 'Recovery endpoints are enumerated only after failure'
Assert-Equal $flowResult.Saves 1 'A validated recovery is saved once'
Assert-Equal $flowResult.Profile 'B' 'Re-read the current default and select B after recovering current A'
Assert-Equal $flowResult.Target.OutputId 'speakers-new' 'Recovery still performs a real toggle'

# Two clicks with the same stale file must still toggle in both directions.
$denied = [UnauthorizedAccessException]::new('Access denied to audio-config.json.example.tmp')
$first = Invoke-TestSwitch $original $active $active 'game-new' -SaveError $denied -FromLauncher
Assert-Equal $first.Saves 1 'Attempt to persist a validated repair'
Assert-Equal ($null -eq $first.Failure) $true 'A denied temporary file does not fail the launcher'
Assert-Equal $first.Applied 'speakers-new/speakers-new' 'Switch to the recovered speakers despite a denied save'
Assert-Equal $first.Warnings 0 'The launcher remains silent'
$second = Invoke-TestSwitch $original $active $active $first.Current -SaveError $denied -FromLauncher
Assert-Equal $second.Applied 'game-new/voice-new' 'Switch back with distinct playback and communications IDs'
Assert-Equal ($original | ConvertTo-Json -Depth 10) $originalJson 'Failed saves leave the original settings intact'

$lockedFile = [IO.IOException]::new('Configuration is locked')
$diagnostic = Invoke-TestSwitch $keep $active $active 'speakers-new' -SaveError $lockedFile
Assert-Equal $diagnostic.Applied 'game-new/Keep' 'A locked configuration does not prevent Keep'
Assert-Equal $diagnostic.Warnings 1 'Diagnostic mode reports the failed save'
$quietResult = Invoke-TestSwitch $original $active $active 'game-new' -SaveError $denied -Quiet
Assert-Equal $quietResult.Warnings 0 'Quiet mode suppresses the failed-save warning'
$audioError = Invoke-TestSwitch $original $active $active 'game-new' -SaveError $denied -FailSwitch -FromLauncher
Assert-Equal $audioError.Failure.Exception.GetBaseException().Message 'Simulated audio failure' 'Still propagate an audio error after a denied save'
$unexpected = [InvalidOperationException]::new('Unexpected save error')
$saveFailure = Invoke-TestSwitch $original $active $active 'game-new' -SaveError $unexpected -FromLauncher
Assert-Equal $saveFailure.Failure.Exception.GetBaseException().Message 'Unexpected save error' 'Unexpected save errors remain visible'
Assert-Equal $saveFailure.Applied '' 'Do not switch after an unexpected failure'

$flowResult = Invoke-TestSwitch (New-TestSettings) $noVoice $noVoice 'third-output'
Assert-Equal ($null -ne $flowResult.Failure) $true 'An unresolved communications endpoint fails recovery preflight'
Assert-Equal $flowResult.KnownCalls 1 'Failed recovery still uses only one endpoint lookup'
Assert-Equal $flowResult.Saves 0 'An incomplete target never persists partial recovery'
Assert-Equal $flowResult.Applied '' 'Do not switch with an unresolved communications endpoint'
$allKnown = @($active) + @(Get-ConfiguredDevices (New-TestSettings))
$flowResult = Invoke-TestSwitch (New-TestSettings) $active $allKnown 'third-output'
Assert-Equal ($null -ne $flowResult.Failure) $true 'Inactive old endpoints preserve the normal missing-target failure'
Assert-Equal $flowResult.Saves 0 'An unresolved recovery never rewrites configuration'

# Recovery is model-independent; headset-specific names are only examples.
$generic = New-TestSettings
$generic.OutputA.Name = 'USB DAC'
$generic.OutputB.Name = 'HDMI Monitor'
$generic.CommunicationsA.Name = 'Bluetooth Hands-Free'
$generic.CommunicationsB.Name = 'HDMI Monitor'
$genericDevices = @(
    New-TestDevice 'dac-new' 'USB DAC'
    New-TestDevice 'hdmi-new' 'HDMI Monitor'
    New-TestDevice 'bluetooth-new' 'Bluetooth Hands-Free'
)
$flowResult = Invoke-TestSwitch $generic $genericDevices $genericDevices 'dac-new'
Assert-Equal $flowResult.Profile 'B' 'A generic USB DAC profile toggles to the monitor'
Assert-Equal $flowResult.Target.OutputId 'hdmi-new' 'Recover a monitor playback endpoint'
Assert-Equal $flowResult.Target.CommunicationsId 'hdmi-new' 'Recover shared playback and communications on a generic device'
$flowResult = Invoke-TestSwitch $generic $genericDevices $genericDevices 'hdmi-new'
Assert-Equal $flowResult.Target.OutputId 'dac-new' 'The monitor profile toggles back to the generic USB DAC'
Assert-Equal $flowResult.Target.CommunicationsId 'bluetooth-new' 'Recover a separate Bluetooth communications endpoint'
$genericDuplicate = @($genericDevices) + @(New-TestDevice 'second-dac' 'USB DAC')
$flowResult = Invoke-TestSwitch $generic $genericDuplicate $genericDuplicate 'third-output'
Assert-Equal ($null -ne $flowResult.Failure) $true 'Generic duplicate device names are not guessed'
Assert-Equal $flowResult.Saves 0 'Generic duplicate names do not persist a partial repair'

# File persistence uses only this temporary path and fictitious settings.
$temporary = Join-Path ([IO.Path]::GetTempPath()) ('Audio Switcher recovery tests ' + [Guid]::NewGuid().ToString('N'))
$path = Join-Path $temporary 'audio-config.json'
$locked = $null

try {
    [void](New-Item -ItemType Directory -Path $temporary)
    Save-AudioConfiguration -Settings $original -Path $path
    $saved = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Equal $saved.OutputA.Id 'game-old' 'Create a new configuration when none exists'
    Assert-Equal @(Get-ChildItem -LiteralPath $temporary -Filter '*.bak-*').Count 0 'A new configuration needs no backup'

    # Deliberate UTF-8 content and formatting must survive byte-for-byte in the backup.
    $originalBytes = [Text.UTF8Encoding]::new($true).GetBytes($originalJson + "`r`n")
    [IO.File]::WriteAllBytes($path, $originalBytes)
    $savedSwitch = Invoke-TestSwitch -ConfigPath $path -Active $active -Known $active -Current 'game-new' -FromLauncher
    Assert-Equal ($null -eq $savedSwitch.Failure) $true 'Automatic recovery saves to a writable folder'
    Assert-Equal $savedSwitch.Applied 'speakers-new/speakers-new' 'Apply the recovered profile after saving'
    $backups = @(Get-ChildItem -LiteralPath $temporary -Filter 'audio-config.json.bak-*')
    Assert-Equal $backups.Count 1 'Back up an existing configuration before replacing it'
    Assert-Equal ([Convert]::ToBase64String([IO.File]::ReadAllBytes($backups[0].FullName))) ([Convert]::ToBase64String($originalBytes)) 'Keep the exact original bytes in the backup'
    $saved = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Equal $saved.OutputA.Id 'game-new' 'Persist recovered endpoint IDs'
    Assert-Equal $saved.CommunicationsA.Id 'voice-new' 'Persist separate communications recovery'
    Assert-Equal $saved.Extra.Note 'Preserve café settings' 'Preserve unknown fields during persistence'
    Assert-Equal $saved.Version 2 'Persist the compatible schema'
    $savedBytes = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
    $invalid = New-TestSettings
    $invalid.OutputA.Id = ''
    Assert-Rejected { Save-AudioConfiguration -Settings $invalid -Path $path } 'Reject invalid settings before writing'
    Assert-Equal ([Convert]::ToBase64String([IO.File]::ReadAllBytes($path))) $savedBytes 'Invalid settings leave the working configuration intact'
    Assert-Equal @(Get-ChildItem -LiteralPath $temporary -Filter 'audio-config.json.bak-*').Count 1 'Invalid settings create no backup'

    # Import from the app folder only when this user has no configuration.
    $app = Join-Path $temporary 'Program Files/Audio Switcher'
    $legacy = Join-Path $app 'audio-config.json'
    $userPath = Join-Path $temporary 'User One/Audio Switcher/audio-config.json'
    $otherPath = Join-Path $temporary 'User Two/Audio Switcher/audio-config.json'
    $switchArgs = @{ AppDirectory = $app; Active = $active; Known = $active; Current = 'game-new'; FromLauncher = $true }
    $missing = Invoke-TestSwitch -ConfigPath $userPath @switchArgs
    Assert-Equal ($null -ne $missing.Failure) $true 'A fresh installation requires setup'
    Assert-Equal (Test-Path -LiteralPath (Split-Path $userPath -Parent)) $false 'Checking for settings creates no folder'

    [void][IO.Directory]::CreateDirectory($app)
    [IO.File]::WriteAllText($legacy, '{}')
    $invalidLegacy = Invoke-TestSwitch -ConfigPath $userPath @switchArgs
    Assert-Equal $invalidLegacy.Applied '' 'Reject invalid legacy settings'
    Assert-Equal (Test-Path -LiteralPath $userPath) $false 'Do not import an invalid file'

    [IO.File]::WriteAllBytes($legacy, $originalBytes)
    $imported = Invoke-TestSwitch -ConfigPath $userPath @switchArgs
    Assert-Equal $imported.Applied 'speakers-new/speakers-new' 'Migrate and recover stale IDs in one switch'
    Assert-Equal ([Convert]::ToBase64String([IO.File]::ReadAllBytes($legacy))) ([Convert]::ToBase64String($originalBytes)) 'Keep the original installation settings byte for byte'
    Assert-Equal @(Get-ChildItem -LiteralPath $app -Force).Count 1 'No temporary files or backups next to the executable'
    $userSettings = Get-Content -LiteralPath $userPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Equal $userSettings.CommunicationsA.Id 'voice-new' 'Save repaired communications IDs under the user profile'
    Assert-Equal $userSettings.Extra.Note 'Preserve café settings' 'Migration keeps unknown fields'
    Assert-Rejected { Save-AudioConfiguration -Settings $original -Path $userPath -CreateOnly } 'A concurrent migration cannot overwrite existing settings'

    $repeat = Invoke-TestSwitch -ConfigPath $userPath @switchArgs
    Assert-Equal $repeat.KnownCalls 0 'Prefer the user file over stale installation settings'
    Assert-Equal $repeat.Applied 'speakers-new/speakers-new' 'Switch using the saved user settings'
    Assert-Equal @(Get-ChildItem -LiteralPath (Split-Path $userPath -Parent) -Force).Count 1 'Normal use does not reimport or back up settings'

    # A second installation has its own legacy choices. Only a new user imports them.
    $switchArgs.AppDirectory = Join-Path $temporary 'Another copy'
    $switchArgs.Current = 'speakers-new'
    Save-AudioConfiguration -Settings $kept.Settings -Path (Join-Path $switchArgs.AppDirectory 'audio-config.json')
    $sameUser = Invoke-TestSwitch -ConfigPath $userPath @switchArgs
    Assert-Equal $sameUser.Applied 'game-new/voice-new' 'Two copies share the same user profiles'
    $other = Invoke-TestSwitch -ConfigPath $otherPath @switchArgs
    Assert-Equal $other.Applied 'game-new/Keep' 'A different user imports independent communications settings'
    Assert-Equal $other.KnownCalls 0 'Import valid settings without ID recovery'
    Assert-Equal (Test-Path -LiteralPath $otherPath -PathType Leaf) $true 'Each Windows user gets a separate file'

    [IO.File]::WriteAllText($userPath, '{}')
    $broken = Invoke-TestSwitch -ConfigPath $userPath @switchArgs
    Assert-Equal ($null -ne $broken.Failure) $true 'Invalid user settings do not silently fall back to another profile'
    Assert-Equal $broken.Applied '' 'Do not switch using superseded settings'

    if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
        # Windows permits reads but rejects replacement while this handle is open.
        $otherIds = @($original.OutputA, $original.OutputB, $original.CommunicationsA)
        $locked = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)

        try {
            Assert-Rejected { Save-AudioConfiguration -Settings $original -Path $path } 'A failed filesystem replacement reports an error'
            $lockedSwitch = Invoke-TestSwitch -ConfigPath $path -Active $otherIds -Known $otherIds -Current 'game-old' -FromLauncher
            Assert-Equal ($null -eq $lockedSwitch.Failure) $true 'A locked configuration does not abort automatic recovery'
            Assert-Equal $lockedSwitch.Applied 'speakers-old/speakers-old' 'Switch with recovered IDs while the file is locked'
            Assert-Equal ([Convert]::ToBase64String([IO.File]::ReadAllBytes($path))) $savedBytes 'A failed replacement leaves the working configuration intact'
            Assert-Equal @(Get-ChildItem -LiteralPath $temporary -Filter 'audio-config.json.bak-*').Count 1 'A locked configuration does not accumulate backups'
        }
        finally {
            $locked.Dispose()
            $locked = $null
        }
    }

    $leftovers = @(Get-ChildItem -LiteralPath $temporary -File | Where-Object { $_.Name -ne 'audio-config.json' -and $_.Name -notlike 'audio-config.json.bak-*' })
    Assert-Equal $leftovers.Count 0 'Successful and failed saves leave no temporary files'
    Write-Host "OK: $count endpoint recovery and configuration checks. No real audio or user configuration was accessed."
}
finally {
    if ($null -ne $locked) { $locked.Dispose() }

    if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Recurse -Force }
}
