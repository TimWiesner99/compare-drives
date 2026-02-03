# Compare-Drives

A PowerShell script that verifies the integrity of drive/folder copies by comparing source and destination in two steps:

1. **Step 1 - Structure & Size Comparison**: Scans both directories and compares file existence and sizes. Identifies files missing in the destination, extra files in the destination, and size mismatches.

2. **Step 2 - MD5 Checksum Verification**: If Step 1 passes, computes MD5 checksums for all files in parallel and compares them to detect any content differences (corruption or incomplete transfers).

The script generates a detailed report file and displays progress bars during execution. It automatically excludes system folders like `$RECYCLE.BIN` and `System Volume Information`.

## Usage

Generally, run this script as:

.\Compare-Drives.ps1 -SourcePath "D:\" -DestPath "E:\" -ReportPath "C:\comparison_report.txt"



On VPRO laptop, run in PowerShell 7 as:

pwsh -ExecutionPolicy Bypass -File "C:\Users\T.Wiesner\Software\compare-drives\Compare-Drives.ps1" -SourcePath "D:\" -DestPath "E:\" -ReportPath "C:\Users\T.Wiesner\OneDrive - VPRO\Bureaublad\comparison_report.txt"