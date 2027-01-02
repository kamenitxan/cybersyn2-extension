<#
.SYNOPSIS
Runs the automated test of the mod in a separate headless Factorio.

.DESCRIPTION
Everything runs in a temporary folder. Your saves, settings and mod folder are
only read, never changed, and the game can stay open meanwhile.
#>
param(
	# Factorio installation folder (the one with "bin" and "data")
	[Parameter(Mandatory)] [string] $FactorioPath,
	# Folder with the cybersyn2 and 0-things zip files
	[string] $ModsPath = "$env:APPDATA\Factorio\mods"
)
$ErrorActionPreference = 'Stop'

function Find-Mod([string] $Name) {
	$zip = Get-ChildItem $ModsPath -Filter "${Name}_*.zip" |
		Sort-Object { [version]($_.BaseName -replace '^.*_', '') } |
		Select-Object -Last 1
	if (-not $zip) { throw "Mod $Name was not found in $ModsPath" }
	$zip
}

$repo = Split-Path $PSScriptRoot
$work = Join-Path ([IO.Path]::GetTempPath()) "cybersyn2-extension-test-$([guid]::NewGuid())"
$exitCode = 1
try {
	$bin = New-Item -ItemType Directory "$work\bin\x64"
	$mods = New-Item -ItemType Directory "$work\mods"
	New-Item -ItemType Directory "$work\write" | Out-Null

	# A copy with steam_appid.txt does not restart itself through Steam.
	Copy-Item "$FactorioPath\bin\x64\*" $bin -Exclude *.pdb -Recurse
	Set-Content "$bin\steam_appid.txt" 427520
	$data = (Resolve-Path "$FactorioPath\data").Path -replace '\\', '/'
	$write = "$work\write" -replace '\\', '/'
	Set-Content "$work\config.ini" "[path]", "read-data=$data", "write-data=$write"

	# Mods, with test hooks added to the copies
	Copy-Item (Find-Mod '0-things') $mods
	$cs2 = Find-Mod 'cybersyn2'
	Expand-Archive $cs2 "$work\unpacked"
	Move-Item (Get-ChildItem "$work\unpacked" -Directory)[0] "$mods\cybersyn2"
	$extension = New-Item -ItemType Directory "$mods\cybersyn2-extension"
	foreach ($item in 'control.lua', 'info.json', 'locale', 'scripts', 'settings.lua') {
		Copy-Item "$repo\$item" $extension -Recurse
	}
	Copy-Item "$PSScriptRoot\testmod" "$mods\cybersyn2-extension-test" -Recurse
	Get-Content "$PSScriptRoot\hooks\cybersyn2.lua" | Add-Content "$mods\cybersyn2\control.lua"
	Get-Content "$PSScriptRoot\hooks\extension.lua" | Add-Content "$extension\control.lua"

	Write-Host "Testing with $($cs2.BaseName)"
	$output = & "$bin\factorio.exe" -c "$work\config.ini" --mod-directory $mods `
		--test-scenario cybersyn2-extension-test/statistics 2>&1 | Out-String -Stream
	$exitCode = $LASTEXITCODE
	if ($exitCode -eq 0) {
		$output | Select-String 'PASS (.*)' | ForEach-Object { "ok  $($_.Matches[0].Groups[1].Value)" }
		Write-Host 'Test passed.'
	} else {
		$output | Select-Object -Last 40
		Write-Host "Test FAILED (exit code $exitCode)."
	}
} finally {
	if (Test-Path $work) { Remove-Item $work -Recurse -Force }
}
exit $exitCode
