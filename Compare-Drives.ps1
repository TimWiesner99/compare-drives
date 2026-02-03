#Requires -Version 7.0

<#
.SYNOPSIS
    Compares two drives/folders for differences in structure and file integrity.

.DESCRIPTION
    Step 1: Compares file existence and sizes between source and destination.
    Step 2: If Step 1 passes, compares MD5 checksums of all files (parallel).
    
.PARAMETER SourcePath
    The source drive or folder (the "correct" version).

.PARAMETER DestPath
    The destination drive or folder (the copy to verify).

.PARAMETER ReportPath
    Path for the output report file.

.PARAMETER ThrottleLimit
    Number of parallel threads for checksum calculation. Default: number of CPU cores.

.EXAMPLE
    .\Compare-Drives.ps1 -SourcePath "D:\" -DestPath "E:\" -ReportPath "C:\comparison_report.txt"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$SourcePath,
    
    [Parameter(Mandatory = $true)]
    [string]$DestPath,
    
    [Parameter(Mandatory = $false)]
    [string]$ReportPath = ".\drive_comparison_report.txt",
    
    [Parameter(Mandatory = $false)]
    [int]$ThrottleLimit = [Math]::Max(1, [Environment]::ProcessorCount - 2)
)

# ============================================================================
# CONFIGURATION
# ============================================================================

$Exclusions = @(
    '$RECYCLE.BIN',
    'System Volume Information',
    'RECYCLER',
    '.Trashes',
    '.Spotlight-V100',
    '.fseventsd'
)

# Build exclusion regex pattern
$ExclusionPattern = ($Exclusions | ForEach-Object { [regex]::Escape($_) }) -join '|'

# ============================================================================
# HELPER FUNCTIONS
# ============================================================================

function Write-Report {
    param([string]$Message, [switch]$NoNewline)
    
    if ($NoNewline) {
        Write-Host $Message -NoNewline
        Add-Content -Path $ReportPath -Value $Message -NoNewline
    } else {
        Write-Host $Message
        Add-Content -Path $ReportPath -Value $Message
    }
}

function Get-RelativePath {
    param([string]$FullPath, [string]$BasePath)
    
    $BasePath = $BasePath.TrimEnd('\', '/')
    if ($FullPath.StartsWith($BasePath, [StringComparison]::OrdinalIgnoreCase)) {
        return $FullPath.Substring($BasePath.Length).TrimStart('\', '/')
    }
    return $FullPath
}

function Format-FileSize {
    param([long]$Bytes)
    
    if ($Bytes -ge 1TB) { return "{0:N2} TB" -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return "{0:N2} GB" -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return "{0:N2} MB" -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return "{0:N2} KB" -f ($Bytes / 1KB) }
    return "$Bytes bytes"
}

function Get-MD5Hash {
    param([string]$FilePath)
    
    try {
        $md5 = [System.Security.Cryptography.MD5]::Create()
        $stream = [System.IO.File]::OpenRead($FilePath)
        try {
            $hash = $md5.ComputeHash($stream)
            return [BitConverter]::ToString($hash) -replace '-', ''
        } finally {
            $stream.Close()
            $stream.Dispose()
            $md5.Dispose()
        }
    } catch {
        return "ERROR: $($_.Exception.Message)"
    }
}

function Show-Notification {
    param([string]$Title, [string]$Message)
    
    # Try BurntToast first (if installed)
    if (Get-Module -ListAvailable -Name BurntToast -ErrorAction SilentlyContinue) {
        Import-Module BurntToast
        New-BurntToastNotification -Text $Title, $Message
    } else {
        # Fallback: use Windows built-in notification via PowerShell
        Add-Type -AssemblyName System.Windows.Forms
        $balloon = New-Object System.Windows.Forms.NotifyIcon
        $balloon.Icon = [System.Drawing.SystemIcons]::Information
        $balloon.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Info
        $balloon.BalloonTipTitle = $Title
        $balloon.BalloonTipText = $Message
        $balloon.Visible = $true
        $balloon.ShowBalloonTip(10000)
        
        # Play sound
        [System.Media.SystemSounds]::Exclamation.Play()
        
        # Keep balloon visible briefly then clean up
        Start-Sleep -Seconds 5
        $balloon.Dispose()
    }
}

# ============================================================================
# MAIN SCRIPT
# ============================================================================

$StartTime = Get-Date

# Initialize report file
Set-Content -Path $ReportPath -Value ""
Write-Report "============================================================================"
Write-Report "DRIVE COMPARISON REPORT"
Write-Report "============================================================================"
Write-Report ""
Write-Report "Source:      $SourcePath"
Write-Report "Destination: $DestPath"
Write-Report "Started:     $($StartTime.ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Report "Threads:     $ThrottleLimit"
Write-Report ""

# Validate paths
if (-not (Test-Path $SourcePath)) {
    Write-Report "ERROR: Source path does not exist: $SourcePath"
    Show-Notification "Drive Comparison Failed" "Source path does not exist"
    exit 1
}
if (-not (Test-Path $DestPath)) {
    Write-Report "ERROR: Destination path does not exist: $DestPath"
    Show-Notification "Drive Comparison Failed" "Destination path does not exist"
    exit 1
}

# ============================================================================
# STEP 1: FILE STRUCTURE AND SIZE COMPARISON
# ============================================================================

Write-Report "============================================================================"
Write-Report "STEP 1: FILE STRUCTURE AND SIZE COMPARISON"
Write-Report "============================================================================"
Write-Report ""

Write-Host "Scanning source directory..." -ForegroundColor Cyan
$SourceFiles = Get-ChildItem -Path $SourcePath -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch $ExclusionPattern } |
    ForEach-Object {
        [PSCustomObject]@{
            RelativePath = Get-RelativePath -FullPath $_.FullName -BasePath $SourcePath
            FullPath     = $_.FullName
            Size         = $_.Length
        }
    }

Write-Host "Scanning destination directory..." -ForegroundColor Cyan
$DestFiles = Get-ChildItem -Path $DestPath -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch $ExclusionPattern } |
    ForEach-Object {
        [PSCustomObject]@{
            RelativePath = Get-RelativePath -FullPath $_.FullName -BasePath $DestPath
            FullPath     = $_.FullName
            Size         = $_.Length
        }
    }

# Create hashtables for fast lookup
$SourceHash = @{}
foreach ($file in $SourceFiles) {
    $SourceHash[$file.RelativePath] = $file
}

$DestHash = @{}
foreach ($file in $DestFiles) {
    $DestHash[$file.RelativePath] = $file
}

Write-Report "Source files:      $($SourceFiles.Count)"
Write-Report "Destination files: $($DestFiles.Count)"
Write-Report ""

# Find differences
$MissingInDest = @()
$ExtraInDest = @()
$SizeMismatches = @()

Write-Host "Comparing file lists..." -ForegroundColor Cyan

# Files missing in destination (with progress)
$SourceKeys = @($SourceHash.Keys)
$TotalSourceFiles = $SourceKeys.Count
$Step1Counter = 0
$Step1ProgressInterval = [Math]::Max(1, [Math]::Floor($TotalSourceFiles / 100))

foreach ($relPath in $SourceKeys) {
    $Step1Counter++

    # Update progress every interval or at the end
    if ($Step1Counter % $Step1ProgressInterval -eq 0 -or $Step1Counter -eq $TotalSourceFiles) {
        $PercentComplete = [Math]::Round(($Step1Counter / $TotalSourceFiles) * 100, 1)
        Write-Progress -Activity "Step 1: Comparing source files" -Status "$Step1Counter of $TotalSourceFiles files ($PercentComplete%)" -PercentComplete $PercentComplete
    }

    if (-not $DestHash.ContainsKey($relPath)) {
        $MissingInDest += [PSCustomObject]@{
            RelativePath = $relPath
            SourceSize   = $SourceHash[$relPath].Size
        }
    } elseif ($SourceHash[$relPath].Size -ne $DestHash[$relPath].Size) {
        $SizeMismatches += [PSCustomObject]@{
            RelativePath = $relPath
            SourceSize   = $SourceHash[$relPath].Size
            DestSize     = $DestHash[$relPath].Size
        }
    }
}

Write-Progress -Activity "Step 1: Comparing source files" -Completed

# Files extra in destination (not in source) - with progress
$DestKeys = @($DestHash.Keys)
$TotalDestFiles = $DestKeys.Count
$Step1Counter = 0
$Step1ProgressInterval = [Math]::Max(1, [Math]::Floor($TotalDestFiles / 100))

foreach ($relPath in $DestKeys) {
    $Step1Counter++

    # Update progress every interval or at the end
    if ($Step1Counter % $Step1ProgressInterval -eq 0 -or $Step1Counter -eq $TotalDestFiles) {
        $PercentComplete = [Math]::Round(($Step1Counter / $TotalDestFiles) * 100, 1)
        Write-Progress -Activity "Step 1: Checking for extra files in destination" -Status "$Step1Counter of $TotalDestFiles files ($PercentComplete%)" -PercentComplete $PercentComplete
    }

    if (-not $SourceHash.ContainsKey($relPath)) {
        $ExtraInDest += [PSCustomObject]@{
            RelativePath = $relPath
            DestSize     = $DestHash[$relPath].Size
        }
    }
}

Write-Progress -Activity "Step 1: Checking for extra files in destination" -Completed

$Step1HasDifferences = ($MissingInDest.Count -gt 0) -or ($ExtraInDest.Count -gt 0) -or ($SizeMismatches.Count -gt 0)

if ($Step1HasDifferences) {
    Write-Report "DIFFERENCES FOUND IN STEP 1"
    Write-Report ""
    
    if ($MissingInDest.Count -gt 0) {
        Write-Report "--- FILES MISSING IN DESTINATION ($($MissingInDest.Count)) ---"
        Write-Report ""
        foreach ($file in $MissingInDest | Sort-Object RelativePath) {
            Write-Report "  $($file.RelativePath)"
            Write-Report "    Size: $(Format-FileSize $file.SourceSize)"
        }
        Write-Report ""
    }
    
    if ($ExtraInDest.Count -gt 0) {
        Write-Report "--- FILES EXTRA IN DESTINATION ($($ExtraInDest.Count)) ---"
        Write-Report ""
        foreach ($file in $ExtraInDest | Sort-Object RelativePath) {
            Write-Report "  $($file.RelativePath)"
            Write-Report "    Size: $(Format-FileSize $file.DestSize)"
        }
        Write-Report ""
    }
    
    if ($SizeMismatches.Count -gt 0) {
        Write-Report "--- SIZE MISMATCHES ($($SizeMismatches.Count)) ---"
        Write-Report ""
        foreach ($file in $SizeMismatches | Sort-Object RelativePath) {
            Write-Report "  $($file.RelativePath)"
            Write-Report "    Source: $(Format-FileSize $file.SourceSize)  |  Dest: $(Format-FileSize $file.DestSize)"
        }
        Write-Report ""
    }
    
    $Step1Duration = (Get-Date) - $StartTime
    Write-Report "Step 1 completed in: $($Step1Duration.ToString('hh\:mm\:ss'))"
    Write-Report ""
    Write-Report "============================================================================"
    Write-Report "STEP 2 SKIPPED - Please resolve Step 1 differences first"
    Write-Report "============================================================================"
    
    $TotalDuration = (Get-Date) - $StartTime
    Write-Report ""
    Write-Report "Total duration: $($TotalDuration.ToString('hh\:mm\:ss'))"
    Write-Report "Report saved to: $ReportPath"
    
    Show-Notification "Drive Comparison Complete" "Step 1 found differences. Check the report."
    Write-Host ""
    Write-Host "Step 1 found differences. Step 2 skipped." -ForegroundColor Yellow
    Write-Host "Report saved to: $ReportPath" -ForegroundColor Cyan
    exit 0
}

Write-Report "STEP 1 PASSED - No differences in file structure or sizes"
Write-Report ""
$Step1Duration = (Get-Date) - $StartTime
Write-Report "Step 1 completed in: $($Step1Duration.ToString('hh\:mm\:ss'))"
Write-Report ""

# ============================================================================
# STEP 2: CHECKSUM COMPARISON
# ============================================================================

Write-Report "============================================================================"
Write-Report "STEP 2: MD5 CHECKSUM COMPARISON"
Write-Report "============================================================================"
Write-Report ""

$TotalFiles = $SourceFiles.Count
$TotalSize = ($SourceFiles | Measure-Object -Property Size -Sum).Sum

Write-Report "Files to verify: $TotalFiles"
Write-Report "Total size:      $(Format-FileSize $TotalSize)"
Write-Report ""

Write-Host ""
Write-Host "Computing MD5 checksums for $TotalFiles files using $ThrottleLimit threads..." -ForegroundColor Cyan
Write-Host "This may take a while for large files..." -ForegroundColor Yellow
Write-Host ""

$Step2Start = Get-Date
$ChecksumMismatches = [System.Collections.Concurrent.ConcurrentBag[PSObject]]::new()
$Errors = [System.Collections.Concurrent.ConcurrentBag[PSObject]]::new()

# Progress tracking with synchronized counter
$ProgressCounter = [hashtable]::Synchronized(@{
    Completed = 0
    TotalBytes = 0
})

$SourceFiles | ForEach-Object -ThrottleLimit $ThrottleLimit -Parallel {
    $file = $_
    $srcPath = $using:SourcePath
    $dstPath = $using:DestPath
    $mismatches = $using:ChecksumMismatches
    $errors = $using:Errors
    $progress = $using:ProgressCounter
    $total = $using:TotalFiles

    $srcFullPath = Join-Path $srcPath $file.RelativePath
    $dstFullPath = Join-Path $dstPath $file.RelativePath

    # Compute hashes
    try {
        $md5 = [System.Security.Cryptography.MD5]::Create()

        # Source hash
        $srcStream = [System.IO.File]::OpenRead($srcFullPath)
        $srcHash = [BitConverter]::ToString($md5.ComputeHash($srcStream)) -replace '-', ''
        $srcStream.Close()
        $srcStream.Dispose()

        # Destination hash
        $dstStream = [System.IO.File]::OpenRead($dstFullPath)
        $dstHash = [BitConverter]::ToString($md5.ComputeHash($dstStream)) -replace '-', ''
        $dstStream.Close()
        $dstStream.Dispose()

        $md5.Dispose()

        if ($srcHash -ne $dstHash) {
            $mismatches.Add([PSCustomObject]@{
                RelativePath = $file.RelativePath
                SourceHash   = $srcHash
                DestHash     = $dstHash
                Size         = $file.Size
            })
        }
    } catch {
        $errors.Add([PSCustomObject]@{
            RelativePath = $file.RelativePath
            Error        = $_.Exception.Message
        })
    }

    # Update progress counter (thread-safe)
    $progress.Completed++
    $progress.TotalBytes += $file.Size

    # Display progress periodically (every ~1% or at least every 50 files)
    $interval = [Math]::Max(1, [Math]::Floor($total / 100))
    if ($progress.Completed % $interval -eq 0 -or $progress.Completed -eq $total) {
        $pct = [Math]::Round(($progress.Completed / $total) * 100, 1)
        Write-Host "`rStep 2 Progress: $($progress.Completed) / $total files ($pct%)" -NoNewline
    }
}

Write-Host ""
Write-Host "Checksum comparison complete." -ForegroundColor Green

$Step2Duration = (Get-Date) - $Step2Start
$HashRate = if ($Step2Duration.TotalSeconds -gt 0) { $TotalSize / $Step2Duration.TotalSeconds } else { 0 }

Write-Report "Checksum computation completed in: $($Step2Duration.ToString('hh\:mm\:ss'))"
Write-Report "Average speed: $(Format-FileSize $HashRate)/s"
Write-Report ""

$MismatchList = @($ChecksumMismatches)
$ErrorList = @($Errors)

if ($MismatchList.Count -gt 0 -or $ErrorList.Count -gt 0) {
    Write-Report "DIFFERENCES FOUND IN STEP 2"
    Write-Report ""
    
    if ($MismatchList.Count -gt 0) {
        Write-Report "--- CHECKSUM MISMATCHES ($($MismatchList.Count)) ---"
        Write-Report ""
        foreach ($file in $MismatchList | Sort-Object RelativePath) {
            Write-Report "  $($file.RelativePath)"
            Write-Report "    Size: $(Format-FileSize $file.Size)"
            Write-Report "    Source MD5: $($file.SourceHash)"
            Write-Report "    Dest MD5:   $($file.DestHash)"
        }
        Write-Report ""
    }
    
    if ($ErrorList.Count -gt 0) {
        Write-Report "--- ERRORS ($($ErrorList.Count)) ---"
        Write-Report ""
        foreach ($file in $ErrorList | Sort-Object RelativePath) {
            Write-Report "  $($file.RelativePath)"
            Write-Report "    Error: $($file.Error)"
        }
        Write-Report ""
    }
} else {
    Write-Report "STEP 2 PASSED - All checksums match"
    Write-Report ""
}

# ============================================================================
# SUMMARY
# ============================================================================

Write-Report "============================================================================"
Write-Report "SUMMARY"
Write-Report "============================================================================"
Write-Report ""

$TotalDuration = (Get-Date) - $StartTime

if (-not $Step1HasDifferences -and $MismatchList.Count -eq 0 -and $ErrorList.Count -eq 0) {
    Write-Report "ALL CHECKS PASSED"
    Write-Report ""
    Write-Report "Step 1 (Structure): PASSED - All files present with matching sizes"
    Write-Report "Step 2 (Checksums): PASSED - All $TotalFiles files have matching MD5 hashes"
    Write-Report ""
    Write-Report "The destination is a verified copy of the source."
    
    Show-Notification "Drive Comparison Complete" "All checks passed! Drives are identical."
    Write-Host ""
    Write-Host "All checks passed! Drives are identical." -ForegroundColor Green
} else {
    Write-Report "DIFFERENCES DETECTED"
    Write-Report ""
    Write-Report "Step 1 (Structure): $(if ($Step1HasDifferences) { 'FAILED' } else { 'PASSED' })"
    Write-Report "Step 2 (Checksums): $(if ($MismatchList.Count -gt 0 -or $ErrorList.Count -gt 0) { 'FAILED' } else { 'PASSED' })"
    Write-Report ""
    Write-Report "Please review the differences above and re-transfer the affected files."
    
    Show-Notification "Drive Comparison Complete" "Differences found. Check the report."
    Write-Host ""
    Write-Host "Differences detected. Check the report for details." -ForegroundColor Yellow
}

Write-Report ""
Write-Report "Total duration: $($TotalDuration.ToString('hh\:mm\:ss'))"
Write-Report "Report saved:   $ReportPath"
Write-Report "Completed:      $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"

Write-Host "Report saved to: $ReportPath" -ForegroundColor Cyan
