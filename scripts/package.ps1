param(
    [ValidateSet("pinned", "latest-release", "latest-commit")]
    [string]$Upstream = "pinned",
    [string]$Proxy = "http://127.0.0.1:7890",
    [string]$Repository = "",
    [string]$MpvSource = "",
    [string]$BuildDirectory = "",
    [string]$Msys2Root = "C:\msys64",
    [ValidateSet("auto", "environment", "msys2-ucrt64", "msys2-clang64")]
    [string]$Toolchain = "auto",
    [string]$Destination = "",
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$manifest = & (Join-Path $PSScriptRoot "read-manifest.ps1") `
    -Manifest (Join-Path $root "mpv-source.env")
$resolved = & (Join-Path $PSScriptRoot "resolve-mpv.ps1") `
    -Upstream $Upstream `
    -Proxy $Proxy `
    -Repository $Repository
$shortCommit = $resolved.Commit.Substring(0, 12)
$sourceSlug = if ($resolved.Mode -eq "pinned") {
    $shortCommit
} else {
    "$($resolved.Mode)-$shortCommit"
}
if (-not $MpvSource) {
    $MpvSource = Join-Path $root "build\mpv-$sourceSlug"
}
if (-not $BuildDirectory) {
    $BuildDirectory = Join-Path $root "build\meson-$sourceSlug"
}
$MpvSource = [IO.Path]::GetFullPath($MpvSource)
$BuildDirectory = [IO.Path]::GetFullPath($BuildDirectory)

if (-not $SkipBuild) {
    & (Join-Path $PSScriptRoot "build.ps1") `
        -Upstream $resolved.Mode `
        -Repository $resolved.Repository `
        -ResolvedCommit $resolved.Commit `
        -Reference $resolved.Reference `
        -Proxy $Proxy `
        -MpvSource $MpvSource `
        -BuildDirectory $BuildDirectory `
        -Toolchain $Toolchain `
        -Msys2Root $Msys2Root
}

$compilerInfoPath = Join-Path $BuildDirectory `
    "meson-info\intro-compilers.json"
if (-not (Test-Path $compilerInfoPath)) {
    throw "在 $BuildDirectory 中未找到 Meson 编译器元数据"
}
$compilerInfo = Get-Content $compilerInfoPath -Raw |
    ConvertFrom-Json
$compilerExecutable = $compilerInfo.host.c.exelist[0]
if (-not $compilerExecutable -or
    -not (Test-Path $compilerExecutable)) {
    throw "Meson 使用的编译器不可用：" +
        $compilerExecutable
}
$runtimeBin = Split-Path -Parent $compilerExecutable
$runtimeBin = [IO.Path]::GetFullPath($runtimeBin)
$ldd = Join-Path $Msys2Root "usr\bin\ldd.exe"
$pacman = Join-Path $Msys2Root "usr\bin\pacman.exe"
if (-not (Test-Path $ldd) -or -not (Test-Path $pacman)) {
    throw "打包 mpv 需要 MSYS2 ldd 和 pacman"
}

$artifactNames = @("mpv.exe", "mpv.com", "libmpv-2.dll")
$artifactPaths = foreach ($name in $artifactNames) {
    $path = Join-Path $BuildDirectory $name
    if (-not (Test-Path $path)) {
        throw "缺少必需的 mpv 构建产物：$path"
    }
    $path
}

$archiveBase = "mpv-k7e-$sourceSlug-x86_64"
if (-not $Destination) {
    $Destination = Join-Path $root "dist\$archiveBase.7z"
}
$Destination = [IO.Path]::GetFullPath($Destination)
$destinationExtension = [IO.Path]::GetExtension($Destination).ToLowerInvariant()
if ($destinationExtension -ne ".7z") {
    throw "Destination 必须使用 .7z 扩展名"
}
$stage = Join-Path $root "build\package\$archiveBase"
$archiveDirectory = Split-Path -Parent $Destination
New-Item -ItemType Directory -Force $archiveDirectory | Out-Null
if (Test-Path $stage) {
    Remove-Item -LiteralPath $stage -Recurse -Force
}
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item -LiteralPath $artifactPaths `
    -Destination $stage -Force

function ConvertFrom-MsysPath {
    param([string]$Path)

    if ($Path -match "^/([A-Za-z])/(.*)$") {
        return "$($Matches[1]):\$($Matches[2].Replace('/', '\'))"
    }
    return Join-Path $Msys2Root `
        $Path.TrimStart('/').Replace('/', '\')
}

$originalPath = $env:PATH
$runtimeDllPaths = @{}
try {
    $env:PATH = "$BuildDirectory;$runtimeBin;" +
        (Join-Path $Msys2Root "usr\bin") + ";" +
        $originalPath
    foreach ($artifact in $artifactPaths) {
        $lines = @(& $ldd $artifact 2>&1)
        if ($LASTEXITCODE -ne 0) {
            throw "对 $artifact 执行 ldd 失败"
        }
        $missing = @($lines | Where-Object {
            $_ -match "(?i)\bnot found\b"
        })
        if ($missing.Count -gt 0) {
            throw "存在无法解析的 DLL 依赖：" +
                "$($artifact): $($missing -join '; ')"
        }
        foreach ($line in $lines) {
            if ($line -match "=>\s+(/(?:ucrt64|clang64)/bin/[^ ]+)") {
                $nativePath = ConvertFrom-MsysPath $Matches[1]
                if (-not (Test-Path $nativePath)) {
                    throw "ldd 报告运行时 DLL 缺失：$nativePath"
                }
                $runtimeDllPaths[$nativePath.ToLowerInvariant()] = $true
            }
        }
    }
} finally {
    $env:PATH = $originalPath
}

foreach ($path in $runtimeDllPaths.Keys | Sort-Object) {
    Copy-Item -LiteralPath $path -Destination $stage -Force
}

$strip = Join-Path $runtimeBin "strip.exe"
if (Test-Path $strip) {
    foreach ($name in $artifactNames) {
        & $strip (Join-Path $stage $name)
        if ($LASTEXITCODE -ne 0) {
            throw "剥离打包产物 $name 的调试信息失败"
        }
    }
}

$licenseDirectory = Join-Path $stage "licenses"
$mpvLicenseDirectory = Join-Path $licenseDirectory "mpv"
New-Item -ItemType Directory -Force $mpvLicenseDirectory | Out-Null
foreach ($name in @("LICENSE.GPL", "LICENSE.LGPL")) {
    $source = Join-Path $MpvSource $name
    if (Test-Path $source) {
        Copy-Item -LiteralPath $source `
            -Destination $mpvLicenseDirectory -Force
    }
}

$dependencyRows = @()
$dependencyPackages = @{}
foreach ($path in $runtimeDllPaths.Keys | Sort-Object) {
    $nativePath = [IO.Path]::GetFullPath($path)
    $relative = $nativePath.Substring($Msys2Root.Length)
    $msysPath = "/" + $relative.TrimStart('\').Replace('\', '/')
    $ownerLine = (& $pacman -Qo $msysPath 2>&1) -join " "
    if ($LASTEXITCODE -ne 0 -or
        $ownerLine -notmatch "is owned by (\S+)") {
        throw "无法识别 $msysPath 所属的 MSYS2 包"
    }
    $package = $Matches[1]
    $dependencyPackages[$package] = $true
}

foreach ($package in $dependencyPackages.Keys | Sort-Object) {
    $info = @(& $pacman -Qi $package 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "无法读取 MSYS2 包 $package 的元数据"
    }
    $version = ($info | Select-String `
        -Pattern "^Version\s+:\s+(.+)$").Matches[0].Groups[1].Value
    $url = ($info | Select-String `
        -Pattern "^URL\s+:\s+(.+)$").Matches[0].Groups[1].Value
    $licenses = ($info | Select-String `
        -Pattern "^Licenses\s+:\s+(.+)$").Matches[0].Groups[1].Value
    $dependencyRows +=
        [pscustomobject]@{
            Package = $package
            Version = $version
            Licenses = $licenses
            URL = $url
        }

    $shortName = $package -replace `
        "^mingw-w64-(ucrt|clang)-x86_64-", ""
    $knownLicense = Join-Path $Msys2Root `
        "ucrt64\share\licenses\$shortName"
    if (-not (Test-Path $knownLicense)) {
        $knownLicense = Join-Path $Msys2Root `
            "clang64\share\licenses\$shortName"
    }
    if (Test-Path $knownLicense) {
        $targetLicense = Join-Path $licenseDirectory `
            "msys2\$shortName"
        New-Item -ItemType Directory -Force `
            $targetLicense | Out-Null
        Copy-Item -Path (Join-Path $knownLicense "*") `
            -Destination $targetLicense -Recurse -Force
    }
}

$dependencyText = @(
    "以下 DLL 来自 MSYS2。"
    "包名`t版本`t许可证`t主页"
)
foreach ($row in $dependencyRows) {
    $dependencyText +=
        "$($row.Package)`t$($row.Version)`t" +
        "$($row.Licenses)`t$($row.URL)"
}
$dependencyText | Set-Content `
    -LiteralPath (Join-Path $licenseDirectory "MSYS2-依赖清单.txt") `
    -Encoding utf8

$configuredOptions = Get-Content `
    (Join-Path $BuildDirectory "meson-info\intro-buildoptions.json") `
    -Raw | ConvertFrom-Json
$requiredNames = @(
    "k7e", "d3d11", "lcms2", "libmpv", "lua",
    "shaderc", "spirv-cross", "wasapi", "zimg"
)
$optionText = @(
    $configuredOptions |
        Where-Object { $requiredNames -contains $_.name } |
        Sort-Object name |
        ForEach-Object { "$($_.name)=$($_.value)" }
)
$buildInformation = @(
    "# mpv-k7e Windows x64 构建信息"
    ""
    "mpv 来源模式: $($resolved.Mode)"
    "mpv 引用: $($resolved.Reference)"
    "mpv commit: $($resolved.Commit)"
    "mpv 上游: $($resolved.Repository)"
    "vf=k7e 基线 commit: $($manifest.MPV_K7E_BASE_COMMIT)"
    "构建时间 UTC: $([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'))"
    "编译器: $compilerExecutable"
    "运行时 DLL 数: $($runtimeDllPaths.Count)"
    ""
    "必须启用的 Meson 选项:"
    $optionText
    ""
    "本包仅分发 mpv，不包含 K7sEngine.dll、ONNX Runtime、CUDA 或 TensorRT。"
    "使用 vf=k7e 时，请从 K7sEngine 独立发行渠道准备引擎运行时。"
)
$buildInformation | Set-Content `
    -LiteralPath (Join-Path $stage "构建信息.txt") `
    -Encoding utf8

$packageReadme = @(
    "# mpv-k7e"
    ""
    "运行 mpv.exe 或在命令行运行 mpv.com。"
    "默认使用当前目录中的便携运行时；请勿拆分删除同目录的 DLL。"
    ""
    "本包仅包含 mpv 及其 Windows 运行时依赖。"
    "K7sEngine.dll 和 ONNX Runtime 不包含在内，需单独准备。"
)
$packageReadme | Set-Content `
    -LiteralPath (Join-Path $stage "README.txt") `
    -Encoding utf8

$forbiddenPatterns = @(
    "K7sEngine.dll",
    "onnxruntime*.dll",
    "cublas*.dll",
    "cudart*.dll",
    "cudnn*.dll",
    "nvinfer*.dll",
    "nvonnxparser*.dll"
)
foreach ($pattern in $forbiddenPatterns) {
    $found = @(Get-ChildItem $stage -File -Recurse `
        -Filter $pattern -ErrorAction SilentlyContinue)
    if ($found.Count -gt 0) {
        throw "引擎运行时泄漏到 mpv 包中：" +
            ($found.FullName -join ", ")
    }
}

try {
    $originalPath = $env:PATH
    $env:PATH = $stage + ";" +
        "$env:WINDIR\System32;$env:WINDIR"
    $versionOutput = @(& (Join-Path $stage "mpv.com") `
        --no-config --version 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "打包后的 mpv.com 启动失败"
    }
    $filterOutput = @(& (Join-Path $stage "mpv.com") `
        --no-config --vf=help 2>&1)
    if ($LASTEXITCODE -ne 0 -or
        -not ($filterOutput -join "`n" -match "(?m)^\s+k7e\s+")) {
        throw "打包后的 mpv 未注册 vf=k7e"
    }
} finally {
    $env:PATH = $originalPath
}

$stageDependencies = @()
try {
    $originalPath = $env:PATH
    $env:PATH = $stage + ";" +
        "$env:WINDIR\System32;$env:WINDIR"
    foreach ($name in $artifactNames) {
        $stageDependencies += @(& $ldd `
            (Join-Path $stage $name) 2>&1)
        if ($LASTEXITCODE -ne 0) {
            throw "对打包产物 $name 执行 ldd 失败"
        }
    }
} finally {
    $env:PATH = $originalPath
}
$outsideStage = @($stageDependencies | Where-Object {
    $_ -match "=>\s+/(?:ucrt64|clang64)/bin/" -or
    $_ -match "(?i)\bnot found\b"
})
if ($outsideStage.Count -gt 0) {
    throw "打包后的二进制文件仍在解析包外依赖：" +
        $($outsideStage -join '; ')
}

$sevenZip = (Get-Command 7z `
    -ErrorAction SilentlyContinue).Source
if (-not $sevenZip) {
    $sevenZip = (Get-Command 7zz `
        -ErrorAction SilentlyContinue).Source
}
if (-not $sevenZip) {
    throw "未找到 7z；请安装 7-Zip 或 NanaZip CLI"
}
if (Test-Path $Destination) {
    Remove-Item -LiteralPath $Destination -Force
}
Push-Location $stage
try {
    & $sevenZip a -t7z -mx=7 -mmt=on `
        $Destination * | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "创建 7z 压缩包失败"
    }
} finally {
    Pop-Location
}
& $sevenZip t $Destination | Out-Host
if ($LASTEXITCODE -ne 0) {
    throw "压缩包完整性检查失败"
}

$checksum = (Get-FileHash $Destination -Algorithm SHA256).Hash
"$checksum  $([IO.Path]::GetFileName($Destination))" |
    Set-Content -LiteralPath "$Destination.sha256" `
    -Encoding ascii
Remove-Item -LiteralPath $stage -Recurse -Force

[pscustomobject]@{
    Archive = $Destination
    ChecksumFile = "$Destination.sha256"
    SHA256 = $checksum
    Commit = $resolved.Commit
    Reference = $resolved.Reference
    RuntimeDllCount = $runtimeDllPaths.Count
} 
