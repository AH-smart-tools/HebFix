param([string]$Version = '0.0.0-dev')
# Builds HebFix.exe from the C# code inside src/HebFix.ps1, with the .NET Framework compiler that ships with Windows.
# Output: out/exe/ = HebFix.exe + the data files it reads + README.md + LICENSE files.
$ErrorActionPreference = 'Stop'

$root  = Split-Path $PSScriptRoot -Parent
$src   = Join-Path $root 'src'
$out   = Join-Path $root 'out\exe'
$work  = Join-Path $root 'out\exe-build'
foreach ($d in $out, $work) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force -Path $d | Out-Null }

# ---------- the C# code and the settings at the top of HebFix.ps1 ----------
$ps = [IO.File]::ReadAllText((Join-Path $src 'HebFix.ps1'))
$m = [regex]::Match($ps, "(?s)\`$code = @'\r?\n(.*?)\r?\n'@")
if (-not $m.Success) { throw 'C# block not found in HebFix.ps1' }
$code = $m.Groups[1].Value

function Setting($pattern) {
    $s = [regex]::Match($ps, $pattern)
    if (-not $s.Success) { throw "Setting not found in HebFix.ps1: $pattern" }
    return $s.Groups[1].Value
}
$minLetters = [int](Setting '(?m)^\$MinLetters\s*=\s*(\d+)')
$reverse    = (Setting '(?m)^\$ReverseToo\s*=\s*\$(true|false)').ToLower()
$excluded   = (Setting '(?m)^\$ExcludedProcesses\s*=\s*@\(([^)]*)\)') -replace "'", '"'

# ---------- version: 1.2.3 or 0.0.0-dev.45 -> numeric 1.2.3.0 / 0.0.0.45 ----------
$v = [regex]::Match($Version, '^(\d+)\.(\d+)\.(\d+)(?:-[A-Za-z]+\.(\d+))?')
if (-not $v.Success) { throw "Bad version: $Version" }
$build = if ($v.Groups[4].Success) { $v.Groups[4].Value } else { '0' }
$numeric = '{0}.{1}.{2}.{3}' -f $v.Groups[1].Value, $v.Groups[2].Value, $v.Groups[3].Value, $build

$program = @"
using System;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("HebFix")]
[assembly: AssemblyProduct("HebFix")]
[assembly: AssemblyDescription("Fixes Hebrew typed on the English keyboard layout, and English typed on the Hebrew layout")]
[assembly: AssemblyCompany("HebFix contributors")]
[assembly: AssemblyCopyright("Copyright (c) 2026 HebFix contributors. MIT License.")]
[assembly: AssemblyVersion("$numeric")]
[assembly: AssemblyFileVersion("$numeric")]
[assembly: AssemblyInformationalVersion("$Version")]

namespace HebFixNS {
static class Program {
    [STAThread]
    static void Main() {
        Application.EnableVisualStyles();
        App.LaunchCommand = "\"" + Application.ExecutablePath + "\"";
        App.Run(AppDomain.CurrentDomain.BaseDirectory, $minLetters, $reverse, new string[] { $excluded });
    }
}
}
"@

$manifest = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity version="1.0.0.0" name="HebFix"/>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v2">
    <security><requestedPrivileges xmlns="urn:schemas-microsoft-com:asm.v3">
      <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
    </requestedPrivileges></security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application><supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/></application>
  </compatibility>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings><dpiAware xmlns="http://schemas.microsoft.com/SMI/2005/WindowsSettings">true</dpiAware></windowsSettings>
  </application>
</assembly>
'@

$utf8 = New-Object Text.UTF8Encoding $true
[IO.File]::WriteAllText((Join-Path $work 'HebFix.cs'), $code, $utf8)
[IO.File]::WriteAllText((Join-Path $work 'Program.cs'), $program, $utf8)
[IO.File]::WriteAllText((Join-Path $work 'app.manifest'), $manifest, $utf8)

# ---------- icon: the same blue circle with "ע" as the tray icon, 16-256 px, PNG frames ----------
Add-Type -AssemblyName System.Drawing
$sizes = 16, 24, 32, 48, 64, 128, 256
$pngs = foreach ($s in $sizes) {
    $bmp = New-Object Drawing.Bitmap $s, $s
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'
    $brush = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(0, 102, 204))
    $g.FillEllipse($brush, 0, 0, $s - 1, $s - 1)
    $font = New-Object Drawing.Font 'Segoe UI', ([float]($s * 17 / 32)), ([Drawing.FontStyle]::Bold), ([Drawing.GraphicsUnit]::Pixel)
    $sf = New-Object Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    $g.DrawString([string][char]0x05E2, $font, [Drawing.Brushes]::White, (New-Object Drawing.RectangleF 0, 0, $s, $s), $sf)
    $g.Dispose(); $font.Dispose(); $brush.Dispose()
    $ms = New-Object IO.MemoryStream; $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    , $ms.ToArray()
}
$ico = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $ico
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $len = $pngs[$i].Length
    $bw.Write([byte]($s % 256)); $bw.Write([byte]($s % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($p in $pngs) { $bw.Write($p) }
$bw.Flush()
$icoPath = Join-Path $work 'HebFix.ico'
[IO.File]::WriteAllBytes($icoPath, $ico.ToArray())
Copy-Item $icoPath (Join-Path $root 'out\HebFix.ico') -Force   # used by the installer

# ---------- compile (C# 5, like Add-Type in Windows PowerShell) ----------
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
$exe = Join-Path $out 'HebFix.exe'
& $csc /nologo /target:winexe /optimize+ /platform:anycpu /langversion:5 /codepage:65001 `
    "/out:$exe" "/win32icon:$icoPath" "/win32manifest:$(Join-Path $work 'app.manifest')" `
    /reference:System.Windows.Forms.dll /reference:System.Drawing.dll `
    (Join-Path $work 'Program.cs') (Join-Path $work 'HebFix.cs')
if ($LASTEXITCODE -ne 0) { throw "csc failed ($LASTEXITCODE)" }

# ---------- data files next to the EXE ----------
# Everything in src/ except the PowerShell/cmd scripts and the ZIP's install notes (the installer replaces them)
Get-ChildItem $src -File |
    Where-Object { $_.Extension -notin '.ps1', '.cmd' -and $_.Name -notlike 'קרא אותי*' } |
    ForEach-Object { Copy-Item $_.FullName $out }
Copy-Item (Join-Path $root 'README.he.md') (Join-Path $out 'README.md')
Copy-Item (Join-Path $root 'LICENSE') $out

$info = (Get-Item $exe).VersionInfo
Write-Host "Built $exe  (product $($info.ProductName) $($info.ProductVersion), file $($info.FileVersion))"
