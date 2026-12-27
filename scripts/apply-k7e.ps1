param(
    [Parameter(Mandatory)]
    [string]$MpvSource,
    [string]$ExpectedCommit = "",
    [string]$SourceMode = "pinned",
    [string]$Reference = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$manifest = & (Join-Path $PSScriptRoot "read-manifest.ps1") `
    -Manifest (Join-Path $root "mpv-source.env")
$MpvSource = [IO.Path]::GetFullPath($MpvSource)
$patch = Join-Path $root $manifest.MPV_K7E_PATCH
$source = Join-Path $root $manifest.MPV_K7E_SOURCE
$marker = Join-Path $MpvSource ".mpv-k7e-applied"
$destination = Join-Path $MpvSource `
    "video\filter\vf_k7e.c"

if (-not (Test-Path (Join-Path $MpvSource ".git"))) {
    throw "MpvSource 必须是 Git 工作树"
}
$gitDirectory = (& git -C $MpvSource `
    rev-parse --absolute-git-dir).Trim()
if ($LASTEXITCODE -ne 0) {
    throw "无法定位 mpv Git 目录"
}
$sourceMetadataPath = Join-Path $gitDirectory "mpv-k7e-source.env"
if (Test-Path $sourceMetadataPath) {
    $sourceMetadata = & (Join-Path $PSScriptRoot "read-manifest.ps1") `
        -Manifest $sourceMetadataPath
    if (-not $ExpectedCommit) {
        $ExpectedCommit = $sourceMetadata.SOURCE_COMMIT
    }
    $SourceMode = $sourceMetadata.SOURCE_MODE
    $Reference = $sourceMetadata.SOURCE_REFERENCE
}
if (-not $ExpectedCommit) {
    $ExpectedCommit = $manifest.MPV_COMMIT
}
if (-not $Reference) {
    $Reference = $ExpectedCommit
}
$expectedCommit = $ExpectedCommit
$actualCommit = (& git -C $MpvSource rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or $actualCommit -ne $expectedCommit) {
    throw "mpv 工作树未位于已解析 commit $expectedCommit"
}
if (Test-Path $marker) {
    throw "此工作树已应用 vf=k7e"
}
if (Test-Path $destination) {
    throw "video/filter/vf_k7e.c 意外已存在"
}
$dirty = & git -C $MpvSource status --porcelain
if ($LASTEXITCODE -ne 0 -or $dirty) {
    throw "应用 vf=k7e 前 mpv 工作树必须保持干净"
}
$sourceHash = (Get-FileHash $source -Algorithm SHA256).Hash
if ($sourceHash -ne $manifest.MPV_K7E_SOURCE_SHA256) {
    throw "vf_k7e.c 与固定源码校验值不匹配"
}
$patchHash = (Get-FileHash $patch -Algorithm SHA256).Hash
if ($patchHash -ne $manifest.MPV_K7E_PATCH_SHA256) {
    throw "集成补丁与固定 SHA-256 不匹配"
}

& git -C $MpvSource apply --check $patch
if ($LASTEXITCODE -ne 0) {
    throw ("vf=k7e 集成补丁与 $SourceMode 源码 " +
        "$Reference ($expectedCommit) 冲突；构建已在应用任何" +
        "补丁修改前中止")
}
& git -C $MpvSource apply $patch
if ($LASTEXITCODE -ne 0) {
    throw "应用 vf=k7e 集成补丁失败"
}

Copy-Item -Force $source $destination

@(
    "MPV_K7E_BASE=$expectedCommit"
    "SOURCE_MODE=$SourceMode"
    "SOURCE_REFERENCE=$Reference"
    "MPV_K7E_COMMIT=$($manifest.MPV_K7E_COMMIT)"
    "PATCH=$($manifest.MPV_K7E_PATCH)"
    "SOURCE=$($manifest.MPV_K7E_SOURCE)"
    "SOURCE_BLOB=$($manifest.MPV_K7E_SOURCE_BLOB)"
    "SOURCE_SHA256=$($manifest.MPV_K7E_SOURCE_SHA256)"
    "PATCH_SHA256=$($manifest.MPV_K7E_PATCH_SHA256)"
) | Set-Content -LiteralPath $marker -Encoding ascii

Write-Output $MpvSource
