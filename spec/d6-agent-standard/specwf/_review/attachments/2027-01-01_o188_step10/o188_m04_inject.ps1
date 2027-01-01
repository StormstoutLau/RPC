
$ErrorActionPreference = 'Stop'
$src = 'd:\RPC\ops\station-bin\agent-cli.ps1'
$tmp = Join-Path $env:TEMP 'agent-cli-o188-step10-inject.ps1'
Copy-Item $src $tmp -Force
$t = [IO.File]::ReadAllText($tmp, [Text.UTF8Encoding]::new($false))
$t2 = $t.Replace('timeout -k 10 $timeout opencode run -m "$id"', 'timeout -k 10 $timeout opencode run --permission-mode default -m "$id"')
if ($t2 -eq $t) { Write-Output 'REPLACE_MISS'; exit 1 }
[IO.File]::WriteAllText($tmp, $t2, [Text.UTF8Encoding]::new($false))
$sha = (Get-FileHash -Algorithm SHA256 $tmp).Hash.ToLower()
$baseHits = @(($t -split "`n") | Where-Object { $_ -match '\bopencode\s+run\b' -and $_ -match '--permission-mode|--dangerously-skip-permissions|--tools' })
$hits = @(($t2 -split "`n") | Where-Object { $_ -match '\bopencode\s+run\b' -and $_ -match '--permission-mode|--dangerously-skip-permissions|--tools' })
Write-Output ("TMP_PATH=" + $tmp)
Write-Output ("TMP_SHA256=" + $sha)
Write-Output ("BASELINE_HITS=" + $baseHits.Count)
Write-Output ("INJECT_HITS=" + $hits.Count)
foreach ($h in $hits) { Write-Output ("HIT_LINE=" + $h.Trim()) }
Remove-Item $tmp -Force
Write-Output ("TMP_EXISTS_AFTER_DELETE=" + (Test-Path $tmp))
