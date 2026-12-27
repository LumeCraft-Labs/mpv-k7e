param(
    [string]$Proxy = "http://127.0.0.1:7890",
    [string]$Destination = "",
    [string]$Repository = "",
    [ValidateSet("pinned", "latest-release", "latest-commit")]
    [string]$Upstream = "pinned",
    [string]$ResolvedCommit = "",
    [string]$Reference = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$manifest = & (Join-Path $PSScriptRoot "read-manifest.ps1") `
    -Manifest (Join-Path $root "mpv-source.env")
if (-not $Repository) {
    $Repository = $manifest.MPV_URL
}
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
    }
} else {
    & (Join-Path $PSScriptRoot "resolve-mpv.ps1") `
        -Upstream $Upstream `
        -Proxy $Proxy `
        -Repository $Repository
}

if (-not $Destination) {
    $slug = if ($resolved.Mode -eq "pinned") {
        $resolved.Commit.Substring(0, 12)
    } else {
        "$($resolved.Mode)-$($resolved.Commit.Substring(0, 12))"
    }
    $Destination = Join-Path $root `
        "build\mpv-$slug"
}
$Destination = [IO.Path]::GetFullPath($Destination)
New-Item -ItemType Directory -Force `
    (Split-Path -Parent $Destination) | Out-Null

if (Test-Path (Join-Path $Destination ".git")) {
    $dirty = & git -C $Destination status --porcelain
    if ($LASTEXITCODE -ne 0) {
        throw "无法检查现有 mpv 工作区"
    }
    if ($dirty) {
        throw "mpv 工作区含有未提交修改；请使用新的构建目录"
    }
} elseif (Test-Path $Destination) {
    if (Get-ChildItem $Destination -Force |
        Select-Object -First 1) {
        throw "目标目录已存在且不是干净的 Git 工作树"
    }
    & git -C $Destination init
    if ($LASTEXITCODE -ne 0) {
        throw "初始化 mpv 工作树失败"
    }
} else {
    New-Item -ItemType Directory -Force $Destination | Out-Null
    & git -C $Destination init
    if ($LASTEXITCODE -ne 0) {
        throw "初始化 mpv 工作树失败"
    }
}

if ($Proxy) {
    $env:http_proxy = $Proxy
    $env:https_proxy = $Proxy
    $env:all_proxy = $Proxy
    $env:HTTP_PROXY = $Proxy
    $env:HTTPS_PROXY = $Proxy
    $env:ALL_PROXY = $Proxy
}

& git -C $Destination fetch --depth 1 $Repository $resolved.Commit
if ($LASTEXITCODE -ne 0) {
    throw "无法拉取已解析的 mpv commit $($resolved.Commit)"
}
& git -C $Destination checkout --detach FETCH_HEAD
if ($LASTEXITCODE -ne 0) {
    throw "无法检出已解析的 mpv commit"
}
$actual = (& git -C $Destination rev-parse HEAD).Trim()
if ($actual -ne $resolved.Commit) {
    throw "mpv 工作区未位于已解析 commit $($resolved.Commit)"
}

$gitDirectory = (& git -C $Destination `
    rev-parse --absolute-git-dir).Trim()
if ($LASTEXITCODE -ne 0) {
    throw "无法定位 mpv Git 目录"
}
@(
    "SOURCE_MODE=$($resolved.Mode)"
    "SOURCE_COMMIT=$($resolved.Commit)"
    "SOURCE_REFERENCE=$($resolved.Reference)"
    "SOURCE_REPOSITORY=$Repository"
) | Set-Content `
    -LiteralPath (Join-Path $gitDirectory "mpv-k7e-source.env") `
    -Encoding ascii

Write-Output $Destination
