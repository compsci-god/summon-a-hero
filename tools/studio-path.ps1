function Find-GameStudio {
    # Studio can update while opening a file. ContentFolder may still point to
    # the deleted version while the protocol handler already names its replacement.
    $handler=Get-ItemPropertyValue 'HKCU:\Software\Classes\roblox-studio\shell\open\command' '(default)' -ErrorAction SilentlyContinue
    $content=(Get-ItemProperty 'HKCU:\Software\Roblox\RobloxStudio' -ErrorAction SilentlyContinue).ContentFolder
    $choices=@(
        if ($handler -match '^"([^"]+\\RobloxStudioBeta\.exe)"') { $Matches[1] }
        if ($content) { Join-Path (Split-Path -Parent $content.TrimEnd('\')) 'RobloxStudioBeta.exe' }
        Get-ChildItem "$env:LOCALAPPDATA\Roblox\Versions\*\RobloxStudioBeta.exe" -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -ExpandProperty FullName
    )
    foreach ($path in $choices) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
}
