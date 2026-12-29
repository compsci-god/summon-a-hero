# The game runner receives a per-dispatch public key. The matching private key stays on the PC.
$script:SealMagic = [Text.Encoding]::ASCII.GetBytes('ATS1')

function New-TestSealKey {
    # Writes a new private key file and returns the public key XML (safe to publish).
    param([Parameter(Mandatory)] [string]$PrivateKeyPath)
    $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider 3072
    try {
        $rsa.PersistKeyInCsp = $false
        $dir = Split-Path -Parent $PrivateKeyPath
        if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [IO.File]::WriteAllText($PrivateKeyPath, $rsa.ToXmlString($true))
        return $rsa.ToXmlString($false)
    } finally {
        $rsa.Dispose()
    }
}

function Protect-TestFile {
    param(
        [Parameter(Mandatory)] [string]$InFile,
        [Parameter(Mandatory)] [string]$OutFile,
        [Parameter(Mandatory)] [string]$PublicKeyXml
    )
    $isUnix = ([Environment]::OSVersion.Platform -eq [PlatformID]::Unix)
    $rsa = if ($isUnix) { [Security.Cryptography.RSA]::Create() } else { New-Object Security.Cryptography.RSACryptoServiceProvider }
    $aes = if ($isUnix) { [Security.Cryptography.Aes]::Create() } else { New-Object Security.Cryptography.AesManaged }
    try {
        if (-not $isUnix) { $rsa.PersistKeyInCsp = $false }
        $rsa.FromXmlString($PublicKeyXml)
        $aes.KeySize = 256
        $aes.GenerateKey()
        $aes.GenerateIV()
        $wrapped = if ($isUnix) {
            $rsa.Encrypt($aes.Key, [Security.Cryptography.RSAEncryptionPadding]::OaepSHA1)
        } else {
            $rsa.Encrypt($aes.Key, $true)
        }
        $plain = [IO.File]::ReadAllBytes($InFile)
        $cipher = $aes.CreateEncryptor().TransformFinalBlock($plain, 0, $plain.Length)
        $out = New-Object IO.MemoryStream
        $out.Write($script:SealMagic, 0, 4)
        $out.Write([BitConverter]::GetBytes([int]$wrapped.Length), 0, 4)
        $out.Write($wrapped, 0, $wrapped.Length)
        $out.Write($aes.IV, 0, 16)
        $out.Write($cipher, 0, $cipher.Length)
        [IO.File]::WriteAllBytes($OutFile, $out.ToArray())
    } finally {
        $aes.Dispose()
        $rsa.Dispose()
    }
}

function Unprotect-TestFile {
    param(
        [Parameter(Mandatory)] [string]$InFile,
        [Parameter(Mandatory)] [string]$OutFile,
        [Parameter(Mandatory)] [string]$PrivateKeyPath,
        [long]$MaxInputBytes = 268435456,
        [long]$MaxOutputBytes = 268435456
    )
    $info = Get-Item -LiteralPath $InFile -ErrorAction Stop
    $fileLength = [long]$info.Length
    if ($MaxInputBytes -gt 0 -and $fileLength -gt $MaxInputBytes) {
        throw "Refusing sealed file $InFile exceeding input limit ($fileLength bytes > $MaxInputBytes bytes)"
    }
    if ($fileLength -lt 24) {
        throw "$InFile is not a sealed test file"
    }

    $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
    $aes = New-Object Security.Cryptography.AesManaged
    $inStream = $null
    $outStream = $null
    $cryptoStream = $null
    $decryptor = $null
    $succeeded = $false
    try {
        $inStream = [IO.File]::OpenRead($InFile)
        $header = New-Object byte[] 8
        $headRead = $inStream.Read($header, 0, 8)
        if ($headRead -lt 8 -or [Text.Encoding]::ASCII.GetString($header, 0, 4) -ne 'ATS1') {
            throw "$InFile is not a sealed test file"
        }
        $keyLength = [BitConverter]::ToInt32($header, 4)
        if ($keyLength -le 0 -or $keyLength -gt 4096 -or ([long]24 + $keyLength) -gt $fileLength) {
            throw "$InFile has an invalid sealed key length"
        }
        $wrapped = New-Object byte[] $keyLength
        $offset = 0
        while ($offset -lt $keyLength) {
            $n = $inStream.Read($wrapped, $offset, $keyLength - $offset)
            if ($n -le 0) { throw "$InFile ended before the wrapped key" }
            $offset += $n
        }
        $iv = New-Object byte[] 16
        $ivOffset = 0
        while ($ivOffset -lt 16) {
            $n = $inStream.Read($iv, $ivOffset, 16 - $ivOffset)
            if ($n -le 0) { throw "$InFile ended before the IV" }
            $ivOffset += $n
        }

        $rsa.PersistKeyInCsp = $false
        $rsa.FromXmlString([IO.File]::ReadAllText($PrivateKeyPath))
        $aes.KeySize = 256
        $aes.Key = $rsa.Decrypt($wrapped, $true)
        $aes.IV = $iv

        $outDir = Split-Path -Parent $OutFile
        if ($outDir) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }
        $decryptor = $aes.CreateDecryptor()
        $cryptoStream = New-Object Security.Cryptography.CryptoStream($inStream, $decryptor, [Security.Cryptography.CryptoStreamMode]::Read)
        $outStream = [IO.File]::Create($OutFile)
        $buffer = New-Object byte[] 65536
        [long]$totalWritten = 0
        while (($read = $cryptoStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $totalWritten += $read
            if ($MaxOutputBytes -gt 0 -and $totalWritten -gt $MaxOutputBytes) {
                throw "Refusing sealed file $InFile exceeding output limit ($totalWritten bytes > $MaxOutputBytes bytes)"
            }
            $outStream.Write($buffer, 0, $read)
        }
        $outStream.Flush()
        $succeeded = $true
    } finally {
        if ($null -ne $cryptoStream) {
            try { $cryptoStream.Dispose() } catch { }
        }
        if ($null -ne $outStream) {
            try { $outStream.Dispose() } catch { }
        }
        if ($null -ne $inStream) {
            try { $inStream.Dispose() } catch { }
        }
        if ($null -ne $decryptor) {
            try { $decryptor.Dispose() } catch { }
        }
        $aes.Dispose()
        $rsa.Dispose()
        if (-not $succeeded -and (Test-Path -LiteralPath $OutFile -PathType Leaf)) {
            Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        }
    }
}
