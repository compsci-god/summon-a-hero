param(
	[switch]$Fix,
	[switch]$SkipTypes,
	[switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$env:PATH = "$env:USERPROFILE\.rokit\bin;$env:PATH"

Push-Location $RepoRoot
try {
	$hasSrc = Test-Path -LiteralPath "src"
	$luauDirs = @()
	if ($hasSrc) { $luauDirs += "src" }
	$luauDirs += @("tests", "tools")

	Write-Host "==> 1/4 StyLua" -ForegroundColor Cyan
	if ($Fix) {
		stylua @luauDirs
	} else {
		stylua --check @luauDirs
	}
	if ($LASTEXITCODE -ne 0) { throw "StyLua failed. Run tools\check.ps1 -Fix to format." }

	Write-Host "==> 2/4 Selene" -ForegroundColor Cyan
	if ($hasSrc) {
		selene src
		if ($LASTEXITCODE -ne 0) { throw "Selene lint failed." }
	}
	selene --config tools\selene.toml tests tools
	if ($LASTEXITCODE -ne 0) { throw "Selene lint failed." }

	if ($SkipTypes -or -not $hasSrc) {
		$skipReason = if ($SkipTypes) { "skipped" } else { "skipped, no src/" }
		Write-Host "==> 3/4 Rojo sourcemap + luau-lsp analyze ($skipReason)" -ForegroundColor DarkGray
	} else {
		Write-Host "==> 3/4 Rojo sourcemap + luau-lsp analyze" -ForegroundColor Cyan
		rojo sourcemap default.project.json -o sourcemap.json
		if ($LASTEXITCODE -ne 0) { throw "Rojo sourcemap failed." }

		function Test-NonEmptyFile([string]$Path) {
			$item = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
			return ($null -ne $item -and $item.Length -gt 0)
		}

		function Test-FreshDefsFile([string]$Path, [double]$MaxAgeDays) {
			$item = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
			if ($null -eq $item -or $item.Length -eq 0) { return $false }
			if ($MaxAgeDays -le 0) { return $true }
			return (([DateTime]::UtcNow - $item.LastWriteTimeUtc).TotalDays -le $MaxAgeDays)
		}

		$maxAgeDays = 7.0
		if (-not [string]::IsNullOrWhiteSpace($env:AUTOMATOES_TYPES_MAX_AGE_DAYS)) {
			$parsedDays = 0.0
			if (-not [double]::TryParse($env:AUTOMATOES_TYPES_MAX_AGE_DAYS, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsedDays) -or $parsedDays -lt 0) {
				throw "AUTOMATOES_TYPES_MAX_AGE_DAYS must be a non-negative number (0 disables expiry); got '$env:AUTOMATOES_TYPES_MAX_AGE_DAYS'."
			}
			$maxAgeDays = $parsedDays
		}

		if ($env:GITHUB_ACTIONS -ne 'true' -and -not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
			$cacheDir = Join-Path $env:LOCALAPPDATA "automatoes-cache"
		} elseif (-not [string]::IsNullOrWhiteSpace($env:RUNNER_TEMP)) {
			$cacheDir = Join-Path $env:RUNNER_TEMP "automatoes-cache"
		} else {
			$cacheDir = Join-Path $RepoRoot ".cache"
		}
		$defsFile = Join-Path $cacheDir "globalTypes.d.luau"
		if (-not (Test-FreshDefsFile $defsFile $maxAgeDays)) {
			$staleItem = Get-Item -LiteralPath $defsFile -ErrorAction SilentlyContinue
			$downloadReason = if ($null -ne $staleItem -and $staleItem.Length -gt 0) {
				"cached copy is {0:F1} days old, max {1} days" -f ([DateTime]::UtcNow - $staleItem.LastWriteTimeUtc).TotalDays, $maxAgeDays
			} else {
				"not cached yet"
			}
			New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
			$defsUrl = "https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/main/scripts/globalTypes.d.luau"
			$maxAttempts = 4
			$tmpFile = Join-Path $cacheDir ("globalTypes.{0}.{1}.tmp" -f $PID, [Guid]::NewGuid().ToString("N"))
			try {
				Write-Host "    Downloading Roblox globalTypes.d.luau ($downloadReason; cache: $cacheDir)..." -ForegroundColor DarkGray
				for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
					if (Test-FreshDefsFile $defsFile $maxAgeDays) {
						break
					}
					try {
						Invoke-WebRequest -UseBasicParsing -Uri $defsUrl -OutFile $tmpFile
						if (-not (Test-NonEmptyFile $tmpFile)) {
							throw "Downloaded globalTypes.d.luau was empty."
						}
						try {
							if (Test-Path -LiteralPath $defsFile) {
								[System.IO.File]::Replace($tmpFile, $defsFile, [NullString]::Value)
							} else {
								[System.IO.File]::Move($tmpFile, $defsFile)
							}
						} catch [System.IO.IOException] {
							if (-not (Test-FreshDefsFile $defsFile $maxAgeDays)) {
								throw
							}
						}
						if ($attempt -gt 1) {
							Write-Host "    globalTypes.d.luau download succeeded on attempt $attempt/$maxAttempts." -ForegroundColor DarkGray
						}
						break
					} catch {
						if (Test-Path -LiteralPath $tmpFile) {
							Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue
						}
						if ($attempt -ge $maxAttempts) {
							if (Test-NonEmptyFile $defsFile) {
								Write-Host "    Warning: failed to refresh globalTypes.d.luau ($($_.Exception.Message)); using cached copy at $defsFile." -ForegroundColor Yellow
								break
							}
							throw
						}
						$delaySeconds = [int][Math]::Pow(2, $attempt - 1)
						Write-Host "    Download attempt $attempt/$maxAttempts failed ($($_.Exception.Message)); retrying in ${delaySeconds}s..." -ForegroundColor Yellow
						Start-Sleep -Seconds $delaySeconds
					}
				}
			} finally {
				if (Test-Path -LiteralPath $tmpFile) {
					Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue
				}
			}
		}
		$prevPref = $ErrorActionPreference
		$ErrorActionPreference = 'Continue'
		try {
			$lspOut = @(& luau-lsp analyze --defs="$defsFile" --sourcemap="sourcemap.json" --settings=".luaurc" src 2>&1)
			$lspCode = $LASTEXITCODE
		} finally { $ErrorActionPreference = $prevPref }
		$lspOut | ForEach-Object { Write-Host $_ }
		if ($lspCode -ne 0) {
			$joined = ($lspOut | ForEach-Object { "$_" }) -join "`n"
			if ($joined -match 'os error 87|The parameter is incorrect') {
				throw "luau-lsp failed to launch (os error 87, often caused by running from Git Bash instead of PowerShell/Windows host). Run tools\check.ps1 from PowerShell."
			}
			throw "luau-lsp analyze failed."
		}
	}

	if ($SkipBuild) {
		Write-Host "==> 4/4 Rojo build (skipped)" -ForegroundColor DarkGray
	} else {
		Write-Host "==> 4/4 Rojo build" -ForegroundColor Cyan
		rojo build default.project.json -o build.rbxl
		if ($LASTEXITCODE) {throw 'Rojo build failed.'}
	}
} finally { Pop-Location }
