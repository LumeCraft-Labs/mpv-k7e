param(
    [ValidateSet("debug", "debugoptimized", "release", "minsize")]
    [string]$BuildType = "release",
    [string]$MpvSource = "",
    [string]$Proxy = "http://127.0.0.1:7890",
    [string]$BuildDirectory = "",
    [string]$Prefix = "",
    [ValidateSet("pinned", "latest-release", "latest-commit")]
    [string]$Upstream = "pinned",
    [string]$Repository = "",
    [string]$ResolvedCommit = "",
    [string]$Reference = "",
    [ValidateSet("auto", "environment", "msys2-ucrt64", "msys2-clang64")]
    [string]$Toolchain = "auto",
    [string]$Msys2Root = "C:\msys64",
    [switch]$Reconfigure
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$manifest = & (Join-Path $PSScriptRoot "read-manifest.ps1") `
    -Manifest (Join-Path $root "mpv-source.env")
$resolved = if ($ResolvedCommit) {
    if ($ResolvedCommit -notmatch `
        "^[0-9a-fA-F]{40,64}$") {
        throw "ResolvedCommit 不是有效的 Git commit"
    }
    [pscustomobject]@{
        Mode = $Upstream
        Commit = $ResolvedCommit
        Reference = if ($Reference) { $Reference } else {
            $ResolvedCommit
        }
        Repository = if ($Repository) {
            $Repository
        } else {
            $manifest.MPV_URL
        }
    }
} else {
    & (Join-Path $PSScriptRoot "resolve-mpv.ps1") `
        -Upstream $Upstream `
        -Proxy $Proxy `
        -Repository $Repository
}
$shortCommit = $resolved.Commit.Substring(0, 12)
$sourceSlug = if ($resolved.Mode -eq "pinned") {
    $shortCommit
} else {
    "$($resolved.Mode)-$shortCommit"
}
Write-Host ("mpv 源码：$($resolved.Mode) " +
    "$($resolved.Reference) ($($resolved.Commit))")

if (-not $MpvSource) {
    $MpvSource = Join-Path $root `
        "build\mpv-$sourceSlug"
}
$MpvSource = [IO.Path]::GetFullPath($MpvSource)
if (-not $BuildDirectory) {
    $BuildDirectory = Join-Path $root `
        "build\meson-$sourceSlug"
}
$BuildDirectory = [IO.Path]::GetFullPath($BuildDirectory)
if (-not $Prefix) {
    $Prefix = Join-Path $BuildDirectory "install"
}

$marker = Join-Path $MpvSource ".mpv-k7e-applied"
if (Test-Path $marker) {
    $actual = (& git -C $MpvSource rev-parse HEAD).Trim()
    if ($actual -ne $resolved.Commit) {
        throw "已准备的 mpv 工作树未位于已解析 commit"
    }
    $expectedSourceHash = (Get-FileHash $(
        Join-Path $root $manifest.MPV_K7E_SOURCE) `
        -Algorithm SHA256).Hash
    $actualSourceHash = (Get-FileHash $(
        Join-Path $MpvSource "video\filter\vf_k7e.c") `
        -Algorithm SHA256).Hash
    if ($actualSourceHash -ne $expectedSourceHash) {
        throw "已准备的 vf_k7e.c 与仓库源码不一致"
    }
} else {
    $needsFetch = $true
    if (Test-Path (Join-Path $MpvSource ".git")) {
        $actual = (& git -C $MpvSource rev-parse HEAD).Trim()
        $needsFetch = $actual -ne $resolved.Commit
    }
    if ($needsFetch) {
        & (Join-Path $PSScriptRoot "fetch-mpv.ps1") `
            -Proxy $Proxy `
            -Destination $MpvSource `
            -Repository $resolved.Repository `
            -Upstream $resolved.Mode `
            -ResolvedCommit $resolved.Commit `
            -Reference $resolved.Reference
    }
    & (Join-Path $PSScriptRoot "apply-k7e.ps1") `
        -MpvSource $MpvSource `
        -ExpectedCommit $resolved.Commit `
        -SourceMode $resolved.Mode `
        -Reference $resolved.Reference
}

if ($Toolchain -eq "auto") {
    if ($env:MSYSTEM -eq "UCRT64") {
        $Toolchain = "msys2-ucrt64"
    } elseif ($env:MSYSTEM -eq "CLANG64") {
        $Toolchain = "msys2-clang64"
    } elseif (Test-Path (Join-Path $Msys2Root `
        "ucrt64\bin\meson.exe")) {
        $Toolchain = "msys2-ucrt64"
    } elseif (Test-Path (Join-Path $Msys2Root `
        "clang64\bin\meson.exe")) {
        $Toolchain = "msys2-clang64"
    } else {
        $Toolchain = "environment"
    }
}

$originalEnvironment = @{}
function Set-BuildEnvironment {
    param(
        [string]$Name,
        [string]$Value
    )

    if (-not $originalEnvironment.ContainsKey($Name)) {
        $originalEnvironment[$Name] =
            [Environment]::GetEnvironmentVariable($Name, "Process")
    }
    [Environment]::SetEnvironmentVariable($Name, $Value, "Process")
}

if ($Toolchain -like "msys2-*") {
    $msystem = if ($Toolchain -eq "msys2-ucrt64") {
        "UCRT64"
    } else {
        "CLANG64"
    }
    $mingw = $msystem.ToLowerInvariant()
    $mingwBin = Join-Path $Msys2Root "$mingw\bin"
    $meson = Join-Path $mingwBin "meson.exe"
    $compiler = if ($Toolchain -eq "msys2-ucrt64") {
        "gcc.exe"
    } else {
        "clang.exe"
    }
    $compilerxx = if ($Toolchain -eq "msys2-ucrt64") {
        "g++.exe"
    } else {
        "clang++.exe"
    }
    if (-not (Test-Path $meson)) {
        throw "未在 $mingwBin 中找到 Meson"
    }
    Set-BuildEnvironment "PATH" ("$mingwBin;" +
        (Join-Path $Msys2Root "usr\bin") + ";" + $env:PATH)
    Set-BuildEnvironment "CC" (Join-Path $mingwBin $compiler)
    Set-BuildEnvironment "CXX" (Join-Path $mingwBin $compilerxx)
    Set-BuildEnvironment "PKG_CONFIG" `
        (Join-Path $mingwBin "pkg-config.exe")
    Set-BuildEnvironment "MSYSTEM" $msystem
    Set-BuildEnvironment "MSYSTEM_PREFIX" "/$mingw"
} else {
    $meson = (Get-Command meson `
        -ErrorAction SilentlyContinue).Source
    if (-not $meson) {
        throw "当前构建环境中未找到 Meson"
    }
}

try {
    $setup = @(
        "setup",
        $BuildDirectory,
        $MpvSource,
        "--buildtype=$BuildType",
        "--prefix=$Prefix"
    )
    foreach ($line in Get-Content `
        (Join-Path $root "meson-options.txt")) {
        if ($line -match "^\s*#" -or
            [string]::IsNullOrWhiteSpace($line)) {
            continue
        }
        $setup += $line.Trim()
    }
    if ($Reconfigure -and
        (Test-Path (Join-Path $BuildDirectory `
            "meson-private\coredata.dat"))) {
        $setup += "--reconfigure"
    }

    $coreData = Join-Path $BuildDirectory `
        "meson-private\coredata.dat"
    if (-not (Test-Path $coreData) -or $Reconfigure) {
        & $meson @setup
        if ($LASTEXITCODE -ne 0) {
            throw "Meson 配置失败"
        }
    }
    & $meson compile -C $BuildDirectory
    if ($LASTEXITCODE -ne 0) {
        throw "Meson 编译失败"
    }
} finally {
    foreach ($entry in $originalEnvironment.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable(
            $entry.Key,
            $entry.Value,
            "Process")
    }
}

Write-Host "mpv-k7e 已使用 $Toolchain 构建到 $BuildDirectory"
