param(
    [string]$ReleaseDirectory
)

# Copyright (c) 2026 VRAMの魔術師
# SPDX-License-Identifier: GPL-3.0-only
# インストール用フォルダーに、同じ版の本体・利用案内・ソースをまとめる。
$ErrorActionPreference = 'Stop'
$packageName = 'SYNC_Glasses'
$projectDir = Split-Path -Parent $PSScriptRoot
$registrationPath = Join-Path $projectDir 'Source\Plugin\Filter\SYNC_Glasses_FilterPlugin.pas'
$registration = Get-Content -LiteralPath $registrationPath -Raw -Encoding UTF8
$versionMatch = [regex]::Match($registration,"(?m)^\s*PluginVersion\s*=\s*'(\d+\.\d+\.\d+)';")
if (-not $versionMatch.Success) { throw 'PluginVersion が見つかりません。' }
$releaseTag = 'v' + $versionMatch.Groups[1].Value

if (-not $ReleaseDirectory) {
    $ReleaseDirectory = Join-Path $env:ProgramData ("aviutl2\Plugin\" + $packageName)
}

$pluginName = "$packageName.auf2"
$pluginPath = Join-Path $ReleaseDirectory $pluginName
if (-not (Test-Path -LiteralPath $pluginPath -PathType Leaf)) {
    throw "Plugin not found: $pluginPath"
}

# 登録表のUTF-16文字列で版を照合し、インストール先に残った旧版の混入を防ぐ。
$pluginText = [Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($pluginPath))
if (-not $pluginText.Contains("$packageName $releaseTag / GPL-3.0-only")) {
    throw "配布する本体の版を $releaseTag と確認できませんでした。"
}

$files = [ordered]@{
    $pluginName = $pluginPath
}
foreach ($name in @('README.md','LICENSE','COMPONENT_NOTICES.md',
        'SYNC_Glasses.dpr','SYNC_Glasses.dproj','SYNC_Glasses.res',
        'Setup/README.md','Setup/make_release_zip.bat','Setup/make_release_zip.ps1')) {
    $files[$name] = Join-Path $projectDir $name
}
$sourceDir = Join-Path $projectDir 'Source'
foreach ($file in Get-ChildItem -LiteralPath $sourceDir -Recurse -File) {
    if (($file.FullName -split '[\\/]') -contains '__history') { continue }
    if ($file.Extension -notin @('.pas','.dfm','.txt') -and $file.Name -ne 'LICENSE') { continue }
    $relativePath = $file.FullName.Substring($projectDir.Length+1).Replace('\','/')
    $files[$relativePath] = $file.FullName
}
foreach ($file in $files.Values) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Package file not found: $file" }
}

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$zipPath = Join-Path $PSScriptRoot ("{0}_{1}.zip" -f $packageName,$releaseTag)
$tempZip = Join-Path $PSScriptRoot ('.release-' + [guid]::NewGuid().ToString('N') + '.tmp')
try {
    $zip = [IO.Compression.ZipFile]::Open($tempZip,[IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($file in $files.GetEnumerator()) {
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $zip,$file.Value,"$packageName/$($file.Key)",[IO.Compression.CompressionLevel]::Optimal
            ) | Out-Null
        }
    }
    finally {
        $zip.Dispose()
    }

    # 作成に失敗しても、直前に作ったZIPを使えるようにする。
    if ([IO.File]::Exists($zipPath)) { [IO.File]::Replace($tempZip,$zipPath,[NullString]::Value) }
    else { [IO.File]::Move($tempZip,$zipPath) }
}
finally {
    [IO.File]::Delete($tempZip)
}

Write-Output "Created $zipPath"
