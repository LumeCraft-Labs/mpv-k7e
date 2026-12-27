param(
    [string]$Manifest
)

$ErrorActionPreference = "Stop"
$values = @{}
foreach ($line in Get-Content -LiteralPath $Manifest) {
    if ($line -match "^\s*#" -or
        $line -notmatch "^\s*([A-Za-z0-9_]+)\s*=(.*)$") {
        continue
    }
    $values[$Matches[1]] = $Matches[2].Trim()
}
return $values
