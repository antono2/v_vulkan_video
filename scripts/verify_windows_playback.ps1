# Run from PowerShell 7 with FFmpeg on PATH and a Vulkan validation layer installed.
# Pass the console executable produced by scripts/build_windows.vsh.
param(
    [Parameter(Mandatory)][string]$Player,
    [Parameter(Mandatory)][string]$EvidenceDirectory
)

$ErrorActionPreference = 'Stop'
$Player = (Resolve-Path -LiteralPath $Player).Path
$EvidenceDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($EvidenceDirectory)
if (Test-Path -LiteralPath $EvidenceDirectory) {
    throw "Choose a new evidence directory: $EvidenceDirectory"
}
New-Item -ItemType Directory -Path $EvidenceDirectory | Out-Null
$ffmpeg = (Get-Command ffmpeg -CommandType Application).Source
$fixtures = Join-Path (Split-Path -Parent $PSScriptRoot) 'res'
$previousLayers = $env:VK_INSTANCE_LAYERS
$previousSync = $env:VK_VALIDATION_VALIDATE_SYNC
$previousDump = $env:VV_DUMP_NV12_DIR

try {
    $env:VK_INSTANCE_LAYERS = 'VK_LAYER_KHRONOS_validation'
    $env:VK_VALIDATION_VALIDATE_SYNC = '1'
    $cases = @(
        @{ Name = 'Elephants_Dream_720p30_8s_CC-BY'; Frames = 240; Bytes = 1382400; Overlay = '--imgui-demo ' }
        @{ Name = 'Big_Buck_Bunny_360_10s_1MB'; Frames = 300; Bytes = 345600; Overlay = '' }
    )
    foreach ($case in $cases) {
        $clip = Join-Path $fixtures ($case.Name + '.mp4')
        $prefix = Join-Path $EvidenceDirectory $case.Name
        $env:VV_DUMP_NV12_DIR = "$prefix-frames"
        $playerArgs = $case.Overlay + '"' + $clip + '"'
        $process = Start-Process -FilePath $Player -ArgumentList $playerArgs -WindowStyle Hidden -PassThru `
            -WorkingDirectory $EvidenceDirectory -RedirectStandardOutput "$prefix.out" -RedirectStandardError "$prefix.err"
        try {
            $deadline = [Diagnostics.Stopwatch]::StartNew()
            $validationLoaded = $false
            $completed = $false
            while (!$process.WaitForExit(300) -and $deadline.Elapsed.TotalSeconds -lt 60) {
                $process.Refresh()
                if (!$validationLoaded) {
                    $validationLoaded = @($process.Modules | Where-Object ModuleName -eq 'VkLayer_khronos_validation.dll').Count -gt 0
                }
                $completed = Select-String -LiteralPath "$prefix.err" -SimpleMatch 'Decoded NV12 frames written' -Quiet
                if ($completed -and $validationLoaded -and $process.MainWindowHandle) { break }
            }
            if ($process.HasExited -or !$completed -or !$validationLoaded -or !$process.CloseMainWindow()) {
                throw "Playback, readback or validation-layer load failed. See $prefix.out and $prefix.err."
            }
            if (!$process.WaitForExit(5000) -or $process.ExitCode -ne 0) {
                throw "Unclean shutdown for $($case.Name). See $prefix.err."
            }
        } finally {
            if (!$process.HasExited) { $process.Kill(); $process.WaitForExit() }
            $process.Dispose()
        }
        if (Select-String -LiteralPath "$prefix.out","$prefix.err" -Pattern 'Validation (Error|Warning)|SYNC-HAZARD|VUID-' -Quiet) {
            throw "Vulkan validation reported a problem. See $prefix.out and $prefix.err."
        }
        $reference = "$prefix-reference.nv12"
        & $ffmpeg -v error -noautorotate -i $clip -map 0:v:0 -fps_mode passthrough -pix_fmt nv12 -f rawvideo $reference
        if ($LASTEXITCODE -ne 0 -or (Get-Item -LiteralPath $reference).Length -ne $case.Frames * $case.Bytes) {
            throw "FFmpeg reference failed for $($case.Name)."
        }
        if (@(Get-ChildItem -LiteralPath $env:VV_DUMP_NV12_DIR -Filter '*.nv12').Count -ne $case.Frames) {
            throw "Unexpected number of captured frames for $($case.Name)."
        }
        $stream = [IO.File]::OpenRead($reference)
        $pixels = [byte[]]::new($case.Bytes)
        try {
            for ($frame = 0; $frame -lt $case.Frames; $frame++) {
                $stream.ReadExactly($pixels, 0, $pixels.Length)
                $gpu = [IO.File]::ReadAllBytes((Join-Path $env:VV_DUMP_NV12_DIR "$frame.nv12"))
                $gpuHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($gpu))
                $referenceHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($pixels))
                if ($gpuHash -ne $referenceHash) {
                    throw "$($case.Name) differs from FFmpeg at display frame $frame."
                }
            }
        } finally {
            $stream.Dispose()
        }
        Write-Output "$($case.Name) passed $($case.Frames) exact NV12 frame comparisons with Vulkan validation loaded."
    }
} finally {
    $env:VK_INSTANCE_LAYERS = $previousLayers
    $env:VK_VALIDATION_VALIDATE_SYNC = $previousSync
    $env:VV_DUMP_NV12_DIR = $previousDump
}
