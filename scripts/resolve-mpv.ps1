param(
    [ValidateSet("pinned", "latest-release", "latest-commit")]
    [string]$Upstream = "pinned",
    [string]$Proxy = "http://127.0.0.1:7890",
    [string]$Repository = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$manifest = & (Join-Path $PSScriptRoot "read-manifest.ps1") `
    -Manifest (Join-Path $root "mpv-source.env")
if (-not $Repository) {
    $Repository = $manifest.MPV_URL
}

if ($Proxy) {
    $env:http_proxy = $Proxy
    $env:https_proxy = $Proxy
    $env:all_proxy = $Proxy
    $env:HTTP_PROXY = $Proxy
    $env:HTTPS_PROXY = $Proxy
    $env:ALL_PROXY = $Proxy
}

switch ($Upstream) {
    "pinned" {
        $commit = $manifest.MPV_COMMIT
        $reference = $manifest.MPV_COMMIT
    }
    "latest-commit" {
        $lines = @(& git ls-remote $Repository "HEAD")
        if ($LASTEXITCODE -ne 0) {
            throw "无法解析 mpv 最新 commit"
        }
        $match = $lines | Select-String `
            -Pattern "^([0-9a-fA-F]{40,64})\s+HEAD$" `
            -CaseSensitive
        if (-not $match) {
            throw "mpv 远端未提供 HEAD"
        }
        $commit = $match.Matches[0].Groups[1].Value
        $reference = "HEAD"
    }
    "latest-release" {
        $tagLines = @(& git ls-remote --tags --refs `
            $Repository "refs/tags/v*")
        if ($LASTEXITCODE -ne 0) {
            throw "无法列出 mpv release tag"
        }
        $releases = foreach ($line in $tagLines) {
            if ($line -notmatch `
                "^[0-9a-fA-F]{40,64}\s+(refs/tags/(v(\d+\.\d+\.\d+)))$") {
                continue
            }
            try {
                $version = [version]$Matches[3]
            } catch {
                continue
            }
            [pscustomobject]@{
                Reference = $Matches[1]
                Tag = $Matches[2]
                Version = $version
            }
        }
        $latest = $releases |
            Sort-Object @{ Expression = { $_.Version }; Descending = $true } |
            Select-Object -First 1
        if (-not $latest) {
            throw "未找到稳定的 mpv release tag"
        }

        $reference = $latest.Tag
        $referenceLines = @(& git ls-remote $Repository `
            $latest.Reference "$($latest.Reference)^{}")
        if ($LASTEXITCODE -ne 0) {
            throw "无法解析 mpv release tag $reference"
        }
        $tagObject = ""
        $peeled = ""
        foreach ($line in $referenceLines) {
            $directPattern = "^([0-9a-fA-F]{40,64})\s+" +
                [regex]::Escape($latest.Reference) + "$"
            $peeledPattern = "^([0-9a-fA-F]{40,64})\s+" +
                [regex]::Escape($latest.Reference) + "\^\{\}$"
            if ($line -match $directPattern) {
                $tagObject = $Matches[1]
            } elseif ($line -match $peeledPattern) {
                $peeled = $Matches[1]
            }
        }
        $commit = if ($peeled) { $peeled } else { $tagObject }
        if (-not $commit) {
            throw "mpv release tag $reference 未解析到 commit"
        }
    }
}

if ($commit -notmatch "^[0-9a-fA-F]{40,64}$") {
    throw "解析出的 mpv commit 无效：$commit"
}

[pscustomobject]@{
    Mode = $Upstream
    Commit = $commit
    Reference = $reference
    Repository = $Repository
}
